import XCTest
@testable import OatMonitor

final class MenuSamplingTests: XCTestCase {
    @MainActor
    func testBackgroundPowerIsOptInAndReadsOnlyPSTR() async throws {
        let model = Monitor()
        let sampled = expectation(description: "single-key power read")
        sampled.assertForOverFulfill = true
        model.readPowerKeys = { keys in
            XCTAssertEqual(keys, ["PSTR"])
            sampled.fulfill()
            return ["PSTR": 25.37]
        }
        model.start()
        defer { model.stop() }
        for _ in 0..<50 where model.system == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(model.system)
        XCTAssertNil(model.statusWatts)
        XCTAssertEqual(model.power.demand, .off)
        model.showPowerWatts = true
        await fulfillment(of: [sampled], timeout: 3)
        for _ in 0..<50 where model.statusWatts == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.statusWatts, 25.37)
        XCTAssertEqual(model.power.demand, .off)
        model.showPowerWatts = false
        XCTAssertNil(model.statusWatts)
    }

    @MainActor
    func testPowerDetailsSuspendScansAndClearOnPauseOrClose() {
        let model = Monitor()
        model.start()
        defer { model.stop() }
        model.visibilityChanged(true)
        model.panelVisibilityChanged(true)
        XCTAssertEqual(model.power.demand, .overview)
        model.powerPanelChanged(true)
        model.panelVisibilityChanged(false)
        XCTAssertFalse(model.scansProcesses)
        XCTAssertEqual(model.power.demand, .detail)
        model.togglePause()
        XCTAssertEqual(model.power.demand, .off)
        XCTAssertNil(model.power.flow)
        model.togglePause()
        XCTAssertEqual(model.power.demand, .detail)
        model.powerPanelChanged(false)
        XCTAssertTrue(model.scansProcesses)
        model.powerPopoverChanged(true)
        XCTAssertFalse(model.scansProcesses)
        XCTAssertEqual(model.power.demand, .detail)
        model.visibilityChanged(false)
        XCTAssertEqual(model.power.demand, .off)
        XCTAssertNil(model.power.sample)
        model.powerPopoverChanged(false)
    }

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

    @MainActor
    func testDisplayReportRetainsRecentCacheAcrossQuickReopenAndClearsOnPause() async throws {
        let model = Monitor()
        model.start()
        defer { model.stop() }
        model.panelVisibilityChanged(true)
        for _ in 0..<50 where model.report == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(model.report)
        XCTAssertNotNil(model.displayReport)

        // 切去风扇页或关闭面板后：report 立即清空（停止扫描且不保留旧 target），displayReport 短期内仍可用于无闪烁渲染
        model.panelVisibilityChanged(false)
        XCTAssertNil(model.report)
        XCTAssertTrue(model.targets.isEmpty)
        XCTAssertNotNil(model.displayReport)

        // 手动暂停必须清空 displayReport，不把旧数据当成当前状态
        model.togglePause()
        XCTAssertNil(model.displayReport)
    }

    @MainActor
    func testStatusBarPreferencesMigratesLegacyCompactAndPersistsToggles() {
        let suiteName = "local.nuomi.OatMonitor.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 全新默认：内存开启、运转时显示风扇开启
        let fresh = StatusBarPreferences.load(from: defaults)
        XCTAssertTrue(fresh.showMemory)
        XCTAssertTrue(fresh.showFanRPM)
        XCTAssertFalse(fresh.showPowerWatts)

        // 仅设置旧键 compactStatus = true 时，无缝迁移为 showMemory = false
        defaults.set(true, forKey: StatusBarPreferences.legacyCompactKey)
        let migrated = StatusBarPreferences.load(from: defaults)
        XCTAssertFalse(migrated.showMemory)
        XCTAssertTrue(migrated.showFanRPM)

        // 保存自定义组合并重新读取
        let custom = StatusBarPreferences(showMemory: true, showFanRPM: false, showPowerWatts: true)
        custom.save(to: defaults)
        XCTAssertEqual(StatusBarPreferences.load(from: defaults), custom)
        XCTAssertFalse(defaults.bool(forKey: StatusBarPreferences.legacyCompactKey))
    }

    @MainActor
    func testStatusBadgeDynamicallyExpandsForActiveFanRPMAndRoundsForStability() {
        let temps = Temperatures(cpu: 62, gpu: 58)
        let tempOnly = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: false, fanRPM: nil)
        let memAndTemp = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: nil)
        let idleFan = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: 0)
        let spinningTempOnly = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: false, fanRPM: 2418)
        let spinningA = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: 3512)
        let spinningB = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: 3521)

        // 0 RPM 视作未转，与 nil 完全等价、不占额外宽度
        XCTAssertEqual(idleFan, memAndTemp)
        XCTAssertNil(idleFan.fanRPM)

        // 精确到个位数显示，相邻转速不再相等，但等宽数字图像尺寸完全一致
        XCTAssertEqual(spinningA.fanRPM, 3512)
        XCTAssertEqual(spinningB.fanRPM, 3521)
        XCTAssertNotEqual(spinningA, spinningB)
        XCTAssertEqual(spinningA.image().size, spinningB.image().size)
        XCTAssertTrue(spinningA.description.contains("3512 RPM"))
        XCTAssertTrue(spinningB.description.contains("3521 RPM"))

        // 动态弹出宽度关系：仅温度 < 内存+温度 < 内存+温度+风扇；仅温度 < 温度+风扇
        XCTAssertLessThan(tempOnly.image().size.width, memAndTemp.image().size.width)
        XCTAssertLessThan(tempOnly.image().size.width, spinningTempOnly.image().size.width)
        XCTAssertLessThan(memAndTemp.image().size.width, spinningA.image().size.width)
        XCTAssertTrue(spinningA.image().isTemplate)
    }
}
