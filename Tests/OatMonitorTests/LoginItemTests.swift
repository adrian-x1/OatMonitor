import ServiceManagement
import XCTest
@testable import OatMonitor

final class LoginItemTests: XCTestCase {
    private final class Service: LoginItemService {
        enum Failure: Error { case denied }
        var status: SMAppService.Status = .notRegistered
        var requests: [Bool] = []
        var deny = false
        var requireApproval = false

        func register() throws {
            requests.append(true)
            if requireApproval { status = .requiresApproval }
            if deny { throw Failure.denied }
            if !requireApproval { status = .enabled }
        }

        func unregister() throws {
            requests.append(false)
            if deny { throw Failure.denied }
            status = .notRegistered
        }
    }

    func testMirrorsSystemChangesAndAvoidsDuplicateRequests() throws {
        let service = Service()
        let login = LoginItem(service: service)
        XCTAssertEqual(try login.setEnabled(false), .notRegistered)
        XCTAssertEqual(try login.setEnabled(true), .enabled)
        XCTAssertEqual(try login.setEnabled(true), .enabled)
        XCTAssertEqual(try login.setEnabled(false), .notRegistered)
        service.status = .enabled
        XCTAssertEqual(login.status, .enabled)
        XCTAssertEqual(service.requests, [true, false])
    }

    func testPendingApprovalDoesNotRetryOrReportSuccess() throws {
        for denial in [false, true] {
            let service = Service()
            service.requireApproval = true
            service.deny = denial
            let login = LoginItem(service: service)
            XCTAssertEqual(try login.setEnabled(true), .requiresApproval)
            XCTAssertEqual(try login.setEnabled(true), .requiresApproval)
            XCTAssertEqual(service.requests, [true])
            service.deny = false
            XCTAssertEqual(try login.setEnabled(false), .notRegistered)
        }
    }

    func testFailedOperationsPreserveSystemStatus() {
        let service = Service()
        service.deny = true
        let login = LoginItem(service: service)
        XCTAssertThrowsError(try login.setEnabled(true))
        XCTAssertEqual(login.status, .notRegistered)
        service.status = .enabled
        XCTAssertThrowsError(try login.setEnabled(false))
        XCTAssertEqual(login.status, .enabled)
    }
}
