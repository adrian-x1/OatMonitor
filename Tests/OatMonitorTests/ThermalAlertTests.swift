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
