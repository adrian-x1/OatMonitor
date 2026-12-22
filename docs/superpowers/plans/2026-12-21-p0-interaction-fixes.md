# 糯米监视器 P0 菜单栏交互修复实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 修复糯米监视器（OatMonitor）菜单栏交互的 5 项 P0 硬伤：再点菜单栏图标无法收起与响应滞后、首次风扇授权打断面板、面板右上角 `…` 菜单闪退错位、面板键盘快捷键静默失效与 `Esc` 层级不完整、切页/短时重开闪骨架屏与 `— RPM`。

**Architecture:** 围绕 AppKit 状态栏与 `NSPanel` 生命周期重构事件管线：将 `NSStatusBarButton` 触发时机从 `mouseUp` 改为 `mouseDown` 并放行 `⌘` 重排，用带坐标+时间窗+事件号双重校验的 `PanelToggleGuard` 和按钮区域过滤消除「关后秒重开」竞态；在 `StatusPanel` 内统一托管淡出动画、全屏菜单栏保活通知、模态/授权期防误关策略、就地 `NSMenu` 追踪态和本地快捷键分发；在 `Monitor` 与 `FanController` 中把「展示缓存」和「控制新鲜度/实时进程引用」解耦，实现零闪烁切换且不破坏后台零扫描与硬件安全约束。

**Tech Stack:** Swift 5.10, AppKit (`NSPanel`, `NSStatusBarButton`, `NSMenu`, `NSEvent`), SwiftUI, XCTest, macOS 14+ (实机环境 macOS 26/27).

> **工作区保护提示（务必遵守）：** 当前 git 工作区已有 16 个未提交的 UI 优化改动。实施过程中**禁止**执行 `git checkout`、`git reset`、`git stash` 或 `git add -A`；如分阶段提交，仅暂存当前任务明确修改的文件，或在全部阶段完成并经用户确认后统一提交。

---

## 阶段规划总览

| 阶段 | 包含任务 | 核心产出与验收门槛 |
| :--- | :--- | :--- |
| **阶段 1：状态栏与面板生命周期** | Task 1、Task 2 | `leftMouseDown` 即时开关、再点必收起、淡出动画、全屏菜单栏保活、授权弹窗期不误关；`StatusPanelTests` 全绿 |
| **阶段 2：面板内操作与快捷键** | Task 3、Task 4 | `…` 按钮就地弹出共享 `NSMenu`（面板不关不跳）、`StatusPanel` 托管全部快捷键、`Esc` 逐层返回、tooltip 标注快捷键；`StatusPanelTests` 全绿 |
| **阶段 3：零闪烁缓存与总验证** | Task 5 | 短期 `displayReport` 缓存（15s TTL）与风扇 `fresh` 状态分离，切页/短时重开零闪烁；`swift test` 全绿 + `./build.sh` 打包通过 + 真机手测清单 |

---

## 文件改动地图

| 文件 | 改动职责 |
| :--- | :--- |
| `Sources/OatMonitor/StatusPanel.swift` | 替换 `PanelClick` 为 `PanelToggleGuard`；新增 `OutsideDismissRecord`、`PanelAutoDismissPolicy`、`PanelShortcut`、`PanelKeyCoordinator`；重构 `StatusPanel` 的外部点击过滤、淡出 `dismiss(animated:)`、全屏菜单栏保活、就地 `presentContextMenu(_:below:)`、本地快捷键分发 |
| `Sources/OatMonitor/MonitorHost.swift` | `sendAction(on: [.leftMouseDown, .rightMouseDown])`；放行 `⌘` 拖拽；接入 `PanelToggleGuard` 与授权期防误关回调；拆分 `buildContextMenu()` / `showStatusMenu()` / `showPanelMenu(from:)` |
| `Sources/OatMonitor/MenuPanel.swift` | 接入 `PanelKeyCoordinator` 移除不可靠 `.onKeyPress`；用 `AnchorProbe` 定位 `…` 菜单；提升 `confirmQuit` 状态实现 `Esc` 三级返回；tooltip 补齐快捷键提示；改用 `model.displayReport` |
| `Sources/OatMonitor/Monitor.swift` | 新增 15s TTL `cachedReport` 与 `displayReport`（不改变 `report` 在隐藏时置 `nil` 的既有语义），在 `stop()` 与暂停时清空缓存 |
| `Sources/OatMonitor/FanController.swift` | 新增 `fresh` 与 `showsControlAvailable`；`setVisible(true)` 保留上次读数避免 1 帧 `— RPM` 闪烁，同时用 `fresh` 守住防误操作底线 |
| `Sources/OatMonitor/FanView.swift` | `modeBar` 区分「逻辑禁用 (`canControl`)」与「视觉置灰 (`showsControlAvailable`)」，消除重开风扇页按钮闪灰 |
| `Tests/OatMonitorTests/StatusPanelTests.swift` | 覆盖 `PanelToggleGuard`、`PanelAutoDismissPolicy`、`PanelShortcut` 全分支单测 |
| `Tests/OatMonitorTests/MenuSamplingTests.swift` | 新增 `displayReport` 短时缓存保留、暂停清空与 `report == nil` 兼容测试 |
| `Tests/OatMonitorTests/FanControllerTests.swift` | 新增重开保留展示读数、`fresh` 门控与读数失败清空测试 |

---

## 阶段 1：状态栏与面板生命周期重构

### Task 1: 用 `PanelToggleGuard` + `mouseDown` 修复再点无法消失、加入淡出与全屏保活

**Files:**
- Modify: `Sources/OatMonitor/StatusPanel.swift:34-178`
- Modify: `Sources/OatMonitor/MonitorHost.swift:12-36, 96-135`
- Test: `Tests/OatMonitorTests/StatusPanelTests.swift:39-57`

- [ ] **Step 1: 在 `StatusPanelTests.swift` 编写失败单测覆盖 `PanelToggleGuard`**

将 `Tests/OatMonitorTests/StatusPanelTests.swift` 中的 `testCloseAndButtonActionForOneClickDoNotReopenPanel` 替换为以下测试：

```swift
    func testPanelToggleGuardSuppressesSameClickByEventNumberOrProximity() {
        var guardState = PanelToggleGuard(window: 0.20, radius: 6)

        // 1. 同一 eventNumber（即使坐标漂移）必须拦截重开，且只消费一次
        guardState.recordOutsideDismiss(eventNumber: 46, location: .init(x: 1000, y: 1060), at: 10.0)
        XCTAssertTrue(guardState.shouldSuppressToggle(eventNumber: 46, location: .init(x: 1020, y: 1060), at: 10.01))
        XCTAssertFalse(guardState.shouldSuppressToggle(eventNumber: 46, location: .init(x: 1020, y: 1060), at: 10.02))

        // 2. eventNumber 为 0 或不一致（触控板轻点 / cgEvent 为 nil / 副屏转发），同位置 200ms 内仍必须拦截
        guardState.recordOutsideDismiss(eventNumber: 50, location: .init(x: 1050, y: 1065), at: 20.0)
        XCTAssertTrue(guardState.shouldSuppressToggle(eventNumber: 0, location: .init(x: 1052, y: 1064), at: 20.08))

        // 3. 点击桌面外部关掉面板后，100ms 内快速点击远处菜单栏图标，不应拦截
        guardState.recordOutsideDismiss(eventNumber: 60, location: .init(x: 400, y: 400), at: 30.0)
        XCTAssertFalse(guardState.shouldSuppressToggle(eventNumber: 61, location: .init(x: 1050, y: 1065), at: 30.10))

        // 4. 超过 200ms 后同位置再次点击（正常重开），不应拦截
        guardState.recordOutsideDismiss(eventNumber: 70, location: .init(x: 1050, y: 1065), at: 40.0)
        XCTAssertFalse(guardState.shouldSuppressToggle(eventNumber: 71, location: .init(x: 1050, y: 1065), at: 40.25))

        // 5. 无鼠标坐标（例如 VoiceOver performClick）且事件号不匹配，不应拦截
        guardState.recordOutsideDismiss(eventNumber: 80, location: .init(x: 1050, y: 1065), at: 50.0)
        XCTAssertFalse(guardState.shouldSuppressToggle(eventNumber: 0, location: nil, at: 50.01))
    }
```

- [ ] **Step 2: 运行测试确认编译失败**

Run: `swift test --filter StatusPanelTests`
Expected: FAIL，提示 `cannot find 'PanelToggleGuard' in scope`

- [ ] **Step 3: 更新 `StatusPanel.swift` 实现 `PanelToggleGuard`、完整按钮热区过滤、淡出收起与全屏保活**

修改 `Sources/OatMonitor/StatusPanel.swift` 第 34 行至文件末尾（先保留 `PanelEscapeCoordinator`，在 Task 4 升级为 `PanelKeyCoordinator`）：

```swift
struct OutsideDismissRecord: Equatable {
    let eventNumber: Int
    let location: NSPoint
    let timestamp: TimeInterval
}

/// Prevent a menu bar click that was already observed by the outside-click
/// monitor (e.g. on a secondary display mirror or non-activating panel) from
/// immediately reopening the panel on the forwarded status button action.
struct PanelToggleGuard {
    private var lastOutsideDismiss: OutsideDismissRecord?
    let window: TimeInterval
    let radius: CGFloat

    init(window: TimeInterval = 0.20, radius: CGFloat = 6) {
        self.window = window
        self.radius = radius
    }

    mutating func recordOutsideDismiss(eventNumber: Int, location: NSPoint, at timestamp: TimeInterval) {
        lastOutsideDismiss = OutsideDismissRecord(eventNumber: eventNumber, location: location, timestamp: timestamp)
    }

    mutating func shouldSuppressToggle(eventNumber: Int, location: NSPoint?, at timestamp: TimeInterval) -> Bool {
        defer { lastOutsideDismiss = nil }
        guard let record = lastOutsideDismiss else { return false }
        if eventNumber > 0 && record.eventNumber == eventNumber {
            return true
        }
        guard let location else { return false }
        let elapsed = timestamp - record.timestamp
        let distance = hypot(location.x - record.location.x, location.y - record.location.y)
        return elapsed >= 0 && elapsed <= window && distance <= radius
    }
}

@MainActor
final class PanelEscapeCoordinator {
    var onEscape: (() -> Bool)?
}

private final class PanelContent: NSHostingView<MenuPanel> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class StatusPanel: NSPanel {
    private static let beginMenuTracking = Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification")
    private static let endMenuTracking = Notification.Name("com.apple.HIToolbox.endMenuTrackingNotification")

    private var monitors: [Any] = []
    private weak var statusButton: NSStatusBarButton?
    private var onDismiss: ((StatusPanel, OutsideDismissRecord?) -> Void)?
    private let escapeCoordinator: PanelEscapeCoordinator
    private let targetFrame: NSRect
    private var outsideDismissRecord: OutsideDismissRecord?
    private var isClosing = false
    private var didBeginMenuTracking = false
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect, button: NSStatusBarButton, dark: Bool, content: MenuPanel,
         escapeCoordinator: PanelEscapeCoordinator? = nil,
         dismiss: @escaping (StatusPanel, OutsideDismissRecord?) -> Void) {
        self.escapeCoordinator = escapeCoordinator ?? PanelEscapeCoordinator()
        self.targetFrame = frame
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        statusButton = button
        onDismiss = dismiss
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle, .transient]
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        let host = PanelContent(rootView: content)
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.cornerRadius = MenuPanel.cornerRadius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        contentView = host
        setFrame(frame, display: false)
        setAccessibilityLabel("糯米监视器菜单")
    }

    func present() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion {
            var start = targetFrame
            start.origin.y += 6
            setFrame(start, display: false)
            alphaValue = 0
        }
        makeKeyAndOrderFront(nil)
        invalidateShadow()
        guard isVisible else { dismiss(animated: false); return }

        didBeginMenuTracking = true
        DistributedNotificationCenter.default().post(name: Self.beginMenuTracking, object: nil)

        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                animator().alphaValue = 1
                animator().setFrame(targetFrame, display: true)
            }
        }

        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let token = NSEvent.addLocalMonitorForEvents(matching: [mouse, .leftMouseUp, .keyDown], handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    if self.escapeCoordinator.onEscape?() != true { self.dismiss(animated: true) }
                    return nil
                }
            } else if event.type == .leftMouseUp {
                if event.window === self.statusButton?.window {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isVisible, !self.isClosing else { return }
                        self.statusButton?.highlight(true)
                    }
                }
            } else if event.window !== self && event.window !== self.statusButton?.window {
                self.outsideMouseDown(event)
            }
            return event
        }) { monitors.append(token) }

        if let token = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] event in
            guard let self else { return }
            if self.isInsideStatusButton(NSEvent.mouseLocation) { return }
            self.outsideMouseDown(event)
        }) { monitors.append(token) }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(dismissImmediately(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(dismissImmediately(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func isInsideStatusButton(_ point: NSPoint) -> Bool {
        guard let button = statusButton, let window = button.window else { return false }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        return rect.contains(point)
    }

    private func outsideMouseDown(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            outsideDismissRecord = OutsideDismissRecord(
                eventNumber: event.eventNumber,
                location: NSEvent.mouseLocation,
                timestamp: ProcessInfo.processInfo.systemUptime
            )
        }
        dismiss(animated: true)
    }

    @objc private func activated(_ notification: Notification) {
        let front = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if front?.processIdentifier != getpid() { dismiss(animated: true) }
    }

    @objc private func dismissImmediately(_ note: Notification) { dismiss(animated: false) }

    override func cancelOperation(_ sender: Any?) {
        if escapeCoordinator.onEscape?() != true { dismiss(animated: true) }
    }

    func dismiss(animated: Bool = true) {
        guard !isClosing else { return }
        isClosing = true
        let callback = onDismiss
        onDismiss = nil
        escapeCoordinator.onEscape = nil
        for token in monitors { NSEvent.removeMonitor(token) }
        monitors.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if didBeginMenuTracking {
            didBeginMenuTracking = false
            DistributedNotificationCenter.default().post(name: Self.endMenuTracking, object: nil)
        }
        let record = outsideDismissRecord
        outsideDismissRecord = nil
        callback?(self, record)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animated && !reduceMotion && isVisible else {
            super.close()
            contentView = nil
            return
        }
        var end = frame
        end.origin.y += 4
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
            animator().alphaValue = 0
            animator().setFrame(end, display: true)
        }, completionHandler: { [self] in
            Task { @MainActor [self] in
                self.finishClose()
            }
        })
    }

    private func finishClose() {
        super.close()
        contentView = nil
    }

    override func close() {
        dismiss(animated: false)
    }
}
```

- [ ] **Step 4: 更新 `MonitorHost.swift` 切换为 `mouseDown` 触发并接入 `PanelToggleGuard`**

修改 `Sources/OatMonitor/MonitorHost.swift`：

1. 将 `private var clicks = PanelClick()` 改为 `private var toggleGuard = PanelToggleGuard()`。
2. 将 `button.sendAction(on: [.leftMouseUp, .rightMouseUp])` 改为：
```swift
button.sendAction(on: [.leftMouseDown, .rightMouseDown])
```
3. 将 `didPressStatus()` 与 `togglePanel(at:)` 更新为：
```swift
    @objc private func didPressStatus() {
        let event = NSApp.currentEvent
        if event?.modifierFlags.contains(.command) == true { return }
        if event?.type == .rightMouseDown || event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true {
            showMenu()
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
        guard let button = item?.button, let anchor = button.window?.frame,
              let frame = PanelPlacement.resolve(button: anchor, click: click, size: MenuPanel.size) else { return }
        let escape = PanelEscapeCoordinator()
        let view = MenuPanel(model: model, escapeCoordinator: escape,
                             expand: { [weak self] in self?.showWindow() },
                             more: { [weak self] in self?.showMenu() },
                             dismiss: { [weak self] in self?.panel?.dismiss(animated: true) },
                             appearanceChanged: { [weak self] dark in self?.applyAppearance(dark) })
        let popup = StatusPanel(frame: frame, button: button, dark: dark, content: view,
                                escapeCoordinator: escape) { [weak self] dismissed, outside in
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
```

- [ ] **Step 5: 运行测试确认全部通过**

Run: `swift test --filter StatusPanelTests`
Expected: PASS（`StatusPanelTests` 全部通过）

---

### Task 2: 首次风扇授权与系统模态弹窗期间阻止面板自动关闭

**Files:**
- Modify: `Sources/OatMonitor/StatusPanel.swift`
- Modify: `Sources/OatMonitor/MonitorHost.swift`
- Test: `Tests/OatMonitorTests/StatusPanelTests.swift`

- [ ] **Step 1: 在 `StatusPanelTests.swift` 编写失败单测覆盖 `PanelAutoDismissPolicy`**

在 `Tests/OatMonitorTests/StatusPanelTests.swift` 末尾新增：

```swift
    func testAutoDismissPolicySuppressesDuringAuthorizationOrModal() {
        XCTAssertTrue(PanelAutoDismissPolicy.shouldDismissOnAppActivation(
            frontProcessID: 999, currentProcessID: 100, isSuppressed: false))
        XCTAssertFalse(PanelAutoDismissPolicy.shouldDismissOnAppActivation(
            frontProcessID: 100, currentProcessID: 100, isSuppressed: false))
        XCTAssertFalse(PanelAutoDismissPolicy.shouldDismissOnAppActivation(
            frontProcessID: 999, currentProcessID: 100, isSuppressed: true))
        XCTAssertFalse(PanelAutoDismissPolicy.shouldDismissOnAppActivation(
            frontProcessID: nil, currentProcessID: 100, isSuppressed: true))
        XCTAssertTrue(PanelAutoDismissPolicy.shouldDismissOnOutsideMouseDown(isSuppressed: false))
        XCTAssertFalse(PanelAutoDismissPolicy.shouldDismissOnOutsideMouseDown(isSuppressed: true))
    }
```

- [ ] **Step 2: 运行测试确认编译失败**

Run: `swift test --filter testAutoDismissPolicySuppressesDuringAuthorizationOrModal`
Expected: FAIL，提示 `cannot find 'PanelAutoDismissPolicy' in scope`

- [ ] **Step 3: 在 `StatusPanel.swift` 实现 `PanelAutoDismissPolicy` 并接入 `shouldSuppressAutoDismiss`**

1. 在 `Sources/OatMonitor/StatusPanel.swift` 的 `PanelToggleGuard` 后新增：
```swift
struct PanelAutoDismissPolicy {
    static func shouldDismissOnAppActivation(
        frontProcessID: pid_t?,
        currentProcessID: pid_t,
        isSuppressed: Bool
    ) -> Bool {
        if isSuppressed { return false }
        return frontProcessID != currentProcessID
    }

    static func shouldDismissOnOutsideMouseDown(isSuppressed: Bool) -> Bool {
        !isSuppressed
    }
}
```
2. 在 `StatusPanel` 中新增属性与初始化参数：
```swift
    private let shouldSuppressAutoDismiss: () -> Bool
```
`init` 签名加入 `shouldSuppressAutoDismiss: @escaping () -> Bool = { false }` 并赋值 `self.shouldSuppressAutoDismiss = shouldSuppressAutoDismiss`。
3. 更新 `outsideMouseDown(_:)` 与 `activated(_:)`：
```swift
    private func outsideMouseDown(_ event: NSEvent) {
        guard PanelAutoDismissPolicy.shouldDismissOnOutsideMouseDown(isSuppressed: shouldSuppressAutoDismiss()) else { return }
        if event.type == .leftMouseDown {
            outsideDismissRecord = OutsideDismissRecord(
                eventNumber: event.eventNumber,
                location: NSEvent.mouseLocation,
                timestamp: ProcessInfo.processInfo.systemUptime
            )
        }
        dismiss(animated: true)
    }

    @objc private func activated(_ notification: Notification) {
        let front = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if PanelAutoDismissPolicy.shouldDismissOnAppActivation(
            frontProcessID: front?.processIdentifier,
            currentProcessID: getpid(),
            isSuppressed: shouldSuppressAutoDismiss()
        ) {
            dismiss(animated: true)
        }
    }
```

- [ ] **Step 4: 在 `MonitorHost.swift` 传入 `shouldSuppressAutoDismiss` 回调**

在 `MonitorHost.togglePanel(at:)` 创建 `StatusPanel` 时传入：
```swift
        let popup = StatusPanel(
            frame: frame,
            button: button,
            dark: dark,
            content: view,
            escapeCoordinator: escape,
            shouldSuppressAutoDismiss: { [weak self] in
                guard let self else { return false }
                return self.model.fans.busy || NSApp.modalWindow != nil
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
                self.model.panelVisibilityChanged(false)
            }
        }
```

- [ ] **Step 5: 运行阶段 1 完整验证**

Run: `swift test --filter StatusPanelTests`
Expected: PASS（阶段 1 全部测试通过）

---

## 阶段 2：面板内操作体验与快捷键修复

### Task 3: 面板右上角 `…` 改为就地弹出原生菜单，与状态栏右键解耦

**Files:**
- Modify: `Sources/OatMonitor/StatusPanel.swift`
- Modify: `Sources/OatMonitor/MonitorHost.swift:96-135, 239-262`
- Modify: `Sources/OatMonitor/MenuPanel.swift:6-18, 174-180`

- [ ] **Step 1: 在 `StatusPanel.swift` 增加 `isTrackingMenu` 保护与 `presentContextMenu(_:below:)`**

1. 在 `StatusPanel` 中新增 `private var isTrackingMenu = false`。
2. 在 `outsideMouseDown(_:)` 开头及本地 `.keyDown` 处理中均跳过 `isTrackingMenu == true`：
```swift
    private func outsideMouseDown(_ event: NSEvent) {
        guard !isTrackingMenu,
              PanelAutoDismissPolicy.shouldDismissOnOutsideMouseDown(isSuppressed: shouldSuppressAutoDismiss()) else { return }
        if event.type == .leftMouseDown {
            outsideDismissRecord = OutsideDismissRecord(
                eventNumber: event.eventNumber,
                location: NSEvent.mouseLocation,
                timestamp: ProcessInfo.processInfo.systemUptime
            )
        }
        dismiss(animated: true)
    }
```
3. 在 `StatusPanel` 中新增 `presentContextMenu(_:below:)`：
```swift
    func presentContextMenu(_ menu: NSMenu, below anchor: NSView?) {
        guard !isClosing else { return }
        isTrackingMenu = true
        defer { isTrackingMenu = false }
        if let anchor, anchor.window === self {
            let origin = NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.maxY + 4 : -4)
            menu.popUp(positioning: nil, at: origin, in: anchor)
        } else if let view = contentView {
            let local = view.convert(convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            menu.popUp(positioning: nil, at: local, in: view)
        }
    }
```

- [ ] **Step 2: 在 `MonitorHost.swift` 抽取 `buildContextMenu()` 并区分状态栏右键与面板内 `…`**

将 `Sources/OatMonitor/MonitorHost.swift` 的 `showMenu()` 拆分为：

```swift
    private func buildContextMenu() -> NSMenu {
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
```

同步更新：
- `didPressStatus()` 中右键分支调用 `showStatusMenu()`；
- `togglePanel(at:)` 创建 `MenuPanel` 时传入 `more: { [weak self] anchor in self?.showPanelMenu(from: anchor) }`。

- [ ] **Step 3: 在 `MenuPanel.swift` 用 `AnchorProbe` 锚定 `…` 按钮**

1. 将 `MenuPanel` 的 `let more: () -> Void` 改为 `let more: (NSView?) -> Void`，并新增 `@State private var moreAnchor = MenuAnchorBox()`。
2. 在 `MenuPanel.header` 中将 `…` 按钮改为：
```swift
            IconButton(symbol: "ellipsis.circle", label: "更多选项与退出", size: 16) {
                more(moreAnchor.view)
            }
            .background { MenuAnchorProbe(box: moreAnchor) }
```
3. 在 `MenuPanel.swift` 末尾新增 `MenuAnchorBox` 与 `MenuAnchorProbe`：
```swift
private final class MenuAnchorBox {
    weak var view: NSView?
}

private struct MenuAnchorProbe: NSViewRepresentable {
    let box: MenuAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}
```

- [ ] **Step 4: 编译并运行测试确认无回归**

Run: `swift test`
Expected: PASS（全部测试编译并通过）

---

### Task 4: 面板键盘快捷键收归 `StatusPanel` 分发 + 完善 `Esc` 逐层返回与 Tooltip 提示

**Files:**
- Modify: `Sources/OatMonitor/StatusPanel.swift`
- Modify: `Sources/OatMonitor/MonitorHost.swift`
- Modify: `Sources/OatMonitor/MenuPanel.swift`
- Test: `Tests/OatMonitorTests/StatusPanelTests.swift`

- [ ] **Step 1: 在 `StatusPanelTests.swift` 编写失败单测覆盖 `PanelShortcut`**

在 `Tests/OatMonitorTests/StatusPanelTests.swift` 新增：

```swift
    func testPanelShortcutMatchesExpectedKeysAndIgnoresUnexpectedModifiers() {
        XCTAssertEqual(PanelShortcut.match(keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifiers: []), .escape)
        XCTAssertEqual(PanelShortcut.match(keyCode: 18, charactersIgnoringModifiers: "1", modifiers: []), .memory)
        XCTAssertEqual(PanelShortcut.match(keyCode: 19, charactersIgnoringModifiers: "2", modifiers: []), .cpu)
        XCTAssertEqual(PanelShortcut.match(keyCode: 20, charactersIgnoringModifiers: "3", modifiers: []), .gpu)
        XCTAssertEqual(PanelShortcut.match(keyCode: 3, charactersIgnoringModifiers: "F", modifiers: []), .fans)
        XCTAssertEqual(PanelShortcut.match(keyCode: 9, charactersIgnoringModifiers: "v", modifiers: []), .toggleChart)
        XCTAssertEqual(PanelShortcut.match(keyCode: 17, charactersIgnoringModifiers: "t", modifiers: []), .toggleTheme)
        XCTAssertEqual(PanelShortcut.match(keyCode: 49, charactersIgnoringModifiers: " ", modifiers: []), .togglePause)
        XCTAssertEqual(PanelShortcut.match(keyCode: 13, charactersIgnoringModifiers: "w", modifiers: [.command]), .closeWindow)
        XCTAssertEqual(PanelShortcut.match(keyCode: 12, charactersIgnoringModifiers: "q", modifiers: [.command]), .quitApp)

        // 方向键和带额外修饰键的输入不得误拦截
        XCTAssertNil(PanelShortcut.match(keyCode: 123, charactersIgnoringModifiers: nil, modifiers: []))
        XCTAssertNil(PanelShortcut.match(keyCode: 3, charactersIgnoringModifiers: "f", modifiers: [.command]))
        XCTAssertNil(PanelShortcut.match(keyCode: 18, charactersIgnoringModifiers: "1", modifiers: [.option]))
        XCTAssertNil(PanelShortcut.match(keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifiers: [.command]))
    }
```

- [ ] **Step 2: 运行测试确认编译失败**

Run: `swift test --filter testPanelShortcutMatchesExpectedKeysAndIgnoresUnexpectedModifiers`
Expected: FAIL，提示 `cannot find 'PanelShortcut' in scope`

- [ ] **Step 3: 在 `StatusPanel.swift` 实现 `PanelShortcut` 与 `PanelKeyCoordinator` 并接入本地 `.keyDown` 监听**

1. 将 `PanelEscapeCoordinator` 替换为：
```swift
enum PanelShortcut: Equatable {
    case escape
    case memory
    case cpu
    case gpu
    case fans
    case toggleChart
    case toggleTheme
    case togglePause
    case closeWindow
    case quitApp

    static func match(keyCode: UInt16, charactersIgnoringModifiers: String?, modifiers: NSEvent.ModifierFlags) -> PanelShortcut? {
        let clean = modifiers.intersection([.command, .option, .control, .shift])
        if keyCode == 53 && clean.isEmpty { return .escape }
        let key = charactersIgnoringModifiers?.lowercased()
        if clean == .command {
            switch key {
            case "w": return .closeWindow
            case "q": return .quitApp
            default: return nil
            }
        }
        guard clean.isEmpty else { return nil }
        switch key {
        case "1": return .memory
        case "2": return .cpu
        case "3": return .gpu
        case "f": return .fans
        case "v": return .toggleChart
        case "t": return .toggleTheme
        case " ": return .togglePause
        default: return nil
        }
    }
}

@MainActor
final class PanelKeyCoordinator {
    var onShortcut: ((PanelShortcut) -> Bool)?
}
```
2. 将 `StatusPanel` 中的 `escapeCoordinator` 改名为 `keyCoordinator: PanelKeyCoordinator`（`init` 参数同步改为 `keyCoordinator: PanelKeyCoordinator? = nil`，`dismiss` 中清理 `keyCoordinator.onShortcut = nil`）。
3. 更新 `StatusPanel.present()` 的 `.keyDown` 分支与 `cancelOperation(_:)`：
```swift
            if event.type == .keyDown {
                guard !self.isTrackingMenu, event.window === self,
                      let shortcut = PanelShortcut.match(
                        keyCode: event.keyCode,
                        charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                        modifiers: event.modifierFlags
                      ) else { return event }
                switch shortcut {
                case .closeWindow:
                    self.dismiss(animated: true)
                    return nil
                case .quitApp:
                    NSApp.terminate(nil)
                    return nil
                case .escape:
                    if self.keyCoordinator.onShortcut?(.escape) != true { self.dismiss(animated: true) }
                    return nil
                default:
                    return self.keyCoordinator.onShortcut?(shortcut) == true ? nil : event
                }
            }
```
```swift
    override func cancelOperation(_ sender: Any?) {
        if keyCoordinator.onShortcut?(.escape) != true { dismiss(animated: true) }
    }
```

- [ ] **Step 4: 更新 `MonitorHost.swift` 与 `MenuPanel.swift` 接入 `PanelKeyCoordinator`、`Esc` 三级返回与 Tooltip 快捷键提示**

1. 在 `MonitorHost.togglePanel(at:)` 中把 `PanelEscapeCoordinator()` 替换为 `PanelKeyCoordinator()` 并传给 `MenuPanel` 和 `StatusPanel`。
2. 在 `MenuPanel.swift` 中：
   - 将 `let escapeCoordinator: PanelEscapeCoordinator` 改为 `let keyCoordinator: PanelKeyCoordinator`；
   - 新增 `@State private var confirmQuit = false`；
   - 删除 `.focusable(interactions: .activate)`、`.focusEffectDisabled()` 和 `.onKeyPress(...)`；
   - 在 `.onAppear` 中注册 `keyCoordinator.onShortcut`：
```swift
        .onAppear {
            keyCoordinator.onShortcut = { shortcut in
                handleShortcut(shortcut)
            }
        }
```
   - 将 `handleShortcut` 改为：
```swift
    private func handleShortcut(_ shortcut: PanelShortcut) -> Bool {
        switch shortcut {
        case .escape:
            if confirmQuit {
                withAnimation(reduceMotion ? nil : Motion.snappy) { confirmQuit = false }
                return true
            }
            if selection != nil {
                withAnimation(reduceMotion ? nil : Motion.snappy) { selection = nil }
                return true
            }
            if showsFans {
                withAnimation(reduceMotion ? nil : Motion.spring) { showsFans = false }
                return true
            }
            return false
        case .memory:
            selectResource(.memory)
            return true
        case .cpu:
            selectResource(.cpu)
            return true
        case .gpu:
            selectResource(.gpu)
            return true
        case .fans:
            Haptics.tap()
            withAnimation(reduceMotion ? nil : Motion.spring) {
                confirmQuit = false
                selection = nil
                showsFans.toggle()
            }
            return true
        case .toggleChart:
            guard !showsFans, selection == nil else { return false }
            Haptics.tap()
            withAnimation(reduceMotion ? nil : Motion.spring) { wheel.toggle() }
            return true
        case .toggleTheme:
            Haptics.tap()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) { tech.toggle() }
            return true
        case .togglePause:
            Haptics.tap()
            model.togglePause()
            return true
        case .closeWindow, .quitApp:
            return false
        }
    }
```
   - 在 `selectResource(_:)`、打开风扇按钮、`select(_:)`、`QuickDetail` 的 `back` 回调中均确保同步重置 `confirmQuit = false`；
   - 把 `QuickDetail` 的 `@State private var confirm = false` 改为 `@Binding var confirm: Bool`，并在 `overview` 中传入 `confirm: $confirmQuit`；
   - 为以下控件补充 tooltip 快捷键提示：
     - 风扇按钮：`label: model.fans.mode == .system ? "风扇控制（F）" : "风扇控制 · \(model.fans.mode.rawValue)（F）"`
     - 暂停按钮：`label: model.paused ? "恢复监测（空格）" : "暂停监测（空格）"`
     - 主题按钮：`label: tech ? "奶油主题（T）" : "科技主题（T）"`
     - 列表/轮盘切换 `chartButton` 增加 `.help(mode ? "轮盘（V）" : "列表（V）")`
     - `ResourceCard`：`help("查看\(kind.rawValue)排行（\(kind.shortcutHint)）")`（补充 `private extension Resource { var shortcutHint: String { switch self { case .memory: "1"; case .cpu: "2"; case .gpu: "3" } } }`）

- [ ] **Step 5: 运行阶段 2 完整验证**

Run: `swift test`
Expected: PASS（`StatusPanelTests` 及全量单测全部通过）

---

## 阶段 3：零闪烁状态缓存与总验证

### Task 5: 短期 `displayReport` 缓存与风扇 `fresh` 门控消除切页/重开闪烁

**Files:**
- Modify: `Sources/OatMonitor/Monitor.swift:24-135`
- Modify: `Sources/OatMonitor/MenuPanel.swift:181-331`
- Modify: `Sources/OatMonitor/FanController.swift:76-147`
- Modify: `Sources/OatMonitor/FanView.swift:60-92`
- Test: `Tests/OatMonitorTests/MenuSamplingTests.swift`
- Test: `Tests/OatMonitorTests/FanControllerTests.swift`

- [ ] **Step 1: 在 `MenuSamplingTests.swift` 和 `FanControllerTests.swift` 编写失败单测**

1. 在 `Tests/OatMonitorTests/MenuSamplingTests.swift` 末尾新增：
```swift
    @MainActor
    func testDisplayReportRetainsRecentCacheAcrossQuickReopenAndClearsOnPause() async throws {
        let model = Monitor()
        model.start()
        defer { model.stop() }
        model.panelVisibilityChanged(true)
        for _ in 0..<50 where model.report == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(model.report)
        XCTAssertNotNil(model.displayReport)

        // 切去风扇页或关闭面板后：report 立即清空（停止扫描且不保留旧 target），displayReport 短期内仍可用于无闪烁渲染
        model.panelVisibilityChanged(false)
        XCTAssertNil(model.report)
        XCTAssertTrue(model.targets.isEmpty)
        XCTAssertNotNil(model.displayReport)

        // 手动暂停必须清空 displayReport，不把旧数据当成当前状态
        model.togglePause()
        XCTAssertNil(model.displayReport)
    }
```

2. 在 `Tests/OatMonitorTests/FanControllerTests.swift` 末尾新增：
```swift
    @MainActor func testReopenKeepsLastReadingsWithoutFlickerUntilFreshReadCompletes() async throws {
        var shouldFail = false
        var delayRead = false
        let fans = FanController(read: {
            if delayRead { try await Task.sleep(for: .milliseconds(80)) }
            if shouldFail { throw NSError(domain: "test", code: 1) }
            return Self.sample()
        }, connect: { Channel() })

        fans.setVisible(true)
        defer { fans.setVisible(false); fans.stop() }
        try await until { fans.canControl }
        XCTAssertEqual(fans.readings.count, 2)
        XCTAssertTrue(fans.fresh)
        XCTAssertTrue(fans.showsControlAvailable)

        // 关闭再重开（模拟读数尚未返回前的窗口）：保留上次读数用于显示，但 canControl 必须等待新鲜读数
        delayRead = true
        fans.setVisible(false)
        XCTAssertFalse(fans.fresh)
        fans.setVisible(true)
        XCTAssertEqual(fans.readings.count, 2)
        XCTAssertTrue(fans.showsControlAvailable)
        XCTAssertFalse(fans.canControl)

        // 新鲜读数返回后恢复可控制
        try await until { fans.canControl }
        XCTAssertTrue(fans.fresh)

        // 若新鲜读数失败，必须清空旧读数并提示不可用
        delayRead = false
        shouldFail = true
        fans.setVisible(false)
        fans.setVisible(true)
        try await until { fans.readings.isEmpty }
        XCTAssertFalse(fans.canControl)
        XCTAssertFalse(fans.showsControlAvailable)
    }
```

- [ ] **Step 2: 运行新增测试确认编译失败**

Run: `swift test --filter "testDisplayReportRetainsRecentCacheAcrossQuickReopenAndClearsOnPause|testReopenKeepsLastReadingsWithoutFlickerUntilFreshReadCompletes"`
Expected: FAIL，提示 `displayReport` / `fresh` / `showsControlAvailable` 不存在

- [ ] **Step 3: 更新 `Monitor.swift` 与 `MenuPanel.swift` 实现 15 秒短期 `displayReport` 缓存**

1. 在 `Sources/OatMonitor/Monitor.swift` 中：
   - 新增缓存字段与计算属性：
```swift
    private var cachedReport: Report?
    private let cacheTTL: TimeInterval = 15
    var displayReport: Report? {
        if let report { return report }
        guard !paused, let cachedReport,
              Date().timeIntervalSince(cachedReport.snapshot.date) <= cacheTTL else { return nil }
        return cachedReport
    }
```
   - 在 `togglePause()` 中当 `paused == true` 时清空 `cachedReport = nil`；
   - 在 `stop()` 中清空 `cachedReport = nil`（休眠/退出后不展示过期缓存）；
   - 在 `accept(_ report: Report)` 中同步写入 `cachedReport = report`。
2. 在 `Sources/OatMonitor/MenuPanel.swift` 中：
   - `TempCard` 传参改为 `load: model.displayReport?.snapshot.system.cpuPercent` 和 `load: model.displayReport?.snapshot.gpu.utilization`；
   - `ranking` 计算属性改用 `model.displayReport?.memory / .cpu / .gpu`；
   - `select(_ app: AppReading)` 改用 `if let report = model.displayReport`；
   - `QuickDetail` 传参 `target: selection.target ?? model.targets[selection.app.id]`（缓存帧秒点进详情，0.65s 后新采样到达时操作按钮自动补齐）；
   - `MenuWheel` 颜色索引改用 `model.displayReport?.colorIndices ?? [:]`；
   - 骨架屏分支条件保持清晰：`if let ranking, !ranking.items.isEmpty { ... } else if !model.paused && model.displayReport == nil && model.history.count < 2 { RankingSkeleton() }`。

- [ ] **Step 4: 更新 `FanController.swift` 与 `FanView.swift` 分离展示读数与新鲜度门控**

1. 在 `Sources/OatMonitor/FanController.swift` 中：
   - 新增 `@Published private(set) var fresh = false`；
   - 更新控制能力属性：
```swift
    var canControl: Bool { fresh && readings.count == 2 && !externalControl }
    var showsControlAvailable: Bool { readings.count == 2 && !externalControl }
```
   - 更新 `setVisible(_ visible: Bool)`：
```swift
    func setVisible(_ visible: Bool) {
        if !visible {
            observing?.cancel()
            observing = nil
            fresh = false
            return
        }
        guard observing == nil else { return }
        fresh = false
        observing = Task { [weak self, read] in
            while !Task.isCancelled {
                let values = try? await read()
                guard !Task.isCancelled, let self else { return }
                if let values, values.count == 2 {
                    if readings != values { readings = values }
                    if !fresh { fresh = true }
                    if note == Self.unavailable { note = nil }
                } else {
                    fresh = false
                    stop(Self.unavailable)
                    readings = []
                }
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(50))
            }
        }
    }
```
2. 在 `Sources/OatMonitor/FanView.swift` 的 `modeBar` 中，将 `opacity` 与 `disabled` 分开：
```swift
            ForEach(FanMode.allCases, id: \.self) { mode in
                let selected = fans.mode == mode
                let blocked = mode != .system && (!fans.canControl || fans.busy)
                let dimmed = mode != .system && (!fans.showsControlAvailable || fans.busy)
                Button {
                    Haptics.tap()
                    fans.select(mode)
                } label: {
                    Text(mode.rawValue)
                        .font(.soft(13.5, .semibold))
                        .foregroundStyle(modeForeground(mode, selected: selected))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background {
                            if selected {
                                modeBackground(mode)
                                    .matchedGeometryEffect(id: "fanModePill", in: modeSpace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .disabled(blocked)
                .opacity(dimmed && !selected ? 0.45 : 1)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
```

- [ ] **Step 5: 全量测试与 Release 打包构建验证**

Run:
```bash
swift test && ./build.sh
```
Expected:
- `swift test` 全部测试通过（0 failures）
- `./build.sh` 成功输出 `.../dist/糯米监视器.app` 且 codesign 校验通过

---

## 真机手测验收清单（执行完 3 个阶段后由用户确认）

- [ ] **再点收起**：主屏、副屏、触控板轻点与按压、溢出区「«」单击菜单栏图标，均为按下瞬间弹出，再点一下立刻淡出收起，不闪现重开；图标高亮与面板开合严格同步。
- [ ] **菜单栏 `⌘+拖拽` & 右键**：按住 `⌘` 拖拽状态栏图标不误弹面板；面板展开状态下右键状态栏图标立刻收起面板并弹出右键菜单。
- [ ] **全屏菜单栏保活**：进入全屏应用，移到顶部点开糯米面板，再把鼠标移到面板内操作，顶部菜单栏保持可见不自动缩回。
- [ ] **风扇授权不闪退**：点击风扇「最大/手动」触发管理员/Touch ID 弹窗时，面板停留在屏幕上不消失；完成或取消授权后结果直接显示在面板里。
- [ ] **右上角 `…` 就地菜单**：点面板右上角 `…`，菜单贴着按钮正下方展开且面板不关闭；切换「菜单栏仅显示温度」「暂停监测」实时生效。
- [ ] **快捷键与 `Esc`**：打开面板后直接按 `1`/`2`/`3`/`F`/`V`/`T`/`Space`/`⌘W` 全部生效；进入应用详情 → 点「退出…」→ 按第 1 次 `Esc` 取消确认 → 按第 2 次 `Esc` 返回列表 → 按第 3 次 `Esc` 收起面板。
- [ ] **切页/短时重开无闪烁**：概览 ↔ 风扇页来回切换、或关闭面板 5 秒内重新打开，不再闪骨架屏与 `— RPM`，按钮不闪灰。
