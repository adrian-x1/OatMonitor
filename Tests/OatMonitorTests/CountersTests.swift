import XCTest
@testable import OatMonitor

final class CountersTests: XCTestCase {
    func testPressureUsesKernelLevels() {
        XCTAssertEqual(Pressure(rawValue: 1), .normal)
        XCTAssertEqual(Pressure(rawValue: 2), .warning)
        XCTAssertEqual(Pressure(rawValue: 4), .critical)
        XCTAssertNil(Pressure(rawValue: 3))
    }

    func testLoadIncludesNiceAndHandlesWrap() {
        let start = Ticks(user: UInt32.max - 2, system: 0, idle: 20, nice: 0)
        XCTAssertNil(start.load(since: start))
        let end = Ticks(user: 0, system: 1, idle: 25, nice: 1)
        XCTAssertEqual(end.load(since: start), 50)
    }

    func testUsedExcludesCachesAndAvoidsUnderflow() {
        var vm = vm_statistics64()
        vm.internal_page_count = 13
        vm.purgeable_count = 3
        vm.external_page_count = 9
        vm.compressor_page_count = 3
        vm.wire_count = 2
        let value = MemoryReading(total: 2500, pages: vm, pageSize: 100)
        XCTAssertEqual(value.used, 1500)
        XCTAssertEqual(value.available, 1000)
        vm.purgeable_count = 15
        XCTAssertEqual(MemoryReading(total: 2500, pages: vm, pageSize: 100).used, 500)
        XCTAssertEqual(MemoryReading(total: 400, pages: vm, pageSize: 100).available, 0)
    }

    func testMemorySegmentsAccountForUsedBytesWhenCountersOverlap() {
        var vm = vm_statistics64()
        vm.internal_page_count = 10
        vm.wire_count = 3
        vm.compressor_page_count = 2
        for total: UInt64 in [0, 250, 400, 1500, 2400] {
            let memory = MemoryReading(total: total, pages: vm, pageSize: 100)
            let parts = memory.breakdown
            XCTAssertEqual(parts.app + parts.wired + parts.compressed, memory.used)
            if total == 2400 {
                XCTAssertEqual(parts.app, 1000)
                XCTAssertEqual(parts.wired, 300)
                XCTAssertEqual(parts.compressed, 200)
            }
        }
    }

    func testGPUTracksEachClientBeforeSummingAndSurvivesPIDReuse() {
        let reader = GPUReader()
        typealias Client = GPUReader.Client
        let a = Client(pid: 10, nanoseconds: 500_000_000)
        let b = Client(pid: 10, nanoseconds: 1_000_000_000)
        XCTAssertNil(reader.activity([1: a, 2: b, 3: a, 4: a], at: 1))
        let result = reader.activity([1: b, 3: b, 4: .init(pid: 15, nanoseconds: 900_000_000)], at: 3)
        XCTAssertEqual(result, [10: 500])
        XCTAssertNil(reader.activity([1: a], at: 4))
        XCTAssertEqual(reader.activity([1: a], at: 4.5), [:])
        XCTAssertNil(reader.activity([:], at: 5))
        XCTAssertNil(reader.activity([1: a], at: 6))
    }
}
