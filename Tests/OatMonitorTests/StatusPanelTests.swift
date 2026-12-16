import AppKit
import XCTest
@testable import OatMonitor

final class StatusPanelTests: XCTestCase {
    private let size = NSSize(width: 368, height: 532)
    private let primary = PanelPlacement(screen: .init(x: 0, y: 0, width: 1920, height: 1080),
                                         visible: .init(x: 0, y: 0, width: 1920, height: 1050))
    private let original = NSRect(x: 1025, y: 1050, width: 121, height: 30)

    func testOriginalButtonAndOverflowMenu() {
        let anchor = primary.frame(for: size, button: original, click: .init(x: 1052, y: 1070))
        XCTAssertEqual(anchor.midX, original.midX, accuracy: 0.5)
        XCTAssertEqual(anchor.maxY, 1045)
        let overflow = primary.frame(for: size, button: original, click: .init(x: 760, y: 1020))
        XCTAssertEqual(overflow.midX, 760)
        XCTAssertEqual(overflow.maxY, anchor.maxY)
    }

    func testStaleStatusWindowDoesNotPullPanelToExternalScreen() {
        let laptop = PanelPlacement(screen: .init(x: 1920, y: 0, width: 1512, height: 982),
                                    visible: .init(x: 1920, y: 0, width: 1512, height: 950))
        let panel = laptop.frame(for: size, button: original, click: .init(x: 2900, y: 970))
        XCTAssertEqual(panel.midX, 2900)
        XCTAssertEqual(panel.maxY, 945)
        XCTAssertTrue(laptop.visible.contains(panel))
    }

    func testFitsDisplaysWithNegativeOriginsAndAutoHiddenMenuBar() {
        let left = PanelPlacement(screen: .init(x: -1600, y: -200, width: 1600, height: 900),
                                  visible: .init(x: -1540, y: -200, width: 1540, height: 900))
        for x: CGFloat in [-1599, -1] {
            let panel = left.frame(for: size, button: original, click: .init(x: x, y: 680))
            XCTAssertTrue(left.visible.contains(panel))
            XCTAssertEqual(panel.maxY, 665)
        }
    }

    func testCloseAndButtonActionForOneClickDoNotReopenPanel() {
        var click = PanelClick()
        click.recordOutsideDown(46)
        XCTAssertTrue(click.consumesRelease(46))
        XCTAssertFalse(click.consumesRelease(46))
        click.recordOutsideDown(50)
        XCTAssertFalse(click.consumesRelease(51))
        click.recordOutsideDown(0)
        XCTAssertFalse(click.consumesRelease(0))
    }
}
