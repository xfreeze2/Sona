import AVFoundation
import SonaCore
import Speech

@MainActor
final class VoiceCapture {
    @MainActor
    private final class Run {
        let mode: CaptureMode
        let key: String?
        let started: TimeInterval
        let update: (VoiceUpdate) -> Void
        let ended: (Result<VoiceResult, Error>) -> Void
        var streams: [AudioSource: SpeechStream] = [:]
        var transcripts: [AudioSource: AudioTranscript] = [:]
        var router = CaptionRouter()
        var lastMic = ProcessInfo.processInfo.systemUptime
        var lastUpdate: TimeInterval = 0
        var levelTime: TimeInterval = 0
        var level = 0.0
        var text = ""
        var duration: TimeInterval?
        var failure: VoiceError?

        init(_ mode: CaptureMode, key: String?, started: TimeInterval, update: @escaping (VoiceUpdate) -> Void,
             ended: @escaping (Result<VoiceResult, Error>) -> Void) {
            self.mode = mode
            self.key = key
            self.started = started
            self.update = update
            self.ended = ended
        }

        var result: VoiceResult {
            AudioTranscript.result(transcripts, mode: mode,
                                   duration: duration ?? (ProcessInfo.processInfo.systemUptime - started))
        }
    }

    private var active: Run?
    private var microphone: MicrophoneInput?
    private var system: VoiceInput?
    private var leadIn = AudioLeadIn()
    private var primedAt: TimeInterval?
    private var timer: Task<Void, Never>?

    init() {}

    deinit {
        timer?.cancel()
        Task { @MainActor [microphone, system, active] in
            microphone?.stop()
            system?.stop()
            active?.streams.values.forEach { $0.cancel() }
        }
    }

    static var localAvailable: Bool {
        SFSpeechRecognizer(locale: .current)?.supportsOnDeviceRecognition == true
    }

    func prime() {
        guard active == nil, microphone == nil,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        let start = ProcessInfo.processInfo.systemUptime
        do { try openMic() } catch { return }
        primedAt = start
        after(1.5) { $0.cancel() }
    }

    func start(_ mode: CaptureMode, apiKey: String?, useSystem: Bool, callPID: Int32?,
               update: @escaping (VoiceUpdate) -> Void, ended: @escaping (Result<VoiceResult, Error>) -> Void) {
        guard active == nil else { ended(.failure(VoiceError.busy)); return }
        timer?.cancel()
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let buffered = leadIn.commit(to: mode)
        let now = ProcessInfo.processInfo.systemUptime
        let start = mode == .dictation ? (primedAt ?? now) : now
        primedAt = nil
        let run = Run(mode, key: key, started: start, update: update, ended: ended)
        active = run
        do {
            if let key {
                guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw VoiceError.key }
            } else {
                guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw VoiceError.speechAccess }
                guard Self.localAvailable else { throw VoiceError.unsupported }
            }
            try openMic()
        } catch {
            complete(.failure(error), run)
            return
        }
        monitorMic()
        if useSystem, mode != .dictation, #available(macOS 13, *) {
            let input = MacAudioInput { [weak self, weak run] frame in
                guard let self, let run, active === run, system != nil else { return }
                guard let frame else { dropSystem(run); return }
                receive(frame, from: .system, run)
            }
            system = input
            input.start(pid: callPID)
        }
        for frame in buffered { receive(frame, from: .mic, run) }
        publish(run, force: true)
    }

    func stop() {
        guard let run = active else { cancel(); return }
        guard run.duration == nil else { return }
        run.duration = max(0, ProcessInfo.processInfo.systemUptime - run.started)
        closeInputs()
        guard !run.streams.isEmpty else { finalize(run); return }
        after(run.key == nil ? 2 : 4) { [weak run] owner in
            guard let run, owner.active === run else { return }
            run.failure = run.failure ?? .timeout
            owner.finalize(run)
        }
        for stream in Array(run.streams.values) { stream.finish() }
    }

    func cancel() {
        let run = active
        active = nil
        timer?.cancel()
        timer = nil
        closeInputs()
        leadIn = AudioLeadIn()
        primedAt = nil
        run?.streams.values.forEach { $0.cancel() }
    }

    private func openMic() throws {
        guard microphone == nil else { return }
        let input = MicrophoneInput()
        try input.start { [weak self, weak input] frame in
            guard let self, let input, microphone === input else { return }
            guard let run = active else {
                if let frame { leadIn.append(frame) } else { cancel() }
                return
            }
            guard let frame else { interruptMic(run); return }
            guard !frame.pcm.isEmpty, frame.time + frame.duration > run.started else { return }
            run.lastMic = ProcessInfo.processInfo.systemUptime
            receive(frame, from: .mic, run)
        }
        microphone = input
    }

    private func closeInputs() {
        microphone?.stop()
        microphone = nil
        system?.stop()
        system = nil
    }

    private func dropSystem(_ run: Run) {
        system?.stop()
        system = nil
        if run.mode == .call, run.transcripts[.system] != nil { run.failure = run.failure ?? .recognition }
        run.router = CaptionRouter()
        run.streams.removeValue(forKey: .system)?.cancel()
        publish(run, force: true)
    }

    private func receive(_ input: AudioFrame, from source: AudioSource, _ run: Run) {
        guard active === run, run.duration == nil, !input.pcm.isEmpty,
              let frame = input.starting(at: run.started) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if run.mode == .captions && !run.router.accepts(source, rms: frame.rms, at: now) { return }
        // Captions switch a single stream. Calls keep two independent timelines.
        let channel = run.mode == .call ? source : .mic
        // Give the mic priority on systems that only allow one local speech task.
        if channel == .system, run.key == nil, run.streams[.mic] == nil { return }
        if run.streams[channel] == nil {
            let handler: SpeechHandler = { [weak self, weak run] result in
                guard let self, let run, active === run, run.streams[channel] != nil else { return }
                handle(result, from: channel, run)
            }
            do {
                let trackTurns = run.mode == .call
                if let key = run.key {
                    run.streams[channel] = CloudSpeechStream(key: key, diarize: trackTurns, handler: handler)
                } else {
                    run.streams[channel] = try LocalSpeechStream(trackTurns: trackTurns, handler: handler)
                }
                run.transcripts[channel] = AudioTranscript(source: channel, offset: frame.time - run.started,
                                                           trackTurns: trackTurns)
            } catch {
                if channel == .system { dropSystem(run) }
                else { complete(.failure(error), run) }
                return
            }
        }
        run.streams[channel]?.append(frame)
        run.level = max(frame.level, run.level * exp(-10 * (now - run.levelTime)))
        run.levelTime = now
        publish(run)
    }

    private func handle(_ result: Result<AudioEvent, VoiceError>, from channel: AudioSource, _ run: Run) {
        switch result {
        case .success(let event):
            run.transcripts[channel]?.consume(event)
            if run.duration == nil { run.text = run.transcripts[channel]?.preview ?? "" }
            if case .partial = event { publish(run, force: true); return }
        case .failure(let error):
            run.failure = error
        }
        run.streams.removeValue(forKey: channel)?.cancel()
        if run.duration != nil {
            if run.streams.isEmpty { finalize(run) }
        } else if channel == .system {
            dropSystem(run)
        } else {
            // The recognizer ended before the user stopped. Drain the other
            // call channel and retain the draft, even if the socket closed cleanly.
            run.failure = run.failure ?? .recognition
            stop()
        }
    }

    private func publish(_ run: Run, force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard active === run, run.duration == nil, force || now - run.lastUpdate >= 1.0 / 24 else { return }
        run.lastUpdate = now
        let source = run.streams[.system] == nil ? run.router.source.rawValue : "Mic + Mac"
        run.update(VoiceUpdate(text: run.text, source: source, level: run.level))
    }

    private func finalize(_ run: Run) {
        var result = run.result
        result.interrupted = run.failure != nil
        complete(result.text.isEmpty ? .failure(run.failure ?? VoiceError.silence) : .success(result), run)
    }

    private func interruptMic(_ run: Run) {
        run.failure = .microphone
        stop()
    }

    private func complete(_ result: Result<VoiceResult, Error>, _ run: Run) {
        guard active === run else { return }
        cancel()
        run.ended(result)
    }

    private func monitorMic() {
        after(2) { owner in
            guard let run = owner.active, run.duration == nil else { return }
            if ProcessInfo.processInfo.systemUptime - run.lastMic > 4 {
                owner.interruptMic(run)
            } else {
                owner.monitorMic()
            }
        }
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor (VoiceCapture) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            action(self)
        }
    }
}
