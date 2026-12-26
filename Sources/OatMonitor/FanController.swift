import FanCore
import Foundation
import SwiftUI

enum FanMode: String, CaseIterable {
    case system = "系统"
    case maximum = "最大"
    case manual = "手动"
}

private actor FanProbe {
    private var device: FanHardware?
    func read() throws -> [FanReading] {
        let hardware: FanHardware
        if let existing = device {
            hardware = existing
        } else {
            hardware = try FanHardware()
            device = hardware
        }
        return try hardware.read()
    }
}

@MainActor
protocol FanLink: AnyObject {
    var failed: ((String) -> Void)? { get set }
    func set(left: Int, right: Int, accepted: @escaping () -> Void)
    func renew()
    func close()
}

@MainActor
private final class FanConnection: FanLink {
    private let xpc: NSXPCConnection
    var failed: ((String) -> Void)?

    init(requirement: String) {
        xpc = NSXPCConnection(machServiceName: FanService.id, options: .privileged)
        xpc.remoteObjectInterface = NSXPCInterface(with: FanControlIPC.self)
        xpc.setCodeSigningRequirement(requirement)
        let lost: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.failed?("风扇助手已断开，请检查系统后台项目") }
        }
        xpc.interruptionHandler = lost
        xpc.invalidationHandler = lost
        xpc.resume()
    }

    private func proxy() -> FanControlIPC? {
        xpc.remoteObjectProxyWithErrorHandler { [weak self] _ in
            Task { @MainActor in self?.failed?("无法连接风扇助手，请检查系统后台项目") }
        } as? FanControlIPC
    }

    func set(left: Int, right: Int, accepted: @escaping () -> Void) {
        proxy()?.setFans(Int32(left), right: Int32(right)) { [weak self] error in
            Task { @MainActor in
                if let error { self?.failed?(error) } else { accepted() }
            }
        }
    }

    func renew() {
        proxy()?.renew { [weak self] error in
            guard let error else { return }
            Task { @MainActor in self?.failed?(error) }
        }
    }

    func close() {
        failed = nil
        // Explicit release on normal exit. If that message cannot be delivered,
        // disconnect and the independent lease deadline cover the same path.
        let connection = xpc
        proxy()?.releaseFans { _ in connection.invalidate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { connection.invalidate() }
    }
}

@MainActor
final class FanController: ObservableObject {
    @Published private(set) var mode: FanMode = .system {
        didSet { if oldValue != mode { onModeChange?() } }
    }
    @Published private(set) var readings: [FanReading] = []
    @Published private(set) var fresh = false
    @Published private(set) var percentages: [Double] = [70, 70]
    @Published private(set) var busy = false
    var onFailure: ((String) -> Void)?
    var onModeChange: (() -> Void)?
    var onReadingsChange: (() -> Void)?
    var activeMaxRPM: Int? {
        let peak = readings.map(\.rpm).max() ?? 0
        return peak > 0 ? peak : nil
    }
    private var externalControl: Bool {
        mode == .system && !busy && readings.contains(where: { $0.mode != 0 })
    }
    var statusText: String? {
        if externalControl { return "尚未交还系统，请检查其他风扇工具" }
        return busy ? "正在切换…" : nil
    }
    private var hasValidReadings: Bool {
        readings.count == 2 && readings.allSatisfy { $0.maximum > 0 && $0.minimum >= 0 && $0.minimum <= $0.maximum }
    }
    var canControl: Bool { fresh && hasValidReadings && !externalControl }
    var showsControlAvailable: Bool { hasValidReadings && !externalControl }

    private let read: () async throws -> [FanReading]
    private let connect: () async throws -> FanLink
    private var link: FanLink?
    private var observing: Task<Void, Never>?
    private var panelVisible = false
    private var statusMonitoring = false
    private var observingFast = false
    private var pulse: Task<Void, Never>?
    private var sender: Task<Void, Never>?
    private var session = UUID()
    private var pending: FanMode?
    private var inFlight = false
    private var lastSent: ContinuousClock.Instant?
    private var scheduleTimeout: Task<Void, Never>?

    convenience init() {
        let probe = FanProbe()
        self.init(read: { try await probe.read() }, connect: {
            let requirement = try await Task.detached(priority: .userInitiated) {
                try FanInstaller.prepare()
            }.value
            return FanConnection(requirement: requirement)
        })
    }

    init(read: @escaping () async throws -> [FanReading], connect: @escaping () async throws -> FanLink) {
        self.read = read
        self.connect = connect
    }

    func setVisible(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        fresh = false
        syncObserving(restartImmediately: visible)
    }

    func setStatusMonitoring(_ enabled: Bool) {
        guard statusMonitoring != enabled else { return }
        statusMonitoring = enabled
        syncObserving(restartImmediately: false)
    }

    private func syncObserving(restartImmediately: Bool) {
        guard panelVisible || statusMonitoring else {
            observing?.cancel()
            observing = nil
            observingFast = false
            return
        }
        let wantFast = panelVisible
        if observing != nil && !restartImmediately && observingFast == wantFast {
            return
        }
        observing?.cancel()
        observingFast = wantFast
        observing = Task { [weak self, read] in
            while !Task.isCancelled {
                let values = try? await read()
                guard !Task.isCancelled, let self else { return }
                if let values, values.count == 2 {
                    let changed = readings != values
                    if changed { readings = values }
                    if panelVisible && !fresh { fresh = true }
                    if changed { onReadingsChange?() }
                } else {
                    fresh = false
                    // Passive probes can fail repeatedly. Only interrupt an actual control request.
                    if busy || mode != .system {
                        stop(Self.unavailable)
                    }
                    if !readings.isEmpty {
                        readings = []
                        onReadingsChange?()
                    }
                }
                let cadence: Duration = (panelVisible || activeMaxRPM != nil) ? .seconds(1) : .seconds(2)
                try? await Task.sleep(for: cadence, tolerance: .milliseconds(50))
            }
        }
    }

    private static let unavailable = "暂时无法读取两只风扇"

    func select(_ next: FanMode) {
        guard next != .system else { stop(); return }
        guard canControl, !busy, next != mode, hasValidReadings else { return }
        busy = true
        if next == .manual && mode == .system {
            percentages = readings.map { min(100, max(70, (Double($0.rpm) * 100 / Double($0.maximum)).rounded(.up))) }
        }
        pending = next
        if link != nil {
            sendLatest()
            return
        }
        connectAndSend()
    }

    func enterManual(index: Int, percent: Double, linked: Bool) {
        guard canControl, !busy, percent.isFinite, hasValidReadings,
              readings.indices.contains(index) else { return }
        if mode == .manual {
            if linked { adjustBoth(percent: percent) } else { adjust(index, percent: percent) }
            return
        }
        var nextTargets = readings.map { reading -> Double in
            if mode == .maximum { return 100 }
            let current = (Double(reading.rpm) * 100 / Double(reading.maximum)).rounded(.up)
            let floor = 100 * Double(reading.minimum) / Double(reading.maximum)
            return min(100, max(floor, current))
        }
        if linked {
            for i in 0..<2 {
                let floor = 100 * Double(readings[i].minimum) / Double(readings[i].maximum)
                nextTargets[i] = min(100, max(floor, percent))
            }
        } else {
            let floor = 100 * Double(readings[index].minimum) / Double(readings[index].maximum)
            nextTargets[index] = min(100, max(floor, percent))
        }
        percentages = nextTargets
        pending = .manual
        if link != nil {
            // Helper is already connected (e.g. Maximum -> Manual): transition
            // optimistically so a continuous slider drag is never interrupted.
            // Assigning `mode` triggers `didSet` -> `onModeChange?()`.
            mode = .manual
            sendLatest()
            return
        }
        busy = true
        onModeChange?()
        connectAndSend()
    }

    private func connectAndSend() {
        let id = UUID()
        session = id
        Task { [weak self, connect] in
            do {
                let channel = try await connect()
                guard let self, self.session == id else { channel.close(); return }
                self.link = channel
                channel.failed = { [weak self] problem in
                    guard self?.session == id else { return }
                    self?.stop(problem)
                }
                self.sendLatest()
            } catch {
                if self?.session == id { self?.stop(error.localizedDescription) }
            }
        }
    }

    func adjust(_ index: Int, percent: Double) {
        guard mode == .manual, !busy, canControl, link != nil, percent.isFinite,
              hasValidReadings, readings.indices.contains(index) else { return }
        let value = readings[index]
        guard value.maximum > 0 else { return }
        let limit = 100 * Double(value.minimum) / Double(value.maximum)
        let clamped = min(100, max(limit, percent))
        guard clamped != percentages[index] else { return }
        percentages[index] = clamped
        pending = .manual
        onModeChange?()
        sendLatest()
    }

    func adjustBoth(percent: Double) {
        guard mode == .manual, !busy, canControl, link != nil, percent.isFinite,
              hasValidReadings else { return }
        var changed = false
        for index in 0..<2 {
            let value = readings[index]
            guard value.maximum > 0 else { return }
            let limit = 100 * Double(value.minimum) / Double(value.maximum)
            let clamped = min(100, max(limit, percent))
            if clamped != percentages[index] {
                percentages[index] = clamped
                changed = true
            }
        }
        guard changed else { return }
        pending = .manual
        onModeChange?()
        sendLatest()
    }

    // Coalesce drags, including the final position. Never queue a second
    // outstanding write, never issue more than four target updates a second.
    private func sendLatest() {
        guard !inFlight, sender == nil, link != nil, pending != nil else { return }
        let id = session
        sender = Task { [weak self] in
            if let last = self?.lastSent {
                try? await Task.sleep(until: last.advanced(by: .milliseconds(250)), clock: .continuous)
            }
            guard !Task.isCancelled, let self, self.session == id else { return }
            sender = nil
            guard let link, let next = pending, hasValidReadings else { stop(Self.unavailable); return }
            pending = nil
            let rpm = readings.enumerated().map { i, reading -> Int in
                if next == .maximum { return reading.maximum }
                let value = Int((self.percentages[i] * Double(reading.maximum) / 100).rounded())
                return min(reading.maximum, max(reading.minimum, value))
            }
            inFlight = true
            scheduleTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled && self?.session == id { self?.stop("风扇助手响应超时") }
            }
            link.set(left: rpm[0], right: rpm[1]) { [weak self] in
                guard let self, self.session == id else { return }
                self.scheduleTimeout?.cancel()
                self.inFlight = false
                self.lastSent = .now
                self.mode = next
                if self.pending == nil { self.busy = false }
                self.beginHeartbeat()
                self.sendLatest()
            }
        }
    }

    private func beginHeartbeat() {
        guard pulse == nil else { return }
        let id = session
        pulse = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(80))
                guard !Task.isCancelled, self?.session == id else { return }
                self?.link?.renew()
            }
        }
    }

    func stop(_ reason: String? = nil) {
        session = UUID()
        pulse?.cancel()
        sender?.cancel()
        scheduleTimeout?.cancel()
        pulse = nil
        sender = nil
        scheduleTimeout = nil
        pending = nil
        lastSent = nil
        inFlight = false
        link?.close()
        link = nil
        mode = .system
        busy = false
        if let reason { onFailure?(reason) }
    }
}
