import AppKit
import SwiftUI
import FanCore

struct SamplePoint {
    let date: Date
    let cpu: Double?
    let gpu: Double?
}

private actor SummaryWorker {
    private let reader = SystemReader()
    func reading(power: (@Sendable ([String]) -> [String: Double])?) -> (SystemReading, Double?) {
        (reader.read(), power?(["PSTR"])["PSTR"])
    }
}

private actor SamplerWorker {
    private let sampler = Sampler()

    func reading() -> Report {
        autoreleasepool { Report(sampler.read()) }
    }
}

@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var report: Report?
    private var cachedReport: Report?
    private let cacheTTL: TimeInterval = 15
    var displayReport: Report? {
        if let report { return report }
        guard !paused, let cachedReport,
              Date().timeIntervalSince(cachedReport.snapshot.date) <= cacheTTL else { return nil }
        return cachedReport
    }
    private(set) var history: [SamplePoint] = []
    @Published private(set) var paused = false
    private(set) var targets: [String: NSRunningApplication] = [:]
    @Published var pinned = false {
        didSet { onPin?(pinned) }
    }
    private(set) var system: SystemReading?
    var onSummary: (() -> Void)?
    var onPin: ((Bool) -> Void)?
    private var windowVisible = false
    private var panelVisible = false
    private var enabled = false
    var visible: Bool { windowVisible || panelVisible }
    var scansProcesses: Bool { visible && !powerPanel && !(powerPopover && windowVisible) }
    let interval = 2
    let thermal = ThermalFeed()
    let fans = FanController()
    let power = PowerFeed()
    var readPowerKeys: @Sendable ([String]) -> [String: Double] = { SMCReadOnlyClient.read($0) }
    private var backgroundWatts: Double?
    var showPowerWatts = false {
        didSet { if !showPowerWatts { backgroundWatts = nil } }
    }
    var statusWatts: Double? {
        guard enabled, !paused, showPowerWatts else { return nil }
        return power.demand == .off ? backgroundWatts : power.sample?.system
    }
    private var powerPanel = false
    private var powerPopover = false

    func powerPanelChanged(_ open: Bool) {
        let before = scansProcesses
        powerPanel = open
        if before != scansProcesses { restartResources() }
        syncPower()
    }

    func powerPopoverChanged(_ open: Bool) {
        let before = scansProcesses
        powerPopover = open
        if before != scansProcesses { restartResources() }
        syncPower()
    }

    private func syncPower() {
        if !enabled || paused || powerPanel || visible { backgroundWatts = nil }
        if !enabled || paused { power.update(.off) }
        else if powerPanel || (powerPopover && windowVisible) { power.update(.detail) }
        else { power.update(visible ? .overview : .off) }
    }

    private var loop: Task<Void, Never>?

    func visibilityChanged(_ visible: Bool) {
        let before = scansProcesses
        windowVisible = visible
        if before != scansProcesses { restartResources() }
        syncPower()
    }

    func panelVisibilityChanged(_ visible: Bool) {
        let before = scansProcesses
        panelVisible = visible
        if before != scansProcesses { restartResources() }
        syncPower()
    }

    func togglePause() {
        paused.toggle()
        if paused {
            cachedReport = nil
            stop()
        } else {
            start()
        }
        onSummary?()
    }

    func stop() {
        enabled = false
        cachedReport = nil
        syncPower()
        thermal.stop()
        loop?.cancel()
        loop = nil
    }

    func start() {
        guard !enabled, !paused else { return }
        enabled = true
        power.onSample = { [weak self] in
            guard let self, showPowerWatts else { return }
            onSummary?()
        }
        syncPower()
        thermal.start()
        restartResources()
    }

    // The status item only needs VM counters and temperatures. A new detailed
    // worker gets its own CPU/GPU baselines, never spanning an idle interval.
    private func restartResources() {
        loop?.cancel()
        guard enabled, !paused else { return }
        // Keep the dashboard behind its popover stable while process sampling is suspended.
        if !windowVisible || scansProcesses {
            history.removeAll(keepingCapacity: true)
            targets.removeAll()
            report = nil
        }
        loop = Task { [weak self, visible = scansProcesses, interval] in
            let clock = ContinuousClock()
            var next = clock.now
            let details = visible ? SamplerWorker() : nil
            let summary = SummaryWorker()
            var warmingUp = visible
            while !Task.isCancelled {
                if let details {
                    let result = await details.reading()
                    guard !Task.isCancelled, let self else { return }
                    accept(result)
                } else {
                    let needsWatts = self?.showPowerWatts == true && self?.power.demand == .off
                    let (result, watts) = await summary.reading(power: needsWatts ? self?.readPowerKeys : nil)
                    guard !Task.isCancelled, let self else { return }
                    system = result
                    if showPowerWatts && power.demand == .off { backgroundWatts = watts }
                }
                self?.onSummary?()
                // A single short initial interval gives the popover a rate
                // without presenting a cached value as current.
                next += warmingUp ? .milliseconds(650) : .seconds(interval)
                warmingUp = false
                if next < clock.now { next = clock.now + .seconds(interval) }
                try? await clock.sleep(until: next, tolerance: .milliseconds(45))
            }
        }
    }

    private func accept(_ report: Report) {
        let data = report.snapshot
        system = data.system
        var next = history.filter { data.date.timeIntervalSince($0.date) <= 60 }
        next.append(SamplePoint(date: data.date, cpu: data.system.cpuPercent, gpu: data.gpu.utilization))
        history = Array(next.suffix(31))
        let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let lookup = Dictionary(regular.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var apps: [String: NSRunningApplication] = [:]
        for entry in report.memory.leaders + report.cpu.leaders + report.gpu.leaders {
            guard let app = entry.app, app.bundleURL != nil, apps[app.id] == nil else { continue }
            for pid in app.pids {
                if let target = lookup[pid], Self.matches(target, reading: app) {
                    apps[app.id] = target
                    break
                }
            }
        }
        targets = apps
        cachedReport = report
        self.report = report
    }

    // Never address a helper, service, or arbitrary PID. Keep the same running
    // application reference through confirmation, even if the ranking changes.
    static func matches(_ target: NSRunningApplication, reading: AppReading) -> Bool {
        guard !target.isTerminated, target.activationPolicy == .regular,
              target.processIdentifier != getpid(),
              reading.pids.contains(target.processIdentifier),
              let url = target.bundleURL, url.path == reading.bundleURL?.path else { return false }
        return !["com.apple.finder", "com.apple.dock", "com.apple.loginwindow",
                 "com.apple.systemuiserver", "com.apple.WindowManager"].contains(target.bundleIdentifier ?? "")
    }
}

private actor PowerWorker {
    private let reader = PowerReader()
    private let controller = ChargeToFullController()

    func read(detail: Bool) -> (PowerSample, ChargeStatus)? {
        guard !Task.isCancelled else { return nil }
        let sample = reader.read(detail: detail)
        return (sample, controller.status(sample, now: ProcessInfo.processInfo.systemUptime))
    }

    func perform(_ action: ChargeAction) -> Bool {
        controller.perform(action, sample: reader.read(detail: false), now: ProcessInfo.processInfo.systemUptime)
    }
}

@MainActor
final class PowerFeed: ObservableObject {
    enum Demand { case off, overview, detail }
    @Published private(set) var sample: PowerSample?
    @Published private(set) var charge = ChargeStatus()
    @Published private(set) var flow: PowerFlow?
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    private(set) var demand: Demand = .off
    let modes = PowerModeController()
    var onSample: (() -> Void)?
    private let worker = PowerWorker()
    private var loop: Task<Void, Never>?
    private var history = FlowHistory()

    func update(_ next: Demand) {
        guard next != demand else { return }
        demand = next
        loop?.cancel()
        loop = nil
        modes.setActive(next != .off)
        if next != .detail {
            history = FlowHistory()
            flow = nil
            sample = nil
        }
        if next == .off {
            charge = ChargeStatus()
            error = nil
            return
        }
        restart()
    }

    private func restart() {
        loop?.cancel()
        guard demand != .off else { return }
        let detail = demand == .detail
        loop = Task { [weak self, worker] in
            let clock = ContinuousClock()
            while !Task.isCancelled {
                let next = clock.now + .seconds(2)
                guard let (sample, charge) = await worker.read(detail: detail), !Task.isCancelled else { return }
                self?.accept(sample, charge: charge)
                try? await clock.sleep(until: next, tolerance: .milliseconds(45))
            }
        }
    }

    private func accept(_ sample: PowerSample, charge: ChargeStatus) {
        if demand == .detail {
            flow = history.update(sample, at: ProcessInfo.processInfo.systemUptime)
            modes.refresh()
        }
        self.sample = sample
        onSample?()
        if self.charge != charge { self.charge = charge }
    }

    func performCharge() {
        guard !busy, demand != .off else { return }
        busy = true
        error = nil
        Task { [action = charge.action] in
            let success = await worker.perform(action)
            if !success && demand != .off { error = "未能确认充电上限，请检查系统电源设置" }
            busy = false
            restart()
        }
    }
}
