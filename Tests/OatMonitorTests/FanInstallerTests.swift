import XCTest
import FanCore
@testable import OatMonitor

final class FanInstallerTests: XCTestCase {
    func testInstalledDaemonIsNarrowAndStableAcrossSwitches() throws {
        let hash = String(repeating: "ff", count: 20)
        let data = try FanInstaller.daemon(client: hash, uid: 501)
        XCTAssertEqual(try FanInstaller.daemon(client: hash, uid: 501), data)
        let job = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(job["ProgramArguments"] as? [String], [FanService.executable, "501", hash])
        XCTAssertEqual(job["MachServices"] as? [String: Bool], [FanService.id: true])
        let restart = try XCTUnwrap(job["KeepAlive"] as? [String: Any])
        XCTAssertEqual(restart["PathState"] as? [String: Bool], [FanService.marker: true])
        XCTAssertEqual(restart["Crashed"] as? Bool, true)
        XCTAssertThrowsError(try FanInstaller.daemon(client: "invalid", uid: 501))
        XCTAssertThrowsError(try FanInstaller.daemon(client: hash, uid: 0))
    }

    func testInstallerQuotesApplicationPathAndOnlyPassesSyntaxCheck() throws {
        let package = FanInstaller.Package(source: URL(fileURLWithPath: "/tmp/Oat's $(false)/糯米"),
                                           digest: "deadbeef", requirement: "", plist: Data())
        let script = FanInstaller.command(package)
        XCTAssertTrue(script.contains("'/tmp/Oat'\\''s $(false)/糯米'"))
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/bin/sh")
        check.arguments = ["-n", "-c", script]
        try check.run()
        check.waitUntilExit()
        XCTAssertEqual(check.terminationStatus, 0)
    }
}
