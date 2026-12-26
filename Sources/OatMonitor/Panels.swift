import SwiftUI

struct ManagementPanel: View {
    let report: Report
    let targets: [String: NSRunningApplication]
    let selected: AppReading
    @Environment(\.dismiss) private var dismiss
    @State private var pending: AppReading?
    @State private var notice = ""

    var body: some View {
        let app = selected
        VStack(alignment: .leading, spacing: 15) {
            PanelTitle(title: "占用详情")
            Text("采样于 \(report.snapshot.date.formatted(date: .omitted, time: .standard))")
                .font(.soft(13.5))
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
                HStack(spacing: 12) {
                    Text("\(app.pids.count) 个进程")
                    Text("CPU  " + (app.memoryBytes == 0 && app.cpuPercent == 0 ? "—" : percent(app.cpuPercent)))
                    Text("GPU 时间占比  " + gpuShare(app))
                }
                .font(.soft(12.5, .semibold)).foregroundStyle(Palette.muted)
                Text(report.detail(for: app)).font(.soft(13)).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .panel(radius: 17)
            if !notice.isEmpty {
                Text(notice).font(.soft(13, .semibold)).foregroundStyle(Palette.cherry)
            }
            Text("实际释放量可能小于内存足迹。")
                .font(.soft(12.5)).foregroundStyle(Palette.muted)
        }
        .foregroundStyle(Palette.ink)
        .padding(23)
        .frame(width: 518)
        .presentationBackground { GlassSurface() }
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
            OperationAlert.show("应用状态已改变", "这次采样中的应用已退出或状态有变，请返回主界面重新查看。")
            return nil
        }
        return target
    }

    private func activate(_ app: AppReading) {
        guard let target = target(app) else { return }
        if target.activate(options: []) { dismiss() }
        else { OperationAlert.show("切换应用", "未能切换到这个应用，请从程序坞打开。") }
    }

    private func quit(_ app: AppReading) {
        guard let target = target(app) else { return }
        if target.terminate() {
            notice = "已向 \(app.name) 发送退出请求。请留意它的保存提示。"
        } else {
            OperationAlert.show("退出应用", "应用没有接受退出请求，请先检查它的窗口。")
        }
    }
}

struct InfoPanel: View {
    let report: Report
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            PanelTitle(title: "如何读这张表")
            info("内存压力", "取自 macOS。可用量包含可回收缓存。压力正常时无需清理。")
            info("统一内存", "CPU 和 GPU 共享内存，无法精确拆分。GPU 驱动在用内存已包含在整机内存里。")
            info("内存足迹", "合并应用和辅助进程。压缩、共享及受保护进程会造成榜单总量与实际已用内存的差异。")
            info("CPU 与 GPU", "CPU 以整机为 100%。GPU 榜按可读队列时间占比分配，含重叠或等待，与上方利用率不同。")
            info("温度", "CPU 和 GPU 分别显示内部温区的平均温度，每秒更新。读不到时显示横线。")
            info("列表与轮盘", "列表横条以第一名为参照。轮盘每列合计 100%，悬停看原值。点击应用可查看建议。")
            Text("最近采样  \(report.snapshot.date.formatted(date: .omitted, time: .standard))     ·     数据仅在本机处理")
                .font(.soft(12)).foregroundStyle(Palette.muted)
        }
        .padding(24)
        .frame(width: 505)
        .foregroundStyle(Palette.ink)
        .presentationBackground { GlassSurface() }
    }

    private func info(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.soft(14, .bold))
            Text(text).font(.soft(13)).lineSpacing(2).foregroundStyle(Color(0x715446, 0xC4D5F0))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PanelTitle: View {
    let title: String
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack {
            Image(systemName: scheme == .dark ? "atom" : "pawprint.fill")
                .rotationEffect(.degrees(scheme == .dark ? 0 : -15))
                .foregroundStyle(Palette.rose)
            Text(title).font(.soft(19, .bold))
            Spacer()
            Button("完成") { dismiss() }.buttonStyle(CapsuleAction()).keyboardShortcut(.cancelAction)
        }
    }
}
