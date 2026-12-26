import FanCore
import XCTest
@testable import OatMonitor

final class FanControllerTests: XCTestCase {
    @MainActor private final class Channel: FanLink {
        var failed: ((String) -> Void)?
        var targets: [[Int]] = []
        var closes = 0
        var hold = false
        var complete: (() -> Void)?
        func set(left: Int, right: Int, accepted: @escaping () -> Void) {
            targets.append([left, right])
            if hold { complete = accepted } else { accepted() }
        }
        func renew() {}
        func close() { closes += 1 }
    }

    private static func sample(mode: Int = 0) -> [FanReading] {
        [0, 3456].map { FanReading(rpm: $0, minimum: 2317, maximum: 7826, mode: mode) }
    }

    @MainActor private func until(_ test: () -> Bool) async throws {
        for _ in 0..<100 where !test() { try await Task.sleep(for: .milliseconds(15)) }
        XCTAssertTrue(test())
    }

    @MainActor func testModesShareConnectionAndSlidersCoalesce() async throws {
        let channel = Channel()
        var starts = 0
        let fans = FanController(read: { Self.sample() }, connect: { starts += 1; return channel })
        fans.setVisible(true)
        defer { fans.setVisible(false); fans.stop() }
        try await until { fans.canControl }
        fans.select(.system)
        XCTAssertEqual(starts, 0)
        fans.select(.maximum)
        try await until { fans.mode == .maximum }
        XCTAssertEqual(channel.targets, [[7826, 7826]])
        fans.select(.manual)
        try await until { fans.mode == .manual }
        XCTAssertEqual(starts, 1)
        for i in 0...100 { fans.adjust(0, percent: Double(i)) }
        fans.adjust(1, percent: -2)
        fans.adjust(1, percent: .nan)
        fans.adjust(2, percent: 33)
        try await until { channel.targets.last == [7826, 2317] }
        XCTAssertEqual(channel.targets.count, 3)
        fans.setVisible(false)
        XCTAssertEqual(channel.closes, 0)
        fans.select(.system)
        XCTAssertEqual(channel.closes, 1)
        XCTAssertEqual(fans.mode, .system)
    }

    @MainActor func testNoAutomaticTakeoverOfAnotherUtility() async throws {
        let fans = FanController(read: { Self.sample(mode: 1) }, connect: { XCTFail("No permission request"); return Channel() })
        fans.setVisible(true)
        defer { fans.setVisible(false) }
        try await until { fans.readings.count == 2 }
        XCTAssertFalse(fans.canControl)
        fans.select(.maximum)
        XCTAssertEqual(fans.mode, .system)
        XCTAssertNotNil(fans.statusText)
    }

    @MainActor func testReleaseDuringAuthorizationPreventsLaterWrite() async throws {
        let channel = Channel()
        let fans = FanController(read: { Self.sample() }, connect: {
            try await Task.sleep(for: .milliseconds(80))
            return channel
        })
        fans.setVisible(true)
        defer { fans.setVisible(false) }
        try await until { fans.canControl }
        fans.select(.manual)
        XCTAssertTrue(fans.busy)
        fans.select(.system)
        try await until { channel.closes == 1 }
        XCTAssertEqual(fans.mode, .system)
        XCTAssertTrue(channel.targets.isEmpty)
    }

    @MainActor func testLateReplyCannotReenableControl() async throws {
        let channel = Channel()
        channel.hold = true
        let fans = FanController(read: { Self.sample() }, connect: { channel })
        fans.setVisible(true)
        defer { fans.setVisible(false) }
        try await until { fans.canControl }
        fans.select(.manual)
        try await until { channel.complete != nil }
        var failures: [String] = []
        fans.onFailure = { failures.append($0) }
        channel.failed?("已断开")
        channel.failed?("重复的断开事件")
        channel.complete?()
        XCTAssertEqual(channel.closes, 1)
        XCTAssertEqual(fans.mode, .system)
        XCTAssertFalse(fans.busy)
        XCTAssertNil(fans.statusText)
        XCTAssertEqual(failures, ["已断开"])
    }

    @MainActor func testCancelledAuthorizationReportsOnceWithoutPersistentMessage() async throws {
        let fans = FanController(read: { Self.sample() }, connect: { throw FanInstaller.Failure.denied })
        var failures: [String] = []
        fans.onFailure = { failures.append($0) }
        fans.setVisible(true)
        defer { fans.setVisible(false); fans.stop() }
        try await until { fans.canControl }
        fans.select(.maximum)
        try await until { !fans.busy }
        XCTAssertEqual(failures, ["授权已取消"])
        XCTAssertEqual(fans.mode, .system)
        XCTAssertNil(fans.statusText)
    }

    @MainActor func testMissingReadingsOnlyReportWhenEndingActiveControl() async throws {
        var available = false
        var reads = 0
        let fans = FanController(read: {
            reads += 1
            return available ? Self.sample() : []
        }, connect: { Channel() })
        var failures: [String] = []
        fans.onFailure = { failures.append($0) }
        defer { fans.setVisible(false); fans.stop() }
        func refresh() async throws {
            let before = reads
            fans.setVisible(false)
            fans.setVisible(true)
            try await until { reads > before }
        }
        try await refresh()
        XCTAssertTrue(failures.isEmpty)
        available = true
        try await refresh()
        fans.select(.manual)
        try await until { fans.mode == .manual }
        available = false
        try await refresh()
        try await refresh()
        XCTAssertEqual(fans.mode, .system)
        XCTAssertEqual(failures, ["暂时无法读取两只风扇"])
        XCTAssertNil(fans.statusText)
    }

    @MainActor func testAdjustBothUpdatesLeftAndRightInOneRequest() async throws {
        let channel = Channel()
        let fans = FanController(read: { Self.sample() }, connect: { channel })
        fans.setVisible(true)
        defer { fans.setVisible(false); fans.stop() }
        try await until { fans.canControl }
        fans.select(.manual)
        try await until { fans.mode == .manual }
        fans.adjustBoth(percent: 65)
        try await until { channel.targets.count == 2 }
        let expected = Int((65.0 * 7826.0 / 100.0).rounded())
        XCTAssertEqual(channel.targets.last, [expected, expected])
        fans.adjustBoth(percent: 10)
        try await until { channel.targets.count == 3 }
        XCTAssertEqual(channel.targets.last, [2317, 2317])
    }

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

        // 若新鲜读数失败，必须清空旧读数并禁用控制
        delayRead = false
        shouldFail = true
        fans.setVisible(false)
        fans.setVisible(true)
        try await until { fans.readings.isEmpty }
        XCTAssertFalse(fans.canControl)
        XCTAssertFalse(fans.showsControlAvailable)
    }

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

    @MainActor func testInvalidZeroOrInvertedMaxRPMDisablesControlWithoutDivisionByZero() async throws {
        let invalid = [
            FanReading(rpm: 0, minimum: 0, maximum: 0, mode: 0),
            FanReading(rpm: 2400, minimum: 5000, maximum: 3000, mode: 0)
        ]
        let fans = FanController(read: { invalid }, connect: {
            XCTFail("Invalid fan bounds must never trigger helper connection")
            return Channel()
        })
        fans.setVisible(true)
        defer { fans.setVisible(false); fans.stop() }
        try await until { fans.readings.count == 2 }

        XCTAssertFalse(fans.showsControlAvailable)
        XCTAssertFalse(fans.canControl)
        fans.select(.manual)
        fans.enterManual(index: 0, percent: 50, linked: true)
        fans.adjust(0, percent: 60)
        fans.adjustBoth(percent: 65)
        XCTAssertEqual(fans.mode, .system)
        XCTAssertTrue(fans.percentages.allSatisfy(\.isFinite))
    }
}
