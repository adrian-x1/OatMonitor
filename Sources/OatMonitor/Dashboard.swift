import SwiftUI

private enum Page: Identifiable {
    case advice, about, app(AppReading)

    var id: String {
        switch self {
        case .advice: "advice"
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

    var body: some View {
        VStack(spacing: 0) {
            header
            if let report = model.report {
                Overview(report: report, history: model.history)
                rankings(report).padding(.vertical, 15)
                advice(report)
            } else {
                ProgressView("正在读取系统数据…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 22)
        .padding(.bottom, 20)
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $selection) { item in
            switch item.page {
            case .advice:
                ManagementPanel(report: item.report, targets: item.targets, selected: nil)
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

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: tech ? "atom" : "pawprint.fill")
                .font(.soft(18, .bold))
                .rotationEffect(.degrees(-18))
                .foregroundStyle(Palette.rose)
                .accessibilityHidden(true)
            Text("糯米监视器").font(.soft(17, .bold))
            Spacer()
            HStack(spacing: 2) {
                viewTab(false, title: "列表", icon: "list.bullet")
                viewTab(true, title: "轮盘", icon: "chart.pie.fill")
            }
            .padding(3)
            .background(Color(0xF0E6DA, 0x1A2C46), in: Capsule())
            Spacer()
            Button { tech.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: tech ? "sun.max.fill" : "moon.stars.fill")
                    Text(tech ? "奶油" : "科技")
                }
                .font(.soft(12.5, .semibold))
                .foregroundStyle(Palette.cherry)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Palette.rose.opacity(0.13), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tech ? "切换到奶油主题" : "切换到科技主题")
            .help(tech ? "切换到奶油主题" : "切换到科技主题")
            .padding(.trailing, 6)
            Circle().fill(model.paused ? Palette.muted : Palette.green).frame(width: 7)
            Text(model.paused ? "已暂停" : "\(model.interval) 秒")
                .font(.soft(12.5)).foregroundStyle(Palette.muted)
            IconButton(symbol: model.paused ? "play.fill" : "pause.fill",
                       label: model.paused ? "恢复监测" : "暂停监测", selected: model.paused, size: 13) {
                model.togglePause()
            }.disabled(model.report == nil)
            Capsule().fill(Palette.border).frame(width: 1, height: 15)
            IconButton(symbol: model.pinned ? "pin.fill" : "pin", label: model.pinned ? "取消置顶" : "窗口置顶", selected: model.pinned) {
                model.pinned.toggle()
            }
            IconButton(symbol: "info.circle", label: "了解统计方式", size: 17) { show(.about) }
        }
        .padding(.leading, 65)
        .frame(height: 56)
    }

    private func viewTab(_ mode: Bool, title: String, icon: String) -> some View {
        Button { wheel = mode } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.soft(12.5, .semibold))
            .frame(width: 74, height: 26)
            .foregroundStyle(wheel == mode ? Palette.cherry : Palette.muted)
            .background(wheel == mode ? Palette.paper : .clear, in: Capsule())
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

    private func advice(_ report: Report) -> some View {
        HStack(spacing: 14) {
            Image(systemName: tech ? "waveform.path.ecg" : "lightbulb.max.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color(0xB27849, 0x6BDCEA), Color(0xFFB445, 0x66BFFF))
                .font(.soft(18, .bold))
                .frame(width: 32, height: 32)
                .background(tech ? Color(0x16405C) : .white.opacity(0.8), in: Circle())
                .accessibilityHidden(true)
            Text(report.headline).font(.soft(14.5, .semibold))
            Spacer(minLength: 4)
            Button { show(.advice) } label: {
                HStack(spacing: 7) {
                    Text("清理建议")
                    Image(systemName: "chevron.right").font(.soft(11, .bold))
                }
            }.buttonStyle(CapsuleAction(primary: true))
        }
        .padding(.horizontal, 19)
        .frame(height: 60)
        .panel(Color(0xFFF0E6, 0x0D243D), border: Color(0xF2D9C5, 0x1E4B6B))
    }
}

private struct RankRow: View {
    let item: RankedItem
    let resource: Resource
    let peak: Double
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                AppIcon(app: item.app, size: 30)
                VStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.name).font(.soft(13.5, .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(resource.format(item.value))
                            .font(.soft(13.5, .bold))
                            .monospacedDigit()
                            .fixedSize()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.rail)
                            Capsule().fill(resource.color.opacity(0.86))
                                .frame(width: geo.size.width * item.value / max(peak, 0.0001))
                        }
                    }.frame(height: 5)
                }
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(hover ? resource.color.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel("\(item.name)，\(resource.rawValue) \(resource.format(item.value))，查看详情")
        .help("查看 \(item.name) 的占用详情与建议")
    }
}
