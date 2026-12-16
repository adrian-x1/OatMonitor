import Foundation

enum Resource: String, CaseIterable, Identifiable {
    case memory = "内存占用"
    case cpu = "CPU 占用"
    case gpu = "GPU 时间占比"

    var id: Self { self }

    func format(_ value: Double) -> String {
        switch self {
        case .memory: bytes(UInt64(max(0, value)))
        case .cpu, .gpu: value > 0 && value < 0.05 ? "<0.1%" : percent(value)
        }
    }
}

struct RankedItem: Identifiable {
    let app: AppReading?
    let value: Double
    var id: String { app?.id ?? "other" }
    var name: String { app?.name ?? "其他占用" }
}

struct Ranking {
    let resource: Resource
    let items: [RankedItem]
    let available: Bool

    var leaders: [RankedItem] { items.filter { $0.app != nil } }
    var maximum: Double { leaders.first?.value ?? 0 }

    init(_ resource: Resource, snapshot: Snapshot) {
        self.resource = resource
        let totalGPU = snapshot.apps.reduce(0) { $0 + $1.gpuMS }
        let cutoff: Double
        switch resource {
        case .memory:
            available = snapshot.apps.contains { $0.memoryBytes > 0 }
            cutoff = max(512 * 1_048_576, Double(snapshot.system.memory?.total ?? 0) * 0.025)
        case .cpu:
            available = snapshot.system.cpuPercent != nil
            cutoff = max(0.5, (snapshot.system.cpuPercent ?? 0) * 0.04)
        case .gpu:
            available = snapshot.gpu.activity != nil
            cutoff = 4
        }
        guard available else {
            items = []
            return
        }

        var values: [RankedItem] = []
        var sum = 0.0
        for app in snapshot.apps {
            let amount: Double
            switch resource {
            case .memory: amount = Double(app.memoryBytes)
            case .cpu: amount = app.cpuPercent
            case .gpu: amount = totalGPU == 0 ? 0 : 100 * app.gpuMS / totalGPU
            }
            sum += amount
            if amount >= cutoff, resource != .gpu || app.gpuMS >= 1 {
                values.append(RankedItem(app: app, value: amount))
            }
        }
        let top = values.sorted {
            $0.value == $1.value ? $0.id < $1.id : $0.value > $1.value
        }.prefix(5)
        // System tick samples include kernel work and other users. Never subtract
        // process footprints from physical memory: the two have different units
        // of accounting (logical compressed footprint vs. resident pages).
        let whole = resource == .cpu ? max(sum, snapshot.system.cpuPercent ?? 0) : sum
        let rest = max(0, whole - top.reduce(0) { $0 + $1.value })
        var rows = Array(top)
        if rest > 0.000001 { rows.append(RankedItem(app: nil, value: rest)) }
        items = rows
    }
}

struct Report {
    let snapshot: Snapshot
    let memory: Ranking
    let cpu: Ranking
    let gpu: Ranking

    init(_ snapshot: Snapshot) {
        self.snapshot = snapshot
        memory = Ranking(.memory, snapshot: snapshot)
        cpu = Ranking(.cpu, snapshot: snapshot)
        gpu = Ranking(.gpu, snapshot: snapshot)
    }

    func suggestions(eligible: Set<String>) -> [AppReading] {
        memory.leaders.compactMap(\.app).filter { app in
            app.bundleURL != nil && eligible.contains(app.id)
        }.prefix(3).map { $0 }
    }

    func detail(for app: AppReading) -> String {
        let key = app.id.lowercased()
        if app.name == "WindowServer" {
            return "它负责合成屏幕画面。可以减少视频、动态壁纸或外接屏上的动态内容，请保留此系统进程。"
        }
        if ["chrome", "safari", "edge.app", "firefox", "browser", "arc.app", "brave"].contains(where: key.contains) {
            return "先关闭不用的标签页和视频，保留正在编辑或下载的页面。"
        }
        if ["chatgpt", "codex", "xcode", "visual studio", "intellij", "antigravity", "cursor.app"].contains(where: key.contains) {
            return "先保存工作，确认没有任务在运行，再关掉暂时不用的窗口。"
        }
        if ["music.app", "douyin", "抖音", "bilibili", "spotify", "iina.app"].contains(where: key.contains) {
            return "先暂停播放或关闭视频窗口。如果不再使用，可以退出应用。"
        }
        if ["yuanshen", "game.app", "genshin", "steam.app"].contains(where: key.contains) {
            return "可以降低帧率或画质。想腾出内存时，先保存进度，再从游戏里退出。"
        }
        if ["wechat", "qq.app", "weixin", "telegram", "微信"].contains(where: key.contains) {
            return "先关闭图片、视频和小程序窗口。退出应用可能会错过新消息。"
        }
        if app.bundleURL == nil {
            return "先检查它正在处理的任务。需要停止时，请从启动它的应用里操作。"
        }
        return "先保存工作，再关闭闲置窗口。如果暂时不用这个应用，可以正常退出。"
    }

    var headline: String {
        switch snapshot.system.pressure {
        case .normal: "压力正常，暂时不用清理"
        case .warning: "内存压力偏高，先关掉闲置窗口"
        case .critical: "内存紧张，请先保存工作"
        case .unknown: "暂时读不到内存压力"
        }
    }

    func hint(first: AppReading?) -> String {
        if snapshot.system.pressure == .normal, (snapshot.gpu.utilization ?? 0) >= 85,
           let app = gpu.leaders.compactMap(\.app).first(where: { $0.bundleURL != nil }) {
            return "GPU 较忙。\(app.name) 的 GPU 活动较多，可以先减少动态画面或降低帧率。"
        }
        if snapshot.system.pressure == .normal, (snapshot.system.cpuPercent ?? 0) >= 80,
           let app = cpu.leaders.compactMap(\.app).first {
            return "CPU 较忙。先检查 \(app.name) 正在运行的任务，暂停不急用的工作。"
        }
        guard let first else { return "需要腾空间时，可以先关闭闲置的标签页或文档，再观察压力变化。" }
        let prefix = snapshot.system.pressure == .normal ? "想腾出空间的话，" : ""
        return "\(prefix)可以先看看 \(first.name)（\(bytes(first.memoryBytes))）。\(detail(for: first))"
    }
}
