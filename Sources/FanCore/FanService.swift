import Foundation
import Security

// No arbitrary paths, SMC keys, raw data, or commands cross this interface.
// Both non-system modes send concrete RPM targets.
@objc(NuomiFanControl) public protocol FanControlIPC {
    func setFans(_ left: Int32, right: Int32, reply: @escaping (String?) -> Void)
    func renew(_ reply: @escaping (String?) -> Void)
    func releaseFans(_ reply: @escaping (String?) -> Void)
}

public enum FanService {
    public static let id = "local.nuomi.OatMonitor.FanService"
    public static let marker = "/private/var/run/" + id + ".active"
    public static let executable = "/Library/PrivilegedHelperTools/" + id
    public static let plist = "/Library/LaunchDaemons/" + id + ".plist"

    public static func requirement(hash: String) -> String? {
        guard hash.utf8.count == 40, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        let expression = "cdhash H\"\(hash)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(expression as CFString, [], &requirement) == errSecSuccess else { return nil }
        return expression
    }
}

/// One connection per fan session. Serialized with the watchdog, including
/// disconnect and termination. A dead session never accepts a new target.
public final class FanEndpoint: NSObject, FanControlIPC {
    private let queue: DispatchQueue
    public let session: FanSession
    private let onEnd: () -> Void
    private var ended = false

    public init(queue: DispatchQueue, session: FanSession, onEnd: @escaping () -> Void) {
        self.queue = queue
        self.session = session
        self.onEnd = onEnd
    }

    public func bind(_ connection: NSXPCConnection) {
        connection.exportedInterface = NSXPCInterface(with: FanControlIPC.self)
        connection.exportedObject = self
        connection.invalidationHandler = { [weak self] in self?.disconnect() }
        connection.interruptionHandler = { [weak self] in self?.disconnect() }
    }

    public func disconnect() {
        queue.async { self.releaseOnQueue() }
    }

    public func setFans(_ left: Int32, right: Int32, reply: @escaping (String?) -> Void) {
        queue.async {
            let ok = self.session.set(left: Int(left), right: Int(right))
            reply(ok ? nil : self.session.failure)
            self.finishIfReleased()
        }
    }

    public func renew(_ reply: @escaping (String?) -> Void) {
        queue.async {
            reply(self.session.heartbeat() ? nil : self.session.failure)
            self.finishIfReleased()
        }
    }

    public func releaseFans(_ reply: @escaping (String?) -> Void) {
        queue.async {
            self.session.release()
            reply(self.session.state == .ended ? nil : self.session.failure)
            self.finishIfReleased()
        }
    }

    public func checkOnQueue() {
        dispatchPrecondition(condition: .onQueue(queue))
        session.check()
        finishIfReleased()
    }

    public func releaseOnQueue() {
        dispatchPrecondition(condition: .onQueue(queue))
        session.release()
        finishIfReleased()
    }

    private func finishIfReleased() {
        if !ended && session.state == .ended {
            ended = true
            onEnd()
        }
    }
}
