import Foundation
import XCTest
@testable import FanCore

final class FanIPCTests: XCTestCase {
    private final class Listener: NSObject, NSXPCListenerDelegate {
        let endpoint: FanEndpoint
        init(_ endpoint: FanEndpoint) { self.endpoint = endpoint }
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            endpoint.bind(connection)
            connection.resume()
            return true
        }
    }

    func testOnlyExactCodeDirectoryHashes() {
        let hash = String(repeating: "fa", count: 20)
        XCTAssertNotNil(FanService.requirement(hash: hash))
        for invalid in ["", String(hash.dropLast()), hash + " ", "abcdef\" or always", String(repeating: "g", count: 40)] {
            XCTAssertNil(FanService.requirement(hash: invalid))
        }
    }

    func testClientDisconnectionReturnsHardwareWithoutExplicitRelease() {
        let hardware = FanSessionTests.Device()
        let session = FanSession(device: hardware, thermalOK: {true})
        let queue = DispatchQueue(label: "FanIPCTests")
        let restored = expectation(description: "both fans restored")
        let endpoint = FanEndpoint(queue: queue, session: session) { restored.fulfill() }
        let host = Listener(endpoint)
        let listener = NSXPCListener.anonymous()
        listener.delegate = host
        listener.resume()
        defer { listener.invalidate(); withExtendedLifetime(host) {} }
        let client = NSXPCConnection(listenerEndpoint: listener.endpoint)
        client.remoteObjectInterface = NSXPCInterface(with: FanControlIPC.self)
        client.resume()
        let result = expectation(description: "IPC applied")
        let proxy = client.remoteObjectProxyWithErrorHandler { error in
            XCTFail(error.localizedDescription)
            result.fulfill()
        } as! FanControlIPC
        proxy.setFans(4500, right: 4600) { problem in
            XCTAssertNil(problem)
            result.fulfill()
        }
        wait(for: [result], timeout: 3)
        XCTAssertTrue(queue.sync { hardware.ownsFans })
        client.invalidate()
        wait(for: [restored], timeout: 3)
        queue.sync {
            XCTAssertEqual(session.state, .ended)
            XCTAssertFalse(hardware.ownsFans)
            XCTAssertEqual(hardware.restores, 1)
        }
    }
}
