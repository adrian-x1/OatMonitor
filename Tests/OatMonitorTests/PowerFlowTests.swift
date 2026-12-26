import XCTest
@testable import OatMonitor

final class PowerFlowTests: XCTestCase {
    func testSupplyAndResidual() {
        var history = FlowHistory()
        var s = PowerSample(connected: true, adapter: 30, system: 21, battery: 10, display: 4,
                            usb: [USBOutput(channel: 2, watts: 1, name: "iPad")])
        let first = history.update(s, at: 0)
        XCTAssertEqual(first?.source, .adapter(30))
        XCTAssertEqual(first?.rows.map(\.watts), [10, 4, 1, 15])
        s.battery = -1
        let dual = history.update(s, at: 1)
        XCTAssertEqual(dual?.supplement, 1)
        XCTAssertEqual(dual?.rows.last?.watts, 26)
        s.adapter = 4.99
        s.battery = -8
        XCTAssertEqual(history.update(s, at: 2)?.source, .battery(8))
        s.battery = -0.99
        XCTAssertNil(history.update(s, at: 3))
    }

    func testToleranceExpiryAndUnplug() {
        var h = FlowHistory()
        var s = PowerSample(connected: true, adapter: 10, system: 8, battery: 3, display: 7.75)
        let valid = h.update(s, at: 0)
        XCTAssertEqual(valid?.rows.last?.watts, 0)
        s.display = 7.76
        XCTAssertEqual(h.update(s, at: 6), valid)
        XCTAssertEqual(h.update(s, at: 6.01)?.rows.map(\.kind), [.charge, .total])
        s.display = 2
        _ = h.update(s, at: 7)
        s.connected = false
        s.display = 9
        XCTAssertEqual(h.update(s, at: 8)?.rows.last?.kind, .total)
    }

    func testUSB() {
        XCTAssertTrue(PowerReader.usbWatts(["D1JV": .nan]) { XCTFail(); return [] }.isEmpty)
        XCTAssertEqual(PowerReader.usbWatts([:]) { [["PortIndex": 2, "Watts": 2300, "PDPowermW": 15000]] }, [2: 2.3])
        XCTAssertEqual(USBPowerTopology.outputs([1: 4, 2: 0.199, 3: 0.2], inputChannel: 1).map(\.channel), [3])
        XCTAssertTrue(USBPowerTopology.outputs([1: 150, 2: 150, 3: 1], inputChannel: nil).isEmpty)
        XCTAssertEqual(USBPowerTopology.deviceName([("hub", 9, 1), ("billboard", 17, 2),
                                                    ("iPad", 0, 3), ("Mic", 1, 4)]), "iPad +1")
    }

    func testGeometry() {
        let layout = PowerFlowLayout(supply: 100, watts: [1, 4, 95, 0])
        for (row, expected) in zip(layout.rows, [6, 6, 63.6, 0]) { XCTAssertEqual(row.thickness, expected, accuracy: 0.00001) }
        XCTAssertEqual(layout.rows[0].height, 16.64)
        XCTAssertEqual(layout.rows[0].density, .compact)
        XCTAssertEqual(layout.rows[2].density, .double)
        XCTAssertEqual(PowerFlowLayout(supply: 10, watts: [11]).rows.first?.end, 72)
    }

    func testTimeToLimit() {
        var s = PowerSample(percentage: 60, connected: true, isCharging: true, minutes: 90)
        XCTAssertEqual(s.remainingMinutes(limit: 80), 45)
        XCTAssertNil(s.remainingMinutes(limit: 60))
        s.connected = false
        XCTAssertEqual(s.remainingMinutes(limit: 80), 90)
    }

    func testCards() {
        XCTAssertEqual(PowerSample(connected: true, battery: -0.04).batteryState, .idle)
        XCTAssertEqual(PowerSample(battery: -1).batteryState, .discharging)
        XCTAssertEqual(PowerSample(adapter: 0).adapterTitle, "未接电源")
    }
}
