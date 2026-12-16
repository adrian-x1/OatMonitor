import XCTest
@testable import OatMonitor

final class MonitoringTests: XCTestCase {
    @MainActor
    func testOcclusionAndPauseAreIndependent() async throws {
        let monitor = Monitor()
        defer { monitor.stop() }
        monitor.visibilityChanged(false)
        monitor.start()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(monitor.report)
        monitor.togglePause()
        monitor.visibilityChanged(true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(monitor.report)
        XCTAssertTrue(monitor.paused)
        monitor.togglePause()
        for _ in 0..<20 where monitor.report == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(monitor.report)
        monitor.visibilityChanged(false)
        XCTAssertFalse(monitor.visible)
        XCTAssertFalse(monitor.paused)
        XCTAssertGreaterThanOrEqual(monitor.interval, 5)
    }
}
