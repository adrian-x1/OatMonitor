import XCTest
@testable import OatMonitor

final class MenuSamplingTests: XCTestCase {
    @MainActor
    func testStatusBadgeSkipsFractionalChangesAndHandlesMissingData() {
        let initial = StatusBadge(system: nil, temperatures: .empty, paused: false, compact: false)
        XCTAssertTrue(initial.description.contains("温度 —"))
        XCTAssertFalse(initial.description.contains("CPU"))
        XCTAssertFalse(initial.description.contains("GPU"))
        let a = StatusBadge(system: nil, temperatures: .init(cpu: 52.05, gpu: 50.25), paused: false, compact: true)
        let b = StatusBadge(system: nil, temperatures: .init(cpu: 52.3, gpu: 43.1), paused: false, compact: true)
        XCTAssertEqual(a, b)
        XCTAssertTrue(a.image().isTemplate)
        XCTAssertLessThan(a.image().size.width, initial.image().size.width)
        let paused = StatusBadge(system: nil, temperatures: .empty, paused: true, compact: true)
        XCTAssertTrue(paused.description.contains("已暂停"))
    }

    @MainActor
    func testSingleTemperatureUsesHotterValidZoneAndKeepsWidth() {
        func badge(_ cpu: Double?, _ gpu: Double?) -> StatusBadge {
            StatusBadge(system: nil, temperatures: .init(cpu: cpu, gpu: gpu), paused: false, compact: false)
        }
        XCTAssertEqual(badge(68, 72.8).temperature, "73°C")
        XCTAssertEqual(badge(68, 61).temperature, "68°C")
        XCTAssertEqual(badge(68, nil).temperature, "68°C")
        XCTAssertEqual(badge(nil, 50).temperature, "50°C")
        XCTAssertEqual(badge(.nan, 51).temperature, "51°C")
        XCTAssertEqual(badge(nil, .infinity).temperature, "—")
        XCTAssertEqual(badge(100, 84).image().size, badge(60, 58).image().size)
    }

    @MainActor
    func testOnlySummariesWhenNeitherSurfaceIsVisible() async throws {
        let model = Monitor()
        model.start()
        defer { model.stop() }
        for _ in 0..<30 where model.system == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(model.system?.memory)
        XCTAssertNil(model.report)
        XCTAssertTrue(model.history.isEmpty)
        model.panelVisibilityChanged(true)
        for _ in 0..<50 where model.report == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(model.report)
        model.visibilityChanged(true)
        model.panelVisibilityChanged(false)
        XCTAssertTrue(model.visible)
        XCTAssertNotNil(model.report)
        model.visibilityChanged(false)
        XCTAssertFalse(model.visible)
        XCTAssertNil(model.report)
        XCTAssertTrue(model.targets.isEmpty)
        model.panelVisibilityChanged(true)
        model.visibilityChanged(false)
        XCTAssertTrue(model.visible)
    }

    @MainActor
    func testTemperatureKeepsUpdatingWithPanelClosedAndPausesOnDemand() async throws {
        let model = Monitor()
        model.start()
        defer { model.stop() }
        try await Task.sleep(for: .milliseconds(1300))
        XCTAssertGreaterThanOrEqual(model.thermal.history.count, 2)
        XCTAssertNil(model.report)
        model.togglePause()
        let count = model.thermal.history.count
        model.panelVisibilityChanged(true)
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(model.thermal.history.count, count)
        XCTAssertNil(model.report)
    }
}
