import XCTest
@testable import FanCore

final class FanHardwareTests: XCTestCase {
    private enum Failure: Error { case rejected }

    private final class Registers: FanRegisters {
        var values: [FanKey: UInt32] = [
            .count: 2, .leftMode: 0, .rightMode: 0,
            .leftTarget: 0, .rightTarget: 0,
            .leftActual: 0, .rightActual: Float(2678).bitPattern,
            .leftMin: Float(2317).bitPattern, .rightMin: Float(2317).bitPattern,
            .leftMax: Float(7826).bitPattern, .rightMax: Float(7826).bitPattern
        ]
        var reject: ((FanKey, UInt32) -> Bool)?
        var writes: [FanKey] = []

        func read(_ key: FanKey) throws -> UInt32 {
            guard let value = values[key] else { throw Failure.rejected }
            return value
        }

        func write(_ key: FanKey, bits: UInt32) throws {
            writes.append(key)
            if reject?(key, bits) == true { throw Failure.rejected }
            values[key] = bits
        }
    }

    func testReadOnlyAndAutomaticRestoreWithoutOwnershipNeverWrite() throws {
        let io = Registers()
        io.values[.rightMode] = 1
        let device = FanHardware(registers: io)
        let snapshot = try device.read()
        XCTAssertEqual(snapshot.map(\.rpm), [0, 2678])
        XCTAssertEqual(snapshot.map(\.mode), [0, 1])
        XCTAssertThrowsError(try device.apply(left: 3500, right: 3500))
        try device.restore()
        XCTAssertFalse(device.ownsFans)
        XCTAssertTrue(io.writes.isEmpty)
        XCTAssertEqual(io.values[.rightMode], 1)
    }

    func testMalformedHardwareOrBadRequestDoesNotClaimEitherFan() {
        for (key, value): (FanKey, UInt32?) in [
            (.count, 1), (.rightMode, 3), (.rightTarget, nil), (.rightMin, 0),
            (.leftActual, Float.nan.bitPattern), (.leftMax, Float.infinity.bitPattern),
            (.leftMin, Float(2000).bitPattern), (.rightMax, Float(8400).bitPattern)
        ] {
            let io = Registers()
            io.values[key] = value
            let device = FanHardware(registers: io, willTakeControl: { XCTFail("invalid claim") })
            XCTAssertThrowsError(try device.apply(left: 5000, right: 5000))
            XCTAssertTrue(io.writes.isEmpty)
        }
        let io = Registers()
        let device = FanHardware(registers: io)
        XCTAssertThrowsError(try device.apply(left: 2316, right: 4000))
        XCTAssertThrowsError(try device.apply(left: 2317, right: 7827))
        XCTAssertThrowsError(try device.apply(left: 0, right: 5000))
        XCTAssertTrue(io.writes.isEmpty)
    }

    func testTwoChannelsWriteOnlyChangesAndRestoreOnce() throws {
        let io = Registers()
        var claims = 0
        let device = FanHardware(registers: io, willTakeControl: {
            XCTAssertTrue(io.writes.isEmpty)
            claims += 1
        })
        try device.apply(left: 2317, right: 7826)
        try device.apply(left: 2317, right: 7826)
        try device.apply(left: 4111, right: 7826)
        XCTAssertEqual(claims, 1)
        XCTAssertEqual(io.writes, [.leftMode, .leftTarget, .rightMode, .rightTarget, .leftTarget])
        XCTAssertEqual(io.values[.leftTarget], Float(4111).bitPattern)
        XCTAssertEqual(io.values[.rightTarget], Float(7826).bitPattern)
        XCTAssertTrue(device.ownsFans)
        try device.restore()
        try device.restore()
        XCTAssertEqual(io.writes.suffix(2), [.leftMode, .rightMode])
        XCTAssertEqual(io.writes.count, 7)
        XCTAssertEqual(try device.read().map(\.mode), [0, 0])
        XCTAssertFalse(device.ownsFans)
    }

    func testFailedSupervisorMarkerStopsBeforeFirstWrite() {
        let io = Registers()
        let device = FanHardware(registers: io, willTakeControl: { throw Failure.rejected })
        XCTAssertThrowsError(try device.apply(left: 3400, right: 3400))
        XCTAssertTrue(io.writes.isEmpty)
        XCTAssertFalse(device.ownsFans)
    }

    func testPartialFailureRestoresOnlyFansAttempted() {
        for failed in [FanKey.leftTarget, .rightTarget] {
            let io = Registers()
            io.reject = { key, _ in key == failed }
            let device = FanHardware(registers: io)
            XCTAssertThrowsError(try device.apply(left: 3100, right: 3200))
            XCTAssertEqual(io.values[.leftMode], 0)
            XCTAssertEqual(io.values[.rightMode], 0)
            if failed == .leftTarget { XCTAssertFalse(io.writes.contains(.rightMode)) }
            XCTAssertFalse(device.ownsFans)
        }
    }

    func testLossOfOwnershipOrChangedTargetDetectedAfterSettling() throws {
        let io = Registers()
        var time: TimeInterval = 100
        let device = FanHardware(registers: io, now: { time })
        try device.apply(left: 3200, right: 5000)
        io.values[.leftTarget] = Float(6000).bitPattern
        XCTAssertNoThrow(try device.read())
        time += 2
        XCTAssertThrowsError(try device.read())
        io.values[.leftTarget] = Float(3200).bitPattern
        io.values[.rightMode] = 0
        XCTAssertThrowsError(try device.apply(left: 4200, right: 5200))
        XCTAssertFalse(device.ownsFans)
        XCTAssertEqual(io.values[.leftMode], 0)
    }

    func testFailureRestoringLeftDoesNotStrandRightAndCanRetry() throws {
        let io = Registers()
        let device = FanHardware(registers: io)
        try device.apply(left: 4400, right: 4400)
        io.reject = { key, bits in key == .leftMode && bits == 0 }
        XCTAssertThrowsError(try device.restore())
        XCTAssertTrue(device.ownsFans)
        XCTAssertEqual(io.values[.rightMode], 0)
        io.writes.removeAll()
        io.reject = nil
        try device.restore()
        XCTAssertEqual(io.writes, [.leftMode])
        XCTAssertFalse(device.ownsFans)
    }

    func testSupervisorRecoveryOnlyClearsOutstandingManualModes() throws {
        let io = Registers()
        let supervisor = FanHardware(registers: io)
        io.values[.leftMode] = 1
        io.values[.rightMode] = 1
        io.reject = { key, bits in key == .leftMode && bits == 0 }
        XCTAssertThrowsError(try supervisor.recoverAfterCrash())
        XCTAssertEqual(io.values[.rightMode], 0)
        io.reject = nil
        try supervisor.recoverAfterCrash()
        try supervisor.recoverAfterCrash()
        XCTAssertEqual(io.values[.leftMode], 0)
        XCTAssertEqual(io.writes, [.leftMode, .rightMode, .leftMode])
    }
}
