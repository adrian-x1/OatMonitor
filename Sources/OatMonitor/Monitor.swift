import AppKit
import SwiftUI

struct SamplePoint {
    let date: Date
    let cpu: Double?
    let gpu: Double?
}

private actor SummaryWorker {
    private let reader = SystemReader()
    func reading() -> SystemReading { reader.read() }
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
    let interval = 2
    let thermal = ThermalFeed()
    let fans = FanController()
    private var loop: Task<Void, Never>?

    func visibilityChanged(_ visible: Bool) {
        let before = self.visible
        windowVisible = visible
        if before != self.visible { restartResources() }
    }

    func panelVisibilityChanged(_ visible: Bool) {
        let before = self.visible
        panelVisible = visible
        if before != self.visible { restartResources() }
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
        thermal.stop()
        loop?.cancel()
        loop = nil
    }

    func start() {
        guard !enabled, !paused else { return }
        enabled = true
        thermal.start()
        restartResources()
    }

    // The status item only needs VM counters and temperatures. A new detailed
    // worker gets its own CPU/GPU baselines, never spanning an idle interval.
    private func restartResources() {
        loop?.cancel()
        guard enabled, !paused else { return }
        history.removeAll(keepingCapacity: true)
        targets.removeAll()
        report = nil
        loop = Task { [weak self, visible, interval] in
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
                    let result = await summary.reading()
                    guard !Task.isCancelled, let self else { return }
                    system = result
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
