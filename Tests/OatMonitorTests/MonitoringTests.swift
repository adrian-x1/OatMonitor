import XCTest
@testable import OatMonitor

final class MonitoringTests: XCTestCase {
    @MainActor
    func testThermalHistoryBoundsAndWake() {
        let feed = ThermalFeed()
        let values = Temperatures(cpu: 57.24, gpu: 54.12)
        XCTAssertEqual(Temperatures.label(values.cpu), "57.2°C")
        XCTAssertEqual(Temperatures.label(values.gpu, compact: true), "54°")
        XCTAssertEqual(Temperatures.label(nil), "—")
        let start = Date()
        for index in 0...85 {
            feed.append(values, at: start.addingTimeInterval(Double(index)))
        }
        XCTAssertEqual(feed.history.count, 61)
        feed.append(.empty, at: start.addingTimeInterval(200))
        XCTAssertEqual(feed.history.count, 1)
        XCTAssertNil(feed.current.gpu)
    }

    @MainActor
    func testOcclusionAndSleepAreIndependent() async throws {
        let monitor = Monitor()
        defer { monitor.stop() }
        monitor.panelVisibilityChanged(false)
        monitor.start()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(monitor.report)
        monitor.stop()
        monitor.panelVisibilityChanged(true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(monitor.report)
        monitor.start()
        for _ in 0..<20 where monitor.report == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(monitor.report)
        monitor.panelVisibilityChanged(false)
        XCTAssertFalse(monitor.visible)
        XCTAssertEqual(monitor.interval, 2)
    }
}
