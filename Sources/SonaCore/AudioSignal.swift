import Foundation

public enum AudioSource: String, Sendable {
    case mic = "Mic"
    case system = "Mac"
}

/// Mono, signed little-endian PCM. `time` is the host time of the first sample.
public struct AudioFrame: Sendable {
    public static let sampleRate = 16_000
    public let time: TimeInterval
    public let pcm: Data
    public let rms: Double
    public var level: Double { min(1, rms * 8) }
    public var duration: TimeInterval { Double(pcm.count) / Double(2 * Self.sampleRate) }

    public init(mono: UnsafeBufferPointer<Float>, time: TimeInterval) {
        var data = Data(count: mono.count * 2)
        var energy = 0.0
        data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for (i, sample) in mono.enumerated() {
                let value = sample.isFinite ? Double(min(1, max(-1, sample))) : 0
                let pcm = Int16(clamping: Int((value * 32_768).rounded()))
                bytes.storeBytes(of: pcm.littleEndian, toByteOffset: i * 2, as: Int16.self)
                energy += value * value
            }
        }
        self.time = time
        self.pcm = data
        self.rms = sqrt(energy / Double(max(1, mono.count)))
    }

    /// A hardware tap can straddle the commit time. Never send its earlier samples.
    public func starting(at boundary: TimeInterval) -> AudioFrame? {
        guard time < boundary else { return self }
        guard time + duration > boundary else { return nil }
        let skip = Int(ceil((boundary - time) * Double(Self.sampleRate)))
        guard skip * 2 < pcm.count else { return nil }
        return AudioFrame(trimming: self, samples: skip)
    }

    private init(trimming frame: AudioFrame, samples: Int) {
        time = frame.time + Double(samples) / Double(Self.sampleRate)
        pcm = Data(frame.pcm.dropFirst(samples * 2))
        rms = pcm.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            let samples = bytes.bindMemory(to: Int16.self)
            let energy = samples.reduce(0.0) { sum, sample in
                let value = Double(Int16(littleEndian: sample)) / 32_768
                return sum + value * value
            }
            return sqrt(energy / Double(samples.count))
        }
    }
}

public struct AudioLeadIn: Sendable {
    private var frames: [AudioFrame] = []
    private var bytes = 0

    public init() {}

    public mutating func append(_ frame: AudioFrame) {
        guard !frame.pcm.isEmpty else { return }
        frames.append(frame)
        bytes += frame.pcm.count
        while bytes > AudioFrame.sampleRate * 2 { bytes -= frames.removeFirst().pcm.count }
    }

    /// Release only after an unambiguous single tap. Switching intent discards
    /// the lead-in. A cancelled gesture never creates a recognizer or socket.
    public mutating func commit(to mode: CaptureMode) -> [AudioFrame] {
        defer { self = AudioLeadIn() }
        return mode == .dictation ? frames : []
    }
}

/// Prefer the Mac on speech, hold it through short pauses, then release to the mic.
public struct CaptionRouter: Sendable {
    public private(set) var source: AudioSource = .mic
    private var lastActive = -TimeInterval.infinity

    public init() {}

    public mutating func accepts(_ input: AudioSource, rms: Double, at now: TimeInterval) -> Bool {
        if now - lastActive >= 0.8 { source = .mic }
        if input == .system && rms >= (source == .system ? 0.004 : 0.012) {
            lastActive = now
            source = .system
        }
        return source == input
    }
}

/// One write in flight per socket. A stalled server may hold at most eight seconds here.
public struct AudioOutbox: Sendable {
    public enum Message: Equatable, Sendable {
        case binary(Data)
        case text(String)
    }

    public private(set) var ready = false
    public private(set) var finishing = false
    private var sentEnd = false
    private var chunks: [Data] = []
    private var bytes = 0

    public init() {}

    public mutating func created() { ready = true }
    public mutating func finish() { finishing = true }

    public mutating func append(_ pcm: Data) -> Bool {
        guard !finishing, !pcm.isEmpty, pcm.count.isMultiple(of: 2),
              pcm.count <= AudioFrame.sampleRate * 2 * 8 - bytes else { return false }
        chunks.append(pcm)
        bytes += pcm.count
        return true
    }

    public mutating func next() -> Message? {
        guard ready else { return nil }
        if !chunks.isEmpty {
            let data = chunks.removeFirst()
            bytes -= data.count
            return .binary(data)
        }
        guard finishing && !sentEnd else { return nil }
        sentEnd = true
        return .text(#"{"type":"audio.done"}"#)
    }
}
