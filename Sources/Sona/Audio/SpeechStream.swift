import AVFoundation
import SonaCore
import Speech

enum VoiceError: LocalizedError {
    case busy, microphone, speechAccess, unsupported, recognition, key, connection, timeout, silence

    var errorDescription: String? {
        switch self {
        case .busy: return "A voice capture is already in progress."
        case .microphone: return "Check microphone access and the selected input device."
        case .speechAccess: return "Allow Speech Recognition to transcribe on this Mac."
        case .unsupported: return "On-device recognition is unavailable for the current language."
        case .recognition: return "On-device speech recognition stopped unexpectedly."
        case .key: return "Enter a valid xAI key to use cloud transcription."
        case .connection: return "Couldn’t transcribe with xAI. Check your key and network connection."
        case .timeout: return "Transcription took too long to respond."
        case .silence: return "No speech was detected."
        }
    }
}

typealias SpeechHandler = @MainActor (Result<AudioEvent, VoiceError>) -> Void

@MainActor
protocol SpeechStream: AnyObject {
    func append(_ frame: AudioFrame)
    func finish()
    func cancel()
}

@MainActor
final class LocalSpeechStream: SpeechStream {
    private let recognizer: SFSpeechRecognizer
    private let trackTurns: Bool
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(AudioFrame.sampleRate),
                                       channels: 1, interleaved: false)!
    private var handler: SpeechHandler?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var elapsed: TimeInterval = 0
    private var finishing = false

    init(trackTurns: Bool, handler: @escaping SpeechHandler) throws {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw VoiceError.speechAccess }
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.supportsOnDeviceRecognition
        else { throw VoiceError.unsupported }
        self.recognizer = recognizer
        self.trackTurns = trackTurns
        self.handler = handler
    }

    func append(_ frame: AudioFrame) {
        guard handler != nil, !finishing else { return }
        let count = AVAudioFrameCount(frame.pcm.count / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let samples = buffer.int16ChannelData?[0] else { handler?(.failure(.recognition)); return }
        buffer.frameLength = count
        frame.pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: samples, count: frame.pcm.count))
        // An on-device task may finish an utterance on its own. Only fresh
        // audio can start its successor, never a late completion callback.
        if request == nil { begin(at: elapsed) }
        request?.append(buffer)
        elapsed += frame.duration
    }

    private func begin(at offset: TimeInterval) {
        guard recognizer.supportsOnDeviceRecognition else { handler?(.failure(.unsupported)); return }
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = true
        next.shouldReportPartialResults = true
        if #available(macOS 13, *) { next.addsPunctuation = true }
        request = next
        task = recognizer.recognitionTask(with: next) { [weak self, weak next] result, error in
            Task { @MainActor in
                guard let self, let next, self.request === next, let handler = self.handler else { return }
                if let result {
                    let best = result.bestTranscription
                    let tokens = self.trackTurns ? best.segments.map {
                        ($0.substring, offset + $0.timestamp, offset + $0.timestamp + $0.duration)
                    } : []
                    let segment = AudioSegment(best.formattedString, start: tokens.first?.1 ?? offset,
                                               final: result.isFinal, tokens: tokens)
                    handler(.success(.partial(segment)))
                }
                if result?.isFinal == true || error != nil {
                    self.request = nil
                    self.task = nil
                    let failure = error as NSError?
                    let silent = failure?.domain == "kAFAssistantErrorDomain" && failure?.code == 1110
                    if failure != nil && !silent && result?.isFinal != true {
                        handler(.failure(.recognition))
                    } else if self.finishing {
                        handler(.success(.done("")))
                    }
                }
            }
        }
    }

    func finish() {
        guard !finishing else { return }
        finishing = true
        if let request { request.endAudio() }
        else { handler?(.success(.done(""))) }
    }

    func cancel() {
        handler = nil
        request = nil
        task?.cancel()
        task = nil
    }
}
