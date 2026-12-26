import XCTest
@testable import OatMonitor

final class ProtectedCPUTests: XCTestCase {
    func testBSDAndLongDurations() {
        XCTAssertEqual(ProtectedCPUReader.seconds("123:45.67"), 7425.67)
        XCTAssertEqual(ProtectedCPUReader.seconds("25:02:03.5"), 90123.5)
        XCTAssertEqual(ProtectedCPUReader.seconds("2-03:04:05"), 183845)
        for invalid in ["", "bad", "5:60", "1:02:60", "4:99:01", "1-24:00:00", "-1:02", "1:nan"] {
            XCTAssertNil(ProtectedCPUReader.seconds(invalid[...]))
        }
    }

    func testDeviceShareAndProcessIdentity() throws {
        let reader = ProtectedCPUReader(cores: 4)
        XCTAssertTrue(reader.percentages("  41  0:02.0  Tue Dec 15 12:00:00 2026", at: 10).isEmpty)
        let second = reader.percentages("41 0:03.0 Tue Dec 15 12:00:00 2026\n42 0:20.1 new", at: 12)
        XCTAssertEqual(second, [41: 12.5])
        XCTAssertTrue(reader.percentages("41 0:05.0 later\n42 0:00.5 new", at: 14).isEmpty)
        XCTAssertTrue(reader.percentages("unknown\n", at: 15).isEmpty)
        XCTAssertTrue(reader.percentages("41 0:10.0 later", at: 16).isEmpty)
        XCTAssertTrue(reader.percentages("41 0:15.0 later", at: 16).isEmpty)
    }

    func testHungSubprocessTimesOutAndTerminatesWithoutBlocking() throws {
        let script = FileManager.default.temporaryDirectory
            .appendingPathComponent("nuomi-hung-\(UUID().uuidString).sh")
        try "#!/bin/sh\n/bin/sleep 10\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        defer { try? FileManager.default.removeItem(at: script) }

        let reader = ProtectedCPUReader(cores: 4, executableURL: script, timeout: 0.15)
        let start = ProcessInfo.processInfo.systemUptime
        let result = reader.read(pids: [1])
        let elapsed = ProcessInfo.processInfo.systemUptime - start

        XCTAssertTrue(result.isEmpty)
        XCTAssertLessThan(elapsed, 1.0, "Hung child process must be terminated promptly instead of blocking SamplerWorker")
    }
}
