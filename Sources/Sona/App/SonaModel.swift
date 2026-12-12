import AppKit
import SonaCore

/// High-frequency metering is observed only by the active recording view.
@MainActor
final class LiveSignal: ObservableObject {
    @Published var level: Double = 0
    @Published var text = ""
    @Published var source = "Mic"
    var started = Date()

    func reset() {
        started = Date()
        apply(VoiceUpdate(text: "", source: "Mic", level: 0))
    }

    func apply(_ update: VoiceUpdate) {
        if abs(level - update.level) > 0.008 || update.level == 0 && level != 0 { level = update.level }
        if text != update.text { text = update.text }
        if source != update.source { source = update.source }
    }
}

@MainActor
final class SonaModel: ObservableObject {
    enum Page { case welcome, practice, connect, stream, settings }
    enum BuildCheck: Equatable { case untested, checking, connected, failed(String) }

    let review: Bool
    #if DEBUG
    var reviewDetail = ""
    #endif
    let signal = LiveSignal()
    let recorder = VoiceCapture()
    let store: ThoughtStore?
    lazy var controls = ShortcutMonitor(disconnected: { [weak self] timedOut in
        self?.connectControls(allowGlobal: timedOut)
    }) { [weak self] action in self?.handle(action) }
    var surfaceChanged: () -> Void = {}
    var showWindow: () -> Void = {}

    @Published var page: Page { didSet { surfaceChanged() } }
    @Published var prefs: Preferences {
        didSet {
            guard !review else { return }
            if prefs.lexicon != oldValue.lexicon { dictionary = Lexicon(prefs.lexicon) }
            if prefs.shortcuts != oldValue.shortcuts { connectControls() }
            if prefs.detectCalls != oldValue.detectCalls { scheduleCallChecks() }
            prefs.save()
            surfaceChanged()
        }
    }
    @Published var access = Access()
    @Published var buildInstalled: Bool
    @Published var buildCheck = BuildCheck.untested
    @Published var controlScope = ShortcutMonitor.Scope.off
    var connected: Bool { controlScope == .global }
    @Published var session = Session() {
        didSet {
            if !review {
                if phase.isTestingControl != oldValue.phase.isTestingControl { controls.resetPending() }
                controls.isActive = phase.ownsEscape
                controls.awaitingClick = phase.awaitingClick
            }
            surfaceChanged()
        }
    }
    @Published var banner: String?
    @Published var firstWords = ""
    @Published var items: [Thought] = []
    @Published var expanded: UUID?
    @Published var makingBrief: UUID?
    @Published var hasMore = false
    @Published var search = "" {
        didSet {
            guard !review else { return }
            searchTask?.cancel()
            searchTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 130_000_000) } catch { return }
                self?.load()
            }
        }
    }
    @Published var searchFocus = false
    @Published var composing = false
    @Published var suggestedCall: CallCandidate? { didSet { surfaceChanged() } }
    var phase: SessionPhase { session.phase }
    var writer: WritingService {
        WritingService(provider: prefs.writing, buildInstalled: buildInstalled, hasKey: prefs.hasKey)
    }
    var dictionary: Lexicon
    var target: TextTarget?
    var destination: Destination = .prose
    var primed = false
    var operation: Task<Void, Never>?
    var callCheck: Task<Void, Never>?
    var calls = CallPolicy()
    private var bannerTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var briefing: Task<Void, Never>?
    private var connectionTest: Task<Void, Never>?
    private var controlRetry: Task<Void, Never>?

    init(review: Bool = false) {
        self.review = review
        let installed = !review && GrokBuild.executable != nil
        buildInstalled = installed
        let settings = review ? Preferences() : Preferences.load(buildInstalled: installed)
        prefs = settings
        dictionary = Lexicon(settings.lexicon)
        page = settings.finishedSetup ? .stream : .welcome
        store = review ? try? ThoughtStore.inMemory() : try? ThoughtStore()
        if !review { access = .current() }
        load()
    }

    func start() {
        guard !review else { return }
        connectControls()
        scheduleCallChecks()
    }

    func shutdown() {
        controlRetry?.cancel()
        controls.stop()
        cancel()
        callCheck?.cancel()
        briefing?.cancel()
        connectionTest?.cancel()
        bannerTask?.cancel()
        searchTask?.cancel()
    }

    func refreshAccess() {
        guard !review else { return }
        let current = Access.current()
        let changed = access.accessibility != current.accessibility
        if current != access { access = current }
        let installed = GrokBuild.executable != nil
        if installed != buildInstalled {
            connectionTest?.cancel()
            buildInstalled = installed
            buildCheck = .untested
        }
        connectControls()
        if changed { scheduleCallChecks() }
    }

    func connectControls(allowGlobal: Bool = true) {
        guard !review else { return }
        let trusted = AXIsProcessTrusted()
        if access.accessibility != trusted {
            access.accessibility = trusted
            scheduleCallChecks()
        }
        let scope = controls.connect(enabled: prefs.shortcuts, trusted: trusted && allowGlobal)
        if controlScope != scope {
            controlScope = scope
            if scope == .off && phase.isTestingControl { cancel() }
            surfaceChanged()
        }
        if case .insertion(let note, true) = phase, !connected || !controls.preparePlacement() {
            session.begin(.insertion(note, armed: false))
        }
        if connected || !prefs.shortcuts || !allowGlobal {
            controlRetry?.cancel()
            controlRetry = nil
        } else if trusted {
            retryControls()
        }
    }

    // While the user is granting access, reconnect even if they go straight
    // back to their editor. Do not poll indefinitely or request permission here.
    private func retryControls(waitForAccess: Bool = false) {
        guard controlRetry == nil, prefs.shortcuts, !connected else { return }
        controlRetry = Task { [weak self] in
            for attempt in 1...(waitForAccess ? 14 : 3) {
                let delay = UInt64(min(attempt, 5)) * 1_000_000_000
                do { try await Task.sleep(nanoseconds: delay) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.connectControls()
            }
            self?.controlRetry = nil
        }
    }

    var controlAction: String {
        if !prefs.shortcuts { return "Enable Control" }
        return access.accessibility ? "Reconnect Control" : "Enable in other apps…"
    }

    func requestControls() {
        guard !review else { return }
        let firstRequest = !prefs.shortcuts
        if firstRequest { prefs.shortcuts = true }
        else { connectControls() }
        if connected {
            tell("Control is connected. Tap once to start and again to finish.")
        } else if access.accessibility {
            tell("Couldn’t connect Control. Re-enable this copy of Sona in Accessibility, then reopen it.")
        } else if firstRequest {
            requestAccessibility()
        } else {
            Access.openPrivacy("Accessibility")
            tell("Enable Sona in Accessibility. If already on, remove it and add this copy again.")
            retryControls(waitForAccess: true)
        }
    }

    func requestAccessibility() {
        guard !review else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        refreshAccess()
        if !access.accessibility {
            tell("Enable Sona under Accessibility, then return here.")
            retryControls(waitForAccess: true)
        }
    }

    func requestScreen() {
        guard !review else { return }
        if !CGRequestScreenCaptureAccess() { Access.openPrivacy("ScreenCapture") }
        refreshAccess()
    }

    func testBuild() {
        guard !review, buildInstalled else { return }
        if buildCheck == .checking {
            connectionTest?.cancel()
            buildCheck = .untested
            return
        }
        buildCheck = .checking
        connectionTest = Task { [weak self] in
            do {
                try await GrokBuild.check()
                if !Task.isCancelled { self?.buildCheck = .connected }
            } catch {
                if !Task.isCancelled { self?.buildCheck = .failed(error.localizedDescription) }
            }
        }
    }

    @discardableResult
    func saveKey(_ key: String) -> Bool {
        guard !review else { return false }
        do {
            try KeyVault.save(key)
            prefs.hasKey = true
            tell("Saved in Keychain.")
            return true
        } catch {
            tell(error.localizedDescription)
            return false
        }
    }

    func removeKey() {
        guard !review else { return }
        do {
            try KeyVault.remove()
            prefs.forgetKey()
            tell("Removed Sona’s key from Keychain.")
        } catch { tell(error.localizedDescription) }
    }

    func finishSetup() {
        if !phase.canStart { cancel() }
        prefs.finishedSetup = true
        firstWords = ""
        page = .stream
        expanded = items.first?.id
    }

    func show(_ requested: Page) {
        page = requested
        showWindow()
    }

    func tell(_ message: String) {
        banner = message
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 4_500_000_000) } catch { return }
            self?.banner = nil
        }
    }

    func load(more: Bool = false) {
        guard let store else { banner = ThoughtStore.Failure.open.localizedDescription; return }
        do {
            let records = try store.page(search: search, limit: 41, offset: more ? items.count : 0)
            hasMore = records.count > 40
            if more { items.append(contentsOf: records.prefix(40)) }
            else { items = Array(records.prefix(40)) }
        } catch { banner = ThoughtStore.Failure.read.localizedDescription }
    }

    @discardableResult
    func save(_ item: Thought, new: Bool = true) -> Bool {
        do {
            guard let store else { throw ThoughtStore.Failure.open }
            try store.save(item)
            if new {
                if !search.isEmpty {
                    search = ""
                    searchTask?.cancel()
                    load()
                } else {
                    // Don't re-decode a page of long calls for every dictated sentence.
                    let capacity = max(40, items.count)
                    items.insert(item, at: 0)
                    if items.count > capacity {
                        items.removeLast()
                        hasMore = true
                    }
                }
                expanded = item.id
            } else if let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index] = item
                items[index].shared = false
            }
            return true
        } catch {
            banner = ThoughtStore.Failure.write.localizedDescription
            return false
        }
    }

    func delete(_ item: Thought) {
        do {
            guard let store else { throw ThoughtStore.Failure.open }
            try store.delete(item.id)
            items.removeAll { $0.id == item.id }
            if expanded == item.id { expanded = nil }
        } catch { tell(error.localizedDescription) }
    }

    func setSharing(_ allowed: Bool, for item: Thought) {
        guard let store, let i = items.firstIndex(where: { $0.id == item.id }), items[i] == item else { return }
        do {
            try store.setSharing(allowed, id: item.id)
            items[i].shared = allowed
            tell(allowed ? "Shared with local MCP clients." : "No longer available to MCP clients.")
        } catch { tell(error.localizedDescription) }
    }

    func makeBrief(_ item: Thought) {
        if makingBrief == item.id { briefing?.cancel(); return }
        let service = writer
        if let issue = service.issue { show(.settings); tell(issue.localizedDescription); return }
        guard !review, makingBrief == nil else { return }
        makingBrief = item.id
        briefing = Task { [weak self] in
            guard let self else { return }
            defer { makingBrief = nil }
            do {
                let response = try await service.run(.brief, text: item.text)
                guard !Task.isCancelled, case .brief(let brief) = response,
                      var latest = try store?.thought(item.id),
                      latest.text == item.text, latest.brief == item.brief else { return }
                latest.attach(brief)
                if save(latest, new: false) { expanded = latest.id }
            } catch {
                if !Task.isCancelled { tell(error.localizedDescription) }
            }
        }
    }

    func copy(_ text: String) {
        guard !review else { return }
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        if board.setString(text, forType: .string) { tell("Copied on this Mac.") }
    }
}
