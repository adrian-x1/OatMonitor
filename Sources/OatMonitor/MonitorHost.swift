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
    private var toggleGuard = PanelToggleGuard()
    private var lastBadge: StatusBadge?
    private var statusBarView: StatusBarContentView?
    private var statusCollapseTask: Task<Void, Never>?
    private var statusPrefs = StatusBarPreferences.load()
    private var screenAsleep = false
    private static let thermalAlertKey = "thermalAlertEnabled"
    private var thermalAlertEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.thermalAlertKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: Self.thermalAlertKey)
    }
    private var thermalAlert = ThermalAlertMonitor()
    private let thermalNotifier: ThermalNotifier = SystemThermalNotifier()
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
        model.showPowerWatts = statusPrefs.showPowerWatts
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item = status
        status.autosaveName = "NuomiMonitor"
        if let button = status.button {
            button.target = self
            button.action = #selector(didPressStatus)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityIdentifier("NuomiStatus")

            let initialBadge = makeStatusBadge()
            let barModel = StatusBarModel(badge: initialBadge)
            let contentView = StatusBarContentView(model: barModel)
            contentView.translatesAutoresizingMaskIntoConstraints = false
            status.length = initialBadge.width
            button.image = nil
            button.title = ""
            button.addSubview(contentView)
            NSLayoutConstraint.activate([
                contentView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                contentView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                contentView.topAnchor.constraint(equalTo: button.topAnchor),
                contentView.bottomAnchor.constraint(equalTo: button.bottomAnchor)
            ])
            button.setAccessibilityLabel(initialBadge.description)
            button.toolTip = nil
            statusBarView = contentView
            lastBadge = initialBadge
        }
        model.onPin = { [weak self] pinned in self?.window?.level = pinned ? .floating : .normal }
        model.onSummary = { [weak self] in self?.updateStatus() }
        model.thermal.onSample = { [weak self] temps in
            self?.updateStatus()
            self?.evaluateThermalAlert(temps)
        }
        model.fans.onModeChange = { [weak self] in
            self?.updateStatus()
            if let self {
                self.evaluateThermalAlert(self.model.thermal.current)
            }
        }
        model.fans.onReadingsChange = { [weak self] in self?.updateStatus() }
        thermalNotifier.onOpenFans = { [weak self] in self?.openFansPanel() }
        thermalNotifier.prepare()
        let notices = NSWorkspace.shared.notificationCenter
        notices.addObserver(self, selector: #selector(sleepScreen), name: NSWorkspace.screensDidSleepNotification, object: nil)
        notices.addObserver(self, selector: #selector(wakeScreen), name: NSWorkspace.screensDidWakeNotification, object: nil)
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            notices.addObserver(self, selector: #selector(returnFans), name: event, object: nil)
        }
        updateStatus()
        model.start()
        syncFanStatusMonitoring()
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
        statusCollapseTask?.cancel()
        statusCollapseTask = nil
        thermalNotifier.clear()
        model.fans.setStatusMonitoring(false)
        model.fans.stop()
        panel?.close()
        model.stop()
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }

    @objc private func returnFans() {
        panel?.close()
        model.fans.stop()
    }

    private func syncFanStatusMonitoring() {
        model.fans.setStatusMonitoring(statusPrefs.showFanRPM && !model.paused && !screenAsleep)
    }

    @objc private func sleepScreen() {
        screenAsleep = true
        statusCollapseTask?.cancel()
        statusCollapseTask = nil
        if let target = lastBadge?.width { item?.length = target }
        thermalAlert.resetTransientState()
        syncFanStatusMonitoring()
        panel?.close()
        model.stop()
    }
    @objc private func wakeScreen() {
        screenAsleep = false
        model.start()
        syncFanStatusMonitoring()
    }

    private func makeStatusBadge() -> StatusBadge {
        let fanOverride: String?
        switch model.fans.mode {
        case .system: fanOverride = nil
        case .maximum: fanOverride = "最大"
        case .manual:
            let avg = Int(((model.fans.percentages.first ?? 0) + (model.fans.percentages.last ?? 0)) / 2)
            fanOverride = "手动 \(avg)%"
        }
        let fanRPM = statusPrefs.showFanRPM ? model.fans.activeMaxRPM : nil
        return StatusBadge(system: model.system, temperatures: model.thermal.current,
                           paused: model.paused, showMemory: statusPrefs.showMemory,
                           fanRPM: fanRPM, fanOverride: fanOverride,
                           showPowerWatts: statusPrefs.showPowerWatts, powerWatts: model.statusWatts)
    }

    private func updateStatus() {
        syncFanStatusMonitoring()
        let badge = makeStatusBadge()
        guard let status = item, let button = status.button, lastBadge != badge else { return }
        let previousWidth = lastBadge?.width ?? status.length
        let targetWidth = badge.width
        let maxFanRPM = model.fans.readings.map(\.maximum).max()
        lastBadge = badge
        button.setAccessibilityLabel(badge.description)

        guard let barView = statusBarView else {
            status.length = targetWidth
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if screenAsleep || reduceMotion {
            statusCollapseTask?.cancel()
            statusCollapseTask = nil
            status.length = targetWidth
            barView.update(badge: badge, maxFanRPM: maxFanRPM, animated: false)
            return
        }

        if targetWidth > previousWidth {
            statusCollapseTask?.cancel()
            statusCollapseTask = nil
            status.length = targetWidth
            barView.update(badge: badge, maxFanRPM: maxFanRPM, animated: true)
        } else if targetWidth < previousWidth {
            statusCollapseTask?.cancel()
            barView.update(badge: badge, maxFanRPM: maxFanRPM, animated: true)
            statusCollapseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self, self.lastBadge?.width == targetWidth else { return }
                self.item?.length = targetWidth
                self.statusCollapseTask = nil
            }
        } else {
            barView.update(badge: badge, maxFanRPM: maxFanRPM, animated: true)
        }
    }

    @objc private func didPressStatus() {
        let event = NSApp.currentEvent
        if event?.modifierFlags.contains(.command) == true { return }
        if event?.type == .rightMouseDown || event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true {
            showStatusMenu()
            return
        }
        let isMouse = event?.type == .leftMouseDown || event?.type == .leftMouseUp
        let number = isMouse ? (event?.eventNumber ?? 0) : 0
        let location: NSPoint? = isMouse ? NSEvent.mouseLocation : nil
        if !toggleGuard.shouldSuppressToggle(eventNumber: number, location: location, at: ProcessInfo.processInfo.systemUptime) {
            togglePanel(at: location)
        }
    }

    func togglePanel(at click: NSPoint? = nil) {
        if let panel {
            panel.dismiss(animated: true)
            return
        }
        presentPanel(at: click)
    }

    func openFansPanel() {
        UserDefaults.standard.set(true, forKey: "menuFans")
        thermalNotifier.clear()
        NSApp.activate(ignoringOtherApps: true)
        if let panel {
            model.panelVisibilityChanged(false)
            panel.makeKeyAndOrderFront(nil)
            return
        }
        presentPanel(at: nil)
    }

    private func presentPanel(at click: NSPoint? = nil) {
        guard let button = item?.button, let anchor = button.window?.frame,
              let frame = PanelPlacement.resolve(button: anchor, click: click, size: MenuPanel.size) else { return }
        let keys = PanelKeyCoordinator()
        let view = MenuPanel(model: model, keyCoordinator: keys,
                             expand: { [weak self] in self?.showWindow() },
                             more: { [weak self] anchor in self?.showPanelMenu(from: anchor) },
                             dismiss: { [weak self] in self?.panel?.dismiss(animated: true) },
                             appearanceChanged: { [weak self] dark in self?.applyAppearance(dark) })
        let popup = StatusPanel(
            frame: frame,
            button: button,
            dark: dark,
            content: view,
            keyCoordinator: keys,
            shouldSuppressAutoDismiss: { [weak self] in
                guard let self else { return false }
                return self.model.fans.busy || self.model.power.modes.busy || NSApp.modalWindow != nil
            }
        ) { [weak self] dismissed, outside in
            guard let self else { return }
            if let outside {
                self.toggleGuard.recordOutsideDismiss(
                    eventNumber: outside.eventNumber,
                    location: outside.location,
                    at: outside.timestamp
                )
            }
            if self.panel === dismissed {
                self.panel = nil
                self.item?.button?.highlight(false)
                self.model.fans.setVisible(false)
                self.model.powerPanelChanged(false)
                self.model.panelVisibilityChanged(false)
            }
        }
        panel = popup
        model.panelVisibilityChanged(!UserDefaults.standard.bool(forKey: "menuFans"))
        button.highlight(true)
        DispatchQueue.main.async { [weak self, weak popup] in
            guard let self, let popup, self.panel === popup else { return }
            self.item?.button?.highlight(true)
        }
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
        model.powerPopoverChanged(false)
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

    @objc private func toggleStatusMemory() {
        statusPrefs.showMemory.toggle()
        statusPrefs.save()
        updateStatus()
    }

    @objc private func toggleStatusPower() {
        statusPrefs.showPowerWatts.toggle()
        statusPrefs.save()
        model.showPowerWatts = statusPrefs.showPowerWatts
        updateStatus()
    }

    @objc private func toggleStatusFanRPM() {
        statusPrefs.showFanRPM.toggle()
        statusPrefs.save()
        syncFanStatusMonitoring()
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

    private func evaluateThermalAlert(_ temperatures: Temperatures) {
        guard thermalAlertEnabled else { return }
        let fansPanelOpen = panel != nil && UserDefaults.standard.bool(forKey: "menuFans")
        switch thermalAlert.evaluate(
            temperatures: temperatures,
            fanMode: model.fans.mode,
            paused: model.paused,
            fansPanelOpen: fansPanelOpen,
            now: ProcessInfo.processInfo.systemUptime
        ) {
        case .none:
            break
        case .notify(let source, let temperature):
            thermalNotifier.post(source: source, temperature: temperature)
        case .clear:
            thermalNotifier.clear()
        }
    }

    @objc private func toggleThermalAlert() {
        let next = !thermalAlertEnabled
        UserDefaults.standard.set(next, forKey: Self.thermalAlertKey)
        if !next {
            thermalAlert.resetTransientState()
            thermalNotifier.clear()
        } else {
            thermalNotifier.prepare()
        }
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "打开主窗口", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: model.paused ? "恢复监测" : "暂停监测", action: #selector(togglePause), keyEquivalent: "").target = self
        let statusBarRoot = menu.addItem(withTitle: "菜单栏显示", action: nil, keyEquivalent: "")
        let statusSubmenu = NSMenu(title: "菜单栏显示")
        let tempItem = statusSubmenu.addItem(withTitle: "温度（常驻）", action: nil, keyEquivalent: "")
        tempItem.state = .on
        tempItem.isEnabled = false
        let memItem = statusSubmenu.addItem(withTitle: "内存百分比", action: #selector(toggleStatusMemory), keyEquivalent: "")
        memItem.state = statusPrefs.showMemory ? .on : .off
        memItem.target = self
        let fanItem = statusSubmenu.addItem(withTitle: "运转时显示风扇转速", action: #selector(toggleStatusFanRPM), keyEquivalent: "")
        fanItem.state = statusPrefs.showFanRPM ? .on : .off
        fanItem.target = self
        let powerItem = statusSubmenu.addItem(withTitle: "整机功耗（W）", action: #selector(toggleStatusPower), keyEquivalent: "")
        powerItem.state = statusPrefs.showPowerWatts ? .on : .off
        powerItem.target = self
        statusBarRoot.submenu = statusSubmenu

        let thermalItem = menu.addItem(withTitle: "高温提醒（≥80°C）", action: #selector(toggleThermalAlert), keyEquivalent: "")
        thermalItem.state = thermalAlertEnabled ? .on : .off
        thermalItem.target = self
        let status = login.status
        let title = status == .requiresApproval ? "登录时启动（需批准）…" : "登录时启动"
        let launch = menu.addItem(withTitle: title, action: #selector(toggleLogin), keyEquivalent: "")
        launch.state = status == .enabled ? .on : .off
        launch.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出糯米监视器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        return menu
    }

    private func showStatusMenu() {
        guard let item, let button = item.button else { return }
        panel?.close()
        let menu = buildContextMenu()
        item.menu = menu
        defer { item.menu = nil }
        button.performClick(nil)
    }

    private func showPanelMenu(from anchor: NSView?) {
        guard let panel else { showStatusMenu(); return }
        panel.presentContextMenu(buildContextMenu(), below: anchor)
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
