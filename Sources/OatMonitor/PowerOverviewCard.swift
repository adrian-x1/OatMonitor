import SwiftUI

struct PowerOverviewCard: View {
    @ObservedObject var power: PowerFeed
    @ObservedObject var modes: PowerModeController
    let open: () -> Void

    private var sample: PowerSample { power.sample ?? PowerSample() }
    private var loading: Bool { power.sample == nil }

    var body: some View {
        VStack(spacing: 6) {
            header.padding(.horizontal, 4)
            HStack(spacing: 6) {
                let unplugged = !sample.connected && (sample.adapter ?? 0) < 0.05
                tile(loading ? "充电器输入" : sample.adapterTitle, symbol: unplugged ? "powerplug" : "powerplug.fill",
                     value: sample.adapter, tint: Palette.powerInput)
                batteryTile
                tile("整机功耗", symbol: "laptopcomputer", value: sample.system, tint: Palette.powerTotal, highlighted: true)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .panel(radius: 16)
        .padding(.horizontal, 2)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        Button {
            Haptics.tap()
            open()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.soft(19, .semibold))
                    .foregroundStyle(sample.isCharging ? Palette.mint : Palette.ink)
                    .frame(width: 31)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.soft(14, .bold)).monospacedDigit()
                    Text(subtitle).font(.soft(11)).foregroundStyle(Palette.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .redacted(reason: loading ? .placeholder : [])
                Spacer(minLength: CGFloat((modes.supportsHigh ? 2 : 1) + (power.charge.action == .hidden ? 0 : 1)) * 33)
                Image(systemName: "chevron.right")
                    .font(.soft(12, .bold)).foregroundStyle(Palette.muted)
                    .frame(width: 18)
            }
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看功耗与电源详情（B）")
        .overlay(alignment: .trailing) {
            HStack(spacing: 3) {
                ChargeButton(power: power, compact: true)
                if modes.supportsHigh { shortcut(.high, symbol: "bolt.batteryblock.fill") }
                shortcut(.low, symbol: modes.mode == .low ? "leaf.fill" : "leaf")
            }
            .disabled(modes.busy || loading)
            .padding(.trailing, 24)
        }
    }

    private func shortcut(_ mode: EnergyMode, symbol: String) -> some View {
        let selected = modes.mode == mode
        let hint = mode == .high && !sample.connected && !selected ? "（接电后生效）" : ""
        return IconButton(symbol: symbol, label: selected ? "恢复自动模式" : "开启\(mode.title)模式\(hint)",
                          selected: selected, size: 14) {
            Haptics.tap()
            modes.select(selected ? .automatic : mode)
        }
    }

    private var symbol: String {
        guard let level = sample.percentage else { return loading ? "battery.100" : "desktopcomputer" }
        if sample.isCharging { return "battery.100.bolt" }
        return "battery.\(((level + 12) / 25) * 25)"
    }

    private var title: String {
        if loading { return "电池 · —%" }
        if let level = sample.percentage { return "电池 · \(level)%" }
        return "功耗 · " + watts(sample.system)
    }

    private var subtitle: String {
        if loading { return "正在读取电源" }
        guard sample.percentage != nil else { return "实时整机功耗" }
        let limit = power.charge.limit
        if let minutes = sample.remainingMinutes(limit: limit) {
            let hours = minutes / 60
            let time = (hours > 0 ? "\(hours)小时" : "") + (minutes % 60 > 0 ? "\(minutes % 60)分" : "")
            return sample.connected ? "还需 \(time) 充至 \(limit)%" : "剩余 \(time)"
        }
        if sample.isCharged { return "已充满" }
        if sample.isCharging { return "正在充电至 \(limit)%" }
        return sample.connected ? "已连接电源" : "电池供电"
    }

    @ViewBuilder private var batteryTile: some View {
        switch sample.batteryState {
        case .charging:
            tile("电池充电", symbol: "battery.100.bolt", value: sample.battery, tint: Palette.green)
        case .discharging:
            tile("电池放电", symbol: "battery.100", value: sample.battery, tint: Palette.warm)
        case .idle, .unknown:
            tile(sample.battery == nil ? "电池" : "未在充电", symbol: "battery.100", value: sample.battery, tint: .secondary)
        }
    }

    private func watts(_ value: Double?) -> String {
        value.map { String(format: "%.1f W", abs($0)) } ?? "—"
    }

    private func tile(_ label: String, symbol: String, value: Double?, tint: Color,
                      highlighted: Bool = false) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(label).foregroundStyle(Palette.muted)
            }
            .font(.soft(11, .semibold))
            Text(loading ? "00.0 W" : watts(value))
                .font(.soft(16, .bold)).monospacedDigit()
                .redacted(reason: loading ? .placeholder : [])
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .background(tint.opacity(highlighted ? 0.16 : 0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct ChargeButton: View {
    @ObservedObject var power: PowerFeed
    var compact: Bool = false

    var body: some View {
        switch power.charge.action {
        case .hidden: EmptyView()
        case .start: action("立即充满电", symbol: "bolt.fill")
        case .cancel(let limit): action("取消立即充满（恢复 \(limit)% 上限）", symbol: "xmark")
        case .progress: action("正在充电至 100%", symbol: "bolt.fill").disabled(true)
        }
    }

    @ViewBuilder private func action(_ title: String, symbol: String) -> some View {
        if compact {
            IconButton(symbol: symbol, label: title, selected: power.charge.action != .start, size: 14) {
                Haptics.tap()
                power.performCharge()
            }
            .disabled(power.busy)
        } else {
            Button {
                Haptics.tap()
                power.performCharge()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                    Text(title)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(CapsuleAction(primary: power.charge.action == .start))
            .disabled(power.busy)
            .opacity(power.busy ? 0.6 : 1)
        }
    }
}
