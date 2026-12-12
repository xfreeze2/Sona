import AppKit
import SonaCore

extension SonaModel {
    /// The only entry point to AX body reading or Vision; never called by the call watcher.
    func translate() {
        guard !review, phase.canStart else { return }
        cancel()
        guard let app = ReadingApplication.resolve() else { return }
        let ticket = session.begin(.reading)
        let service = writer
        if let issue = service.issue {
            notice(issue.localizedDescription, ticket: ticket, problem: true)
            return
        }
        let composer = TextTarget.capture(emptyChatOnly: true)
        let language = prefs.language
        let ocr = prefs.screenText && access.screen
        operation = Task { [weak self] in
            guard let self, session.ticket == ticket else { return }
            do {
                guard let passage = try await ScreenReader.read(app, nativeLanguage: language, allowOCR: ocr) else {
                    // No translation or additional dialog for native, ambiguous or non-prose content.
                    if session.ticket == ticket { session.begin(.idle) }
                    return
                }
                guard session.transition(.working("Translating \(Preferences.languageName(passage.language))…"),
                                         for: ticket) else { return }
                guard case .text(let translation) = try await service.run(.translate(to: language), text: passage.text),
                      session.ticket == ticket, !Task.isCancelled else { return }
                let item = Thought(kind: .translation, origin: passage.origin, text: translation,
                                   original: passage.text, language: passage.language, translatedTo: language)
                save(item)
                if !prefs.presentation, ReadingApplication.resolve() == app {
                    target = composer?.pid == passage.pid ? composer : nil
                    session.transition(.translation(item), for: ticket)
                } else {
                    session.begin(.idle)
                }
            } catch { notice(error.localizedDescription, ticket: ticket, problem: true) }
        }
    }

    func reply(to item: Thought) {
        guard let code = item.language, phase.canStart else { return }
        if let issue = writer.issue { show(.settings); tell(issue.localizedDescription); return }
        // Only the original conversation's empty composer is eligible for
        // automatic insertion. Never overwrite a selection or a draft.
        if case .translation(let current) = phase, current.id == item.id, let field = target {
            field.accountForLensClick()
            speak(.reply(code), replyingAt: field)
        } else {
            speak(.reply(code))
        }
    }

    func translateReply(_ text: String, language: String, ticket: UInt64) {
        let service = writer
        session.transition(.working("Writing in \(Preferences.languageName(language))…"), for: ticket)
        operation = Task { [weak self] in
            guard let self, session.ticket == ticket else { return }
            do {
                guard case .text(let translated) = try await service.run(.translate(to: language), text: text),
                      session.ticket == ticket, !Task.isCancelled else { return }
                let item = Thought(kind: .dictation, origin: "Reply in \(Preferences.languageName(language))",
                                   text: Dictation.format(translated, for: .chat), original: text, language: language)
                let stored = save(item)
                if target?.insert(item.text, replacing: false) == true {
                    target = nil
                    session.begin(.idle)
                } else {
                    offerInsertion(item, stored: stored, ticket: ticket)
                }
            } catch {
                guard session.ticket == ticket, !Task.isCancelled else { return }
                let fallback = Thought(kind: .idea, text: text)
                if save(fallback) { notice("Translation failed. Your words are in the stream.", ticket: ticket, problem: true) }
                else { session.transition(.insertion(fallback, armed: false), for: ticket) }
            }
        }
    }

    var callSuggestionsEnabled: Bool { prefs.detectCalls && access.accessibility }

    var canRequestCallNotes: Bool {
        if case .consent = phase { return false }
        return phase.canStart
    }

    func requestCallNotes(for requested: CallCandidate?) {
        guard canRequestCallNotes, !review else { return }
        let background = callSuggestionsEnabled
        cancel()
        let ticket = session.begin(.working("Checking for a call…"))
        operation = Task { [weak self] in
            let candidate = await CallDetector.detect(pinned: requested, backgroundWhatsApp: background)
            guard !Task.isCancelled else { return }
            self?.presentCallConsent(requested: requested, detected: candidate, ticket: ticket)
        }
    }

    func presentCallConsent(requested: CallCandidate?, detected: CallCandidate?, ticket: UInt64) {
        guard session.ticket == ticket else { return }
        // A suggestion for one app may never become an unscoped manual capture.
        if let requested, requested != detected {
            callUnavailable(requested, ticket: ticket)
            return
        }
        session.transition(.consent(detected), for: ticket)
        if prefs.presentation { show(.stream) }
    }

    func callUnavailable(_ call: CallCandidate, ticket: UInt64) {
        guard session.ticket == ticket else { return }
        if suggestedCall == call { suggestedCall = nil }
        if calls.watching == call, calls.following == nil {
            // A single failed recheck may be a temporarily hidden toolbar.
            // A fresh pair of probes must be able to offer this call again.
            calls = CallPolicy()
            if !review { scheduleCallChecks() }
        }
        notice("Can’t confirm the \(call.app) call. No recording started.", ticket: ticket, problem: true)
    }

    func scheduleCallChecks() {
        callCheck?.cancel()
        callCheck = nil
        guard !review, callSuggestionsEnabled || calls.following != nil else {
            calls = CallPolicy()
            suggestedCall = nil
            return
        }
        callCheck = Task { [weak self] in
            while !Task.isCancelled, let policy = self?.calls {
                let observed = await CallDetector.detect(pinned: policy.watching,
                                                         backgroundWhatsApp: self?.callSuggestionsEnabled == true)
                guard !Task.isCancelled else { return }
                self?.processProbe(observed)
                guard let delay = self?.calls.nextDelayNanoseconds else { return }
                do { try await Task.sleep(nanoseconds: delay) } catch { return }
            }
        }
    }

    func processProbe(_ observed: CallCandidate?) {
        guard callSuggestionsEnabled || calls.following != nil else { return }
        let previous = calls.watching
        switch calls.observe(observed) {
        case .offer(let call): suggestedCall = call // A passive menu item; no automatic recording.
        case .withdraw:
            suggestedCall = nil
            if case .consent(let call?) = phase, call == previous { session.begin(.idle) }
        case .finish:
            if case .listening(.call(let call?)) = phase, call == previous { stop() }
            if !callSuggestionsEnabled { callCheck?.cancel() }
        case .none: break
        }
    }

    func endCallTracking(declined: CallCandidate? = nil) {
        guard let call = calls.following ?? declined else { return }
        if suggestedCall == call { suggestedCall = nil }
        if callSuggestionsEnabled { calls.dismiss(call) }
        else { calls = CallPolicy() }
        if !review { scheduleCallChecks() }
    }
}
