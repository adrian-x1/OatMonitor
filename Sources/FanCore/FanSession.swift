import Foundation

/// Confined to the worker's serial queue. Each connection can own one lease.
/// Once revoked it cannot be renewed by late IPC or an automatic reconnect.
public final class FanSession {
    public enum State: Equatable { case ready, controlling, releasing, ended }
    public private(set) var state: State = .ready
    public private(set) var reason: String?
    private let device: FanDevice
    private let monitoringAvailable: () -> Bool
    private static let monitoringFailure = "温度探头或电源监测不可用"
    private let clock: () -> Duration
    private var deadline: Duration = .zero
    private var lastTarget: (Int, Int)?
    private var lastWrite: Duration?
    private var lastSeenRunning: [Duration] = [.zero, .zero]

    public init(device: FanDevice, thermalOK: @escaping () -> Bool,
                clock: @escaping () -> Duration = FanSession.makeClock()) {
        self.device = device
        self.monitoringAvailable = thermalOK
        self.clock = clock
    }

    // ContinuousClock advances across sleep and has no wall-clock jumps.
    public static func makeClock() -> () -> Duration {
        let origin = ContinuousClock.now
        return { origin.duration(to: .now) }
    }

    public var failure: String { reason ?? "控制已结束，请重新选择" }

    @discardableResult
    public func set(left: Int, right: Int) -> Bool {
        let now = clock()
        guard state == .ready || state == .controlling else { return false }
        if state == .controlling && now >= deadline { return fail("连接超时，已停止调速") }
        guard monitoringAvailable() else { return fail(Self.monitoringFailure) }
        let target = (left, right)
        if let previous = lastTarget, previous == target { return heartbeat() }
        if let lastWrite, now - lastWrite < .milliseconds(100) {
            return fail("调节过快，已停止调速")
        }
        do {
            try device.apply(left: left, right: right)
            guard device.ownsFans else { return fail("未能确认风扇控制") }
            if state == .ready {
                lastSeenRunning = [now, now]
            }
            state = .controlling
            deadline = now + .seconds(6)
            lastTarget = target
            lastWrite = now
            return true
        } catch {
            return fail(error.localizedDescription)
        }
    }

    @discardableResult
    public func heartbeat() -> Bool {
        guard state == .controlling else { return false }
        let now = clock()
        guard now < deadline else { return fail("连接超时，已停止调速") }
        deadline = now + .seconds(6)
        return true
    }

    /// Runs independently of UI visibility, sampling preferences and heartbeats.
    public func check() {
        if state == .releasing { release(); return }
        guard state == .controlling else { return }
        let now = clock()
        if now >= deadline { fail("连接超时，已停止调速"); return }
        if !monitoringAvailable() { fail(Self.monitoringFailure); return }
        do {
            let readings = try device.read()
            guard readings.count == 2, readings.allSatisfy({ $0.mode == 1 }) else {
                fail("风扇模式已改变")
                return
            }
            for (i, reading) in readings.enumerated() {
                if reading.rpm > 0 { lastSeenRunning[i] = now }
                if now - lastSeenRunning[i] >= .seconds(10) {
                    fail("未检测到风扇转动")
                    return
                }
            }
        } catch { fail(error.localizedDescription) }
    }

    @discardableResult private func fail(_ message: String) -> Bool {
        reason = message
        release()
        return false
    }

    /// Idempotent. A failed release is retried on every timer tick, even when
    /// the app is gone. The worker must not report success until both read back.
    public func release() {
        guard state != .ended else { return }
        state = .releasing
        do {
            try device.restore()
            if !device.ownsFans { state = .ended }
        } catch { reason = "正在重试交还系统控制" }
    }
}
