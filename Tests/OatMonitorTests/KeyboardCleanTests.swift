import Foundation
import XCTest
@testable import OatMonitor

final class KeyboardCleanTests: XCTestCase {
    func testWatchdogReArmsOnceThenSurrenders() {
        var watchdog = KeyboardCleanWatchdog()
        XCTAssertEqual(watchdog.evaluate(tapEnabled: true), .ok)
        XCTAssertEqual(watchdog.evaluate(tapEnabled: false), .reArm)
        XCTAssertEqual(watchdog.evaluate(tapEnabled: true), .ok)
        XCTAssertEqual(watchdog.evaluate(tapEnabled: false), .reArm)
        XCTAssertEqual(watchdog.evaluate(tapEnabled: false), .surrender)
        watchdog.reset()
        XCTAssertEqual(watchdog.evaluate(tapEnabled: false), .reArm)
    }

    func testUnlockChordRequiresBothEscAndShiftHeldForDuration() {
        var tracker = UnlockChordTracker(holdDuration: 3.0)
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)

        // Lone Esc or lone Shift must never start countdown or unlock.
        XCTAssertEqual(tracker.handle(escape: true, shift: false, now: t0), .idle)
        XCTAssertEqual(tracker.handle(escape: true, shift: false, now: t0.addingTimeInterval(5)), .idle)
        XCTAssertEqual(tracker.handle(escape: false, shift: true, now: t0.addingTimeInterval(6)), .idle)

        // Both held starts timer; releasing early resets it.
        let t1 = t0.addingTimeInterval(10)
        XCTAssertEqual(tracker.handle(escape: true, shift: true, now: t1), .holding(since: t1))
        XCTAssertEqual(tracker.handle(escape: nil, shift: true, now: t1.addingTimeInterval(2.5)), .holding(since: t1))
        XCTAssertEqual(tracker.handle(escape: nil, shift: false, now: t1.addingTimeInterval(2.6)), .idle)

        // Re-holding starts fresh and unlocks at >= 3.0s.
        let t2 = t0.addingTimeInterval(20)
        XCTAssertEqual(tracker.handle(escape: true, shift: true, now: t2), .holding(since: t2))
        XCTAssertEqual(tracker.handle(escape: nil, shift: true, now: t2.addingTimeInterval(2.9)), .holding(since: t2))
        XCTAssertEqual(tracker.handle(escape: nil, shift: true, now: t2.addingTimeInterval(3.0)), .unlocked)
    }

    @MainActor
    func testUntrustedPromptsPermissionWithoutLocking() {
        let controller = KeyboardCleanController()
        var prompted = false
        var permissionStale: Bool?
        var overlayShown = false

        controller.isTrusted = { false }
        controller.requestTrust = { prompted = true }
        controller.presentOverlayHook = { overlayShown = true }
        controller.onPermissionNeeded = { permissionStale = $0 }

        var result: Bool?
        controller.lock { result = $0 }

        XCTAssertEqual(result, false)
        XCTAssertTrue(prompted)
        XCTAssertEqual(permissionStale, false)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(overlayShown)
    }

    @MainActor
    func testStalePermissionFailingProofTearsDownTapAndReportsStale() {
        let controller = KeyboardCleanController()
        var tapInstalled = false
        var tapRemoved = false
        var probeAttempts = 0
        var permissionStale: Bool?
        var overlayShown = false

        controller.isTrusted = { true }
        controller.installTapHook = { tapInstalled = true; return true }
        controller.removeTapHook = { tapRemoved = true }
        controller.proofHook = { done in
            probeAttempts += 1
            done(false)
        }
        controller.presentOverlayHook = { overlayShown = true }
        controller.onPermissionNeeded = { permissionStale = $0 }

        var result: Bool?
        controller.lock { result = $0 }

        XCTAssertEqual(result, false)
        XCTAssertTrue(tapInstalled)
        XCTAssertTrue(tapRemoved)
        XCTAssertEqual(probeAttempts, 3)
        XCTAssertEqual(permissionStale, true)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(overlayShown)
    }

    @MainActor
    func testProvenLockShowsOverlayAndWatchdogSurrenderUnlocks() {
        let controller = KeyboardCleanController()
        var lockEvents: [Bool] = []
        var overlayVisible = false
        var tapRemoved = 0
        var rearmed = 0
        var tapLive = true
        var failure: String?

        controller.isTrusted = { true }
        controller.installTapHook = { true }
        controller.removeTapHook = { tapRemoved += 1 }
        controller.isTapEnabledHook = { tapLive }
        controller.reenableTapHook = { rearmed += 1 }
        controller.proofHook = { done in done(true) }
        controller.presentOverlayHook = { overlayVisible = true }
        controller.dismissOverlayHook = { overlayVisible = false }
        controller.onLockChange = { lockEvents.append($0) }
        controller.onFailure = { failure = $0 }

        var locked: Bool?
        controller.lock { locked = $0 }

        XCTAssertEqual(locked, true)
        XCTAssertTrue(controller.isLocked)
        XCTAssertTrue(overlayVisible)
        XCTAssertEqual(lockEvents, [true])

        // First disabled tick attempts re-arm; second consecutive disabled tick surrenders cleanly.
        tapLive = false
        controller.watchdogTick()
        XCTAssertEqual(rearmed, 1)
        XCTAssertTrue(controller.isLocked)

        controller.watchdogTick()
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(overlayVisible)
        XCTAssertEqual(tapRemoved, 1)
        XCTAssertEqual(lockEvents, [true, false])
        XCTAssertNotNil(failure)
    }
}
