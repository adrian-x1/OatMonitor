import XCTest
import FanCore

final class FanSessionTests: XCTestCase {
    final class Device: FanDevice {
        var ownsFans = false
        var failedRestores = 0
        var writes = 0
        var restores = 0
        var rpm = 3500
        var fault = false
        func read() throws -> [FanReading] {
            if fault { throw CocoaError(.fileReadUnknown) }
            return [rpm, 3000].map { FanReading(rpm: $0, minimum: 2317, maximum: 7826, mode: ownsFans ? 1 : 0) }
        }
        func apply(left: Int, right: Int) throws {
            writes += 1
            ownsFans = true
        }
        func restore() throws {
            restores += 1
            if restores <= failedRestores { throw CocoaError(.fileWriteUnknown) }
            ownsFans = false
        }
    }

    func testExpiredLeaseCannotBeRevivedByLateMessages() {
        for event in 0...2 {
            let hardware = Device()
            var now: Duration = .zero
            let s = FanSession(device: hardware, thermalOK: {true}, clock: {now})
            XCTAssertTrue(s.set(left: 7826, right: 7826))
            now = .seconds(6)
            switch event {
            case 0: s.check()
            case 1: XCTAssertFalse(s.heartbeat())
            default: XCTAssertFalse(s.set(left: 3000, right: 3000))
            }
            XCTAssertEqual(s.state, .ended)
            XCTAssertFalse(hardware.ownsFans)
            XCTAssertFalse(s.set(left: 3000, right: 3000))
            XCTAssertEqual(hardware.writes, 1)
        }
    }

    func testRepeatedRestoreAfterDisconnectThenIdempotentRelease() {
        let hardware = Device()
        hardware.failedRestores = 2
        let s = FanSession(device: hardware, thermalOK: {true})
        XCTAssertTrue(s.set(left: 3200, right: 5300))
        s.release()
        XCTAssertEqual(s.state, .releasing)
        XCTAssertFalse(s.heartbeat())
        XCTAssertFalse(s.set(left: 5000, right: 3000))
        s.check()
        s.check()
        s.release()
        XCTAssertEqual(hardware.restores, 3)
        XCTAssertEqual(s.state, .ended)
        XCTAssertFalse(hardware.ownsFans)
    }

    func testThermalGuardAndHardwareFailureReleaseImmediately() {
        for sensorFailed in [true, false] {
            let hardware = Device()
            var safe = true
            let s = FanSession(device: hardware, thermalOK: {safe})
            XCTAssertTrue(s.set(left: 3500, right: 3600))
            safe = sensorFailed
            hardware.fault = sensorFailed
            s.check()
            XCTAssertEqual(s.state, .ended)
            XCTAssertFalse(hardware.ownsFans)
        }
        let hardware = Device()
        let s = FanSession(device: hardware, thermalOK: {false})
        XCTAssertFalse(s.set(left: 7826, right: 7826))
        XCTAssertEqual(hardware.writes, 0)
    }

    func testStalledFanTripsEvenWithHeartbeatsAndNoRedundantWrites() {
        let hardware = Device()
        hardware.rpm = 0
        var now: Duration = .zero
        let s = FanSession(device: hardware, thermalOK: {true}, clock: {now})
        for second in 0...10 {
            now = .seconds(second)
            XCTAssertTrue(s.set(left: 4500, right: 4500))
            s.check()
        }
        XCTAssertEqual(hardware.writes, 1)
        XCTAssertEqual(s.state, .ended)
        XCTAssertFalse(hardware.ownsFans)
    }
}
