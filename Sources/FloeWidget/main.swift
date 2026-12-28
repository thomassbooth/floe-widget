import AppKit
import Combine
import FloeWidgetCore
import ServiceManagement
import SwiftUI

/// Takes clicks without the panel having to be focused first.
final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Borderless panels refuse the keyboard, which the text fields need.
final class WidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// Glass turns blurry in a window that does not look active, which would
    /// be nearly always here. AppKit has no public way to ask for the clear
    /// look; without this method, the glass would only go back to blurring.
    @objc func hasKeyAppearance() -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = AgentStore(floe: Floe.find())
    private let defaults = UserDefaults.standard
    private var panel: WidgetPanel!
    private var item: NSStatusItem!
    private var agentMenu: AgentMenu!
    private var watching: AnyCancellable?
    private var terminated: DispatchSourceSignal?

    private let showItem = NSMenuItem(title: "Show Widget", action: #selector(toggleShown), keyEquivalent: "")
    private let topItem = NSMenuItem(title: "Keep on Top", action: #selector(toggleOnTop), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_: Notification) {
        defaults.register(defaults: ["shown": true, "onTop": false])
        quitOnSIGTERM()
        makePanel()
        makeMenu()
        watching = store.$groups.receive(on: DispatchQueue.main).sink { [weak self] in
            self?.showSummary(AgentStore.statuses(of: $0))
        }
    }

    func applicationWillTerminate(_: Notification) { store.stop() }

    /// So that `kill` stops the floe command listening for events too.
    private func quitOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        terminated = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminated?.setEventHandler { NSApp.terminate(nil) }
        terminated?.resume()
    }

    private func makePanel() {
        panel = WidgetPanel(contentRect: NSRect(x: 0, y: 0, width: WidgetView.width, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "floe"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        // Clicking a row leaves the keyboard with the app in front; only a
        // text field takes it.
        panel.becomesKeyOnlyIfNeeded = true
        let view = ClickThroughHostingView(rootView: WidgetView(
            store: store,
            open: { [weak self] in self?.open($0) },
            resized: { [weak self] in self?.fit($0) }
        ))
        view.sizingOptions = []
        if #available(macOS 26, *) {
            // Clear glass lets the wallpaper through, as Apple's widgets do;
            // the regular kind is nearly solid in dark mode. It does not
            // adapt to what is behind it, so darken it a little and keep the
            // text white.
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.tintColor = .black.withAlphaComponent(0.25)
            glass.cornerRadius = 22
            // The text goes over the glass, not in it, where the glass would
            // take the color out of the marks.
            let both = NSView()
            for layer in [glass, view] {
                layer.frame = both.bounds
                layer.autoresizingMask = [.width, .height]
                both.addSubview(layer)
            }
            panel.contentView = both
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.hasShadow = false
        } else {
            panel.contentView = view
        }

        if !panel.setFrameUsingName("widget"), let screen = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - WidgetView.width - 16, y: screen.maxY - 16))
        }
        panel.setFrameAutosaveName("widget")
        applyOnTop()
        if defaults.bool(forKey: "shown") { panel.orderFrontRegardless() }
    }

    /// Resizes from the bottom, so the top edge stays where it was put.
    private func fit(_ size: CGSize) {
        // Not during SwiftUI's own layout pass, which called this.
        DispatchQueue.main.async { [self] in
            guard panel.frame.size != size else { return }
            let top = panel.frame.maxY
            panel.setFrame(NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
            panel.invalidateShadow()
        }
    }

    private func makeMenu() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: "floe")
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        for entry in [showItem, topItem, loginItem] {
            entry.target = self
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit floe Widget", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        agentMenu = AgentMenu(menu: menu, store: store) { [weak self] in self?.open($0) }
        item.menu = menu
    }

    func menuNeedsUpdate(_: NSMenu) {
        agentMenu.update()
        showItem.state = panel.isVisible ? .on : .off
        topItem.state = defaults.bool(forKey: "onTop") ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func menuWillOpen(_: NSMenu) { agentMenu.willOpen() }
    func menuDidClose(_: NSMenu) { agentMenu.didClose() }
    func menu(_: NSMenu, willHighlight item: NSMenuItem?) { agentMenu.highlight(item) }

    private func showSummary(_ statuses: [Status]) {
        let summary = Status.summary(statuses)
        item.button?.title = summary.isEmpty ? "" : " " + summary
    }

    private func open(_ agent: Agent) {
        guard let floe = store.floe else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            do { try Terminal.show(agent, floe: floe) } catch {
                DispatchQueue.main.async { self.complain((error as? FloeError)?.message ?? error.localizedDescription) }
            }
        }
    }

    private func complain(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "floe Widget"
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    private func applyOnTop() {
        if defaults.bool(forKey: "onTop") {
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            // On the desktop, as Apple's widgets are: behind every window but
            // above the icons, and left in place by Show Desktop.
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
    }

    @objc private func toggleShown() {
        let show = !panel.isVisible
        defaults.set(show, forKey: "shown")
        if show { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
    }

    @objc private func toggleOnTop() {
        defaults.set(!defaults.bool(forKey: "onTop"), forKey: "onTop")
        applyOnTop()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch { complain(error.localizedDescription) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
// Never shown, but text fields get Cmd+V and the like from it.
let edit = NSMenu(title: "Edit")
for (title, action, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
                             ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
    edit.addItem(withTitle: title, action: Selector((action)), keyEquivalent: key)
}
let editItem = NSMenuItem()
editItem.submenu = edit
app.mainMenu = NSMenu()
app.mainMenu?.addItem(editItem)
app.run()
