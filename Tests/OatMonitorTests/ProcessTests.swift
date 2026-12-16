import XCTest
@testable import OatMonitor

final class ProcessTests: XCTestCase {
    func testHelperGrouping() {
        let path = "/Applications/Google Chrome.app/Contents/Frameworks/Helpers/Chrome (Renderer).app/Contents/MacOS/Chrome (Renderer)"
        XCTAssertEqual(ProcessReader.groupKey(path), "/Applications/Google Chrome.app")
        XCTAssertEqual(ProcessReader.groupKey("/A Test/中文.APP/Tool"), "/A Test/中文.APP")
        XCTAssertEqual(ProcessReader.groupKey("/bin/zsh"), "/bin/zsh")
    }

    func testNativeReaders() throws {
        let app = ProcessReader().read(gpuActivity: [getpid(): 24.5])
            .first { $0.pids.contains(getpid()) }
        XCTAssertEqual(app?.gpuMS, 24.5)
        XCTAssertEqual(app?.cpuPercent, 0)
        XCTAssertGreaterThan(try XCTUnwrap(app?.memoryBytes), 0)
        let memory = try XCTUnwrap(SystemReader().read().memory)
        XCTAssertGreaterThan(memory.used, 0)
        XCTAssertEqual(memory.total, ProcessInfo.processInfo.physicalMemory)
    }
}
