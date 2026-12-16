import XCTest
@testable import OatMonitor

final class RankingTests: XCTestCase {
    private func make(_ weights: [Double], cpu: Double? = 60, gpu: Bool = true,
                      pressure: Pressure = .normal) -> Report {
        let apps = weights.enumerated().map { i, w in
            AppReading(id: "\(i)", name: "应用 \(i)",
                       bundleURL: i == 0 ? nil : URL(fileURLWithPath: "/\(i).app"), pids: [],
                       memoryBytes: UInt64(w * gigabyte), cpuPercent: w, gpuMS: w)
        }
        let memory = MemoryReading(total: UInt64(24 * gigabyte), pages: .init(), pageSize: 16384)
        return Report(Snapshot(date: Date(), system: .init(memory: memory, pressure: pressure,
                                   swapBytes: 0, cpuPercent: cpu),
                               gpu: .init(utilization: 20, inUseBytes: 0, activity: gpu ? [:] : nil),
                               apps: apps))
    }

    func testTopFivePlusOtherEvenWhenFootprintsExceedPhysicalUse() {
        let report = make([3, 5, 7, 1, 4, 2, 8, 0.5])
        XCTAssertEqual(report.memory.items.map(\.id), ["6", "2", "1", "4", "0", "other"])
        XCTAssertEqual(report.memory.items.last?.value, 3.5 * gigabyte)
        XCTAssertEqual(report.cpu.items.last?.value, 33)
        XCTAssertEqual(report.gpu.items.reduce(0) { $0 + $1.value }, 100, accuracy: 0.001)
    }

    func testOtherAndMissingStats() {
        let report = make([0.1, 0.05], cpu: nil, gpu: false)
        XCTAssertFalse(report.cpu.available)
        XCTAssertFalse(report.gpu.available)
        XCTAssertEqual(report.memory.items.map(\.id), ["other"])
        XCTAssertTrue(make([0], cpu: 0).gpu.items.isEmpty)
        XCTAssertEqual(make([0.05], cpu: 6).cpu.items.last?.value, 6)
    }

    func testCPUPercentOfDeviceAndGPUShareAreDistinct() {
        let report = make([6, 4], cpu: 15)
        XCTAssertEqual(report.cpu.items.map(\.value), [6, 4, 5])
        XCTAssertEqual(report.gpu.items.map(\.value), [60, 40])
    }

    func testDonutIncludesOtherAndNormalizesEachColumn() {
        let report = make([6, 4], cpu: 20)
        XCTAssertEqual(report.memory.shares, [60, 40])
        XCTAssertEqual(report.colorIndices, ["0": 0, "1": 1])
        XCTAssertEqual(report.cpu.shares, [30, 20, 50])
        XCTAssertEqual(report.gpu.shares, [60, 40])
        XCTAssertTrue(make([], cpu: 0).cpu.shares.isEmpty)
    }

    func testAdviceRequiresEligibleApplicationAndPressure() {
        let report = make([6, 5, 4, 3, 2, 1])
        XCTAssertEqual(report.suggestions(eligible: ["0", "1", "3", "4", "5"]).map(\.id), ["1", "3", "4"])
        XCTAssertTrue(report.headline.contains("不用清理"))
        XCTAssertTrue(make([1], pressure: .critical).headline.contains("保存"))
        XCTAssertFalse(make([1], pressure: .unknown).headline.contains("正常"))
    }
}
