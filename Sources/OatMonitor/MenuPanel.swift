import SwiftUI

struct MenuPanel: View {
    static let size = NSSize(width: 368, height: 532)
    static let cornerRadius: CGFloat = 28
    @ObservedObject var model: Monitor
    let expand: () -> Void
    let more: () -> Void
    let dismiss: () -> Void
    let appearanceChanged: (Bool) -> Void
    @AppStorage("tech") private var tech = false
    @AppStorage("menuFans") private var showsFans = false
    @AppStorage("menuResource") private var resource: Resource = .memory
    @AppStorage("menuWheel") private var wheel = false
    @State private var selection: Selection?

    private struct Selection {
        let app: AppReading
        let report: Report
        let target: NSRunningApplication?
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            if showsFans {
                FanView(fans: model.fans)
            } else {
                overview
            }
        }
        .padding(14)
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(Palette.ink)
        .background { GlassSurface(cornerRadius: Self.cornerRadius) }
        .environment(\.colorScheme, tech ? .dark : .light)
        .onChange(of: showsFans) { _, value in model.panelVisibilityChanged(!value) }
        .onChange(of: tech) { _, value in appearanceChanged(value) }
    }

    private var header: some View {
        HStack(spacing: 5) {
            if showsFans {
                IconButton(symbol: "chevron.left", label: "返回监测") { showsFans = false }
                Text("风扇控制").font(.soft(15, .bold))
                Spacer()
            } else {
                Image(systemName: tech ? "atom" : "pawprint.fill")
                    .font(.soft(16, .bold)).foregroundStyle(Palette.rose)
                    .padding(.leading, 5)
                Text("糯米监视器").font(.soft(15, .bold))
                if model.paused { Text("已暂停").font(.soft(11)).foregroundStyle(Palette.muted) }
                Spacer()
                IconButton(symbol: "fanblades.fill", label: "风扇控制", selected: true, size: 16) {
                    selection = nil
                    showsFans = true
                }
                IconButton(symbol: model.paused ? "play.fill" : "pause.fill",
                           label: model.paused ? "恢复监测" : "暂停监测", selected: model.paused, size: 12) {
                    model.togglePause()
                }
            }
            IconButton(symbol: tech ? "sun.max.fill" : "moon.stars.fill", label: tech ? "奶油主题" : "科技主题") {
                tech.toggle()
            }
            if !showsFans {
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "打开主窗口", action: expand)
            }
            IconButton(symbol: "ellipsis.circle", label: "更多选项与退出", size: 16, action: more)
        }
    }

    @ViewBuilder private var overview: some View {
        card(.memory) { memory }
        HStack(spacing: 10) {
            card(.cpu) {
                TempCard(feed: model.thermal, resource: .cpu, load: model.report?.snapshot.system.cpuPercent)
            }
            card(.gpu) {
                TempCard(feed: model.thermal, resource: .gpu, load: model.report?.snapshot.gpu.utilization)
            }
        }
        if let selection {
            QuickDetail(app: selection.app, report: selection.report, target: selection.target,
                        back: { self.selection = nil }, dismiss: dismiss)
                .id(selection.app.id)
        } else {
            rankingPanel
        }
    }

    private func card<Content: View>(_ kind: Resource, @ViewBuilder content: () -> Content) -> some View {
        Button {
            selection = nil
            resource = kind
        } label: {
            content()
                .frame(maxWidth: .infinity)
                .panel(tint: kind.color, selected: resource == kind, radius: 16)
                .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(resource == kind ? .isSelected : [])
        .help("查看\(kind.rawValue)排行")
    }

    private var memory: some View {
        let memory = model.system?.memory
        let pressure = model.system?.pressure ?? .unknown
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    Text("统一内存").font(.soft(13, .bold))
                    Text("压力" + pressure.caption)
                        .font(.soft(11, .semibold)).foregroundStyle(pressure.ink)
                        .padding(.horizontal, 8).frame(height: 19)
                        .background(pressure.light, in: Capsule())
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(memory.map { String(format: "%.1f", Double($0.used) / gigabyte) } ?? "—")
                        .font(.soft(26, .bold))
                    Text(memory.map { String(format: "/ %.0f GB", Double($0.total) / gigabyte) } ?? "—")
                        .font(.soft(14, .semibold)).foregroundStyle(Palette.muted)
                }.monospacedDigit()
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.rail)
                        Capsule().fill(Palette.memoryGradient).frame(width: geo.size.width * (memory?.fraction ?? 0))
                    }
                }.frame(height: 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if tech { Chip() }
                else { Image(nsImage: Art.bunny).resizable().interpolation(.high).scaledToFit() }
            }
            .frame(width: 127, height: 84)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(height: 101)
    }

    private var ranking: Ranking? {
        switch resource {
        case .memory: model.report?.memory
        case .cpu: model.report?.cpu
        case .gpu: model.report?.gpu
        }
    }

    private func select(_ app: AppReading) {
        if let report = model.report { selection = Selection(app: app, report: report, target: model.targets[app.id]) }
    }

    private var rankingPanel: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                Capsule().fill(resource.color).frame(width: 4, height: 14)
                Text(wheel ? ranking?.chartTitle ?? resource.rawValue : resource.rawValue)
                    .font(.soft(14, .bold))
                Spacer()
                HStack(spacing: 1) {
                    chartButton(false, symbol: "list.bullet")
                    chartButton(true, symbol: "chart.pie.fill")
                }
                .padding(2)
                .background(Palette.rail, in: Capsule())
            }
            if let ranking, !ranking.items.isEmpty {
                if wheel {
                    MenuWheel(ranking: ranking, colors: ranking.sectorColors(
                        indices: model.report?.colorIndices ?? [:], tech: tech), tech: tech, select: select)
                } else {
                    VStack(spacing: 0) {
                        ForEach(ranking.items) { item in
                            if let app = item.app {
                                MenuRow(item: item, resource: resource, peak: ranking.maximum) { select(app) }
                            } else {
                                Spacer(minLength: 0)
                                HStack(spacing: 8) {
                                    AppIcon(app: nil, size: 21)
                                    Text(item.name)
                                    Spacer()
                                    Text(resource.format(item.value)).monospacedDigit()
                                }
                                .font(.soft(12.5, .semibold))
                                .foregroundStyle(Palette.muted)
                                .padding(.horizontal, 4)
                                .frame(height: 29)
                                .overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
                            }
                        }
                    }.frame(maxHeight: .infinity, alignment: .top)
                }
            } else {
                Text(model.paused ? "已暂停" : (model.history.count < 2 ? "正在采样…" : "暂无活动数据"))
                    .font(.soft(13)).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panel(radius: 16)
    }

    private func chartButton(_ mode: Bool, symbol: String) -> some View {
        Button { wheel = mode } label: {
            Image(systemName: symbol)
                .font(.soft(12, .bold))
                .foregroundStyle(mode == wheel ? Palette.cherry : Palette.muted)
                .frame(width: 31, height: 22)
                .background(mode == wheel ? Palette.paper : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode ? "轮盘" : "列表")
        .accessibilityAddTraits(mode == wheel ? .isSelected : [])
    }
}

private struct TempCard: View {
    @ObservedObject var feed: ThermalFeed
    let resource: Resource
    let load: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: resource.symbol).foregroundStyle(resource.color)
                Text(resource == .cpu ? "CPU" : "GPU").fontWeight(.bold)
                Spacer()
                Text(load.map { String(format: "%.0f%%", $0) } ?? "—").monospacedDigit()
                    .foregroundStyle(Palette.muted).help("整机利用率")
            }
            .font(.soft(13, .semibold))
            ThermalReadout(feed: feed, resource: resource, prominent: true)
            TemperaturePlot(points: feed.history, resource: resource)
                .frame(height: 26)
                .help("最近一分钟温区均值")
        }
        .padding(.horizontal, 13)
        .frame(height: 100)
    }
}

private struct TemperaturePlot: View {
    let points: [TemperaturePoint]
    let resource: Resource

    var body: some View {
        Canvas { context, size in
            guard let end = points.last?.date else { return }
            let values = points.compactMap { $0.values.value(for: resource) }
            guard let low = values.min(), let high = values.max() else { return }
            let middle = (low + high) / 2
            let spread = max(10, high - low + 3)
            let period = max(10, end.timeIntervalSince(points.first?.date ?? end))
            var line = Path()
            var last: CGPoint?
            for point in points {
                guard let temperature = point.values.value(for: resource) else { last = nil; continue }
                let p = CGPoint(x: 3 + (size.width - 6) * (1 - end.timeIntervalSince(point.date) / period),
                                y: 2 + (size.height - 4) * (0.5 - (temperature - middle) / spread))
                if last == nil { line.move(to: p) } else { line.addLine(to: p) }
                last = p
            }
            context.stroke(line, with: .color(resource.color), style: .init(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            if let last {
                context.fill(Path(ellipseIn: .init(x: last.x - 2.6, y: last.y - 2.6, width: 5.2, height: 5.2)),
                             with: .color(resource.color))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct MenuRow: View {
    let item: RankedItem
    let resource: Resource
    let peak: Double
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                AppIcon(app: item.app, size: 24)
                VStack(spacing: 4) {
                    HStack {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(resource.format(item.value)).fixedSize().monospacedDigit()
                    }
                    .font(.soft(12.5, .semibold))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.rail)
                            Capsule().fill(resource.color).frame(width: geo.size.width * item.value / max(peak, 0.0001))
                        }
                    }.frame(height: 3)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: 41)
            .background(hovered ? resource.color.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
    }
}

private struct MenuWheel: View {
    let ranking: Ranking
    let colors: [Color]
    let tech: Bool
    let select: (AppReading) -> Void
    @State private var hover: String?

    var body: some View {
        let items = ranking.items
        let shares = ranking.shares
        let active = items.firstIndex { $0.id == hover }
        HStack(spacing: 8) {
            Donut(weights: shares, colors: colors, highlights: active, tech: tech)
                .frame(width: 112, height: 112)
                .overlay {
                    let entry = items[active ?? 0]
                    VStack(spacing: 3) {
                        AppIcon(app: entry.app, size: 22)
                        let unit = ranking.resource == .cpu ? "整机 " : ""
                        Text(unit + ranking.resource.format(entry.value))
                            .font(.soft(11, .bold)).monospacedDigit().minimumScaleFactor(0.8).lineLimit(1)
                    }.frame(width: 64)
                }
            VStack(spacing: 1) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    Button {
                        if let app = item.app { select(app) }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(colors[i]).frame(width: 7, height: 7)
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(Resource.gpu.format(shares[i])).fixedSize().monospacedDigit()
                        }
                        .font(.soft(12, .semibold))
                        .padding(.horizontal, 4)
                        .frame(height: 28)
                        .background(active == i ? colors[i].opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { over in
                        if over { hover = item.id }
                        else if hover == item.id { hover = nil }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct QuickDetail: View {
    let app: AppReading
    let report: Report
    let target: NSRunningApplication?
    let back: () -> Void
    let dismiss: () -> Void
    @State private var confirm = false
    @State private var notice = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                IconButton(symbol: "chevron.left", label: "返回排行", action: back)
                AppIcon(app: app, size: 28)
                Text(app.name).font(.soft(15, .bold)).lineLimit(1)
                Spacer()
            }
            if confirm {
                Text("确认退出「\(app.name)」？").font(.soft(14, .bold))
                Text("请先保存工作并检查进行中的任务。").foregroundStyle(Palette.muted)
            } else {
                Text(report.detail(for: app)).lineSpacing(3)
                Text(notice.isEmpty ? "采样于 \(report.snapshot.date.formatted(date: .omitted, time: .standard))" : notice)
                    .foregroundStyle(Palette.muted).font(.soft(12))
            }
            Spacer(minLength: 0)
            if let target, notice.isEmpty {
                HStack {
                    Spacer()
                    if confirm {
                        Button("请求退出", role: .destructive) {
                            confirm = false
                            guard Monitor.matches(target, reading: app) else { notice = "应用状态已改变"; return }
                            notice = target.terminate() ? "已发送退出请求，请留意应用的保存提示。" : "未能退出，请检查应用窗口。"
                        }.buttonStyle(CapsuleAction(primary: true))
                        Button("取消") { confirm = false }.buttonStyle(CapsuleAction())
                    } else {
                        Button("前往") {
                            if Monitor.matches(target, reading: app), target.activate(options: []) { dismiss() }
                            else { notice = "未能切换到应用，请检查应用窗口。" }
                        }.buttonStyle(CapsuleAction())
                        Button("退出…") { confirm = true }.buttonStyle(CapsuleAction(primary: true))
                    }
                }
            }
        }
        .font(.soft(13))
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel(radius: 16)
    }
}
