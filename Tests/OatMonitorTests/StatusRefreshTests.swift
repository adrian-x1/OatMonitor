import AppKit
import XCTest
@testable import OatMonitor

final class StatusRefreshTests: XCTestCase {
    @MainActor
    func testClosedSurfacesKeepUpdatingTheSameStatusItem() throws {
        let app = NSApplication.shared
        let mainMenu = app.mainMenu
        let windowsMenu = app.windowsMenu
        let host = MonitorHost()
        host.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer {
            host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            NSWorkspace.shared.notificationCenter.removeObserver(host)
            app.mainMenu = mainMenu
            app.windowsMenu = windowsMenu
        }

        // Drive the public sampling callback synchronously, without a real timer or fan session.
        let button = try XCTUnwrap(host.item?.button)
        let initialChildren = button.subviews.map(ObjectIdentifier.init)
        for degree in [51, 52, 52, 49] {
            host.model.thermal.append(Temperatures(cpu: Double(degree), gpu: 43), at: Date())
            XCTAssertTrue(button.accessibilityLabel()?.contains("\(degree)°C") == true)
            XCTAssertTrue(host.item?.button === button)
            XCTAssertEqual(button.subviews.map(ObjectIdentifier.init), initialChildren)
            XCTAssertNil(host.window)
            XCTAssertNil(host.panel)
            XCTAssertNil(host.model.report)
        }
        host.model.togglePause()
        XCTAssertTrue(button.accessibilityLabel()?.contains("已暂停") == true)
        host.model.togglePause()
        XCTAssertTrue(button.accessibilityLabel()?.contains("49°C") == true)
    }
}
