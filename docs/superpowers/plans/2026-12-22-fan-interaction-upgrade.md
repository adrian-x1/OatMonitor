# 糯米监视器风扇与菜单栏交互升级实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 完成糯米监视器（OatMonitor）的 3 项风扇与菜单栏交互升级：（1）菜单栏可自定义开关「内存百分比」与「运转时显示风扇转速」（温度常驻，风扇 0 RPM 时隐藏、转起来自动动态弹出显示转速）；（2）风扇滑块支持悬停滚轮/触控板微调（1% / `⇧` 5%）以及在「系统/最大」模式下直接点击或拖动进度条一键切入手动；（3）CPU/GPU 持续 ≥ 80°C 且风扇处于系统模式时发送 macOS 右上角系统通知，点击通知自动打开面板并跳转到风扇调节页。

**Architecture:** 参考 GitHub 上 `exelban/stats`（通知连续帧判定与恢复撤回、按需轮询）、`MonitorControl` / `BetterDisplay`（AppKit `scrollWheel` 高精度触控板像素累加与 `Shift` 步进倍率）以及 macOS `LSUIElement` + `UNUserNotificationCenterDelegate` 最佳实践：将配置、滚轮累加器、高温告警状态机全部拆为无副作用纯值类型做全分支 TDD；`FanController` 统一托管前台 1s 与后台按需 2s 转速采样，避免重复占用 SMC 句柄；`SystemThermalNotifier` 对非 `.app` 运行环境（如 `swift test` / CLI）安全降级，点击通知通过 `MonitorHost.openFansPanel()` 无竞态直达风扇页。

**Tech Stack:** Swift 5.10, AppKit (`NSStatusItem`, `NSMenu`, `NSEvent`), SwiftUI, `UserNotifications` (`UNUserNotificationCenter`), `FanCore` (AppleSMC), XCTest, macOS 14+ (实机环境 macOS 26/27).

> **工作区保护提示（务必遵守）：** 当前 git 工作区已有先前未提交的改动。实施过程中**禁止**执行 `git checkout`、`git reset`、`git stash` 或 `git add -A`；也不要自动 `git commit`，全部阶段验收通过后交由用户统一审阅提交。

---

## 阶段规划总览

| 阶段 | 包含任务 | 核心产出与验收门槛 |
| :--- | :--- | :--- |
| **阶段 1：菜单栏动态转速与自定义显示** | Task 1、Task 2 | `StatusBarPreferences`（向下兼容 `compactStatus`）、`StatusBadge` 三段动态排版（温度常驻，风扇 >0 RPM 弹出 / 0 RPM 收起）、`FanController` 后台按需 2s 轮询、右键/`…`「菜单栏显示」子菜单；`MenuSamplingTests` + `FanControllerTests` 全绿 |
| **阶段 2：滑块滚轮微调与一键切入手动** | Task 3、Task 4 | `FanController.enterManual`（支持「最大→手动」不断手连续拖、支持「系统→手动」按点击位置切入）、`FanScrollAccumulator` + 悬停滚轮微调（1% / `⇧` 5%，过滤触控板惯性）、只读进度条直接点击/拖动切入手动；`FanControllerTests` 全绿 |
| **阶段 3：≥80°C 高温系统通知联动与总验证** | Task 5、Task 6 | `ThermalAlertMonitor`（≥80°C 连续 3s 触发、<75°C 迟滞重置、5 分钟冷却、非系统模式自动撤回）、`SystemThermalNotifier`（前台横幅 + 点击/按钮跳转风扇页 + `.app` 守卫）、菜单「高温提醒（≥80°C）」开关；`swift test && ./build.sh` 全绿 + 真机手测清单 |

---

## 文件改动地图

| 文件 | 改动职责 |
| :--- | :--- |
| `Sources/OatMonitor/StatusBadge.swift` | 新增 `StatusBarPreferences`（持久化与旧 `compactStatus` 迁移）；升级 `StatusBadge` 支持 `showMemory` + `fanRPM` 三段自适应宽度与 50 RPM 防抖取整 |
| `Sources/OatMonitor/FanController.swift` | 新增 `activeMaxRPM`、`onReadingsChange`、`setStatusMonitoring(_:)`（前台 1s / 后台 2s 统一 SMC 轮询）；新增 `enterManual(index:percent:linked:)` 支持一键切入手动与不断手拖拽 |
| `Sources/OatMonitor/FanView.swift` | 新增 `FanScrollAccumulator` 与 `ScrollWheelMonitor`；`FanSlider` 统一外层 `DragGesture` 支持系统/最大模式点击或拖动切入手动 + 手动模式悬停滚轮/触控板 1% / `⇧` 5% 微调 |
| `Sources/OatMonitor/ThermalAlert.swift` | **新建**：`ThermalAlertEvent`、`ThermalAlertMonitor` 纯状态机、`ThermalNotifier` 协议与 `SystemThermalNotifier`（`UNUserNotificationCenterDelegate`） |
| `Sources/OatMonitor/MonitorHost.swift` | 接入 `StatusBarPreferences` 与「菜单栏显示」子菜单；同步风扇后台监听启停；接入 `ThermalAlertMonitor`、`SystemThermalNotifier`、菜单「高温提醒（≥80°C）」开关与 `openFansPanel()` 直达跳转 |
| `Sources/OatMonitor/MenuPanel.swift` | 外部触发 `showsFans = true` 时自动清理 `selection` / `confirmQuit`，确保点击通知从任意子视图干净直达风扇页 |
| `Tests/OatMonitorTests/MenuSamplingTests.swift` | 新增 `StatusBarPreferences` 迁移测试与 `StatusBadge` 4 种组合宽度/0 RPM 隐藏/50 RPM 防抖测试 |
| `Tests/OatMonitorTests/FanControllerTests.swift` | 新增后台 2s 监听、`enterManual`（系统→手动 & 最大→手动不断手）、`FanScrollAccumulator`（鼠标/触控板/Shift/惯性过滤/双轴方向）单测 |
| `Tests/OatMonitorTests/ThermalAlertTests.swift` | **新建**：覆盖连续 3s 触发、瞬时毛刺不误报、<75°C 迟滞重置、5 分钟冷却、非系统模式撤回与风扇页已打开不重复打扰单测 |

---

## 阶段 1：菜单栏动态转速与自定义显示

### Task 1: 实现 `StatusBarPreferences` 与三段自适应 `StatusBadge`

**Files:**
- Modify: `Sources/OatMonitor/StatusBadge.swift:1-101`
- Test: `Tests/OatMonitorTests/MenuSamplingTests.swift:1-95`

- [ ] **Step 1: 在 `MenuSamplingTests.swift` 编写失败单测覆盖偏好迁移与风扇转速动态弹出**

在 `Tests/OatMonitorTests/MenuSamplingTests.swift` 末尾新增：

```swift
    @MainActor
    func testStatusBarPreferencesMigratesLegacyCompactAndPersistsToggles() {
        let suiteName = "local.nuomi.OatMonitor.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 全新默认：内存开启、运转时显示风扇开启
        let fresh = StatusBarPreferences.load(from: defaults)
        XCTAssertTrue(fresh.showMemory)
        XCTAssertTrue(fresh.showFanRPM)

        // 仅设置旧键 compactStatus = true 时，无缝迁移为 showMemory = false
        defaults.set(true, forKey: StatusBarPreferences.legacyCompactKey)
        let migrated = StatusBarPreferences.load(from: defaults)
        XCTAssertFalse(migrated.showMemory)
        XCTAssertTrue(migrated.showFanRPM)

        // 保存自定义组合并重新读取
        let custom = StatusBarPreferences(showMemory: true, showFanRPM: false)
        custom.save(to: defaults)
        XCTAssertEqual(StatusBarPreferences.load(from: defaults), custom)
        XCTAssertFalse(defaults.bool(forKey: StatusBarPreferences.legacyCompactKey))
    }

    @MainActor
    func testStatusBadgeDynamicallyExpandsForActiveFanRPMAndRoundsForStability() {
        let temps = Temperatures(cpu: 62, gpu: 58)
        let tempOnly = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: false, fanRPM: nil)
        let memAndTemp = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: nil)
        let idleFan = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: 0)
        let spinningTempOnly = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: false, fanRPM: 2418)
        let spinningA = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: 3512)
        let spinningB = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: 3521)

        // 0 RPM 视作未转，与 nil 完全等价、不占额外宽度
        XCTAssertEqual(idleFan, memAndTemp)
        XCTAssertNil(idleFan.fanRPM)

        // 50 RPM 步进取整防抖，微小抖动不触发重绘
        XCTAssertEqual(spinningA.fanRPM, 3500)
        XCTAssertEqual(spinningA, spinningB)
        XCTAssertTrue(spinningA.description.contains("3500 RPM"))

        // 动态弹出宽度关系：仅温度 < 内存+温度 < 内存+温度+风扇；仅温度 < 温度+风扇
        XCTAssertLessThan(tempOnly.image().size.width, memAndTemp.image().size.width)
        XCTAssertLessThan(tempOnly.image().size.width, spinningTempOnly.image().size.width)
        XCTAssertLessThan(memAndTemp.image().size.width, spinningA.image().size.width)
        XCTAssertTrue(spinningA.image().isTemplate)
    }
```

- [ ] **Step 2: 运行测试确认编译失败**

Run: `swift test --filter "testStatusBarPreferencesMigratesLegacyCompactAndPersistsToggles|testStatusBadgeDynamicallyExpandsForActiveFanRPMAndRoundsForStability"`
Expected: FAIL，提示 `cannot find 'StatusBarPreferences' in scope` 与 `StatusBadge` 参数不匹配

- [ ] **Step 3: 升级 `StatusBadge.swift` 实现 `StatusBarPreferences` 与动态三段绘制**

完整替换 `Sources/OatMonitor/StatusBadge.swift`：

```swift
import AppKit

/// Menu bar display options. Temperature is always visible; memory percentage
/// and active fan RPM can each be toggled independently.
struct StatusBarPreferences: Equatable {
    static let showMemoryKey = "statusShowMemory"
    static let showFanRPMKey = "statusShowFanRPM"
    static let legacyCompactKey = "compactStatus"

    var showMemory: Bool
    var showFanRPM: Bool

    static func load(from defaults: UserDefaults = .standard) -> StatusBarPreferences {
        let showMemory: Bool
        if defaults.object(forKey: showMemoryKey) != nil {
            showMemory = defaults.bool(forKey: showMemoryKey)
        } else {
            showMemory = !defaults.bool(forKey: legacyCompactKey)
        }
        let showFanRPM: Bool
        if defaults.object(forKey: showFanRPMKey) != nil {
            showFanRPM = defaults.bool(forKey: showFanRPMKey)
        } else {
            showFanRPM = true
        }
        return StatusBarPreferences(showMemory: showMemory, showFanRPM: showFanRPM)
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(showMemory, forKey: Self.showMemoryKey)
        defaults.set(showFanRPM, forKey: Self.showFanRPMKey)
        defaults.set(!showMemory, forKey: Self.legacyCompactKey)
    }
}

/// Template ink follows the system menu bar. Rounding before comparison
/// avoids redrawing when only the cooler zone, fractional readings, or minor
/// RPM fluctuations change.
struct StatusBadge: Equatable {
    let used: Int?
    let pressure: Pressure
    let temperature: String
    let paused: Bool
    let showMemory: Bool
    let fanRPM: Int?
    let fanOverride: String?

    init(system: SystemReading?,
         temperatures: Temperatures,
         paused: Bool,
         showMemory: Bool = true,
         fanRPM: Int? = nil,
         fanOverride: String? = nil) {
        used = system?.memory.map { Int(($0.fraction * 100).rounded()) }
        pressure = system?.pressure ?? .unknown
        let hotter = [temperatures.cpu, temperatures.gpu].compactMap { $0 }.filter(\.isFinite).max()
        temperature = hotter.map { String(format: "%.0f°C", $0) } ?? "—"
        self.paused = paused
        self.showMemory = showMemory
        if let raw = fanRPM, raw > 0 {
            self.fanRPM = raw >= 100 ? Int((Double(raw) / 50.0).rounded()) * 50 : raw
        } else {
            self.fanRPM = nil
        }
        self.fanOverride = fanOverride
    }

    init(system: SystemReading?, temperatures: Temperatures, paused: Bool, compact: Bool, fanOverride: String? = nil) {
        self.init(system: system, temperatures: temperatures, paused: paused,
                  showMemory: !compact, fanRPM: nil, fanOverride: fanOverride)
    }

    var description: String {
        if paused { return "糯米监视器 · 已暂停" }
        var parts = ["糯米监视器"]
        if showMemory {
            parts.append("内存 \(memoryText)")
            parts.append("压力\(pressure.caption)")
        }
        parts.append("温度 \(temperature)")
        if let fanOverride, let fanRPM {
            parts.append("风扇\(fanOverride) · \(fanRPM) RPM")
        } else if let fanOverride {
            parts.append("风扇\(fanOverride)")
        } else if let fanRPM {
            parts.append("风扇 \(fanRPM) RPM")
        }
        return parts.joined(separator: " · ")
    }

    private var memoryText: String { used.map { "\($0)%" } ?? "—" }

    @MainActor func image() -> NSImage {
        let width: CGFloat
        if paused {
            width = 48
        } else {
            let memWidth: CGFloat = showMemory ? 58 : 0
            let tempWidth: CGFloat = 48
            let fanWidth: CGFloat = fanRPM != nil ? 56 : 0
            width = memWidth + tempWidth + fanWidth
        }

        let result = NSImage(size: .init(width: width, height: 21), flipped: false) { _ in
            func draw(_ value: String, center: CGFloat, size: CGFloat = 12.5, weight: NSFont.Weight = .semibold) {
                let text = value as NSString
                let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.black, .font: font]
                let bounds = text.size(withAttributes: attrs)
                text.draw(at: .init(x: (center - bounds.width / 2).rounded(), y: (21 - bounds.height) / 2),
                          withAttributes: attrs)
            }
            func drawDivider(at x: CGFloat) {
                NSColor.black.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: 4.5, width: 1, height: 12), xRadius: 0.5, yRadius: 0.5).fill()
            }

            if paused {
                draw("已暂停", center: width / 2, size: 12, weight: .medium)
                return true
            }

            var cursor: CGFloat = 0

            if showMemory {
                let center = NSPoint(x: 9, y: 10.5)
                let track = NSBezierPath(ovalIn: .init(x: 2.2, y: 3.7, width: 13.6, height: 13.6))
                track.lineWidth = 2.1
                NSColor.black.withAlphaComponent(0.24).setStroke()
                track.stroke()
                if let used, used > 0 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: 6.8, startAngle: 90,
                                  endAngle: 90 - CGFloat(used) * 3.6, clockwise: true)
                    arc.lineCapStyle = .round
                    arc.lineWidth = 2.1
                    NSColor.black.setStroke()
                    arc.stroke()
                }
                if pressure != .normal {
                    draw(pressure == .unknown ? "?" : "!", center: center.x, size: 8.5, weight: .black)
                }
                draw(memoryText, center: 35, size: used == 100 ? 11 : 12.5)
                drawDivider(at: 55.5)
                cursor = 58
            }

            // Temperature segment (always visible)
            let thermX = cursor + 6
            if let symbol = NSImage(systemSymbolName: "thermometer.medium", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) {
                let size = symbol.size
                symbol.draw(in: NSRect(x: (thermX - size.width / 2).rounded(),
                                       y: ((21 - size.height) / 2).rounded(),
                                       width: size.width, height: size.height),
                            from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                let outline = NSBezierPath()
                outline.appendArc(withCenter: .init(x: thermX, y: 16), radius: 2, startAngle: 0, endAngle: 180)
                outline.appendArc(withCenter: .init(x: thermX, y: 6.5), radius: 3.5, startAngle: 125, endAngle: 55)
                outline.close()
                outline.lineWidth = 1.4
                NSColor.black.setStroke()
                outline.stroke()
                NSColor.black.setFill()
                NSBezierPath(ovalIn: .init(x: thermX - 1.6, y: 4.9, width: 3.2, height: 3.2)).fill()
                NSBezierPath(roundedRect: .init(x: thermX - 0.65, y: 6, width: 1.3, height: 7),
                             xRadius: 0.65, yRadius: 0.65).fill()
            }
            draw(temperature, center: cursor + 31, size: temperature.count >= 5 ? 11 : 12.5)
            cursor += 48

            // Dynamic fan RPM segment (pops out only when spinning and enabled)
            if let fanRPM {
                drawDivider(at: cursor + 0.5)
                cursor += 2
                let fanX = cursor + 9
                if let symbol = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold)) {
                    let size = symbol.size
                    symbol.draw(in: NSRect(x: (fanX - size.width / 2).rounded(),
                                           y: ((21 - size.height) / 2).rounded(),
                                           width: size.width, height: size.height),
                                from: .zero, operation: .sourceOver, fraction: 1)
                }
                let rpmText = String(fanRPM)
                draw(rpmText, center: cursor + 34, size: rpmText.count >= 4 ? 11.5 : 12.5)
            }

            if fanOverride != nil {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: width - 4.5, y: 15.5, width: 3.2, height: 3.2)).fill()
            }
            return true
        }
        result.isTemplate = true
        return result
    }
}
```

- [ ] **Step 4: 运行 `MenuSamplingTests` 和 `StatusPanelTests` 确认通过**

Run: `swift test --filter "MenuSamplingTests|StatusPanelTests"`
Expected: PASS（全部通过）

---

### Task 2: `FanController` 后台按需转速监听 + `MonitorHost` 菜单栏自定义子菜单

**Files:**
- Modify: `Sources/OatMonitor/FanController.swift:75-150`
- Modify: `Sources/OatMonitor/MonitorHost.swift:12-100, 225-295`
- Test: `Tests/OatMonitorTests/FanControllerTests.swift`

- [ ] **Step 1: 在 `FanControllerTests.swift` 编写失败单测覆盖 `setStatusMonitoring` 与 `activeMaxRPM`**

在 `Tests/OatMonitorTests/FanControllerTests.swift` 末尾新增：

```swift
    @MainActor func testStatusMonitoringReportsActiveMaxRPMAndHidesWhenZero() async throws {
        var rpms = [0, 0]
        var notifications = 0
        let fans = FanController(read: {
            rpms.map { FanReading(rpm: $0, minimum: 2317, maximum: 7826, mode: 0) }
        }, connect: { Channel() })
        fans.onReadingsChange = { notifications += 1 }
        defer { fans.setStatusMonitoring(false); fans.stop() }

        fans.setStatusMonitoring(true)
        try await until { fans.readings.count == 2 }
        XCTAssertNil(fans.activeMaxRPM)
        XCTAssertFalse(fans.fresh) // 后台状态栏采样不得提前解锁手动控制门控
        XCTAssertFalse(fans.canControl)

        rpms = [2317, 3680]
        fans.setVisible(true)
        try await until { fans.activeMaxRPM == 3680 }
        XCTAssertTrue(fans.fresh)
        XCTAssertTrue(fans.canControl)
        XCTAssertGreaterThanOrEqual(notifications, 2)

        // 关闭风扇页但保留状态栏监控时，fresh 重置，读数继续维持
        fans.setVisible(false)
        XCTAssertFalse(fans.fresh)
        XCTAssertEqual(fans.activeMaxRPM, 3680)
    }
```

- [ ] **Step 2: 运行新增测试确认编译失败**

Run: `swift test --filter testStatusMonitoringReportsActiveMaxRPMAndHidesWhenZero`
Expected: FAIL，提示 `FanController` 没有 `onReadingsChange` / `setStatusMonitoring` / `activeMaxRPM`

- [ ] **Step 3: 更新 `FanController.swift` 统一前台 1s 与后台 2s SMC 轮询**

修改 `Sources/OatMonitor/FanController.swift`：

1. 在 `var onModeChange: (() -> Void)?` 下方新增：
```swift
    var onReadingsChange: (() -> Void)?
    var activeMaxRPM: Int? {
        let peak = readings.map(\.rpm).max() ?? 0
        return peak > 0 ? peak : nil
    }
```
2. 在私有状态字段中新增：
```swift
    private var panelVisible = false
    private var statusMonitoring = false
    private var observingFast = false
```
3. 将 `setVisible(_ visible: Bool)` 替换为：
```swift
    func setVisible(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        fresh = false
        syncObserving(restartImmediately: visible)
    }

    func setStatusMonitoring(_ enabled: Bool) {
        guard statusMonitoring != enabled else { return }
        statusMonitoring = enabled
        syncObserving(restartImmediately: false)
    }

    private func syncObserving(restartImmediately: Bool) {
        guard panelVisible || statusMonitoring else {
            observing?.cancel()
            observing = nil
            observingFast = false
            return
        }
        let wantFast = panelVisible
        if observing != nil && !restartImmediately && observingFast == wantFast {
            return
        }
        observing?.cancel()
        observingFast = wantFast
        let cadence: Duration = wantFast ? .seconds(1) : .seconds(2)
        observing = Task { [weak self, read, cadence] in
            while !Task.isCancelled {
                let values = try? await read()
                guard !Task.isCancelled, let self else { return }
                if let values, values.count == 2 {
                    let changed = readings != values
                    if changed { readings = values }
                    if panelVisible && !fresh { fresh = true }
                    if note == Self.unavailable { note = nil }
                    if changed { onReadingsChange?() }
                } else {
                    fresh = false
                    if panelVisible || mode != .system {
                        stop(Self.unavailable)
                    }
                    if !readings.isEmpty {
                        readings = []
                        onReadingsChange?()
                    }
                }
                try? await Task.sleep(for: cadence, tolerance: .milliseconds(50))
            }
        }
    }
```

- [ ] **Step 4: 更新 `MonitorHost.swift` 接入 `StatusBarPreferences`、「菜单栏显示」子菜单与后台风扇监控启停**

修改 `Sources/OatMonitor/MonitorHost.swift`：

1. 将 `private var compact: Bool { ... }` 替换为：
```swift
    private var statusPrefs = StatusBarPreferences.load()
    private var screenAsleep = false
```
2. 在 `applicationDidFinishLaunching` 中：
   - 绑定 `model.fans.onReadingsChange = { [weak self] in self?.updateStatus() }`；
   - 在 `model.start()` 之后调用 `syncFanStatusMonitoring()`。
3. 新增辅助方法并更新休眠/唤醒/状态同步回调：
```swift
    private func syncFanStatusMonitoring() {
        model.fans.setStatusMonitoring(statusPrefs.showFanRPM && !model.paused && !screenAsleep)
    }
```
   - `sleepScreen()` 中设 `screenAsleep = true; syncFanStatusMonitoring()`；
   - `wakeScreen()` 中设 `screenAsleep = false; model.start(); syncFanStatusMonitoring()`；
   - `updateStatus()` 开头先调用 `syncFanStatusMonitoring()`（`setStatusMonitoring` 内部有 `guard statusMonitoring != enabled else { return }` 幂等守卫，从而保证无论是通过菜单、面板按钮、主窗口还是空格快捷键暂停/恢复监测，后台风扇轮询都能第一时间同步启停）；
   - `applicationWillTerminate` 中追加 `model.fans.setStatusMonitoring(false)`。
4. 更新 `updateStatus()`：
```swift
    private func updateStatus() {
        syncFanStatusMonitoring()
        let fanOverride: String?
        switch model.fans.mode {
        case .system: fanOverride = nil
        case .maximum: fanOverride = "最大"
        case .manual:
            let avg = Int(((model.fans.percentages.first ?? 0) + (model.fans.percentages.last ?? 0)) / 2)
            fanOverride = "手动 \(avg)%"
        }
        let fanRPM = statusPrefs.showFanRPM ? model.fans.activeMaxRPM : nil
        let badge = StatusBadge(system: model.system, temperatures: model.thermal.current,
                                paused: model.paused, showMemory: statusPrefs.showMemory,
                                fanRPM: fanRPM, fanOverride: fanOverride)
        guard let button = item?.button, lastBadge != badge else { return }
        lastBadge = badge
        button.image = badge.image()
        button.setAccessibilityLabel(badge.description)
        button.toolTip = badge.description
    }
```
5. 将 `switchCompact()` 替换为两个独立切换方法：
```swift
    @objc private func toggleStatusMemory() {
        statusPrefs.showMemory.toggle()
        statusPrefs.save()
        updateStatus()
    }

    @objc private func toggleStatusFanRPM() {
        statusPrefs.showFanRPM.toggle()
        statusPrefs.save()
        syncFanStatusMonitoring()
        updateStatus()
    }
```
6. 更新 `buildContextMenu()` 中的菜单栏自定义项为子菜单：
```swift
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
        statusBarRoot.submenu = statusSubmenu

        let status = login.status
        let title = status == .requiresApproval ? "登录时启动（需批准）…" : "登录时启动"
        let launch = menu.addItem(withTitle: title, action: #selector(toggleLogin), keyEquivalent: "")
        launch.state = status == .enabled ? .on : .off
        launch.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出糯米监视器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        return menu
    }
```

- [ ] **Step 5: 运行阶段 1 全量单测**

Run: `swift test`
Expected: PASS（阶段 1 全部测试通过）

---

## 阶段 2：风扇滑块滚轮微调与一键切入手动

### Task 3: 在 `FanController` 中实现 `enterManual` 支持从系统/最大模式无缝切入手动

**Files:**
- Modify: `Sources/OatMonitor/FanController.swift:152-214`
- Test: `Tests/OatMonitorTests/FanControllerTests.swift`

- [ ] **Step 1: 在 `FanControllerTests.swift` 编写失败单测覆盖 `enterManual`**

在 `Tests/OatMonitorTests/FanControllerTests.swift` 末尾新增：

```swift
    @MainActor func testEnterManualFromSystemUsesClickedTargetWithoutJumpingTo70() async throws {
        let channel = Channel()
        let fans = FanController(read: { Self.sample() }, connect: { channel })
        fans.setVisible(true)
        defer { fans.setVisible(false); fans.stop() }
        try await until { fans.canControl }

        // 系统模式下联动点击 45%，应直接按 45% 写入而非跳到默认 70%
        fans.enterManual(index: 0, percent: 45, linked: true)
        try await until { fans.mode == .manual && !fans.busy }
        let expected = Int((45.0 * 7826.0 / 100.0).rounded())
        XCTAssertEqual(fans.percentages, [45, 45])
        XCTAssertEqual(channel.targets.last, [expected, expected])
    }

    @MainActor func testEnterManualFromMaximumSwitchesImmediatelyForContinuousDrag() async throws {
        let channel = Channel()
        let fans = FanController(read: { Self.sample() }, connect: { channel })
        fans.setVisible(true)
        defer { fans.setVisible(false); fans.stop() }
        try await until { fans.canControl }

        fans.select(.maximum)
        try await until { fans.mode == .maximum && !fans.busy }

        // 最大模式已有连接：拖动左风扇至 55%（独立模式）时立即切入手动，右风扇保持 100%，且可紧接着继续拖到 50%
        fans.enterManual(index: 0, percent: 55, linked: false)
        XCTAssertEqual(fans.mode, .manual)
        XCTAssertFalse(fans.busy)
        XCTAssertEqual(fans.percentages, [55, 100])

        fans.adjust(0, percent: 50)
        try await until {
            channel.targets.last == [Int((50.0 * 7826.0 / 100.0).rounded()), 7826]
        }
    }
```

- [ ] **Step 2: 运行新增测试确认编译失败**

Run: `swift test --filter "testEnterManualFromSystemUsesClickedTargetWithoutJumpingTo70|testEnterManualFromMaximumSwitchesImmediatelyForContinuousDrag"`
Expected: FAIL，提示 `FanController` 没有 `enterManual` 方法

- [ ] **Step 3: 在 `FanController.swift` 实现 `enterManual(index:percent:linked:)` 并抽取 `connectAndSend()`**

修改 `Sources/OatMonitor/FanController.swift` 的 `select(_:)` 并新增 `enterManual` 与 `connectAndSend()`：

```swift
    func select(_ next: FanMode) {
        guard next != .system else { stop(); return }
        guard canControl, !busy, next != mode else { return }
        note = nil
        busy = true
        if next == .manual && mode == .system {
            percentages = readings.map { min(100, max(70, (Double($0.rpm) * 100 / Double($0.maximum)).rounded(.up))) }
        }
        pending = next
        if link != nil {
            sendLatest()
            return
        }
        connectAndSend()
    }

    func enterManual(index: Int, percent: Double, linked: Bool) {
        guard canControl, !busy, percent.isFinite, readings.count == 2,
              readings.indices.contains(index) else { return }
        if mode == .manual {
            if linked { adjustBoth(percent: percent) } else { adjust(index, percent: percent) }
            return
        }
        note = nil
        var nextTargets = readings.map { reading -> Double in
            if mode == .maximum { return 100 }
            let current = (Double(reading.rpm) * 100 / Double(reading.maximum)).rounded(.up)
            let floor = 100 * Double(reading.minimum) / Double(reading.maximum)
            return min(100, max(floor, current))
        }
        if linked {
            for i in 0..<2 {
                let floor = 100 * Double(readings[i].minimum) / Double(readings[i].maximum)
                nextTargets[i] = min(100, max(floor, percent))
            }
        } else {
            let floor = 100 * Double(readings[index].minimum) / Double(readings[index].maximum)
            nextTargets[index] = min(100, max(floor, percent))
        }
        percentages = nextTargets
        pending = .manual
        if link != nil {
            // Helper is already connected (e.g. Maximum -> Manual): transition
            // optimistically so a continuous slider drag is never interrupted.
            // Assigning `mode` triggers `didSet` -> `onModeChange?()`.
            mode = .manual
            sendLatest()
            return
        }
        busy = true
        onModeChange?()
        connectAndSend()
    }

    private func connectAndSend() {
        let id = UUID()
        session = id
        Task { [weak self, connect] in
            do {
                let channel = try await connect()
                guard let self, self.session == id else { channel.close(); return }
                self.link = channel
                channel.failed = { [weak self] problem in
                    guard self?.session == id else { return }
                    self?.stop(problem)
                }
                self.sendLatest()
            } catch {
                if self?.session == id { self?.stop(error.localizedDescription) }
            }
        }
    }
```

- [ ] **Step 4: 运行 `FanControllerTests` 确认全部通过**

Run: `swift test --filter FanControllerTests`
Expected: PASS

---

### Task 4: 实现 `FanScrollAccumulator`、滑块悬停滚轮微调（1% / `⇧` 5%）与只读进度条直接拖拽切入手动

**Files:**
- Modify: `Sources/OatMonitor/FanView.swift:41-58, 202-423`
- Test: `Tests/OatMonitorTests/FanControllerTests.swift`

- [ ] **Step 1: 在 `FanControllerTests.swift` 编写失败单测覆盖 `FanScrollAccumulator`**

在 `Tests/OatMonitorTests/FanControllerTests.swift` 末尾新增：

```swift
    func testFanScrollAccumulatorHandlesMouseWheelTrackpadShiftAndMomentum() {
        var acc = FanScrollAccumulator(preciseThreshold: 10)

        // 1. 传统有级鼠标滚轮：每格 1%，按住 Shift 为 5%
        XCTAssertEqual(acc.consume(deltaX: 0, deltaY: 1, precise: false, inverted: false, momentum: false, ended: false, shift: false), 1)
        XCTAssertEqual(acc.consume(deltaX: 0, deltaY: -1, precise: false, inverted: false, momentum: false, ended: false, shift: true), -5)

        // 2. 高精度触控板（自然滚动开启）：双指上滑（deltaY < 0）累加满 10pt 进 1%
        XCTAssertEqual(acc.consume(deltaX: 0, deltaY: -4, precise: true, inverted: true, momentum: false, ended: false, shift: false), 0)
        XCTAssertEqual(acc.consume(deltaX: 0, deltaY: -7, precise: true, inverted: true, momentum: false, ended: false, shift: false), 1)

        // 3. 高精度触控板横向沿滑块向右滑动（自然滚动下 deltaX > 0）+ Shift：每 10pt 进 5%
        acc.reset()
        XCTAssertEqual(acc.consume(deltaX: 12, deltaY: 1, precise: true, inverted: true, momentum: false, ended: false, shift: true), 5)

        // 4. 忽略惯性滚动（momentum）并清空缓冲
        XCTAssertEqual(acc.consume(deltaX: 0, deltaY: -25, precise: true, inverted: true, momentum: true, ended: false, shift: false), 0)
        XCTAssertEqual(acc.consume(deltaX: 0, deltaY: -4, precise: true, inverted: true, momentum: false, ended: false, shift: false), 0)
    }
```

- [ ] **Step 2: 运行新增测试确认编译失败**

Run: `swift test --filter testFanScrollAccumulatorHandlesMouseWheelTrackpadShiftAndMomentum`
Expected: FAIL，提示 `cannot find 'FanScrollAccumulator' in scope`

- [ ] **Step 3: 在 `FanView.swift` 实现 `FanScrollAccumulator`、`ScrollWheelCatcher` 并升级 `FanCard` / `FanSlider`**

修改 `Sources/OatMonitor/FanView.swift`（确保顶部包含 `import AppKit`）：

1. 在文件末尾（或 `FanSlider` 上方）新增纯值类型 `FanScrollAccumulator` 与 `ScrollWheelCatcher`：
```swift
struct FanScrollAccumulator {
    let preciseThreshold: CGFloat
    private var buffer: CGFloat = 0

    init(preciseThreshold: CGFloat = 10) {
        self.preciseThreshold = preciseThreshold
    }

    mutating func reset() {
        buffer = 0
    }

    /// Maps both vertical and horizontal wheel/trackpad gestures to integer
    /// percentage steps (1% normally, 5% with Shift), ignoring momentum coasting.
    mutating func consume(deltaX: CGFloat,
                          deltaY: CGFloat,
                          precise: Bool,
                          inverted: Bool,
                          momentum: Bool,
                          ended: Bool,
                          shift: Bool) -> Int {
        if momentum || ended {
            buffer = 0
            return 0
        }
        let stepSize = shift ? 5 : 1
        let useHorizontal = abs(deltaX) > abs(deltaY)
        let signed: CGFloat
        if useHorizontal {
            signed = inverted ? deltaX : -deltaX
        } else {
            signed = inverted ? -deltaY : deltaY
        }
        guard signed != 0 else { return 0 }
        if !precise {
            buffer = 0
            return signed > 0 ? stepSize : -stepSize
        }
        buffer += signed
        let units = Int((buffer / preciseThreshold).rounded(.towardZero))
        guard units != 0 else { return 0 }
        buffer -= CGFloat(units) * preciseThreshold
        return units * stepSize
    }
}

private struct ScrollWheelCatcher: NSViewRepresentable {
    let active: Bool
    let onStep: (Int) -> Void

    @MainActor
    final class Coordinator {
        weak var view: NSView?
        var active = false
        var onStep: (Int) -> Void = { _ in }
        var accumulator = FanScrollAccumulator()
        nonisolated(unsafe) private var monitor: Any?

        func sync() {
            if active && monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, self.active, let view = self.view,
                          event.window === view.window else { return event }
                    let local = view.convert(event.locationInWindow, from: nil)
                    guard view.bounds.contains(local) else { return event }
                    let delta = self.accumulator.consume(
                        deltaX: event.scrollingDeltaX,
                        deltaY: event.scrollingDeltaY,
                        precise: event.hasPreciseScrollingDeltas,
                        inverted: event.isDirectionInvertedFromDevice,
                        momentum: !event.momentumPhase.isEmpty,
                        ended: event.phase == .ended || event.phase == .cancelled,
                        shift: event.modifierFlags.contains(.shift)
                    )
                    if delta != 0 {
                        self.onStep(delta)
                    }
                    return nil
                }
            } else if !active, let token = monitor {
                NSEvent.removeMonitor(token)
                monitor = nil
                accumulator.reset()
            }
        }

        deinit {
            if let token = monitor { NSEvent.removeMonitor(token) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.active = active
        context.coordinator.onStep = onStep
        context.coordinator.sync()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.view = nsView
        context.coordinator.active = active
        context.coordinator.onStep = onStep
        context.coordinator.sync()
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.active = false
        coordinator.sync()
    }
}
```

2. 在 `FanView.body` 的 `ForEach(0..<2, id: \.self)` 中传入 `canActivateManual` 和 `activateManual`：
```swift
            ForEach(0..<2, id: \.self) { i in
                let reading = fans.readings.indices.contains(i) ? fans.readings[i] : nil
                let ready = fans.canControl && !fans.busy && reading != nil
                FanCard(title: i == 0 ? "左风扇" : "右风扇",
                        reading: reading, mode: fans.mode, target: fans.percentages[i],
                        enabled: ready && fans.mode == .manual,
                        canActivateManual: ready && fans.mode != .manual,
                        adjust: { next in
                            if linked {
                                fans.adjustBoth(percent: next)
                            } else {
                                fans.adjust(i, percent: next)
                            }
                        },
                        activateManual: { next in
                            fans.enterManual(index: i, percent: next, linked: linked)
                        })
            }
```

3. 更新 `FanCard` 参数并透传给 `FanSlider`：
```swift
private struct FanCard: View {
    let title: String
    let reading: FanReading?
    let mode: FanMode
    let target: Double
    let enabled: Bool
    let canActivateManual: Bool
    let adjust: (Double) -> Void
    let activateManual: (Double) -> Void
```
   在 `FanCard.body` 调用：
```swift
                FanSlider(title: title, value: percent, minimum: minimum,
                          enabled: enabled, canActivateManual: canActivateManual,
                          isDragging: $isDragging, adjust: adjust, activateManual: activateManual)
```

4. 升级 `FanSlider`：统一外层 `DragGesture`（保证「最大 → 手动」中不断手），接入 `ScrollWheelCatcher` 与悬停态视觉反馈：
```swift
private struct FanSlider: View {
    let title: String
    let value: Double
    let minimum: Double
    let enabled: Bool
    let canActivateManual: Bool
    @Binding var isDragging: Bool
    let adjust: (Double) -> Void
    let activateManual: (Double) -> Void

    @State private var grabOffset: CGFloat?
    @State private var lastDetent: Int?
    @State private var hovered = false
    @State private var didRequestManual = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func set(_ input: Double, withHaptics: Bool = false) {
        guard enabled, input.isFinite else { return }
        let next = min(100, max(minimum, input.rounded()))
        if next != value {
            if withHaptics { fireDetentIfNeeded(next) }
            adjust(next)
        }
    }

    private func fireDetentIfNeeded(_ next: Double) {
        let floorStep = Int(minimum.rounded(.up))
        let rounded = Int(next.rounded())
        let detent: Int? = if rounded == floorStep || rounded == 100 {
            rounded
        } else if rounded.isMultiple(of: 10) {
            rounded
        } else {
            nil
        }
        if let detent, detent != lastDetent {
            lastDetent = detent
            Haptics.align()
        } else if detent == nil {
            lastDetent = nil
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let clamped = min(1, max(0, value / 100))
            let minFraction = min(1, max(0, minimum / 100))
            let travel = max(1, width - 22)
            let position = travel * clamped
            let floorX = 11 + travel * minFraction

            ZStack(alignment: .leading) {
                if enabled {
                    Capsule()
                        .fill(Palette.rail)
                        .overlay { Capsule().strokeBorder(hovered ? Palette.rose.opacity(0.45) : Palette.border, lineWidth: 1) }
                        .frame(height: 22)
                    if minFraction > 0.04 && minFraction < 0.95 {
                        Rectangle()
                            .fill(Palette.muted.opacity(0.28))
                            .frame(width: 1.5, height: 10)
                            .offset(x: floorX)
                            .allowsHitTesting(false)
                    }
                    Capsule()
                        .fill(Palette.memoryGradient)
                        .frame(width: max(20, position + 21), height: 20)
                        .padding(.leading, 1)
                    Circle()
                        .fill(LinearGradient(colors: [.white, Color(0xEFF3FA)], startPoint: .top, endPoint: .bottom))
                        .overlay { Circle().strokeBorder(.black.opacity(0.10), lineWidth: 0.7) }
                        .shadow(color: .black.opacity(isDragging ? 0.28 : 0.18),
                                radius: isDragging ? 3 : 1.5, y: isDragging ? 1.5 : 1)
                        .frame(width: 22, height: 22)
                        .scaleEffect(isDragging ? 1.12 : (hovered ? 1.05 : 1))
                        .offset(x: position)
                        .animation(reduceMotion ? nil : Motion.micro, value: isDragging)
                        .animation(reduceMotion ? nil : Motion.micro, value: hovered)
                } else {
                    // System / Maximum telemetry gauge; clickable/draggable to enter Manual directly.
                    Capsule()
                        .fill(Palette.rail)
                        .overlay {
                            Capsule().strokeBorder(
                                (canActivateManual && hovered) ? Palette.rose.opacity(0.55) : Palette.border,
                                lineWidth: (canActivateManual && hovered) ? 1.2 : 0.9
                            )
                        }
                        .frame(height: (canActivateManual && hovered) ? 14 : 12)
                    if clamped > 0.005 {
                        Capsule()
                            .fill(Palette.memoryGradient)
                            .frame(width: max(12, width * clamped), height: (canActivateManual && hovered) ? 14 : 12)
                            .animation(reduceMotion ? nil : Motion.bar, value: clamped)
                    }
                    HStack(spacing: 0) {
                        ForEach(1..<4, id: \.self) { _ in
                            Spacer()
                            Rectangle()
                                .fill(Palette.paper.opacity(0.45))
                                .frame(width: 1, height: 6)
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(height: 36)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : Motion.micro, value: hovered)
            .background {
                ScrollWheelCatcher(active: enabled && hovered) { delta in
                    set(value.rounded() + Double(delta), withHaptics: true)
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if enabled {
                        if !isDragging { isDragging = true }
                        let delta = drag.startLocation.x - position - 11
                        let offset = grabOffset ?? (abs(delta) <= 11 ? delta : 0)
                        if grabOffset == nil { grabOffset = offset }
                        set(100 * (drag.location.x - offset - 11) / travel, withHaptics: true)
                    } else if canActivateManual && !didRequestManual {
                        didRequestManual = true
                        isDragging = true
                        grabOffset = 0
                        Haptics.tap()
                        let raw = (100 * (drag.location.x - 11) / travel).rounded()
                        activateManual(min(100, max(minimum, raw)))
                    }
                }
                .onEnded { _ in
                    grabOffset = nil
                    isDragging = false
                    didRequestManual = false
                    lastDetent = nil
                })
            .onHover { hovered = $0 }
            .onChange(of: enabled) { _, active in
                if !active {
                    grabOffset = nil
                    isDragging = false
                    didRequestManual = false
                }
            }
        }
        .frame(height: 36)
        .focusable(enabled)
        .onKeyPress(.leftArrow) { set(value - 1, withHaptics: true); return .handled }
        .onKeyPress(.rightArrow) { set(value + 1, withHaptics: true); return .handled }
        .help(enabled ? "拖动或滚动微调转速（1% 步进，按住 ⇧ 为 5%）"
                      : (canActivateManual ? "点击或拖动直接切入手动调速" : title + "当前转速"))
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { set($0) }), in: 0...100, step: 1) {
                Text(title + "转速")
            }
            .accessibilityValue(String(format: "%.0f%%", value))
        }
        .disabled(!enabled && !canActivateManual)
    }
}
```

- [ ] **Step 4: 运行阶段 2 全量单测**

Run: `swift test`
Expected: PASS（阶段 2 全部测试通过）

---

## 阶段 3：≥ 80°C 高温系统通知联动与总验证

### Task 5: 新建 `ThermalAlert.swift`（高温迟滞状态机 + `UNUserNotificationCenter` 封装）

**Files:**
- Create: `Sources/OatMonitor/ThermalAlert.swift`
- Test: `Tests/OatMonitorTests/ThermalAlertTests.swift`

- [ ] **Step 1: 新建 `Tests/OatMonitorTests/ThermalAlertTests.swift` 编写失败单测**

创建 `Tests/OatMonitorTests/ThermalAlertTests.swift`：

```swift
import FanCore
import XCTest
@testable import OatMonitor

final class ThermalAlertTests: XCTestCase {
    func testTriggersAfterThreeConsecutiveSamplesAtOrAbove80InSystemMode() {
        var monitor = ThermalAlertMonitor(threshold: 80, resetThreshold: 75, requiredStreak: 3, cooldown: 300)

        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 80.2, gpu: 65), fanMode: .system, paused: false, fansPanelOpen: false, now: 1), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 81.0, gpu: 66), fanMode: .system, paused: false, fansPanelOpen: false, now: 2), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 82.4, gpu: 70), fanMode: .system, paused: false, fansPanelOpen: false, now: 3),
                       .notify(source: "CPU", temperature: 82.4))

        // 持续高温期不得重复弹窗
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 85.0, gpu: 72), fanMode: .system, paused: false, fansPanelOpen: false, now: 4), .none)
    }

    func testBriefSpikeBelowRequiredStreakDoesNotTrigger() {
        var monitor = ThermalAlertMonitor(threshold: 80, resetThreshold: 75, requiredStreak: 3, cooldown: 300)

        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 81, gpu: 60), fanMode: .system, paused: false, fansPanelOpen: false, now: 1), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 82, gpu: 60), fanMode: .system, paused: false, fansPanelOpen: false, now: 2), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 79.4, gpu: 60), fanMode: .system, paused: false, fansPanelOpen: false, now: 3), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 81, gpu: 60), fanMode: .system, paused: false, fansPanelOpen: false, now: 4), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 82, gpu: 60), fanMode: .system, paused: false, fansPanelOpen: false, now: 5), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 83, gpu: 60), fanMode: .system, paused: false, fansPanelOpen: false, now: 6),
                       .notify(source: "CPU", temperature: 83))
    }

    func testHysteresisCooldownAndClearOnCooldownOrFanOverride() {
        var monitor = ThermalAlertMonitor(threshold: 80, resetThreshold: 75, requiredStreak: 2, cooldown: 300)

        _ = monitor.evaluate(temperatures: .init(cpu: 70, gpu: 81), fanMode: .system, paused: false, fansPanelOpen: false, now: 10)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 70, gpu: 82), fanMode: .system, paused: false, fansPanelOpen: false, now: 11),
                       .notify(source: "GPU", temperature: 82))

        // 落在 75~80 迟滞带内不撤回也不重发
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 70, gpu: 77), fanMode: .system, paused: false, fansPanelOpen: false, now: 12), .none)

        // 回落到 < 75°C 时撤回通知
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 68, gpu: 74.5), fanMode: .system, paused: false, fansPanelOpen: false, now: 13), .clear)

        // 冷却期（300s）内再次升温到 85°C 不应轰炸
        _ = monitor.evaluate(temperatures: .init(cpu: 85, gpu: 86), fanMode: .system, paused: false, fansPanelOpen: false, now: 100)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 85, gpu: 86), fanMode: .system, paused: false, fansPanelOpen: false, now: 101), .none)

        // 冷却期结束后再次连续达标可再次提醒，两者均超 80°C 时报告双芯片与较高温度
        _ = monitor.evaluate(temperatures: .init(cpu: 84, gpu: 86.5), fanMode: .system, paused: false, fansPanelOpen: false, now: 312)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 84, gpu: 86.5), fanMode: .system, paused: false, fansPanelOpen: false, now: 313),
                       .notify(source: "CPU 与 GPU", temperature: 86.5))

        // 用户切入手动/最大控制后立即撤回旧通知
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 85, gpu: 85), fanMode: .manual, paused: false, fansPanelOpen: true, now: 314), .clear)
    }

    func testDoesNotNotifyWhenPausedNonSystemOrFansPanelAlreadyOpen() {
        var monitor = ThermalAlertMonitor(threshold: 80, resetThreshold: 75, requiredStreak: 1, cooldown: 300)

        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 85, gpu: 80), fanMode: .manual, paused: false, fansPanelOpen: false, now: 1), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 85, gpu: 80), fanMode: .maximum, paused: false, fansPanelOpen: false, now: 2), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 85, gpu: 80), fanMode: .system, paused: true, fansPanelOpen: false, now: 3), .none)
        XCTAssertEqual(monitor.evaluate(temperatures: .init(cpu: 85, gpu: 80), fanMode: .system, paused: false, fansPanelOpen: true, now: 4), .none)
    }
}
```

- [ ] **Step 2: 运行测试确认编译失败**

Run: `swift test --filter ThermalAlertTests`
Expected: FAIL，提示 `cannot find 'ThermalAlertMonitor' in scope`

- [ ] **Step 3: 创建 `Sources/OatMonitor/ThermalAlert.swift`**

创建 `Sources/OatMonitor/ThermalAlert.swift`：

```swift
import AppKit
import Foundation
import UserNotifications

enum ThermalAlertEvent: Equatable {
    case none
    case notify(source: String, temperature: Double)
    case clear
}

/// Hysteresis + streak + cooldown thermal alert evaluator, modeled after
/// Stats's consecutive notification guard with added reset band and cooldown.
struct ThermalAlertMonitor {
    let threshold: Double
    let resetThreshold: Double
    let requiredStreak: Int
    let cooldown: TimeInterval

    private var streak = 0
    private var isActive = false
    private var lastNotifiedAt: TimeInterval?

    init(threshold: Double = 80,
         resetThreshold: Double = 75,
         requiredStreak: Int = 3,
         cooldown: TimeInterval = 300) {
        self.threshold = threshold
        self.resetThreshold = resetThreshold
        self.requiredStreak = max(1, requiredStreak)
        self.cooldown = cooldown
    }

    mutating func resetTransientState() {
        streak = 0
    }

    mutating func evaluate(temperatures: Temperatures,
                           fanMode: FanMode,
                           paused: Bool,
                           fansPanelOpen: Bool,
                           now: TimeInterval) -> ThermalAlertEvent {
        if paused {
            streak = 0
            return .none
        }
        if fanMode != .system {
            streak = 0
            if isActive {
                isActive = false
                return .clear
            }
            return .none
        }

        let cpu = temperatures.cpu.flatMap { $0.isFinite ? $0 : nil }
        let gpu = temperatures.gpu.flatMap { $0.isFinite ? $0 : nil }
        guard let hotter = [cpu, gpu].compactMap({ $0 }).max() else {
            streak = 0
            return .none
        }

        if hotter < resetThreshold {
            streak = 0
            if isActive {
                isActive = false
                return .clear
            }
            return .none
        }

        guard hotter >= threshold else {
            streak = 0
            return .none
        }

        if fansPanelOpen {
            streak = 0
            return .none
        }

        if isActive {
            return .none
        }

        if let lastNotifiedAt, now - lastNotifiedAt < cooldown {
            streak = 0
            return .none
        }

        streak += 1
        guard streak >= requiredStreak else { return .none }
        streak = 0
        isActive = true
        lastNotifiedAt = now

        let cpuHot = (cpu ?? -.infinity) >= threshold
        let gpuHot = (gpu ?? -.infinity) >= threshold
        let source: String = switch (cpuHot, gpuHot) {
        case (true, true): "CPU 与 GPU"
        case (true, false): "CPU"
        default: "GPU"
        }
        return .notify(source: source, temperature: hotter)
    }
}

@MainActor
protocol ThermalNotifier: AnyObject {
    var onOpenFans: (() -> Void)? { get set }
    func prepare()
    func post(source: String, temperature: Double)
    func clear()
}

@MainActor
final class SystemThermalNotifier: NSObject, ThermalNotifier, UNUserNotificationCenterDelegate {
    private static let notificationID = "local.nuomi.OatMonitor.thermalHigh"
    private static let categoryID = "local.nuomi.OatMonitor.thermal"
    private static let openFansActionID = "local.nuomi.OatMonitor.openFans"

    var onOpenFans: (() -> Void)?

    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func prepare() {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let openAction = UNNotificationAction(
            identifier: Self.openFansActionID,
            title: "调节风扇",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func post(source: String, temperature: Double) {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = "温度已超过 80°C"
        content.body = String(format: "%@ 当前 %.1f°C（系统温控），点击前往风扇调节降温。", source, temperature)
        content.sound = .default
        content.categoryIdentifier = Self.categoryID

        let request = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil)
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                center.add(request) { _ in }
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { center.add(request) { _ in } }
                }
            default:
                break
            }
        }
    }

    func clear() {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let shouldOpen = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            || response.actionIdentifier == Self.openFansActionID
        if shouldOpen {
            Task { @MainActor [weak self] in
                self?.onOpenFans?()
            }
        }
        completionHandler()
    }
}
```

- [ ] **Step 4: 运行 `ThermalAlertTests` 确认全部通过**

Run: `swift test --filter ThermalAlertTests`
Expected: PASS

---

### Task 6: 在 `MonitorHost` 和 `MenuPanel` 接入高温通知联动、点击直达风扇页与总构建验证

**Files:**
- Modify: `Sources/OatMonitor/MonitorHost.swift:12-160, 225-305`
- Modify: `Sources/OatMonitor/MenuPanel.swift:63-71`
- Test: `Tests/OatMonitorTests/ThermalAlertTests.swift`

- [ ] **Step 1: 更新 `MenuPanel.swift` 确保外部切到风扇页时清理子状态**

将 `Sources/OatMonitor/MenuPanel.swift` 第 68 行：
```swift
        .onChange(of: showsFans) { _, value in model.panelVisibilityChanged(!value) }
```
更新为：
```swift
        .onChange(of: showsFans) { _, value in
            if value {
                confirmQuit = false
                selection = nil
            }
            model.panelVisibilityChanged(!value)
        }
```

- [ ] **Step 2: 在 `MonitorHost.swift` 接入高温监测、`openFansPanel()` 与「高温提醒（≥80°C）」开关**

修改 `Sources/OatMonitor/MonitorHost.swift`：

1. 在 `MonitorHost` 中新增属性：
```swift
    private static let thermalAlertKey = "thermalAlertEnabled"
    private var thermalAlertEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.thermalAlertKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: Self.thermalAlertKey)
    }
    private var thermalAlert = ThermalAlertMonitor()
    private let thermalNotifier: ThermalNotifier = SystemThermalNotifier()
```
2. 在 `applicationDidFinishLaunching` 中：
   - 注册通知回调并准备通知中心（必须在 `model.start()` 之前）：
```swift
        thermalNotifier.onOpenFans = { [weak self] in self?.openFansPanel() }
        thermalNotifier.prepare()
```
   - 更新温度采样与风扇模式变更回调：
```swift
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
```
3. 在 `applicationWillTerminate` 中追加 `thermalNotifier.clear()`；在 `sleepScreen()` 中追加 `thermalAlert.resetTransientState()`。
4. 抽取 `presentPanel(at click: NSPoint? = nil)` 并实现 `openFansPanel()`：
```swift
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
5. 新增 `evaluateThermalAlert(_:)` 与开关方法 `toggleThermalAlert()`：
```swift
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
```
6. 在 `buildContextMenu()` 的「菜单栏显示」子菜单下方新增「高温提醒（≥80°C）」勾选项：
```swift
        let thermalItem = menu.addItem(withTitle: "高温提醒（≥80°C）", action: #selector(toggleThermalAlert), keyEquivalent: "")
        thermalItem.state = thermalAlertEnabled ? .on : .off
        thermalItem.target = self
```

- [ ] **Step 3: 运行全量单测与 Release 打包构建**

Run:
```bash
swift test && ./build.sh
```
Expected:
- `swift test` 全部测试通过（0 failures，包含 `StatusPanelTests`、`MenuSamplingTests`、`FanControllerTests`、`ThermalAlertTests` 等全部用例）
- `./build.sh` 成功编译、打包、ad-hoc 签名并校验通过 `dist/糯米监视器.app`

---

## 真机手测验收清单（执行完 3 个阶段后由用户确认）

- [ ] **菜单栏动态风扇转速**：空闲 0 RPM 时菜单栏不显示风扇区；给机器加压或手动拉高风扇后，菜单栏自动平滑弹出 `🌀 转速`（50 RPM 防抖）；回到 0 RPM 静音待机后自动收起恢复紧凑宽度。
- [ ] **菜单栏自定义显示**：右键菜单栏图标或点面板右上角 `…` →「菜单栏显示」：温度（常驻）始终勾住不可关；可自由切换「内存百分比」与「运转时显示风扇转速」，4 种组合即时生效且重启后记住偏好。
- [ ] **滚轮/触控板微调**：在风扇「手动」模式下，鼠标悬停在滑块上滚动滚轮或双指轻滑触控板，按 1% 步进微调；按住 `⇧` 滚动按 5% 步进；触控板松手惯性不冲过头；双扇联动/独立调节均同步生效。
- [ ] **一键切入手动**：在「系统」模式下点击只读进度条某个位置，直接按点击位置切入手动（不跳 70%）；在「最大」模式下按住只读进度条直接往左拖，不断手连续平滑拖到目标转速。
- [ ] **高温系统通知联动**：在「系统设置 → 通知」允许糯米监视器横幅通知后，当系统模式下 CPU 或 GPU 连续 3 秒 ≥ 80°C 时，屏幕右上角弹出「温度已超过 80°C」系统消息；点击消息本体或「调节风扇」按钮后，面板自动弹出并直达风扇调节页；切为手动/最大或温度回落到 75°C 以下后通知自动撤回且 5 分钟内不重复打扰。
