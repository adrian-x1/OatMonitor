import AppKit
import SwiftUI

/// AppKit owns the single status item. Closing either presentation never
/// destroys the sampling model or creates a second copy of it on reopen.
@MainActor
final class MonitorHost: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Monitor()
    private let login = LoginItem()
    private(set) var item: NSStatusItem?
    private(set) var window: NSWindow?
    private(set) var panel: StatusPanel?
    private var clicks = PanelClick()
    private var lastBadge: StatusBadge?
    private var compact: Bool { UserDefaults.standard.bool(forKey: "compactStatus") }
    private var dark: Bool { UserDefaults.standard.bool(forKey: "tech") }

    static func run() {
        let app = NSApplication.shared
        let host = MonitorHost()
        app.delegate = host
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(host) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item = status
        status.autosaveName = "NuomiMonitor"
        if let button = status.button {
            button.target = self
            button.action = #selector(didPressStatus)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityIdentifier("NuomiStatus")
        }
        model.onPin = { [weak self] pinned in self?.window?.level = pinned ? .floating : .normal }
        model.onSummary = { [weak self] in self?.updateStatus() }
        model.thermal.onSample = { [weak self] _ in self?.updateStatus() }
        let notices = NSWorkspace.shared.notificationCenter
        notices.addObserver(self, selector: #selector(sleepScreen), name: NSWorkspace.screensDidSleepNotification, object: nil)
        notices.addObserver(self, selector: #selector(wakeScreen), name: NSWorkspace.screensDidWakeNotification, object: nil)
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            notices.addObserver(self, selector: #selector(returnFans), name: event, object: nil)
        }
        updateStatus()
        model.start()
        if CommandLine.arguments.contains("--window") {
            showWindow()
        } else if CommandLine.arguments.contains("--panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.togglePanel() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.fans.stop()
        panel?.close()
        model.stop()
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }

    @objc private func returnFans() { model.fans.stop() }

    @objc private func sleepScreen() {
        panel?.close()
        model.stop()
    }
    @objc private func wakeScreen() { model.start() }

    private func updateStatus() {
        let badge = StatusBadge(system: model.system, temperatures: model.thermal.current,
                                paused: model.paused, compact: compact)
        guard let button = item?.button, lastBadge != badge else { return }
        lastBadge = badge
        button.image = badge.image()
        button.setAccessibilityLabel(badge.description)
        button.toolTip = badge.description
    }

    @objc private func didPressStatus() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            let release = NSApp.currentEvent
            let isClick = release?.type == .leftMouseUp || release?.type == .leftMouseDown
            let number = isClick ? release?.cgEvent?.getIntegerValueField(.mouseEventNumber) : nil
            if !clicks.consumesRelease(number ?? 0) {
                togglePanel(at: isClick ? NSEvent.mouseLocation : nil)
            }
        }
    }

    func togglePanel(at click: NSPoint? = nil) {
        if let panel {
            panel.close()
            return
        }
        guard let button = item?.button, let anchor = button.window?.frame,
              let frame = PanelPlacement.resolve(button: anchor, click: click, size: MenuPanel.size) else { return }
        let view = MenuPanel(model: model, expand: { [weak self] in self?.showWindow() },
                             more: { [weak self] in self?.showMenu() },
                             dismiss: { [weak self] in self?.panel?.close() },
                             appearanceChanged: { [weak self] dark in self?.applyAppearance(dark) })
        let popup = StatusPanel(frame: frame, button: button, dark: dark, content: view) { [weak self] number in
            self?.clicks.recordOutsideDown(number)
            self?.panel = nil
            self?.item?.button?.highlight(false)
            self?.model.fans.setVisible(false)
            self?.model.panelVisibilityChanged(false)
        }
        panel = popup
        model.panelVisibilityChanged(!UserDefaults.standard.bool(forKey: "menuFans"))
        button.highlight(true)
        popup.present()
    }

    private func applyAppearance(_ dark: Bool) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window?.appearance = appearance
        panel?.appearance = appearance
    }

    @objc func showWindow() {
        if window == nil {
            let rect = NSRect(x: 0, y: 0, width: 946, height: 633)
            let main = NSWindow(contentRect: rect,
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
            main.isReleasedWhenClosed = false
            main.isRestorable = false
            main.title = "糯米监视器"
            main.identifier = .init("nuomi")
            main.titlebarAppearsTransparent = true
            main.titleVisibility = .hidden
            main.isOpaque = false
            main.backgroundColor = .clear
            main.hasShadow = true
            main.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            main.level = model.pinned ? .floating : .normal
            let root = DashboardHost(model: model) { [weak self] in self?.applyAppearance($0) }
            let content = NSHostingView(rootView: root)
            content.sizingOptions = []
            main.contentView = content
            main.minSize = .init(width: 848, height: 610)
            main.maxSize = .init(width: 1280, height: 750)
            main.setContentSize(rect.size)
            main.center()
            main.setFrameAutosaveName("NuomiDashboard")
            main.delegate = self
            window = main
        }
        guard let window else { return }
        model.visibilityChanged(true)
        panel?.close()
        NSApp.setActivationPolicy(.regular)
        NSApp.unhide(nil)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === window else { return }
        win.delegate = nil
        window = nil
        model.visibilityChanged(false)
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { syncVisibility() }
    func windowDidMiniaturize(_ notification: Notification) { model.visibilityChanged(false) }
    func windowDidDeminiaturize(_ notification: Notification) { syncVisibility() }
    func applicationDidHide(_ notification: Notification) {
        panel?.close()
        model.visibilityChanged(false)
    }
    func applicationDidUnhide(_ notification: Notification) { syncVisibility() }

    private func syncVisibility() {
        guard let window else { return }
        model.visibilityChanged(!NSApp.isHidden && !window.isMiniaturized && window.occlusionState.contains(.visible))
    }

    @objc func togglePause() { model.togglePause() }
    @objc private func togglePin() { model.pinned.toggle() }

    @objc private func switchCompact() {
        UserDefaults.standard.set(!compact, forKey: "compactStatus")
        updateStatus()
    }

    @objc private func toggleLogin() {
        let current = login.status
        if current == .requiresApproval {
            LoginItem.openSettings()
            return
        }
        let enable = current != .enabled
        do {
            let result = try login.setEnabled(enable)
            if result == .requiresApproval {
                LoginItem.openSettings()
            } else if result != (enable ? .enabled : .notRegistered) {
                showLoginError("请在系统设置的「登录项与扩展」中检查糯米监视器。")
            }
        } catch {
            showLoginError(error.localizedDescription)
        }
    }

    private func showLoginError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "未能更改登录项"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "查看登录项")
        if alert.runModal() == .alertSecondButtonReturn { LoginItem.openSettings() }
    }

    private func showMenu() {
        guard let button = item?.button else { return }
        panel?.close()
        let menu = NSMenu()
        menu.addItem(withTitle: "打开主窗口", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: model.paused ? "恢复监测" : "暂停监测", action: #selector(togglePause), keyEquivalent: "").target = self
        let mode = menu.addItem(withTitle: "菜单栏仅显示温度", action: #selector(switchCompact), keyEquivalent: "")
        mode.state = compact ? .on : .off
        mode.target = self
        let status = login.status
        let title = status == .requiresApproval ? "登录时启动（需批准）…" : "登录时启动"
        let launch = menu.addItem(withTitle: title, action: #selector(toggleLogin), keyEquivalent: "")
        launch.state = status == .enabled ? .on : .off
        launch.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出糯米监视器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        // Use the system status menu anchor, including when the menu bar
        // lives on a secondary display.
        guard let item else { return }
        item.menu = menu
        defer { item.menu = nil }
        button.performClick(nil)
    }

    private func installMainMenu() {
        let menu = NSMenu()
        let app = NSMenu()
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: "关于糯米监视器", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "隐藏糯米监视器", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出糯米监视器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let windows = NSMenu(title: "窗口")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = windows
        windows.addItem(withTitle: "打开主窗口", action: #selector(showWindow), keyEquivalent: "1").target = self
        windows.addItem(withTitle: "暂停或恢复监测", action: #selector(togglePause), keyEquivalent: "P").target = self
        windows.addItem(withTitle: "切换置顶", action: #selector(togglePin), keyEquivalent: "T").target = self
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu
        NSApp.windowsMenu = windows
    }
}

private struct DashboardHost: View {
    @ObservedObject var model: Monitor
    let appearanceChanged: (Bool) -> Void
    @AppStorage("tech") private var tech = false
    var body: some View {
        Dashboard(model: model, tech: $tech)
            .environment(\.colorScheme, tech ? .dark : .light)
            .onChange(of: tech) { _, value in appearanceChanged(value) }
    }
}
