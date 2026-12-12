import AppKit
import Carbon.HIToolbox
import SonaCore

extension SonaModel {
    enum VoiceShortcut: Equatable {
        case start(VoiceIntent), finish, needsAccess(String)
    }

    func voiceShortcut(_ action: ShortcutAction, inSona: Bool) -> VoiceShortcut? {
        guard action == .tap || action == .doubleTap, connected || (controlScope == .local && inSona) else { return nil }
        if action == .tap && phase.isListening { return .finish }
        guard phase.canStart else { return nil }
        // Only a click on an explicit capture action may request new permissions.
        if !access.microphone { return .needsAccess("Microphone") }
        if !prefs.useCloudSpeech && !access.speech { return .needsAccess("Speech Recognition") }
        if action == .doubleTap { return .start(.captions) }
        return .start(inSona ? .idea : .dictate)
    }

    func testControl() {
        guard phase.canStart, !phase.ownsEscape else { return }
        connectControls()
        guard controlScope != .off else { tell("Enable Control shortcuts first."); return }
        cancel()
        if prefs.presentation { show(.stream) }
        session.begin(.controlTest(received: false))
    }

    func handle(_ action: ShortcutAction) {
        // Exercise the same release, chord filtering and double-tap timer as
        // dictation, but never prime the mic or start any operation in a test.
        if phase.isTestingControl {
            if action == .tap { session.transition(.controlTest(received: true), for: session.ticket) }
            if action == .cancel { cancel() }
            return
        }
        guard !review else { return }
        switch action {
        case .prime:
            guard phase.canStart, access.microphone, !IsSecureEventInputEnabled(),
                  prefs.useCloudSpeech ? prefs.hasKey : access.speech else { return }
            primed = true
            recorder.prime()
        case .discardPrime:
            if primed { recorder.cancel(); primed = false }
        case .cancel: cancel()
        case .tap, .doubleTap:
            switch voiceShortcut(action, inSona: NSApp.isActive) {
            case .finish: stop()
            case .start(let intent): speak(intent)
            case .needsAccess(let name):
                cancel()
                notice("Click New thought in Sona to allow \(name), or enable Sona in Privacy & Security → \(name).",
                       ticket: session.ticket, problem: true)
            case nil: handle(.discardPrime)
            }
        case .hold, .translate:
            guard connected else { tell("Enable Control in other apps to proofread or translate."); return }
            if action == .hold { proofread() } else { translate() }
        case .place: completePlacement()
        }
    }

    func cancel() {
        let declined: CallCandidate?
        if case .consent(let call) = phase { declined = call } else { declined = nil }
        session.begin(.idle)
        operation?.cancel()
        operation = nil
        recorder.cancel()
        primed = false
        signal.reset()
        target = nil
        endCallTracking(declined: declined)
    }

    func stop() {
        guard phase.isListening else { return }
        session.transition(.working("Finishing…"), for: session.ticket)
        recorder.stop()
    }

    var canUseMacAudio: Bool { prefs.macAudio && access.screen && Access.supportsMacAudio }

    func speak(_ intent: VoiceIntent, replyingAt editor: TextTarget? = nil) {
        guard !review, phase.canStart else { return }
        if case .call(let requested) = intent {
            guard case .consent(let offered) = phase, offered == requested else { return }
        }
        if IsSecureEventInputEnabled() && !NSApp.isActive {
            cancel()
            return
        }
        operation?.cancel()
        if primed, intent.mode != .dictation { recorder.cancel() }
        primed = false
        if page == .welcome && intent == .idea { page = .practice }
        let ticket = session.begin(.working("Getting ready…"))
        let cloud = prefs.useCloudSpeech
        // A permission change during setup cannot expand a mic-only request.
        let includeMacAudio = canUseMacAudio
        target = intent == .dictate ? TextTarget.capture() : editor
        destination = target?.destination ?? (intent == .dictate ? TextTarget.frontmostDestination : .prose)
        operation = Task { [weak self] in
            guard let self, session.ticket == ticket else { return }
            do {
                if cloud && !prefs.hasKey { throw ProviderError.missingKey }
                if !access.microphone || (!cloud && !access.speech) {
                    try await Access.allowSpeech(cloud: cloud)
                    refreshAccess()
                }
                try Task.checkCancellation()
                let key = cloud ? try KeyVault.read() : nil
                var pid: Int32?
                if case .call(let call?) = intent {
                    // A consent prompt may have been left open after a call ended.
                    guard await CallDetector.detect(pinned: call) == call else {
                        callUnavailable(call, ticket: ticket)
                        return
                    }
                    pid = call.pid
                }
                guard session.ticket == ticket, !Task.isCancelled else { return }
                if case .call(let call?) = intent {
                    calls.follow(call)
                    suggestedCall = nil
                    scheduleCallChecks()
                }
                signal.reset()
                session.transition(.listening(intent), for: ticket)
                recorder.start(intent.mode, apiKey: key, useSystem: includeMacAudio && canUseMacAudio,
                               callPID: pid, update: { [weak self] value in
                    guard let self, session.ticket == ticket else { return }
                    signal.apply(value)
                }, ended: { [weak self] result in
                    self?.ended(result, intent: intent, ticket: ticket)
                })
            } catch {
                guard session.ticket == ticket else { return }
                recorder.cancel()
                refreshAccess()
                notice(error.localizedDescription, ticket: ticket, problem: true)
            }
        }
    }

    private func ended(_ result: Result<VoiceResult, Error>, intent: VoiceIntent, ticket: UInt64) {
        guard session.ticket == ticket else { return }
        if case .call = intent { endCallTracking() }
        switch result {
        case .failure(let error):
            if case .call = intent, case VoiceError.silence = error { cancel(); return }
            notice(error.localizedDescription, ticket: ticket, problem: true)
        case .success(let recording):
            switch recording.next(for: intent) {
            case .discard: cancel()
            case .save(let note):
                target = nil
                guard save(note) else {
                    session.transition(.insertion(note, armed: false), for: ticket)
                    return
                }
                if recording.interrupted {
                    notice("Capture interrupted. Partial text saved to Thought Stream.", ticket: ticket, problem: true)
                } else {
                    notice(note.kind == .call ? "Call notes saved" : "Captions saved", ticket: ticket)
                }
            case .refine:
                finishWords(recording, intent: intent, ticket: ticket)
            }
        }
    }

    private func finishWords(_ recording: VoiceResult, intent: VoiceIntent, ticket: UInt64) {
        let prepared = Dictation.prepare(recording.text, lexicon: dictionary)
        guard !prepared.isEmpty else { cancel(); return }
        let destination = self.destination
        if case .reply(let language) = intent {
            translateReply(prepared, language: language, ticket: ticket)
            return
        }
        let service = writer
        let cleanup = prefs.cleanGrammar && service.issue == nil && destination != .terminal && destination != .search
        if cleanup { session.transition(.working("Checking wording…"), for: ticket) }
        operation = Task { [weak self] in
            guard let self, session.ticket == ticket else { return }
            var edited = prepared
            if cleanup, case let .text(safe)? = try? await service.run(.cleanup, text: prepared) {
                edited = safe
            }
            guard session.ticket == ticket, !Task.isCancelled else { return }
            let text = Dictation.format(edited, for: destination)
            let item = Thought(kind: intent == .idea ? .idea : .dictation,
                               origin: target?.origin ?? "", text: text,
                               original: text == recording.text ? nil : recording.text, duration: recording.duration)
            let stored = save(item)
            if intent == .idea, stored {
                if page == .practice {
                    firstWords = text
                    page = .connect
                }
                session.begin(.idle)
            } else if target?.insert(text, replacing: false) == true {
                target = nil
                if stored { session.begin(.idle) }
                else { notice("Inserted, but couldn't save to the stream.", ticket: ticket, problem: true) }
            } else {
                target = nil
                offerInsertion(item, stored: stored, ticket: ticket)
            }
        }
    }

    func proofread() {
        guard phase.canStart, !review else { return }
        cancel()
        let ticket = session.begin(.working("Proofreading…"))
        guard let field = TextTarget.capture(), let source = field.textForProofreading else {
            notice("Select editable text to proofread.", ticket: ticket, problem: true)
            return
        }
        let service = writer
        operation = Task { [weak self] in
            guard let self, session.ticket == ticket else { return }
            do {
                guard case .text(let text) = try await service.run(.proofread, text: source)
                else { throw ModelTask.Failure.response }
                guard session.ticket == ticket, !Task.isCancelled else { return }
                guard source != text else { notice("No safe changes needed", ticket: ticket); return }
                let item = Thought(kind: .proofread, origin: field.origin, text: text, original: source)
                let stored = save(item)
                if field.insert(text, replacing: true) { notice("Proofread  ·  ⌘Z to undo", ticket: ticket) }
                else { offerInsertion(item, stored: stored, ticket: ticket) }
            } catch { notice(error.localizedDescription, ticket: ticket, problem: true) }
        }
    }

    func offerInsertion(_ item: Thought, stored: Bool, ticket: UInt64) {
        guard session.ticket == ticket else { return }
        target = nil
        if prefs.presentation && stored {
            session.begin(.idle)
            tell("Saved to Thought Stream. Choose Click to insert when you’re ready.")
        } else {
            session.transition(.insertion(item, armed: false), for: ticket)
        }
    }

    func arm(_ item: Thought) {
        guard !review, phase.canStart else { return }
        connectControls()
        guard connected, controls.preparePlacement() else {
            show(.settings)
            tell(connected ? "Click to insert is unavailable. Use Copy instead." :
                    "Enable Control shortcuts and Accessibility to click and insert.")
            return
        }
        cancel()
        session.begin(.insertion(item, armed: true))
    }

    private func completePlacement() {
        guard case .insertion(let note, true) = phase else { return }
        guard let field = TextTarget.capture() else {
            session.begin(.insertion(note, armed: false))
            return
        }
        let text = note.kind == .dictation ? Dictation.format(note.text, for: field.destination) : note.text
        if field.insert(text, replacing: false) { cancel() }
        else { session.begin(.insertion(note, armed: false)) }
    }

    func notice(_ message: String, ticket: UInt64, problem: Bool = false) {
        guard session.transition(.notice(message, problem: problem), for: ticket) else { return }
        target = nil
        if prefs.presentation || page == .practice { tell(message) }
        operation = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: problem ? 4_500_000_000 : 1_700_000_000) } catch { return }
            guard let self, session.ticket == ticket else { return }
            session.begin(.idle)
        }
    }
}
