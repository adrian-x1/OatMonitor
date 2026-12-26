import AppKit
import XCTest
@testable import OatMonitor

final class StatusRefreshTests: XCTestCase {
    @MainActor
    func testTemplateHandoffOnlyPublishesLatestReading() async throws {
        _ = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: 106)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        func badge(_ t: Double) -> StatusBadge {
            StatusBadge(system: nil, temperatures: .init(cpu: t, gpu: nil))
        }
        let view = StatusBarContentView(model: StatusBarModel(badge: badge(40)))
        view.attach(to: button)
        XCTAssertTrue(view.isHidden)
        XCTAssertNil(view.superview)
        XCTAssertEqual(button.image?.isTemplate, true)
        view.update(badge: badge(41), animated: true)
        XCTAssertNil(button.image)
        XCTAssertFalse(view.isHidden)
        XCTAssertTrue(view.superview === button)
        try await Task.sleep(for: .milliseconds(300))
        view.update(badge: badge(42), animated: true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(button.image, "An older handoff must not interrupt the latest roll")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(button.image?.isTemplate, true)
        XCTAssertTrue(view.isHidden)
        XCTAssertNil(view.superview)
        view.update(badge: badge(43), animated: true)
        view.update(badge: badge(44), animated: false)
        let final = try XCTUnwrap(button.image)
        XCTAssertTrue(final.isTemplate)
        XCTAssertTrue(view.isHidden)
        XCTAssertNil(view.superview)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertTrue(button.image === final)
    }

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

        let windowCommands = try XCTUnwrap(app.windowsMenu).items
        XCTAssertFalse(windowCommands.contains { $0.keyEquivalent.lowercased() == "p" })

        // Drive the public sampling callback synchronously, without a real timer or fan session.
        let button = try XCTUnwrap(host.item?.button)
        var animationView: ObjectIdentifier?
        for degree in [51, 52, 52, 49] {
            host.model.thermal.append(Temperatures(cpu: Double(degree), gpu: 43), at: Date())
            host.model.onSummary?()
            XCTAssertTrue(button.accessibilityLabel()?.contains("\(degree)°C") == true)
            XCTAssertTrue(host.item?.button === button)
            let views = button.subviews.compactMap { $0 as? StatusBarContentView }
            if button.image != nil {
                XCTAssertTrue(views.isEmpty)
                XCTAssertEqual(button.image?.isTemplate, true)
            } else {
                XCTAssertEqual(views.count, 1)
                let current = ObjectIdentifier(try XCTUnwrap(views.first))
                if let animationView { XCTAssertEqual(current, animationView) }
                animationView = current
            }
            XCTAssertNil(host.window)
            XCTAssertNil(host.panel)
            XCTAssertNil(host.model.report)
        }
    }
}
