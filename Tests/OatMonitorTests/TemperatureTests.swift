import XCTest
@testable import OatMonitor

final class TemperatureTests: XCTestCase {
    func testFloatAndInvalidReadings() {
        XCTAssertEqual(TemperatureReader.degrees(Float(63.875).bitPattern), 63.875)
        for n: Float in [0, -1, 128, .nan, .infinity, -.infinity] {
            XCTAssertNil(TemperatureReader.degrees(n.bitPattern))
        }
    }

    func testProfilesOmitDisabledAndUnknownZones() {
        let keys = TemperatureReader.zones(chip: "Apple M5 Pro", superCores: 5)
        XCTAssertEqual(keys.cpu.count, 9)
        XCTAssertFalse(keys.cpu.contains("Tp0p"))
        XCTAssertEqual(keys.gpu.count, 4)
        XCTAssertTrue(keys.gpu.allSatisfy { $0.hasPrefix("Tg") })
        XCTAssertEqual(Set(keys.cpu + keys.gpu).count, 13)
        XCTAssertTrue(TemperatureReader.zones(chip: "Apple M5 Max", superCores: 6).cpu.contains("Tp0p"))
        XCTAssertTrue(TemperatureReader.zones(chip: "Unknown", superCores: 5).gpu.isEmpty)
        XCTAssertTrue(TemperatureReader.zones(chip: "Apple M5 Pro", superCores: 0).cpu.isEmpty)
    }
}
