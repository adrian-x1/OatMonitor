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
    @Published private(set) var history: [SamplePoint] = []
    @Published private(set) var paused = false
    @Published private(set) var targets: [String: NSRunningApplication] = [:]
    @Published var pinned = false {
        didSet {
            NSApp.mainWindow?.level = pinned ? .floating : .normal
        }
    }
    private var loop: Task<Void, Never>?

    var suggested: [AppReading] {
        report?.suggestions(eligible: Set(targets.keys)) ?? []
    }

    func togglePause() {
        paused.toggle()
        if paused {
            stop()
        } else {
            start()
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func start() {
        guard loop == nil, !paused else { return }
        history.removeAll()
        loop = Task { [weak self] in
            let worker = SamplerWorker()
            var initial = true
            while !Task.isCancelled {
                let reading = await worker.reading()
                guard !Task.isCancelled, let self else { break }
                accept(reading)
                try? await Task.sleep(for: .seconds(initial ? 0.75 : 2))
                initial = false
            }
        }
    }

    private func accept(_ report: Report) {
        let data = report.snapshot
        var next = history.filter { data.date.timeIntervalSince($0.date) <= 60 }
        next.append(SamplePoint(date: data.date, cpu: data.system.cpuPercent, gpu: data.gpu.utilization))
        history = Array(next.suffix(32))
        let running = NSWorkspace.shared.runningApplications
        var apps: [String: NSRunningApplication] = [:]
        for app in data.apps where app.bundleURL != nil {
            if let match = running.first(where: { Self.matches($0, reading: app) }) {
                apps[app.id] = match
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

    var body: some Scene {
        Window("糯米监视器", id: "nuomi") {
            Dashboard(model: model)
                .frame(minWidth: 848, idealWidth: 946, maxWidth: 1280, minHeight: 650, idealHeight: 690, maxHeight: 800)
                .background(Palette.canvas.ignoresSafeArea())
                .preferredColorScheme(.light)
                .onAppear {
                    model.start()
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear { model.stop() }
        }
        .defaultSize(width: 946, height: 690)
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
