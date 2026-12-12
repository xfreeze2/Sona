import AVFoundation
import CoreGraphics
import ScreenCaptureKit
import SonaCore

typealias FrameHandler = @MainActor (AudioFrame?) -> Void

@MainActor
protocol VoiceInput: AnyObject, Sendable {
    func stop()
}

/// Each input owns a serial converter. A slot covers both conversion and delivery
/// to the main actor, so neither queue can retain unbounded audio.
private final class FramePipe: @unchecked Sendable {
    // Ownership of the copied buffer passes to the serial converter. Only its
    // synchronous input block may mutate the one-shot delivery flag.
    private final class Packet: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer?
        var supplied = false
        init(_ buffer: AVAudioPCMBuffer?) { self.buffer = buffer }
    }

    private let slots = DispatchSemaphore(value: 24)
    private let queue = DispatchQueue(label: "Sona.audio.convert", qos: .userInitiated)
    private let output: FrameHandler
    private var converter: AVAudioConverter?
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(AudioFrame.sampleRate), channels: 1)!

    init(_ output: @escaping FrameHandler) { self.output = output }

    func submit(at time: TimeInterval, copy: () -> AVAudioPCMBuffer?) {
        guard slots.wait(timeout: .now()) == .success else { return }
        let packet = Packet(copy())
        queue.async { [self] in
            let frame = convert(packet, at: time)
            DispatchQueue.main.async { [self] in
                slots.signal()
                output(frame)
            }
        }
    }

    private func convert(_ packet: Packet, at time: TimeInterval) -> AudioFrame? {
        guard let input = packet.buffer, input.format.sampleRate > 0 else { return nil }
        if converter?.inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: format)
            converter?.downmix = true
            converter?.primeMethod = .none
        }
        let capacity = ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate) + 16
        guard let converter,
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity))
        else { return nil }
        var error: NSError?
        let status = converter.convert(to: mono, error: &error) { _, state in
            if packet.supplied { state.pointee = .noDataNow; return nil }
            packet.supplied = true
            state.pointee = .haveData
            return packet.buffer
        }
        guard status != .error, let samples = mono.floatChannelData?[0] else { return nil }
        return AudioFrame(mono: UnsafeBufferPointer(start: samples, count: Int(mono.frameLength)), time: time)
    }
}

@MainActor
final class MicrophoneInput: VoiceInput {
    private let engine = AVAudioEngine()
    private var installed = false

    func start(_ output: @escaping FrameHandler) throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw VoiceError.microphone }
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw VoiceError.microphone }
        let pipe = FramePipe(output)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, when in
            guard buffer.frameLength > 0, buffer.format.sampleRate > 0 else { return }
            let time = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime)
                : ProcessInfo.processInfo.systemUptime - Double(buffer.frameLength) / buffer.format.sampleRate
            pipe.submit(at: time) {
                guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength)
                else { return nil }
                copy.frameLength = buffer.frameLength
                let src = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                let dst = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
                for i in dst.indices {
                    guard let from = src[i].mData, let to = dst[i].mData,
                          src[i].mDataByteSize >= dst[i].mDataByteSize else { return nil }
                    memcpy(to, from, Int(dst[i].mDataByteSize))
                }
                return copy
            }
        }
        installed = true
        do { try engine.start() }
        catch { stop(); throw VoiceError.microphone }
    }

    func stop() {
        guard installed else { return }
        installed = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

@available(macOS 13.0, *)
@MainActor
final class MacAudioInput: NSObject, VoiceInput, SCStreamOutput, SCStreamDelegate {
    private nonisolated let pipe: FramePipe
    private let output: FrameHandler
    private var startup: Task<Void, Never>?
    private var capture: SCStream?

    init(output: @escaping FrameHandler) {
        pipe = FramePipe(output)
        self.output = output
    }

    func start(pid: Int32?) {
        guard CGPreflightScreenCaptureAccess() else { output(nil); return }
        startup = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                guard let self, !Task.isCancelled else { return }
                guard let display = content.displays.first else { output(nil); return }
                let filter: SCContentFilter
                if let pid {
                    // Never widen a scoped call to the entire Mac if its app disappears.
                    guard let app = content.applications.first(where: { $0.processID == pid })
                    else { output(nil); return }
                    filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
                } else {
                    filter = SCContentFilter(display: display, excludingWindows: [])
                }
                let config = SCStreamConfiguration()
                config.capturesAudio = true
                config.excludesCurrentProcessAudio = true
                config.sampleRate = 48_000
                config.channelCount = 1
                config.width = 2
                config.height = 2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "Sona.audio.mac"))
                capture = stream
                try await stream.startCapture()
                if Task.isCancelled { try? await stream.stopCapture() }
            } catch {
                if !Task.isCancelled { self?.output(nil) }
            }
        }
    }

    func stop() {
        startup?.cancel()
        startup = nil
        capture?.stopCapture(completionHandler: nil)
        capture = nil
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let id = ObjectIdentifier(stream)
        Task { @MainActor [weak self] in
            if let self, let capture, ObjectIdentifier(capture) == id { output(nil) }
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, sample.numSamples > 0,
              let description = sample.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: asbd), format.sampleRate > 0 else { return }
        let time = ProcessInfo.processInfo.systemUptime - Double(sample.numSamples) / format.sampleRate
        pipe.submit(at: time) {
            guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples))
            else { return nil }
            copy.frameLength = copy.frameCapacity
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples),
                                                                     into: copy.mutableAudioBufferList)
            return status == noErr ? copy : nil
        }
    }
}
