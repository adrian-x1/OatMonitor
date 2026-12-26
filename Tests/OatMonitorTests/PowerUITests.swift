import XCTest
@testable import OatMonitor

final class PowerUITests: XCTestCase {
    private let sample = PowerSample(percentage: 80, connected: true)
    private let manual = ChargeState(supported: true, enabled: 1, limit: 80)
    private let override = ChargeState(supported: true, enabled: 3, limit: 100)

    func testEligibility() {
        let obc = ChargeState(supported: true, enabled: 0, limit: 100, allowed: true)
        XCTAssertEqual(obc.action(sample, previous: nil, grace: false), .start)
        XCTAssertEqual(manual.action(sample, previous: nil, grace: false), .start)
        XCTAssertEqual(override.action(sample, previous: nil, grace: false), .progress)
        for s in [PowerSample(), PowerSample(percentage: 40), PowerSample(percentage: 100, connected: true),
                  PowerSample(percentage: 60, connected: true, isCharged: true)] {
            XCTAssertEqual(manual.action(s, previous: 80, grace: true), .hidden)
        }
        var charging = sample
        charging.isCharging = true
        XCTAssertEqual(obc.action(charging, previous: nil, grace: false), .hidden)
        XCTAssertEqual(ChargeState().action(sample, previous: nil, grace: false), .hidden)
    }

    func testPersistBeforeOverrideAndRestoreOnlyOnce() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var state = manual
        var calls = [String]()
        let bridge = ChargeBridge(read: { state }, disable: {
            XCTAssertEqual(defaults.integer(forKey: "previousMCLLimit"), 80)
            calls.append("disable")
            return true
        }, charge: { XCTFail(); return false }, enable: {
            calls.append("enable")
            return true
        }, set: { limit in
            calls.append("set \(limit)")
            state = self.manual
            return true
        })
        let c = ChargeToFullController(defaults: defaults, bridge: bridge)
        XCTAssertTrue(c.perform(.start, sample: sample, now: 0))
        XCTAssertEqual(c.status(sample, now: 19).action, .cancel(80))
        state = override
        let reopened = ChargeToFullController(defaults: defaults, bridge: bridge)
        XCTAssertEqual(reopened.status(sample, now: 21).action, .cancel(80))
        XCTAssertTrue(reopened.perform(.cancel(80), sample: sample, now: 22))
        XCTAssertEqual(calls, ["disable", "enable", "set 80"])
        XCTAssertNil(defaults.object(forKey: "previousMCLLimit"))
    }

    func testOBCGraceExpires() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let bridge = ChargeBridge(read: { ChargeState(supported: true, enabled: 0, limit: 100, allowed: true) },
                                  disable: { false }, charge: { true }, enable: { false }, set: { _ in false })
        let c = ChargeToFullController(defaults: defaults, bridge: bridge)
        XCTAssertTrue(c.perform(.start, sample: sample, now: 0))
        XCTAssertEqual(c.status(sample, now: 19).action, .progress)
        XCTAssertEqual(c.status(sample, now: 20).action, .start)
    }
}

extension PowerUITests {
    @MainActor
    func testDeniedAuthorizationRestoresModeAndReportsOnce() async throws {
        let controller = PowerModeController()
        controller.prepareHelper = { throw FanInstaller.Failure.denied }
        var events: [String] = []
        controller.onFailure = { [weak controller] message in
            XCTAssertEqual(controller?.mode, .automatic)
            events.append(message)
        }
        controller.setActive(true)
        defer { controller.setActive(false) }
        controller.select(.low)
        for _ in 0..<100 where controller.busy {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertFalse(controller.busy)
        controller.setActive(false)
        controller.setActive(true)
        XCTAssertEqual(events, ["授权已取消"])
    }
}
