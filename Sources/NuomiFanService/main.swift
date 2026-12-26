import Foundation
import FanCore
import IOKit.pwr_mgt

// /var/run is root-owned and cleared at reboot. launchd watches this file
// so a replacement worker knows when an interrupted handoff needs recovery.
private enum Claim {
    static var exists: Bool { access(FanService.marker, F_OK) == 0 }
    static func begin() throws {
        let fd = open(FanService.marker, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY, 0o600)
        guard fd != -1 else { throw CocoaError(.fileWriteNoPermission) }
        close(fd)
    }

    static func clear() {
        if exists { _ = unlink(FanService.marker) }
    }
}

private final class Worker: NSObject, NSXPCListenerDelegate {
    let queue = DispatchQueue(label: "local.nuomi.fans.watchdog")
    private let modeQueue = DispatchQueue(label: "local.nuomi.power.mode")
    let listener = NSXPCListener(machServiceName: FanService.id)
    let timer: DispatchSourceTimer
    private let uid: uid_t
    private let requirement: String
    private var endpoint: FanEndpoint?
    private var client: NSXPCConnection?
    private var lastChange = ContinuousClock.now
    private var stopping = false
    private var sleeping = false
    private var signals: [DispatchSourceSignal] = []
    private var power: io_connect_t = 0
    private var notifications: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private let temperatures = TemperatureReader()

    init(uid: uid_t, requirement: String) {
        self.uid = uid
        self.requirement = requirement
        timer = DispatchSource.makeTimerSource(queue: queue)
    }

    func start() {
        // Only recover if a previous process recorded its claim before writing.
        // Reject new clients until both automatic mode reads have succeeded.
        if Claim.exists { recover() }
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                stopping = true
                endpoint?.releaseOnQueue()
                if !Claim.exists { exit(0) }
            }
            source.resume()
            signals.append(source)
        }
        power = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &notifications, {
            ref, _, event, argument in
            guard let ref else { return }
            let worker = Unmanaged<Worker>.fromOpaque(ref).takeUnretainedValue()
            worker.powerEvent(event, cookie: Int(bitPattern: argument))
        }, &notifier)
        if let notifications { IONotificationPortSetDispatchQueue(notifications, queue) }
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(80))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        listener.delegate = self
        listener.resume()
    }

    // IOKit messages from IOMessage.h. The macros use iokit_common_msg,
    // which is unavailable from Swift.
    private func powerEvent(_ event: UInt32, cookie: Int) {
        switch event {
        case 0xe000_0270: // kIOMessageCanSystemSleep
            IOAllowPowerChange(power, cookie)
        case 0xe000_0280: // kIOMessageSystemWillSleep
            sleeping = true
            endpoint?.releaseOnQueue()
            IOAllowPowerChange(power, cookie)
        case 0xe000_0300, 0xe000_0290: // powered on / sleep cancelled
            sleeping = false
        default: break
        }
    }

    private func tick() {
        if let endpoint {
            if endpoint.session?.state == .ready && lastChange.duration(to: .now) >= .seconds(6) {
                endpoint.releaseOnQueue()
            } else {
                endpoint.checkOnQueue()
            }
        } else if Claim.exists {
            recover()
        } else if stopping || lastChange.duration(to: .now) >= .seconds(20) {
            exit(0)
        }
    }

    private func recover() {
        do {
            try FanHardware().recoverAfterCrash()
            Claim.clear()
        } catch { /* timer retries while the claim remains */ }
    }

    private func monitoringAvailable() -> Bool {
        guard !sleeping && !stopping && power != 0 && notifications != nil else { return false }
        let values = temperatures.read()
        // A high reading is valid. Only missing telemetry prevents control.
        return temperatures.hasAllProbes && values.cpu != nil && values.gpu != nil
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == uid else { return false }
        return queue.sync {
            guard !stopping, !sleeping else { return false }
            connection.setCodeSigningRequirement(requirement)
            let endpoint = FanEndpoint(queue: queue, acquire: { [weak self, weak connection] endpoint in
                guard let self, let connection, self.endpoint == nil, !self.stopping, !self.sleeping,
                      !Claim.exists, let device = try? FanHardware(willTakeControl: Claim.begin) else { return nil }
                self.endpoint = endpoint
                self.client = connection
                self.lastChange = .now
                return FanSession(device: device, thermalOK: { [weak self] in self?.monitoringAvailable() == true })
            }, setMode: { [modeQueue] mode, reply in
                // Never wait for pmset on the watchdog / fan lease queue.
                modeQueue.async { reply(PowerModeCommand.set(mode)) }
            }, onEnd: { [weak self] in
                Claim.clear()
                self?.lastChange = .now
                self?.client = nil
                self?.endpoint = nil
            })
            lastChange = .now
            endpoint.bind(connection)
            connection.resume()
            return true
        }
    }
}

let args = CommandLine.arguments
guard geteuid() == 0, args.count == 3, let owner = uid_t(args[1]), owner > 0,
      let requirement = FanService.requirement(hash: args[2]) else { exit(EX_NOPERM) }
private let worker = Worker(uid: owner, requirement: requirement)
worker.start()
dispatchMain()
