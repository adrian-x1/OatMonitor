import AppKit
import XCTest
@testable import OatMonitor

final class StatusPanelTests: XCTestCase {
    private let size = NSSize(width: 368, height: 532)
    private let primary = PanelPlacement(screen: .init(x: 0, y: 0, width: 1920, height: 1080),
                                         visible: .init(x: 0, y: 0, width: 1920, height: 1050))
    private let original = NSRect(x: 1025, y: 1050, width: 121, height: 30)

    func testExpandedPanelKeepsMenuBarGapEvenOnShortScreen() {
        for height: CGFloat in [532, 712, 1200] {
            let frame = primary.frame(for: .init(width: 368, height: height), button: original, click: .init(x: 1052, y: 1070))
            XCTAssertEqual(frame.maxY, 1045)
            XCTAssertGreaterThanOrEqual(frame.minY, 3)
        }
    }

    func testOriginalButtonAndOverflowMenu() {
        let anchor = primary.frame(for: size, button: original, click: .init(x: 1052, y: 1070))
        XCTAssertEqual(anchor.midX, original.midX, accuracy: 0.5)
        XCTAssertEqual(anchor.maxY, 1045)
        let overflow = primary.frame(for: size, button: original, click: .init(x: 760, y: 1020))
        XCTAssertEqual(overflow.midX, 760)
        XCTAssertEqual(overflow.maxY, anchor.maxY)
    }

    func testStaleStatusWindowDoesNotPullPanelToExternalScreen() {
        let laptop = PanelPlacement(screen: .init(x: 1920, y: 0, width: 1512, height: 982),
                                    visible: .init(x: 1920, y: 0, width: 1512, height: 950))
        let panel = laptop.frame(for: size, button: original, click: .init(x: 2900, y: 970))
        XCTAssertEqual(panel.midX, 2900)
        XCTAssertEqual(panel.maxY, 945)
        XCTAssertTrue(laptop.visible.contains(panel))
    }

    func testFitsDisplaysWithNegativeOriginsAndAutoHiddenMenuBar() {
        let left = PanelPlacement(screen: .init(x: -1600, y: -200, width: 1600, height: 900),
                                  visible: .init(x: -1540, y: -200, width: 1540, height: 900))
        for x: CGFloat in [-1599, -1] {
            let panel = left.frame(for: size, button: original, click: .init(x: x, y: 680))
            XCTAssertTrue(left.visible.contains(panel))
            XCTAssertEqual(panel.maxY, 665)
        }
    }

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

    func testStatusBadgeReflectsFanOverrideInDescriptionAndEquality() {
        let normal = StatusBadge(system: nil, temperatures: .init(cpu: 60, gpu: 55), compact: false)
        let manual = StatusBadge(system: nil, temperatures: .init(cpu: 60, gpu: 55), compact: false, fanOverride: "手动 65%")
        XCTAssertNotEqual(normal, manual)
        XCTAssertFalse(normal.description.contains("风扇"))
        XCTAssertTrue(manual.description.contains("风扇手动 65%"))
    }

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

    func testPanelShortcutMatchesExpectedKeysAndIgnoresUnexpectedModifiers() {
        XCTAssertEqual(PanelShortcut.match(keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifiers: []), .escape)
        XCTAssertEqual(PanelShortcut.match(keyCode: 18, charactersIgnoringModifiers: "1", modifiers: []), .memory)
        XCTAssertEqual(PanelShortcut.match(keyCode: 19, charactersIgnoringModifiers: "2", modifiers: []), .cpu)
        XCTAssertEqual(PanelShortcut.match(keyCode: 20, charactersIgnoringModifiers: "3", modifiers: []), .gpu)
        XCTAssertEqual(PanelShortcut.match(keyCode: 11, charactersIgnoringModifiers: "B", modifiers: []), .power)
        XCTAssertNil(PanelShortcut.match(keyCode: 11, charactersIgnoringModifiers: "b", modifiers: .command))
        XCTAssertEqual(PanelShortcut.match(keyCode: 3, charactersIgnoringModifiers: "F", modifiers: []), .fans)
        XCTAssertEqual(PanelShortcut.match(keyCode: 40, charactersIgnoringModifiers: "k", modifiers: []), .keyboardClean)
        XCTAssertEqual(PanelShortcut.match(keyCode: 0, charactersIgnoringModifiers: "A", modifiers: []), .keepAwake)
        XCTAssertNil(PanelShortcut.match(keyCode: 40, charactersIgnoringModifiers: "k", modifiers: [.command]))
        XCTAssertNil(PanelShortcut.match(keyCode: 0, charactersIgnoringModifiers: "a", modifiers: [.command]))
        XCTAssertEqual(PanelShortcut.match(keyCode: 9, charactersIgnoringModifiers: "v", modifiers: []), .toggleChart)
        XCTAssertEqual(PanelShortcut.match(keyCode: 17, charactersIgnoringModifiers: "t", modifiers: []), .toggleTheme)
        XCTAssertNil(PanelShortcut.match(keyCode: 49, charactersIgnoringModifiers: " ", modifiers: []))
        XCTAssertEqual(PanelShortcut.match(keyCode: 13, charactersIgnoringModifiers: "w", modifiers: [.command]), .closeWindow)
        XCTAssertEqual(PanelShortcut.match(keyCode: 12, charactersIgnoringModifiers: "q", modifiers: [.command]), .quitApp)

        // 方向键和带额外修饰键的输入不得误拦截
        XCTAssertNil(PanelShortcut.match(keyCode: 123, charactersIgnoringModifiers: nil, modifiers: []))
        XCTAssertNil(PanelShortcut.match(keyCode: 3, charactersIgnoringModifiers: "f", modifiers: [.command]))
        XCTAssertNil(PanelShortcut.match(keyCode: 18, charactersIgnoringModifiers: "1", modifiers: [.option]))
        XCTAssertNil(PanelShortcut.match(keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifiers: [.command]))
    }
}
