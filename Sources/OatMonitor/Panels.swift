import SwiftUI

struct ManagementPanel: View {
    let report: Report
    let targets: [String: NSRunningApplication]
    let selected: AppReading?
    @Environment(\.dismiss) private var dismiss
    @State private var pending: AppReading?
    @State private var notice = ""

    private var choices: [AppReading] {
        if let selected { return [selected] }
        return report.suggestions(eligible: Set(targets.keys))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            PanelTitle(title: selected == nil ? "清理建议" : "占用详情")
            Text(selected == nil ? report.headline + "。以下只列出占用较多、可以正常退出的应用。" :
                    "数据取自 \(report.snapshot.date.formatted(date: .omitted, time: .standard)) 的采样。")
                .font(.soft(13.5))
            if choices.isEmpty {
                Text("没有需要优先处理的普通应用。请保留系统服务。")
                    .frame(maxWidth: .infinity, minHeight: 72)
                    .panel()
            }
            ForEach(choices) { app in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 9) {
                        AppIcon(app: app, size: 36)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.name).font(.soft(15, .bold)).lineLimit(1).truncationMode(.middle)
                            Text(app.memoryBytes > 0 ? "内存足迹  \(bytes(app.memoryBytes))" : "内存足迹不可读")
                                .foregroundStyle(Palette.muted)
                                .font(.soft(12.5))
                        }
                        Spacer()
                        if targets[app.id] != nil {
                            Button("前往") { activate(app) }.buttonStyle(CapsuleAction())
                            Button("退出…") { pending = app }.buttonStyle(CapsuleAction(primary: true))
                        }
                    }
                    if selected != nil {
                        HStack(spacing: 12) {
                            Text("\(app.pids.count) 个进程")
                            Text("CPU  " + (app.memoryBytes == 0 && app.cpuPercent == 0 ? "—" : percent(app.cpuPercent)))
                            Text("GPU 时间占比  " + gpuShare(app))
                        }
                        .font(.soft(12.5, .semibold)).foregroundStyle(Palette.muted)
                    }
                    Text(report.detail(for: app)).font(.soft(13)).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .panel(radius: 17)
            }
            if !notice.isEmpty {
                Text(notice).font(.soft(13, .semibold)).foregroundStyle(Palette.cherry)
            }
            Text("内存足迹可能包含压缩和共享资源，实际腾出的空间会有差异。")
                .font(.soft(12.5)).foregroundStyle(Palette.muted)
        }
        .foregroundStyle(Palette.ink)
        .padding(23)
        .frame(width: 518)
        .background(Palette.canvas)
        .alert("要退出「\(pending?.name ?? "")」吗？", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { app in
            Button("取消", role: .cancel) {}
            Button("请求退出", role: .destructive) { quit(app) }
        } message: { _ in
            Text("请先保存工作，检查下载、通话和正在运行的任务。糯米只会请求应用正常退出。")
        }
    }

    private func gpuShare(_ app: AppReading) -> String {
        let time = report.snapshot.apps.reduce(0) { $0 + $1.gpuMS }
        guard report.snapshot.gpu.activity != nil, time > 0 else { return "—" }
        return percent(app.gpuMS * 100 / time)
    }

    private func target(_ app: AppReading) -> NSRunningApplication? {
        guard let target = targets[app.id], Monitor.matches(target, reading: app) else {
            notice = "这次采样中的应用已退出或状态有变，请返回主界面重新查看。"
            return nil
        }
        return target
    }

    private func activate(_ app: AppReading) {
        guard let target = target(app) else { return }
        if target.activate(options: []) { dismiss() }
        else { notice = "未能切换到这个应用，请从程序坞打开。" }
    }

    private func quit(_ app: AppReading) {
        guard let target = target(app) else { return }
        notice = target.terminate() ? "已向 \(app.name) 发送退出请求。请留意它的保存提示。" :
                                      "应用没有接受退出请求，请先检查它的窗口。"
    }
}

struct InfoPanel: View {
    let report: Report
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            PanelTitle(title: "如何读这张表")
            info("内存压力", "看 macOS 报告的压力等级。正常时无需为了降低占用率而关应用。可用量包括可回收缓存，交换空间是已写入磁盘的量。")
            info("统一内存", "CPU 和 GPU 共享同一池内存。GPU 卡片显示驱动正在使用的部分，不能把它与已用内存相加，也无法据此精确拆出 CPU 独占量。")
            info("内存占用", "应用按可读取的进程足迹合并，包括辅助进程。受保护进程的内存可能不可读。压缩和共享会影响合计，因此榜单之和可能与整机已用量不同。")
            info("CPU 占用", "全机所有核合计为 100%。其他占用还包含系统开销和未能归属的部分。不同计数器的采样时点有细微差异。")
            info("GPU 时间占比", "上方是整机利用率。下方按可读取的 GPU 队列时间分摊至 100%，可能有重叠或等待。WindowServer 为所有窗口合成画面。")
            info("排行与趋势", "每列最多列 5 项，进度条以该列第一名为参照。其余合为其他占用。点应用看详情。两条曲线显示最近最多 60 秒的利用率。")
            Text("最近采样  \(report.snapshot.date.formatted(date: .omitted, time: .standard))     ·     数据仅在本机处理")
                .font(.soft(12)).foregroundStyle(Palette.muted)
        }
        .padding(24)
        .frame(width: 505)
        .foregroundStyle(Palette.ink)
        .background(Palette.canvas)
    }

    private func info(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.soft(14, .bold))
            Text(text).font(.soft(13)).lineSpacing(2).foregroundStyle(Color(0x715446))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PanelTitle: View {
    let title: String
    @Environment(\.dismiss) var dismiss
    var body: some View {
        HStack {
            Image(systemName: "pawprint.fill").foregroundStyle(Palette.rose)
            Text(title).font(.soft(19, .bold))
            Spacer()
            Button("完成") { dismiss() }.buttonStyle(CapsuleAction()).keyboardShortcut(.cancelAction)
        }
    }
}
