import notify
import Foundation
import FanCore
import PowerUIBridge

enum ChargeAction: Equatable {
    case hidden, start, cancel(Int), progress
}

struct ChargeState {
    var supported = false
    var enabled = 0
    var limit = 100
    var allowed = false

    static func read() -> Self {
        let value = OatReadCharge()
        return Self(supported: value.supported.boolValue, enabled: value.enabled, limit: value.limit, allowed: value.allowed.boolValue)
    }

    func action(_ sample: PowerSample, previous: Int?, grace: Bool) -> ChargeAction {
        guard supported, sample.connected, !sample.isCharged,
              let level = sample.percentage, level < 100 else { return .hidden }
        if enabled == 3 || grace {
            if let previous, (80...95).contains(previous) { return .cancel(previous) }
            return .progress
        }
        if enabled == 1 && (1..<100).contains(limit) { return .start }
        return enabled == 0 && !sample.isCharging && allowed ? .start : .hidden
    }
}

struct ChargeBridge {
    let read: () -> ChargeState
    let disable: () -> Bool
    let charge: () -> Bool
    let enable: () -> Bool
    let set: (Int) -> Bool
    static let live = Self(read: ChargeState.read, disable: OatDisableMCL, charge: OatEnableCharging,
                           enable: OatEnableMCL, set: { OatSetLimit(UInt8($0)) })
}

struct ChargeStatus: Equatable {
    var action: ChargeAction = .hidden
    var limit = 100
}

/// Access from the sampling actor only, including override and restoration.
final class ChargeToFullController {
    private let defaults: UserDefaults
    private let bridge: ChargeBridge
    private let key = "previousMCLLimit"
    private var graceEnd: TimeInterval = 0

    init(defaults: UserDefaults = .standard, bridge: ChargeBridge = .live) {
        self.defaults = defaults
        self.bridge = bridge
    }

    func status(_ sample: PowerSample, now: TimeInterval) -> ChargeStatus {
        let state = bridge.read()
        let grace = now < graceEnd
        if !sample.connected { graceEnd = 0 }
        if state.supported && state.enabled != 3 && (!grace || !sample.connected),
           defaults.object(forKey: key) != nil { defaults.removeObject(forKey: key) }
        let action = state.action(sample, previous: defaults.integer(forKey: key), grace: grace)
        return ChargeStatus(action: action, limit: state.enabled == 1 && !grace ? state.limit : 100)
    }

    func perform(_ action: ChargeAction, sample: PowerSample, now: TimeInterval) -> Bool {
        let current = status(sample, now: now)
        guard action == current.action else { return false }
        switch action {
        case .start:
            if current.limit < 100 {
                defaults.set(current.limit, forKey: key)
                guard bridge.disable() else { defaults.removeObject(forKey: key); return false }
            } else if !bridge.charge() { return false }
            graceEnd = now + 20
        case .cancel(let target):
            guard bridge.enable() else { return false }
            func restored() -> Bool {
                var state = bridge.read()
                if !state.supported { usleep(20_000); state = bridge.read() }
                return state.supported && state.enabled == 1 && state.limit == target
            }
            guard restored() || (bridge.set(target) && restored()) else { return false }
            defaults.removeObject(forKey: key)
            graceEnd = 0
        default: return false
        }
        return true
    }
}

enum EnergyMode: Int32, CaseIterable {
    case automatic, low, high
    var title: String {
        switch self {
        case .automatic: "自动"
        case .low: "低电量"
        case .high: "高电量"
        }
    }
}

private actor ModeReader {
    static let highSupported: Bool = {
        #if arch(arm64)
        PowerModeCommand.supportsHigh()
        #else
        false
        #endif
    }()
    private var cached: EnergyMode?
    private var expiry = ContinuousClock.now

    func read(force: Bool) -> (EnergyMode?, Bool) {
        if force || ContinuousClock.now >= expiry {
            cached = PowerModeCommand.read().flatMap(EnergyMode.init(rawValue:))
            expiry = .now + .seconds(5)
        }
        return (cached, Self.highSupported)
    }
}

@MainActor
final class PowerModeController: ObservableObject {
    @Published private(set) var mode: EnergyMode = .automatic
    @Published private(set) var supportsHigh = false
    @Published private(set) var busy = false
    var onFailure: ((String) -> Void)?
    var prepareHelper: () async throws -> String = {
        try await Task.detached { try FanInstaller.prepare() }.value
    }
    private var active = false
    private var highToken: Int32 = -1
    private var lowToken: NSObjectProtocol?
    private var generation = 0
    private let reader = ModeReader()
    private var connection: (id: UUID, link: NSXPCConnection)?

    func setActive(_ value: Bool) {
        guard value != active else { return }
        active = value
        generation += 1
        if value {
            lowToken = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange,
                                                                  object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh(force: true) }
            }
            notify_register_dispatch("com.apple.system.highpowermode", &highToken, .main) { [weak self] _ in
                Task { @MainActor in self?.refresh(force: true) }
            }
            refresh()
        } else {
            if let lowToken { NotificationCenter.default.removeObserver(lowToken) }
            lowToken = nil
            if highToken >= 0 { notify_cancel(highToken); highToken = -1 }
        }
    }

    func refresh(force: Bool = false) {
        guard active, !busy else { return }
        let version = generation
        Task {
            let (value, high) = await reader.read(force: force)
            guard version == generation, active, !busy else { return }
            supportsHigh = high
            mode = ProcessInfo.processInfo.isLowPowerModeEnabled ? .low : value ?? .automatic
        }
    }

    func select(_ target: EnergyMode) {
        guard active, !busy, target != mode, target != .high || supportsHigh else { return }
        generation += 1
        let previous = mode
        busy = true
        mode = target
        Task {
            let failure: String?
            do {
                let requirement = try await prepareHelper()
                failure = await request(target, requirement: requirement)
            } catch { failure = error.localizedDescription }
            if let failure {
                mode = previous
                onFailure?(failure)
            } else {
                try? await Task.sleep(for: .milliseconds(700))
            }
            busy = false
            refresh(force: true)
        }
    }

    private func request(_ target: EnergyMode, requirement: String) async -> String? {
        let link = NSXPCConnection(machServiceName: FanService.id, options: .privileged)
        let id = UUID()
        connection = (id, link)
        link.remoteObjectInterface = NSXPCInterface(with: FanControlIPC.self)
        link.setCodeSigningRequirement(requirement)
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let finish: @Sendable (String?) -> Void = { message in
                Task { @MainActor in
                    guard self.connection?.id == id else { return }
                    self.connection?.link.invalidate()
                    self.connection = nil
                    continuation.resume(returning: message)
                }
            }
            link.resume()
            let remote = link.remoteObjectProxyWithErrorHandler { _ in finish("无法连接电源助手") }
            (remote as? FanControlIPC)?.setPowerMode(target.rawValue, reply: finish)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish("切换电源模式超时") }
        }
    }
}
