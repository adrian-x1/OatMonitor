import FanCore
import SwiftUI

struct FanView: View {
    @ObservedObject var fans: FanController

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 2) {
                ForEach(FanMode.allCases, id: \.self) { mode in
                    let selected = fans.mode == mode
                    let blocked = mode != .system && (!fans.canControl || fans.busy)
                    Button {
                        fans.select(mode)
                    } label: {
                        Text(mode.rawValue)
                            .font(.soft(14, .semibold))
                            .foregroundStyle(selected ? Color.white : Palette.ink)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color(0xB73A61, 0x146BDE).gradient)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(blocked)
                    .opacity(blocked && !selected ? 0.48 : 1)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Palette.rail, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("风扇控制模式")

            if let message = fans.message ?? (fans.busy ? "正在切换…" : nil) {
                HStack(spacing: 7) {
                    Image(systemName: fans.busy ? "hourglass" : "info.circle")
                    Text(message).lineLimit(2).minimumScaleFactor(0.9)
                }
                .font(.soft(12, .semibold))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .help(message)
            }

            ForEach(0..<2, id: \.self) { i in
                let reading = fans.readings.indices.contains(i) ? fans.readings[i] : nil
                FanCard(title: i == 0 ? "左风扇" : "右风扇",
                        reading: reading, mode: fans.mode, target: fans.percentages[i],
                        enabled: fans.canControl && !fans.busy && fans.mode == .manual && reading != nil) {
                    fans.adjust(i, percent: $0)
                }
            }
        }
        .onAppear { fans.setVisible(true) }
        .onDisappear { fans.setVisible(false) }
    }
}

private struct FanCard: View {
    let title: String
    let reading: FanReading?
    let mode: FanMode
    let target: Double
    let enabled: Bool
    let adjust: (Double) -> Void

    // Keep the measured RPM independent from the requested percentage.
    private var percent: Double {
        guard let reading, reading.maximum > 0 else { return 0 }
        switch mode {
        case .system: return min(100, 100 * Double(reading.rpm) / Double(reading.maximum))
        case .maximum: return 100
        case .manual: return min(100, max(minimum, target))
        }
    }

    private var minimum: Double {
        guard let reading, reading.maximum > 0 else { return 100 }
        return 100 * Double(reading.minimum) / Double(reading.maximum)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.soft(16, .bold))
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(reading.map { String($0.rpm) } ?? "—")
                    .font(.soft(32, .semibold)).monospacedDigit()
                Text("RPM").font(.soft(14, .semibold)).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                FanRotor().frame(width: 55, height: 55)
                FanSlider(title: title, value: percent, minimum: minimum, enabled: enabled, adjust: adjust)
                Text(reading == nil ? "—" : String(format: "%.0f%%", percent))
                    .font(.soft(15, .semibold)).monospacedDigit()
                    .frame(width: 49, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 19)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .panel(tint: enabled ? Palette.rose : .clear, radius: 20)
    }
}

/// Map the full rail to 0–100% so its fill always agrees with the percentage.
/// The firmware minimum constrains both keyboard and pointer input.
private struct FanSlider: View {
    let title: String
    let value: Double
    let minimum: Double
    let enabled: Bool
    let adjust: (Double) -> Void

    @State private var grabOffset: CGFloat?

    private func set(_ input: Double) {
        guard enabled, input.isFinite else { return }
        let next = min(100, max(minimum, input.rounded()))
        if next != value { adjust(next) }
    }

    var body: some View {
        GeometryReader { proxy in
            let travel = max(1, proxy.size.width - 22)
            let position = travel * min(1, max(0, value / 100))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Palette.rail)
                    .overlay { Capsule().strokeBorder(Palette.border, lineWidth: 1) }
                    .frame(height: 22)
                Capsule()
                    .fill(Palette.memoryGradient)
                    .frame(width: position + 21, height: 20)
                    .padding(.leading, 1)
                Circle()
                    .fill(LinearGradient(colors: [.white, Color(0xEFF3FA)], startPoint: .top, endPoint: .bottom))
                    .overlay { Circle().strokeBorder(.black.opacity(0.10), lineWidth: 0.7) }
                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                    .frame(width: 22, height: 22)
                    .offset(x: position)
            }
            .frame(height: 36)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    // Grabbing the edge of the thumb must not jump the target RPM.
                    let delta = drag.startLocation.x - position - 11
                    let offset = grabOffset ?? (abs(delta) <= 11 ? delta : 0)
                    if grabOffset == nil { grabOffset = offset }
                    set(100 * (drag.location.x - offset - 11) / travel)
                }
                .onEnded { _ in grabOffset = nil })
            .onChange(of: enabled) { _, _ in grabOffset = nil }
        }
        .frame(height: 36)
        .opacity(enabled ? 1 : 0.62)
        .focusable(enabled)
        .onKeyPress(.leftArrow) { set(value - 1); return .handled }
        .onKeyPress(.rightArrow) { set(value + 1); return .handled }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: set), in: 0...100, step: 1) {
                Text(title + "转速")
            }
            .accessibilityValue(String(format: "%.0f%%", value))
        }
        .disabled(!enabled)
    }
}

/// A single static blade path repeated around the hub. No animation timer.
private struct FanRotor: View {
    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let scale = min(size.width, size.height) / 100
            context.scaleBy(x: scale, y: scale)
            func disk(_ radius: CGFloat) -> Path {
                Path(ellipseIn: .init(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
            }
            func metal(_ colors: [Color], _ extent: CGFloat) -> GraphicsContext.Shading {
                .linearGradient(.init(colors: colors), startPoint: .init(x: -extent, y: -extent),
                                endPoint: .init(x: extent, y: extent))
            }
            context.fill(disk(49), with: metal([Color(0xA1ACB9), Color(0x1A202A), Color(0x596571)], 36))
            context.fill(disk(45), with: .color(Color(0x0D1219)))
            let blade = Path { p in
                p.move(to: .init(x: 0, y: -12))
                p.addQuadCurve(to: .init(x: 15, y: -40), control: .init(x: 15, y: -23))
                p.addQuadCurve(to: .init(x: 2, y: -12), control: .init(x: 22, y: -25))
                p.closeSubpath()
            }
            var blades = Path()
            for n in 0..<30 {
                blades.addPath(blade, transform: .init(rotationAngle: .pi * CGFloat(n) / 15))
            }
            context.fill(blades, with: metal([Color(0x9EABB9), Color(0x465263), Color(0x223043), Color(0x83919C)], 35))
            context.fill(disk(15), with: .color(Color(0x151B25)))
            context.fill(disk(12.5), with: metal([.white, Color(0xAFBAC9), Color(0x667482)], 9))
        }
        .accessibilityHidden(true)
    }
}
