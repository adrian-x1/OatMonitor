import XCTest
@testable import FanCore

final class PowerModeTests: XCTestCase {
    func testModeOnlyConnectionCannotAcquireOrEndFanLease() {
        let queue = DispatchQueue(label: "PowerModeTests")
        var changes = [Int32]()
        let endpoint = FanEndpoint(queue: queue, acquire: { _ in
            XCTFail("unexpected hardware access")
            return nil
        }, setMode: { mode, reply in
            changes.append(mode)
            reply(nil)
        }, onEnd: { XCTFail("unexpected claim cleanup") })
        endpoint.setPowerMode(2) { XCTAssertNil($0) }
        endpoint.setPowerMode(-1) { XCTAssertNotNil($0) }
        endpoint.disconnect()
        queue.sync { XCTAssertNil(endpoint.session) }
        XCTAssertEqual(changes, [2])
    }

    func testParseCurrentAndLegacySettings() {
        XCTAssertEqual(PowerModeCommand.parse("Currently in use:\n powermode      2\n lowpowermode 1"), 2)
        XCTAssertEqual(PowerModeCommand.parse("lowpowermode 1\nhighpowermode 0"), 1)
        XCTAssertEqual(PowerModeCommand.parse("lowpowermode 0\nhighpowermode 1"), 2)
        XCTAssertEqual(PowerModeCommand.parse("  lowpowermode\t0"), 0)
        XCTAssertNil(PowerModeCommand.parse("powermode 6"))
        XCTAssertNil(PowerModeCommand.parse("unrelatedpowermode 1"))
        XCTAssertNil(PowerModeCommand.parse("lowpowermode 1\nhighpowermode 1"))
        XCTAssertTrue(PowerModeCommand.hasHigh("Capabilities:\n highpowermode\n"))
        XCTAssertFalse(PowerModeCommand.hasHigh("nohighpowermode"))
    }

    func testWriteAndReadBackUsingClosedArguments() {
        for value: Int32 in [-1, 3, .min, .max] {
            XCTAssertNotNil(PowerModeCommand.apply(value) { _ in XCTFail(); return nil })
        }
        var calls = [[String]]()
        func apply(_ value: Int32, _ before: String, _ after: String) -> String? {
            calls.removeAll()
            return PowerModeCommand.apply(value) { arguments in
                calls.append(arguments)
                if arguments == ["-g", "cap"] { return "highpowermode" }
                return calls.count == 1 ? before : after
            }
        }
        XCTAssertNil(apply(1, "powermode 2", "powermode 1"))
        XCTAssertEqual(calls, [["-g"], ["-a", "powermode", "1"], ["-g"]])
        XCTAssertNotNil(apply(0, "powermode 2", "powermode 2"))
        XCTAssertNotNil(apply(1, "unknown", "lowpowermode 1"))
        XCTAssertEqual(calls, [["-g"]])
        let low = "lowpowermode 1\nhighpowermode 0", high = "highpowermode 1\nlowpowermode 0"
        XCTAssertNil(apply(1, high, low))
        XCTAssertEqual(calls, [["-g"], ["-a", "highpowermode", "0"], ["-a", "lowpowermode", "1"], ["-g"]])
        #if arch(arm64)
        XCTAssertNil(apply(2, low, high))
        XCTAssertEqual(calls, [["-g"], ["-g", "cap"], ["-a", "lowpowermode", "0"], ["-a", "highpowermode", "1"], ["-g"]])
        #endif
        XCTAssertNil(apply(0, "lowpowermode 1", "lowpowermode 0"))
        XCTAssertEqual(calls, [["-g"], ["-a", "lowpowermode", "0"], ["-g"]])
    }

    func testRunExecutableSucceedsOnEmptyStdout() {
        let output = PowerModeCommand.runExecutable(
            URL(fileURLWithPath: "/usr/bin/true"),
            arguments: [],
            deadline: .now() + 2
        )
        XCTAssertEqual(output, "")

        let failed = PowerModeCommand.runExecutable(
            URL(fileURLWithPath: "/usr/bin/false"),
            arguments: [],
            deadline: .now() + 2
        )
        XCTAssertNil(failed)
    }

    func testApplyRetriesConfirmationReadbackBeforeFailing() {
        var reads = 0
        var delays = 0
        let result = PowerModeCommand.apply(1, confirmAttempts: 3, retryDelay: { delays += 1 }) { arguments in
            if arguments == ["-g"] {
                reads += 1
                // 1st read: initial state; 2nd read: powerd lag; 3rd read: updated state
                return reads < 3 ? "powermode 0" : "powermode 1"
            }
            return ""
        }
        XCTAssertNil(result)
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(delays, 1)
    }
}
