import Foundation
import IOKit.pwr_mgt
import XCTest
@testable import OatMonitor

private final class MockPowerAssertionBackend: PowerAssertionBackend, @unchecked Sendable {
    var nextID: IOPMAssertionID = 100
    var shouldFail = false
    private(set) var acquiredReasons: [String] = []
    private(set) var releasedIDs: [IOPMAssertionID] = []

    func acquire(reason: String) -> IOPMAssertionID? {
        acquiredReasons.append(reason)
        guard !shouldFail else { return nil }
        defer { nextID += 1 }
        return nextID
    }

    func release(_ id: IOPMAssertionID) {
        releasedIDs.append(id)
    }
}

final class KeepAwakeTests: XCTestCase {
    @MainActor
    func testActivateToggleIdempotencyAndDeinitRelease() {
        let backend = MockPowerAssertionBackend()
        var states: [Bool] = []
        do {
            let controller = KeepAwakeController(backend: backend)
            controller.onStateChange = { states.append($0) }

            XCTAssertFalse(controller.isActive)
            XCTAssertTrue(controller.activate())
            XCTAssertTrue(controller.isActive)
            // Idempotent re-activate must not allocate a duplicate assertion.
            XCTAssertTrue(controller.activate())
            XCTAssertEqual(backend.acquiredReasons.count, 1)
            XCTAssertEqual(states, [true])

            controller.toggle()
            XCTAssertFalse(controller.isActive)
            XCTAssertEqual(backend.releasedIDs, [100])
            XCTAssertEqual(states, [true, false])

            // Leave active when leaving scope to verify deinit cleanup.
            controller.toggle()
            XCTAssertTrue(controller.isActive)
            XCTAssertEqual(backend.acquiredReasons.count, 2)
        }
        XCTAssertEqual(backend.releasedIDs, [100, 101])
    }

    @MainActor
    func testAcquireFailureReportsErrorAndRemainsInactive() {
        let backend = MockPowerAssertionBackend()
        backend.shouldFail = true
        let controller = KeepAwakeController(backend: backend)
        var failure: String?
        controller.onFailure = { failure = $0 }

        XCTAssertFalse(controller.activate())
        XCTAssertFalse(controller.isActive)
        XCTAssertNotNil(failure)
        XCTAssertTrue(backend.releasedIDs.isEmpty)
    }

    @MainActor
    func testRealIOPMAssertionBackendAcquiresAndReleases() {
        let controller = KeepAwakeController()
        XCTAssertTrue(controller.activate())
        XCTAssertTrue(controller.isActive)
        controller.deactivate()
        XCTAssertFalse(controller.isActive)
    }
}
