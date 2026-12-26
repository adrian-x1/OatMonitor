import SwiftUI

private enum Page: Identifiable {
    case about, app(AppReading)

    var id: String {
        switch self {
        case .about: "about"
        case .app(let app): app.id
        }
    }
}

private struct PanelSelection: Identifiable {
    let page: Page
    let report: Report
    let targets: [String: NSRunningApplication]
    var id: String { page.id }
}

struct Dashboard: View {
    @ObservedObject var model: Monitor
    @Binding var tech: Bool
    @AppStorage("wheel") private var wheel = false
    @State private var selection: PanelSelection?
    @State private var showPower = false
    @State private var showFans = false
    @Namespace private var tabSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            if let report = model.report {
                Overview(report: report, history: model.history, thermal: model.thermal)
                rankings(report).padding(.top, 15)
            } else if model.paused {
                Button("恢复监测") { model.togglePause() }
                    .buttonStyle(CapsuleAction(primary: true))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("正在读取系统数据…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 22)
        .padding(.bottom, 20)
        .background { GlassSurface() }
        .ignoresSafeArea(.container, edges: .top)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: tech)
        .sheet(item: $selection) { item in
            switch item.page {
            case .app(let app):
                ManagementPanel(report: item.report, targets: item.targets, selected: app)
            case .about:
                InfoPanel(report: item.report)
            }
        }
    }

    private func show(_ page: Page) {
        if let report = model.report {
            selection = PanelSelection(page: page, report: report, targets: model.targets)
        }
    }

    private var fanOverrideBadge: Color? {
        switch model.fans.mode {
        case .system: nil
        case .manual: Palette.rose
        case .maximum: Palette.hot
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: tech ? "atom" : "pawprint.fill")
                .font(.soft(18, .bold))
                .rotationEffect(.degrees(tech ? 0 : -15))
                .foregroundStyle(Palette.rose)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            Text("糯米监视器").font(.soft(17, .bold))
            Spacer()
            HStack(spacing: 2) {
                viewTab(false, title: "列表", icon: "list.bullet")
                viewTab(true, title: "轮盘", icon: "chart.pie.fill")
            }
            .padding(3)
            .background(Palette.rail, in: Capsule())
            Spacer()
            Button {
                Haptics.tap()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) { tech.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tech ? "sun.max.fill" : "moon.stars.fill")
                        .contentTransition(.symbolEffect(.replace))
                    Text(tech ? "奶油" : "科技")
                }
                .font(.soft(12.5, .semibold))
                .foregroundStyle(Palette.cherry)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Palette.rose.opacity(0.13), in: Capsule())
                .overlay { Capsule().strokeBorder(Palette.rose.opacity(0.24), lineWidth: 0.8) }
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .accessibilityLabel(tech ? "切换到奶油主题" : "切换到科技主题")
            .help(tech ? "切换到奶油主题" : "切换到科技主题")
            .padding(.trailing, 4)

            IconButton(symbol: "battery.100.bolt", label: "电池与功耗", selected: showPower, size: 16) {
                showPower.toggle()
            }
            .popover(isPresented: $showPower, arrowEdge: .bottom) {
                PowerDetailView(power: model.power, modes: model.power.modes, back: { showPower = false })
                    .padding(12)
                    .frame(width: 368, height: 620)
                    .foregroundStyle(Palette.ink)
                    .background { GlassSurface() }
                    .environment(\.colorScheme, tech ? .dark : .light)
                    .onAppear { model.powerPopoverChanged(true) }
                    .onDisappear { model.powerPopoverChanged(false) }
            }

            IconButton(symbol: "fanblades.fill",
                       label: "风扇控制",
                       selected: showFans || model.fans.mode != .system,
                       badge: fanOverrideBadge,
                       size: 15) {
                showFans.toggle()
            }
            .popover(isPresented: $showFans, arrowEdge: .bottom) {
                FanView(fans: model.fans, thermal: model.thermal)
                    .padding(14)
                    .frame(width: 344, height: 470)
                    .foregroundStyle(Palette.ink)
                    .background { GlassSurface(cornerRadius: 16) }
                    .environment(\.colorScheme, tech ? .dark : .light)
            }

            Button {
                Haptics.tap()
                model.togglePause()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.paused ? Palette.muted : Palette.green)
                        .frame(width: 7, height: 7)
                    Text(model.paused ? "已暂停" : "\(model.interval) 秒")
                        .font(.soft(12.5, .medium))
                        .foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(Palette.rail.opacity(0.65), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .disabled(!model.paused && model.report == nil)
            .help(model.paused ? "点击恢复监测" : "采样周期 \(model.interval) 秒，点击暂停监测")

            Capsule().fill(Palette.border).frame(width: 1, height: 15)
            IconButton(symbol: model.pinned ? "pin.fill" : "pin", label: model.pinned ? "取消置顶" : "窗口置顶", selected: model.pinned) {
                Haptics.tap()
                model.pinned.toggle()
            }
            IconButton(symbol: "info.circle", label: "了解统计方式", size: 17) { show(.about) }
        }
        .padding(.leading, 65)
        .frame(height: 56)
    }

    private func viewTab(_ mode: Bool, title: String, icon: String) -> some View {
        Button {
            guard wheel != mode else { return }
            Haptics.tap()
            withAnimation(reduceMotion ? nil : Motion.spring) { wheel = mode }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.soft(12.5, .semibold))
            .frame(width: 74, height: 26)
            .foregroundStyle(wheel == mode ? Palette.cherry : Palette.muted)
            .background {
                if wheel == mode {
                    Capsule()
                        .fill(Palette.paper)
                        .overlay { Capsule().strokeBorder(Palette.border, lineWidth: 0.7) }
                        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        .matchedGeometryEffect(id: "dashboardTab", in: tabSpace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(wheel == mode ? .isSelected : [])
    }

    private func rankings(_ report: Report) -> some View {
        HStack(spacing: 0) {
            column(report.memory)
            rule
            column(report.cpu)
            rule
            column(report.gpu)
        }
        .padding(.vertical, 13)
        .frame(maxHeight: .infinity)
        .panel()
    }

    private func column(_ ranking: Ranking) -> some View {
        let resource = ranking.resource
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Capsule().fill(resource.color).frame(width: 5, height: 16)
                Text(wheel ? ranking.chartTitle : resource.rawValue).font(.soft(16, .bold))
                Spacer()
            }
            .padding(.leading, 10)
            .padding(.trailing, 3)
            .frame(height: 24)
            .padding(.bottom, 5)

            if ranking.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: ranking.available ? "leaf.fill" : "waveform.path.ecg")
                        .font(.soft(23, .medium))
                        .foregroundStyle(resource.color)
                    Text(emptyText(ranking)).font(.soft(13)).foregroundStyle(Palette.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if wheel {
                WheelColumn(colorIndices: model.report?.colorIndices ?? [:], ranking: ranking) { show(.app($0)) }
                    .transition(.opacity)
            } else {
                ForEach(ranking.leaders) { item in
                    RankRow(item: item, resource: resource, peak: ranking.maximum) {
                        if let app = item.app { show(.app(app)) }
                    }.frame(maxHeight: 56)
                }
                Spacer(minLength: 0)
                if let other = ranking.items.last, other.app == nil {
                    HStack(spacing: 9) {
                        AppIcon(app: nil, size: 27)
                        Text(other.name)
                        Spacer(minLength: 2)
                        Text(resource.format(other.value)).fontWeight(.semibold).monospacedDigit()
                    }
                    .font(.soft(13))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .overlay(alignment: .top) {
                        Rectangle().fill(Palette.border.opacity(0.75)).frame(height: 1).padding(.horizontal, 10)
                    }
                    .help("合并较小的占用及排名在前五之外的项目")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 11)
    }

    private func emptyText(_ ranking: Ranking) -> String {
        if ranking.available { return "暂时没有检测到活动" }
        return model.history.count < 2 ? "正在采样…" : "暂无可读取的应用数据"
    }

    private var rule: some View {
        Rectangle().fill(Palette.border.opacity(0.85)).frame(width: 1).padding(.vertical, 4)
    }
}

private struct RankRow: View {
    let item: RankedItem
    let resource: Resource
    let peak: Double
    let action: () -> Void
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ratio = min(1, max(0, item.value / max(peak, 0.0001)))
        Button(action: action) {
            HStack(spacing: 8) {
                AppIcon(app: item.app, size: 30)
                VStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(item.name).font(.soft(13.5, .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(resource.format(item.value))
                            .font(.soft(13.5, .bold))
                            .monospacedDigit()
                            .fixedSize()
                        Image(systemName: "chevron.right")
                            .font(.soft(10, .bold))
                            .foregroundStyle(Palette.muted.opacity(hover ? 0.85 : 0))
                            .frame(width: hover ? 9 : 0)
                            .clipped()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.rail)
                            Capsule().fill(resource.color.opacity(hover ? 0.96 : 0.86))
                                .frame(width: geo.size.width * ratio)
                                .animation(reduceMotion ? nil : Motion.bar, value: ratio)
                        }
                    }.frame(height: 5)
                }
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(hover ? resource.color.opacity(0.11) : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : Motion.micro, value: hover)
        }
        .buttonStyle(PressScaleStyle(scale: 0.985))
        .onHover { hover = $0 }
        .accessibilityLabel("\(item.name)，\(resource.rawValue) \(resource.format(item.value))，查看详情")
        .help("查看 \(item.name) 的占用详情与建议")
    }
}
