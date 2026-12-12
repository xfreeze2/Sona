import AppKit
import SonaCore
import SwiftUI

@main
enum SonaApp {
    @MainActor static func main() {
        // Do not start AppKit, the microphone, AX or the Keychain in agent mode.
        if CommandLine.arguments.dropFirst().first == "--mcp" {
            ThoughtServer.run()
            return
        }
        // The same fixed-sentence check as Settings, without opening the library or requesting access.
        if CommandLine.arguments.dropFirst().elementsEqual(["--check-build"]) {
            Task {
                do {
                    try await GrokBuild.check()
                    print("Grok Build returned a verified proofreading result.")
                    exit(EXIT_SUCCESS)
                } catch {
                    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                    exit(EXIT_FAILURE)
                }
            }
            dispatchMain()
        }
        let app = NSApplication.shared
        #if DEBUG
        if CommandLine.arguments.count == 3 && ["--review", "--iconset"].contains(CommandLine.arguments[1]) {
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
            do {
                let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
                if CommandLine.arguments[1] == "--iconset" { try AppIcon.write(to: destination) }
                else { try NativeReview.render(to: destination) }
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
            return
        }
        #endif
        let delegate = SonaDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class SonaDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let model = SonaModel()
    private var window: NSWindow?
    private lazy var panel = LensPanel(model: model)
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let statusMenu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenus()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 904, height: 738),
                              styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Sona"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 730, height: 620)
        window.center()
        window.setFrameAutosaveName("Thought Stream")
        window.contentView = NSHostingView(rootView: RootView(model: model))
        self.window = window
        model.showWindow = { [weak self] in self?.present() }
        model.surfaceChanged = { [weak self] in self?.syncSurface() }
        model.start()
        syncSurface()
        present()
    }

    func applicationDidBecomeActive(_ notification: Notification) { model.refreshAccess() }
    func applicationDidResignActive(_ notification: Notification) {
        if model.controlScope == .local { model.controls.resetPending() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        present()
        return true
    }

    func windowWillClose(_ notification: Notification) {
        if model.phase.isTestingControl { model.cancel() }
        if model.page == .practice { model.cancel(); model.page = .welcome }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.surfaceChanged = {}
        model.shutdown()
        NSStatusBar.system.removeStatusItem(status)
    }

    private func present() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func syncSurface() {
        panel.reflect(model)
        let recording = model.phase.isListening
        if recording {
            status.button?.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
        } else if model.suggestedCall != nil {
            status.button?.image = NSImage(systemSymbolName: "phone", accessibilityDescription: "Call detected")
        } else {
            status.button?.image = SonaGlyph.menuIcon
        }
        status.button?.title = recording ? " REC" : ""
        status.button?.toolTip = recording ? "Sona is capturing audio. Click to stop." :
            (model.suggestedCall.map { "Sona · Take notes in \($0.app)…" } ?? "Sona")
    }

    private func buildMenus() {
        statusMenu.delegate = self
        status.menu = statusMenu
        let main = NSMenu()
        let app = NSMenu(title: "Sona")
        add("About Sona", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), to: app, system: true)
        add("Settings…", #selector(settings), key: ",", to: app)
        app.addItem(.separator())
        add("Hide Sona", #selector(NSApplication.hide(_:)), key: "h", to: app, system: true)
        add("Quit Sona", #selector(NSApplication.terminate(_:)), key: "q", to: app, system: true)
        let file = NSMenu(title: "File")
        add("New thought", #selector(newThought), key: "n", to: file)
        add("Write a thought", #selector(writeThought), to: file)
        add("Live captions", #selector(captions), to: file)
        add("Take call notes…", #selector(call), to: file)
        add("Close", #selector(NSWindow.performClose(_:)), key: "w", to: file, system: true)
        let edit = NSMenu(title: "Edit")
        add("Undo", Selector(("undo:")), key: "z", to: edit, system: true)
        add("Redo", Selector(("redo:")), key: "Z", to: edit, system: true)
        edit.addItem(.separator())
        add("Cut", #selector(NSText.cut(_:)), key: "x", to: edit, system: true)
        add("Copy", #selector(NSText.copy(_:)), key: "c", to: edit, system: true)
        add("Paste", #selector(NSText.paste(_:)), key: "v", to: edit, system: true)
        add("Select All", #selector(NSText.selectAll(_:)), key: "a", to: edit, system: true)
        add("Search thoughts", #selector(search), key: "f", to: edit)
        let view = NSMenu(title: "Window")
        add("Thought Stream", #selector(stream), key: "1", to: view)
        add("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m", to: view, system: true)
        for menu in [app, file, edit, view] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = view
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        model.connectControls()
        menu.removeAllItems()
        if model.phase.isListening { add("Finish and save", #selector(stop), to: menu) }
        if model.phase.ownsEscape { add("Cancel", #selector(cancel), to: menu) }
        if model.phase.canStart {
            add("New thought", #selector(newThought), to: menu)
            add("Live captions", #selector(captions), to: menu)
            if model.canRequestCallNotes {
                let offer = model.suggestedCall
                add(offer.map { "Take notes in \($0.app)…" } ?? "Take call notes…", #selector(call), to: menu)
                // Retain the menu's target even if the offer expires while the menu is open.
                menu.items.last?.representedObject = offer
                if model.prefs.detectCalls && !model.access.accessibility {
                    add("Call suggestions paused · Settings…", #selector(settings), to: menu)
                }
            }
        }
        menu.addItem(.separator())
        if !model.connected {
            let title = model.prefs.shortcuts && !model.access.accessibility ? "Enable Control in other apps…" : model.controlAction
            add(title, #selector(enableControl), to: menu)
        }
        if model.phase.isTestingControl {
            add("End Control test", #selector(cancel), to: menu)
        } else if model.controlScope != .off, model.phase.canStart, !model.phase.ownsEscape {
            add("Test Control without audio…", #selector(testControl), to: menu)
        }
        add("Open Thought Stream", #selector(stream), to: menu)
        add("Presentation mode", #selector(presentation), to: menu)
        menu.items.last?.state = model.prefs.presentation ? .on : .off
        add("Settings…", #selector(settings), to: menu)
        menu.addItem(.separator())
        add("Quit Sona", #selector(NSApplication.terminate(_:)), to: menu, system: true)
    }

    private func add(_ title: String, _ selector: Selector, key: String = "", to menu: NSMenu, system: Bool = false) {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        if !system { item.target = self }
        menu.addItem(item)
    }

    @objc private func stream() { model.show(.stream) }
    @objc private func settings() { model.show(.settings) }
    @objc private func enableControl() { model.requestControls() }
    @objc private func testControl() {
        if !model.connected { stream() }
        model.testControl()
    }
    @objc private func search() { stream(); model.searchFocus = true }
    @objc private func newThought() { model.speak(.idea) }
    @objc private func writeThought() { stream(); model.composing = true }
    @objc private func captions() { model.speak(.captions) }
    @objc private func call(_ item: NSMenuItem) {
        model.requestCallNotes(for: (item.representedObject as? CallCandidate) ?? model.suggestedCall)
    }
    @objc private func stop() { model.stop() }
    @objc private func cancel() { model.cancel() }
    @objc private func presentation() { model.prefs.presentation.toggle() }
}
