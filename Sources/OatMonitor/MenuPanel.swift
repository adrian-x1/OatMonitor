import SwiftUI

struct MenuPanel: View {
    static let size = NSSize(width: 368, height: 532)
    static let cornerRadius: CGFloat = 28
    @ObservedObject var model: Monitor
    let keyCoordinator: PanelKeyCoordinator
    let more: (NSView?) -> Void
    let dismiss: () -> Void
    let appearanceChanged: (Bool) -> Void
    @AppStorage("tech") private var tech = false
    @AppStorage("menuFans") private var showsFans = false
    @AppStorage("menuResource") private var resource: Resource = .memory
    @AppStorage("menuWheel") private var wheel = false
    @State private var selection: Selection?
    @State private var showsPower = false
    @State private var powerHeight: CGFloat = 610
    @State private var cardHeight: CGFloat = 104
    @State private var confirmQuit = false
    @State private var moreAnchor = MenuAnchorBox()
    @Namespace private var modeSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Selection {
        let app: AppReading
        let report: Report
        let target: NSRunningApplication?
    }

    private var preferredHeight: CGFloat {
        if showsPower { return powerHeight + 24 }
        return Self.size.height + (showsFans ? 0 : cardHeight + 10)
    }

    var body: some View {
        ZStack {
            if showsPower {
                PowerDetailView(power: model.power, modes: model.power.modes, back: { setPower(false) },
                                contentHeight: $powerHeight)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            } else {
                VStack(spacing: 10) {
                    header.frame(height: 28)
                    if showsFans {
                        FanView(fans: model.fans, thermal: model.thermal)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    } else {
                        ScrollView(.vertical) {
                            VStack(spacing: 10) {
                                PowerOverviewCard(power: model.power, modes: model.power.modes) { setPower(true) }
                                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { cardHeight = $0 }
                                VStack(spacing: 10) { overview }.frame(height: 470)
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollIndicators(.hidden)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading))
                    }
                }
                .transition(reduceMotion ? .opacity : .move(edge: .leading))
            }
        }
        .clipped()
        .animation(reduceMotion ? nil : Motion.spring, value: showsFans)
        .animation(reduceMotion ? nil : Motion.spring, value: showsPower)
        .padding(12)
        .frame(width: Self.size.width)
        .onChange(of: preferredHeight, initial: true) { _, height in keyCoordinator.onHeight?(height) }
        .foregroundStyle(Palette.ink)
        .background { GlassSurface(cornerRadius: Self.cornerRadius) }
        .environment(\.colorScheme, tech ? .dark : .light)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: tech)
        .onAppear {
            keyCoordinator.onShortcut = { shortcut in
                handleShortcut(shortcut)
            }
        }
        .onChange(of: showsFans) { _, value in
            if value {
                confirmQuit = false
                selection = nil
            }
            if value && showsPower { setPower(false) }
            model.panelVisibilityChanged(!value && !showsPower)
        }
        .onChange(of: tech) { _, value in appearanceChanged(value) }
    }

    private func setPower(_ open: Bool) {
        confirmQuit = false
        selection = nil
        if open { showsFans = false }
        showsPower = open
        if open {
            model.powerPanelChanged(true)
            model.panelVisibilityChanged(false)
        } else {
            model.panelVisibilityChanged(!showsFans)
            model.powerPanelChanged(false)
        }
    }

    private func handleShortcut(_ shortcut: PanelShortcut) -> Bool {
        switch shortcut {
        case .power:
            setPower(!showsPower)
            return true
        case .escape:
            if showsPower { setPower(false); return true }
            if confirmQuit {
                withAnimation(reduceMotion ? nil : Motion.snappy) { confirmQuit = false }
                return true
            }
            if selection != nil {
                withAnimation(reduceMotion ? nil : Motion.snappy) { selection = nil }
                return true
            }
            if showsFans {
                withAnimation(reduceMotion ? nil : Motion.spring) { showsFans = false }
                return true
            }
            return false
        case .memory:
            selectResource(.memory)
            return true
        case .cpu:
            selectResource(.cpu)
            return true
        case .gpu:
            selectResource(.gpu)
            return true
        case .fans:
            Haptics.tap()
            withAnimation(reduceMotion ? nil : Motion.spring) {
                confirmQuit = false
                selection = nil
                showsFans.toggle()
                if showsPower { setPower(false) }
            }
            return true
        case .keyboardClean:
            Haptics.tap()
            model.keyboardClean.toggle()
            return true
        case .keepAwake:
            Haptics.tap()
            model.keepAwake.toggle()
            return true
        case .toggleChart:
            guard !showsPower, !showsFans, selection == nil else { return false }
            Haptics.tap()
            withAnimation(reduceMotion ? nil : Motion.spring) { wheel.toggle() }
            return true
        case .toggleTheme:
            Haptics.tap()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) { tech.toggle() }
            return true
        case .closeWindow, .quitApp:
            return false
        }
    }

    private func selectResource(_ kind: Resource) {
        Haptics.tap()
        withAnimation(reduceMotion ? nil : Motion.snappy) {
            if showsPower { setPower(false) }
            if showsFans { showsFans = false }
            confirmQuit = false
            selection = nil
            resource = kind
        }
    }

    private var header: some View {
        HStack(spacing: 3) {
            if showsFans {
                IconButton(symbol: "chevron.left", label: "返回监测") {
                    withAnimation(reduceMotion ? nil : Motion.spring) { showsFans = false }
                }
                Text("风扇控制").font(.soft(15, .bold))
                Spacer()
            } else {
                Image(systemName: tech ? "atom" : "pawprint.fill")
                    .font(.soft(16, .bold))
                    .rotationEffect(.degrees(tech ? 0 : -15))
                    .foregroundStyle(Palette.rose)
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.leading, 5)
                Text("糯米监视器").font(.soft(15, .bold))
                Spacer()
            }
            HeaderUtilityButtons(
                fans: model.fans,
                keyboardClean: model.keyboardClean,
                keepAwake: model.keepAwake,
                showsFans: showsFans,
                tech: tech,
                openFans: {
                    Haptics.tap()
                    withAnimation(reduceMotion ? nil : Motion.spring) {
                        confirmQuit = false
                        selection = nil
                        showsFans = true
                    }
                },
                toggleTheme: {
                    Haptics.tap()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) { tech.toggle() }
                },
                more: { more(moreAnchor.view) },
                moreAnchor: moreAnchor
            )
        }
    }

    @ViewBuilder private var overview: some View {
        ResourceCard(kind: .memory, selected: resource == .memory, action: { selectResource(.memory) }) {
            memory
        }
        HStack(spacing: 10) {
            ResourceCard(kind: .cpu, selected: resource == .cpu, action: { selectResource(.cpu) }) {
                TempCard(feed: model.thermal, resource: .cpu, load: model.displayReport?.snapshot.system.cpuPercent)
            }
            ResourceCard(kind: .gpu, selected: resource == .gpu, action: { selectResource(.gpu) }) {
                TempCard(feed: model.thermal, resource: .gpu, load: model.displayReport?.snapshot.gpu.utilization)
            }
        }
        ZStack {
            if let selection {
                QuickDetail(app: selection.app, report: selection.report,
                            target: selection.target ?? model.targets[selection.app.id],
                            back: {
                                withAnimation(reduceMotion ? nil : Motion.snappy) {
                                    confirmQuit = false
                                    self.selection = nil
                                }
                            }, dismiss: dismiss, confirm: $confirmQuit)
                    .id(selection.app.id)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
            } else {
                rankingPanel
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: selection?.app.id)
    }

    private var memory: some View {
        let memory = model.system?.memory
        let pressure = model.system?.pressure ?? .unknown
        let usedGB = memory.map { Double($0.used) / gigabyte }
        let fraction = memory?.fraction ?? 0
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("统一内存").font(.soft(13, .bold))
                    HStack(spacing: 4) {
                        Circle().fill(pressure.ink).frame(width: 5, height: 5)
                        Text("压力" + pressure.caption).font(.soft(11, .semibold))
                    }
                    .foregroundStyle(pressure.ink)
                    .padding(.horizontal, 8).frame(height: 19)
                    .background(pressure.light, in: Capsule())
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(usedGB.map { String(format: "%.1f", $0) } ?? "—")
                        .font(.soft(26, .bold))
                        .contentTransition(.numericText(value: usedGB ?? 0))
                    Text(memory.map { String(format: "/ %.0f GB", Double($0.total) / gigabyte) } ?? "—")
                        .font(.soft(14, .semibold)).foregroundStyle(Palette.muted)
                }
                .monospacedDigit()
                .animation(reduceMotion ? nil : Motion.snappy, value: usedGB)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.rail)
                        Capsule().fill(Palette.memoryGradient)
                            .frame(width: geo.size.width * fraction)
                            .animation(reduceMotion ? nil : Motion.bar, value: fraction)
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
        .frame(height: 100)
    }

    private var ranking: Ranking? {
        switch resource {
        case .memory: model.displayReport?.memory
        case .cpu: model.displayReport?.cpu
        case .gpu: model.displayReport?.gpu
        }
    }

    private func select(_ app: AppReading) {
        if let report = model.displayReport {
            Haptics.tap()
            withAnimation(reduceMotion ? nil : Motion.snappy) {
                confirmQuit = false
                selection = Selection(app: app, report: report, target: model.targets[app.id])
            }
        }
    }

    private var rankingPanel: some View {
        VStack(spacing: 6) {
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
                        indices: model.displayReport?.colorIndices ?? [:], tech: tech), tech: tech, select: select)
                        .transition(.opacity)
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
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                }
            } else if model.displayReport == nil && model.history.count < 2 {
                RankingSkeleton()
                    .transition(.opacity)
            } else {
                Text("暂无活动数据")
                    .font(.soft(13)).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panel(radius: 16)
        .animation(reduceMotion ? nil : Motion.snappy, value: wheel)
        .animation(reduceMotion ? nil : Motion.micro, value: resource)
    }

    private func chartButton(_ mode: Bool, symbol: String) -> some View {
        Button {
            guard wheel != mode else { return }
            Haptics.tap()
            withAnimation(reduceMotion ? nil : Motion.spring) { wheel = mode }
        } label: {
            Image(systemName: symbol)
                .font(.soft(12, .bold))
                .foregroundStyle(mode == wheel ? Palette.cherry : Palette.muted)
                .frame(width: 31, height: 22)
                .background {
                    if mode == wheel {
                        Capsule()
                            .fill(Palette.paper)
                            .overlay { Capsule().strokeBorder(Palette.border, lineWidth: 0.7) }
                            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                            .matchedGeometryEffect(id: "menuChartMode", in: modeSpace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode ? "轮盘" : "列表")
        .accessibilityAddTraits(mode == wheel ? .isSelected : [])
        .help(mode ? "轮盘（V）" : "列表（V）")
    }
}

private extension Resource {
    var shortcutHint: String {
        switch self {
        case .memory: "1"
        case .cpu: "2"
        case .gpu: "3"
        }
    }
}

private struct ResourceCard<Content: View>: View {
    let kind: Resource
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity)
                .panel(tint: kind.color, selected: selected, hovered: hovered, radius: 16)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.985))
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("查看\(kind.rawValue)排行（\(kind.shortcutHint)）")
    }
}

private struct RankingSkeleton: View {
    private let widths: [CGFloat] = [0.82, 0.64, 0.46, 0.34]

    var body: some View {
        VStack(spacing: 11) {
            ForEach(widths.indices, id: \.self) { i in
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Palette.rail)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Capsule().fill(Palette.rail).frame(width: 88 - CGFloat(i) * 10, height: 9)
                            Spacer()
                            Capsule().fill(Palette.rail).frame(width: 40, height: 9)
                        }
                        GeometryReader { geo in
                            Capsule().fill(Palette.rail)
                                .frame(width: geo.size.width * widths[i], height: 3)
                        }.frame(height: 3)
                    }
                }
                .padding(.horizontal, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .opacity(0.75)
        .accessibilityLabel("正在采样")
    }
}

private struct TempCard: View {
    @ObservedObject var feed: ThermalFeed
    let resource: Resource
    let load: Double?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rangeText: String? {
        let values = feed.history.compactMap { $0.values.value(for: resource) }.filter(\.isFinite)
        guard values.count >= 2, let low = values.min(), let high = values.max() else { return nil }
        return String(format: "%.0f–%.0f°", low, high)
    }

    var body: some View {
        let current = feed.current.value(for: resource)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: resource.symbol).foregroundStyle(resource.color)
                Text(resource == .cpu ? "CPU" : "GPU").fontWeight(.bold)
                Spacer()
                Text(load.map { String(format: "%.0f%%", $0) } ?? "—")
                    .monospacedDigit()
                    .contentTransition(.numericText(value: (load ?? 0).rounded()))
                    .foregroundStyle(Palette.muted)
                    .help("整机利用率")
            }
            .font(.soft(13, .semibold))
            .animation(reduceMotion ? nil : Motion.snappy, value: load?.rounded())
            ThermalReadout(feed: feed, resource: resource, prominent: true)
            ZStack(alignment: .bottomLeading) {
                TemperaturePlot(points: feed.history, resource: resource, current: current)
                    .frame(height: 28)
                    .help("最近一分钟温区均值")
                if hovered, let rangeText {
                    Text(rangeText)
                        .font(.soft(9.5, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.muted.opacity(0.85))
                        .padding(.bottom, 1)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : Motion.micro, value: hovered)
        }
        .padding(.horizontal, 13)
        .frame(height: 102)
        .onHover { hovered = $0 }
    }
}

private struct TemperaturePlot: View {
    let points: [TemperaturePoint]
    let resource: Resource
    let current: Double?

    var body: some View {
        Canvas { context, size in
            guard let end = points.last?.date else { return }
            let values = points.compactMap { $0.values.value(for: resource) }.filter(\.isFinite)
            guard let low = values.min(), let high = values.max() else { return }
            let middle = (low + high) / 2
            let spread = max(10, high - low + 3)
            let period = max(10, end.timeIntervalSince(points.first?.date ?? end))
            let strokeColor = Temperatures.plotColor(current, fallback: resource.color)

            var segments: [[CGPoint]] = []
            var active: [CGPoint] = []
            for point in points {
                guard let temperature = point.values.value(for: resource), temperature.isFinite else {
                    if !active.isEmpty { segments.append(active); active = [] }
                    continue
                }
                let p = CGPoint(x: 4 + (size.width - 8) * (1 - end.timeIntervalSince(point.date) / period),
                                y: 4 + (size.height - 8) * (0.5 - (temperature - middle) / spread))
                active.append(p)
            }
            if !active.isEmpty { segments.append(active) }

            var lastPoint: CGPoint?
            for segment in segments {
                guard var prev = segment.first, let tail = segment.last else { continue }
                lastPoint = tail
                if segment.count >= 2 {
                    var curve = Path()
                    curve.move(to: prev)
                    for next in segment.dropFirst() {
                        let dx = (next.x - prev.x) * 0.38
                        curve.addCurve(to: next,
                                       control1: .init(x: prev.x + dx, y: prev.y),
                                       control2: .init(x: next.x - dx, y: next.y))
                        prev = next
                    }
                    var area = curve
                    area.addLine(to: .init(x: tail.x, y: size.height))
                    area.addLine(to: .init(x: segment[0].x, y: size.height))
                    area.closeSubpath()
                    context.fill(area, with: .linearGradient(
                        .init(colors: [strokeColor.opacity(0.28), strokeColor.opacity(0.01)]),
                        startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
                    context.stroke(curve, with: .color(strokeColor),
                                   style: .init(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
                }
            }
            if let lastPoint {
                context.fill(Path(ellipseIn: .init(x: lastPoint.x - 5.2, y: lastPoint.y - 5.2, width: 10.4, height: 10.4)),
                             with: .color(strokeColor.opacity(0.22)))
                context.fill(Path(ellipseIn: .init(x: lastPoint.x - 2.7, y: lastPoint.y - 2.7, width: 5.4, height: 5.4)),
                             with: .color(strokeColor))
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ratio = min(1, max(0, item.value / max(peak, 0.0001)))
        Button(action: action) {
            HStack(spacing: 8) {
                AppIcon(app: item.app, size: 24)
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(resource.format(item.value)).fixedSize().monospacedDigit()
                        Image(systemName: "chevron.right")
                            .font(.soft(9.5, .bold))
                            .foregroundStyle(Palette.muted.opacity(hovered ? 0.85 : 0))
                            .frame(width: hovered ? 8 : 0)
                            .clipped()
                    }
                    .font(.soft(12.5, .semibold))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.rail)
                            Capsule().fill(resource.color.opacity(hovered ? 1 : 0.88))
                                .frame(width: geo.size.width * ratio)
                                .animation(reduceMotion ? nil : Motion.bar, value: ratio)
                        }
                    }.frame(height: 3.2)
                }
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, maxHeight: 41)
            .background(hovered ? resource.color.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : Motion.micro, value: hovered)
        }
        .buttonStyle(PressScaleStyle(scale: 0.985))
        .onHover { hovered = $0 }
    }
}

private struct MenuWheel: View {
    let ranking: Ranking
    let colors: [Color]
    let tech: Bool
    let select: (AppReading) -> Void
    @State private var hover: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let items = ranking.items
        let shares = ranking.shares
        let active = items.firstIndex { $0.id == hover }
        let diameter: CGFloat = 132
        HStack(spacing: 8) {
            Donut(weights: shares, colors: colors, highlights: active, tech: tech)
                .frame(width: diameter, height: diameter)
                .overlay {
                    let entry = items[active ?? 0]
                    VStack(spacing: 1.5) {
                        AppIcon(app: entry.app, size: 24)
                        Text(ranking.resource.format(entry.value))
                            .font(.soft(11.5, .bold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.75)
                            .lineLimit(1)
                        if ranking.resource == .cpu {
                            Text("整机")
                                .font(.soft(9, .semibold))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .frame(width: 70)
                    .allowsHitTesting(false)
                }
                .contentShape(Circle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        let x = location.x - diameter / 2, y = location.y - diameter / 2
                        guard hypot(x, y) >= diameter * 0.28 else { hover = nil; return }
                        let angle = atan2(x, -y) / (2 * .pi)
                        let fraction = angle < 0 ? angle + 1 : angle
                        var boundary = 0.0
                        let next = items.indices.first { i in
                            boundary += shares[i] / 100
                            return boundary > fraction
                        }.map { items[$0].id }
                        if next != hover {
                            hover = next
                            if next != nil { Haptics.align() }
                        }
                    case .ended:
                        hover = nil
                    }
                }
                .onTapGesture {
                    if let idx = active ?? items.indices.first, let app = items[idx].app {
                        select(app)
                    }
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
                        .padding(.horizontal, 5)
                        .frame(height: 28)
                        .background(active == i ? colors[i].opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                        .animation(reduceMotion ? nil : Motion.micro, value: active)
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
    @Binding var confirm: Bool
    @State private var notice = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                            Haptics.tap()
                            withAnimation(reduceMotion ? nil : Motion.snappy) { confirm = false }
                            guard Monitor.matches(target, reading: app) else { OperationAlert.show("退出应用", "应用状态已改变，请刷新后重试。"); return }
                            if target.terminate() { notice = "已发送退出请求，请留意应用的保存提示。" }
                            else { OperationAlert.show("退出应用", "未能退出，请检查应用窗口。") }
                        }.buttonStyle(CapsuleAction(primary: true))
                        Button("取消") {
                            withAnimation(reduceMotion ? nil : Motion.snappy) { confirm = false }
                        }.buttonStyle(CapsuleAction())
                    } else {
                        Button("前往") {
                            if Monitor.matches(target, reading: app), target.activate(options: []) { dismiss() }
                            else { OperationAlert.show("切换应用", "未能切换到应用，请检查应用窗口。") }
                        }.buttonStyle(CapsuleAction())
                        Button("退出…") {
                            Haptics.tap()
                            withAnimation(reduceMotion ? nil : Motion.snappy) { confirm = true }
                        }.buttonStyle(CapsuleAction(primary: true))
                    }
                }
            }
        }
        .font(.soft(13))
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel(radius: 16)
        .animation(reduceMotion ? nil : Motion.snappy, value: confirm)
    }
}

private struct HeaderUtilityButtons: View {
    @ObservedObject var fans: FanController
    @ObservedObject var keyboardClean: KeyboardCleanController
    @ObservedObject var keepAwake: KeepAwakeController
    let showsFans: Bool
    let tech: Bool
    let openFans: () -> Void
    let toggleTheme: () -> Void
    let more: () -> Void
    let moreAnchor: MenuAnchorBox

    private var fanOverrideBadge: Color? {
        switch fans.mode {
        case .system: nil
        case .manual: Palette.rose
        case .maximum: Palette.hot
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            if !showsFans {
                IconButton(symbol: "fanblades.fill",
                           label: fans.mode == .system ? "风扇控制（F）" : "风扇控制 · \(fans.mode.rawValue)（F）",
                           selected: fans.mode != .system,
                           badge: fanOverrideBadge,
                           size: 15,
                           action: openFans)
            }
            IconButton(symbol: keyboardClean.isLocked ? "keyboard.fill" : "keyboard",
                       label: keyboardClean.isLocked ? "结束键盘清洁（K）" : "键盘清洁（K）",
                       selected: keyboardClean.isLocked || keyboardClean.isVerifying,
                       badge: keyboardClean.isLocked ? Palette.rose : nil,
                       size: 14) {
                Haptics.tap()
                keyboardClean.toggle()
            }
            IconButton(symbol: keepAwake.isActive ? "cup.and.saucer.fill" : "cup.and.saucer",
                       label: keepAwake.isActive ? "保持系统唤醒 · 已开启（A）" : "保持系统唤醒（A）",
                       selected: keepAwake.isActive,
                       badge: keepAwake.isActive ? Palette.warm : nil,
                       size: 14) {
                Haptics.tap()
                keepAwake.toggle()
            }
            IconButton(symbol: tech ? "sun.max.fill" : "moon.stars.fill",
                       label: tech ? "奶油主题（T）" : "科技主题（T）",
                       action: toggleTheme)
            IconButton(symbol: "ellipsis.circle", label: "更多选项与退出", size: 16, action: more)
                .background { MenuAnchorProbe(box: moreAnchor) }
        }
    }
}

private final class MenuAnchorBox {
    weak var view: NSView?
}

private struct MenuAnchorProbe: NSViewRepresentable {
    let box: MenuAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}
