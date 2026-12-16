import AppKit
import SwiftUI

struct SamplePoint {
    let date: Date
    let cpu: Double?
    let gpu: Double?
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
    private(set) var history: [SamplePoint] = []
    @Published private(set) var paused = false
    private(set) var targets: [String: NSRunningApplication] = [:]
    @Published var pinned = false {
        didSet {
            NSApp.mainWindow?.level = pinned ? .floating : .normal
        }
    }
    private(set) var visible = true
    let interval = 2
    let thermal = ThermalFeed()

    func visibilityChanged(_ visible: Bool) {
        guard visible != self.visible else { return }
        self.visible = visible
        if visible { start() } else { stop() }
    }

    private var loop: Task<Void, Never>?

    func togglePause() {
        paused.toggle()
        if paused {
            stop()
        } else {
            start()
        }
    }

    func stop() {
        thermal.stop()
        loop?.cancel()
        loop = nil
    }

    func start() {
        guard loop == nil, visible, !paused else { return }
        thermal.start()
        history.removeAll()
        loop = Task { [weak self] in
            let worker = SamplerWorker()
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                let reading = await worker.reading()
                guard !Task.isCancelled, let self else { break }
                accept(reading)
                next += .seconds(interval)
                if next < clock.now { next = clock.now + .seconds(interval) }
                try? await clock.sleep(until: next, tolerance: .milliseconds(50))
            }
        }
    }

    private func accept(_ report: Report) {
        let data = report.snapshot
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

final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct MonitorApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) var delegate
    @StateObject private var model = Monitor()
    @AppStorage("tech") private var tech = false

    var body: some Scene {
        Window("糯米监视器", id: "nuomi") {
            Dashboard(model: model, tech: $tech)
                .frame(minWidth: 848, idealWidth: 946, maxWidth: 1280, minHeight: 610, idealHeight: 633, maxHeight: 750)
                .background(Palette.canvas.ignoresSafeArea())
                .preferredColorScheme(tech ? .dark : .light)
                .onAppear {
                    model.start()
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { notification in
                    guard let window = notification.object as? NSWindow,
                          window.identifier?.rawValue == "nuomi" || window.title == "糯米监视器",
                          window.sheetParent == nil else { return }
                    model.visibilityChanged(window.occlusionState.contains(.visible) && !window.isMiniaturized)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
                    model.visibilityChanged(false)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)) { _ in
                    model.visibilityChanged(NSApp.windows.contains { $0.title == "糯米监视器" && $0.occlusionState.contains(.visible) })
                }
                .onDisappear { model.stop() }
        }
        .defaultSize(width: 946, height: 633)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("监测") {
                Button(model.paused ? "继续监测" : "暂停监测") { model.togglePause() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Toggle("窗口置顶", isOn: $model.pinned)
                    .keyboardShortcut("t", modifiers: [.command, .shift])
            }
        }
    }
}
