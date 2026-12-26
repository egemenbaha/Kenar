import AppKit
import SwiftUI
import EdgeCore
import KenarDevice

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let session = Session()
    private let hud = LevelHUD()
    private var item: NSStatusItem!
    private var micItem: NSStatusItem?
    private var panel: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        _ = Typesetting.ready
        configureMenu()
        session.installStarters(ProfileCatalog.starters)
        session.recordActivation(NSWorkspace.shared.frontmostApplication)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        session.onOpen = { [weak self] in self?.showPanel() }
        session.onStatus = { [weak self] in self?.updateStatus() }
        session.video.start()
        session.onHaptic = {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        session.onHUD = { [weak self] edge, value in
            guard let self else { return }
            if self.session.feel.nativeHUD && SystemBezel.show(edge, value) { self.hud.hide() }
            else { self.hud.display(edge, value) }
        }
        session.onShortcutHUD = { [weak self] symbol, text, failed in
            self?.hud.shortcut(symbol, text: text, failed: failed)
        }
        session.hideHUD = { [weak self] in self?.hud.hide() }
        let frame = NSRect(x: 0, y: 0, width: Typesetting.width, height: Typesetting.height)
        panel = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        panel.title = "Kenar"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .aqua)
        panel.backgroundColor = NSColor(Color.paper)
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        session.panelWindow = panel
        let view = Dashboard(model: session, quit: { NSApp.terminate(nil) })
        let host = NSHostingView(rootView: view.ignoresSafeArea())
        host.sizingOptions = []
        panel.contentView = host
        panel.setContentSize(frame.size)
        panel.center()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(sleeping), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(awake), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(activated(_:)),
                           name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(applicationChanged(_:)), name: name, object: nil)
        }
        showPanel()
    }

    private func configureMenu() {
        let main = NSMenu()
        let root = NSMenuItem()
        main.addItem(root)
        let menu = NSMenu()
        menu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "Quit Kenar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        root.submenu = menu
        NSApplication.shared.mainMenu = main
    }

    private func updateStatus() {
        if session.markedMic && micItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let label = "Kenar · The active microphone is muted"
            item.button?.image = NSImage(systemSymbolName: "mic.slash.fill", accessibilityDescription: label)
            item.button?.toolTip = label
            item.button?.target = self
            item.button?.action = #selector(showPanel)
            micItem = item
        } else if !session.markedMic, let old = micItem {
            NSStatusBar.system.removeStatusItem(old)
            micItem = nil
        }
        let title: String
        if session.videoReady { title = "Smart Timeline · " + session.video.side.title + " edge" }
        else if session.scaleOpen { title = "Scale" }
        else if session.mode == .paused { title = "Off" }
        else if session.profileMuted { title = "Profile disabled" }
        else if !session.anyEdge { title = "Off" }
        else if session.suspended { title = "Paused" }
        else if session.conflict { title = "trackpad.pro is running" }
        else if session.needsProtection { title = "Waiting for permission" }
        else if session.mode == .practice { title = "Practice" }
        else { title = session.connected ? "Active" : "Trackpad disconnected" }
        let custom = NSImage(size: NSSize(width: 20, height: 17), flipped: false) { _ in
            NSColor.labelColor.set()
            let outline = NSBezierPath(roundedRect: NSRect(x: 1.25, y: 1.75, width: 17.5, height: 13.5),
                                       xRadius: 3.2, yRadius: 3.2)
            outline.lineWidth = 1.45
            outline.stroke()
            let bars = NSBezierPath()
            bars.lineCapStyle = .round
            bars.lineWidth = 1.8
            bars.move(to: NSPoint(x: 5, y: 8)); bars.line(to: NSPoint(x: 5, y: 12))
            bars.move(to: NSPoint(x: 15, y: 5)); bars.line(to: NSPoint(x: 15, y: 9))
            bars.stroke()
            return true
        }
        custom.isTemplate = true
        custom.accessibilityDescription = "Kenar · " + title
        if session.videoReady {
            item.button?.image = NSImage(systemSymbolName: "play.rectangle.fill", accessibilityDescription: title) ?? custom
        } else { item.button?.image = custom }
        item.button?.appearsDisabled = !session.listeningNow
        item.button?.toolTip = "Kenar · " + title + " · " + session.profileLabel
    }

    @objc private func togglePanel() {
        if session.scaleOpen || session.videoPanelOpen { showPanel(); return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            let profile = menu.addItem(withTitle: "Profile · " + session.profileLabel, action: nil, keyEquivalent: "")
            profile.isEnabled = false
            menu.addItem(withTitle: "Open Kenar", action: #selector(showPanel), keyEquivalent: "").target = self
            let action = session.suspended ? "Resume Gestures" : session.mode == .live ? "Stop Gestures" : "Enable Gestures"
            menu.addItem(withTitle: action, action: #selector(toggleMode), keyEquivalent: "").target = self
            menu.addItem(.separator())
            let auto = menu.addItem(withTitle: "Switch Profiles Automatically", action: #selector(toggleAutomatic), keyEquivalent: "")
            auto.target = self
            auto.state = session.automatic ? .on : .off
            let precision = menu.addItem(withTitle: "Precision Mode", action: #selector(togglePrecision), keyEquivalent: "")
            precision.target = self
            precision.state = session.feel.precision ? .on : .off
            menu.addItem(withTitle: "Refresh Devices", action: #selector(reconnect), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Kenar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            if let button = item.button { menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button) }
        } else if panel.isVisible && panel.isKeyWindow { panel.close() }
        else { showPanel() }
    }

    @objc private func toggleAutomatic() { session.setAutomatic(!session.automatic) }

    @objc private func togglePrecision() {
        session.changeFeel(\.precision, to: !session.feel.precision)
    }
    @objc private func reconnect() { session.restart() }
    @objc private func activated(_ event: Notification) {
        session.recordActivation(event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }
    @objc private func toggleMode() {
        if session.suspended { session.resumeGestures(); return }
        session.setMode(session.mode == .live ? .paused : .live)
        if session.conflict || session.needsProtection || session.problem != nil { showPanel() }
    }

    @objc private func showPanel() {
        session.setVisible(true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func sleeping() { session.setSleeping(true) }
    @objc private func awake() { session.setSleeping(false) }
    @objc private func applicationChanged(_ event: Notification) {
        guard let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "pro.trackpad.mac" else { return }
        session.refresh()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if panel != nil { session.refresh() }
    }
    func applicationDidResignActive(_ notification: Notification) {
        session.stopWeighing()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if panel != nil { showPanel() }
        return true
    }
    func windowWillClose(_ notification: Notification) { session.setVisible(false) }
    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        session.shutdown()
        session.video.stop()
        hud.hide()
    }
}

// Read-only checks for a locally built release. No event tap or level change.
if CommandLine.arguments.dropFirst().first == VideoSetup.origin {
    ChromeHost.run()
} else if CommandLine.arguments.contains("--diagnose") {
    let mac = MacControls()
    print("Built-in display:", mac.read(.left) == nil ? "unavailable" : "readable")
    print("Output audio:", mac.read(.right) == nil ? "unavailable" : "readable")
    print("Trackpad:", KNStart(1) { @Sendable _, _, _, _, _, _ in }.rawValue)
    Thread.sleep(forTimeInterval: 0.1)
    print("Stream:", KNRunning() ? "running" : "unavailable")
    KNStop()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
