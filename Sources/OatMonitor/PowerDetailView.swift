import AppKit
import SwiftUI

struct PowerDetailView: View {
    @ObservedObject var power: PowerFeed
    @ObservedObject var modes: PowerModeController
    let back: () -> Void
    @State private var showInfo = false
    @State private var settingsFailed = false
    @Namespace private var modeSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        if let level = power.sample?.percentage { return "电池 · \(level)%" }
        if let watts = power.sample?.system { return String(format: "功耗 · %.1f W", watts) }
        return "电源"
    }

    var body: some View {
        VStack(spacing: 6) {
            header
            ScrollView {
                VStack(spacing: 10) {
                    if let flow = power.flow {
                        PowerFlowView(flow: flow, interface: power.sample?.interface)
                    } else {
                        Label(power.demand == .off ? "已暂停采样" : (power.sample == nil ? "正在读取电源数据…" : "暂时无法计算能量流向"),
                              systemImage: "bolt.horizontal.circle")
                            .font(.soft(12)).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity, minHeight: 84)
                            .panel(tint: Palette.powerTotal, radius: 15)
                    }
                    if let sample = power.sample { telemetry(sample) }
                    modeControl.disabled(power.demand == .off)
                    if modes.supportsHigh, power.sample?.connected == false {
                        Text("高电量模式需接入电源后生效")
                            .font(.soft(11)).foregroundStyle(Palette.muted)
                    }
                    if let error = modes.error { warning(error) }
                    ChargeButton(power: power)
                    if let error = power.error { warning(error) }
                    Button(action: openSettings) {
                        Label("打开系统电源设置", systemImage: "arrow.up.forward.app")
                            .font(.soft(12, .semibold)).foregroundStyle(Palette.cherry)
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                    if settingsFailed { warning("无法打开系统设置，请手动前往「电池」。") }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Palette.ink)
    }

    private var header: some View {
        HStack {
            Button(action: back) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.soft(14, .bold)).frame(width: 24)
                    Text(title).font(.soft(15, .bold)).monospacedDigit()
                }
                .frame(height: 30).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("返回，\(title)")
            Spacer()
            IconButton(symbol: "info.circle", label: "功耗与充电说明", selected: showInfo) {
                showInfo.toggle()
            }
            .popover(isPresented: $showInfo, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("功耗与充电说明").font(.soft(14, .bold))
                    Text("传感器更新有延迟，瞬时读数可能不一致。流向图最多保留 6 秒内的同源数据。")
                    Text("系统功耗由总供电减去充入电池、内建屏幕和 USB 供电得出，包含芯片、其他部件和转换损耗。整机功耗为独立读数。")
                    Text("立即充满电会请求 macOS 临时解除充电限制。系统可能延迟开始充电，取消时会恢复已记录的上限。")
                }
                .font(.soft(12)).lineSpacing(2).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16).frame(width: 280).background(Palette.canvas)
            }
        }
    }

    private func telemetry(_ sample: PowerSample) -> some View {
        VStack(spacing: 0) {
            if sample.connected, let rating = sample.adapterRating {
                metric("powerplug", "适配器额定功率", "\(rating) W")
            }
            if sample.connected, let interface = sample.interface {
                metric("cable.connector", "充电接口", interface)
            }
            ForEach(sample.usb, id: \.channel) { port in
                let name = port.name ?? "端口 \(port.channel)"
                metric("cable.connector.horizontal", "USB 供电 · \(name)", String(format: "%.2f W", port.watts))
            }
            if let capacity = sample.health { metric("heart", "最大容量", "\(capacity)%") }
            if let condition = sample.condition {
                metric("battery.100", "电池状态", condition, condition == "正常" ? Palette.mint : Palette.hot)
            }
            if let temperature = sample.temperature {
                metric("thermometer.medium", "电池温度", String(format: "%.1f °C", temperature))
            }
            if let cycles = sample.cycles { metric("arrow.triangle.2.circlepath", "循环次数", String(cycles)) }
            if !sample.connected, (sample.battery ?? 0) < 0, let minutes = sample.minutes, minutes > 0 {
                metric("hourglass", "剩余时间", duration(minutes))
            }
            if let uptime = sample.uptime { metric("clock", "系统运行时间", duration(Int(uptime / 60))) }
            Divider().padding(.vertical, 4)
            metric("leaf", "低电量模式", modes.mode == .low ? "开启" : "关闭")
            metric("bolt.batteryblock", "高电量模式", modes.supportsHigh ? (modes.mode == .high ? "开启" : "关闭") : "不支持")
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .panel(tint: Palette.powerTotal, radius: 16)
    }

    private func duration(_ minutes: Int) -> String {
        let days = minutes / 1440, hours = minutes / 60 % 24
        return (days > 0 ? "\(days)天 " : "") + (hours > 0 ? "\(hours)小时 " : "") + "\(minutes % 60)分钟"
    }

    private func metric(_ icon: String, _ title: String, _ value: String, _ color: Color = Palette.ink) -> some View {
        PowerMetricRow(icon: icon, title: title, value: value, color: color)
    }

    @ViewBuilder private var modeControl: some View {
        if modes.supportsHigh {
            HStack(spacing: 2) {
                ForEach(EnergyMode.allCases, id: \.self) { mode in
                    let selected = mode == modes.mode
                    Button {
                        Haptics.tap()
                        modes.select(mode)
                    } label: {
                        Text(mode.title)
                            .font(.soft(13, .semibold))
                            .foregroundStyle(selected ? Palette.cherry : Palette.muted)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background {
                                if selected {
                                    Capsule().fill(Palette.paper)
                                        .overlay { Capsule().strokeBorder(Palette.border) }
                                        .matchedGeometryEffect(id: "powerMode", in: modeSpace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3).background(Palette.rail, in: Capsule())
            .animation(reduceMotion ? nil : Motion.snappy, value: modes.mode)
            .accessibilityElement(children: .contain).accessibilityLabel("电源模式")
            .disabled(modes.busy)
        } else {
            Toggle("低电量模式", isOn: Binding(get: { modes.mode == .low },
                                          set: { modes.select($0 ? .low : .automatic) }))
                .toggleStyle(.switch).font(.soft(13, .semibold)).tint(Palette.mint)
                .padding(.horizontal, 10).disabled(modes.busy)
        }
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle")
            .foregroundStyle(Palette.hot).font(.soft(11.5, .semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func openSettings() {
        for pane in ["com.apple.Battery-Settings.extension", "com.apple.preference.battery"] {
            if let url = URL(string: "x-apple.systempreferences:" + pane), NSWorkspace.shared.open(url) {
                settingsFailed = false
                return
            }
        }
        settingsFailed = true
    }
}

private struct PowerMetricRow: View {
    let icon: String
    let title: String
    let value: String
    let color: Color
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            copied = pasteboard.setString(value, forType: .string)
            if copied { Haptics.align() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: copied ? "checkmark" : (hovering ? "doc.on.doc" : icon))
                    .font(.soft(11, .semibold)).frame(width: 16)
                    .foregroundStyle(copied ? Palette.mint : Palette.muted)
                Text(title).font(.soft(12)).lineLimit(1).foregroundStyle(Palette.muted)
                Spacer(minLength: 4)
                Text(value).font(.soft(12, .semibold)).monospacedDigit().foregroundStyle(color)
                    .lineLimit(1).layoutPriority(1)
            }
            .frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("复制\(title) · \(value)")
        .accessibilityHint("点击复制数值")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .milliseconds(950))
            if !Task.isCancelled { copied = false }
        }
    }
}
