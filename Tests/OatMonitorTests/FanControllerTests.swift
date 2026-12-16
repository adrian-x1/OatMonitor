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
        XCTAssertNotNil(fans.message)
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
        channel.failed?("已断开")
        channel.complete?()
        XCTAssertEqual(channel.closes, 1)
        XCTAssertEqual(fans.mode, .system)
        XCTAssertFalse(fans.busy)
        XCTAssertEqual(fans.message, "已断开")
    }
}
