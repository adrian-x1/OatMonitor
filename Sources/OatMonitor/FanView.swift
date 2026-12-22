import AppKit
import FanCore
import SwiftUI

struct FanView: View {
    @ObservedObject var fans: FanController
    @ObservedObject var thermal: ThermalFeed
    @AppStorage("fansLinked") private var linked = true
    @Namespace private var modeSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let presets: [(label: String, value: Double)] = [
        ("40% 轻音", 40),
        ("65% 均衡", 65),
        ("85% 强冷", 85)
    ]

    var body: some View {
        VStack(spacing: 10) {
            modeBar
            telemetryStrip
            if fans.mode == .manual && fans.canControl {
                presetStrip
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
            if let message = fans.message ?? (fans.busy ? "正在切换…" : nil) {
                HStack(spacing: 7) {
                    Image(systemName: fans.busy ? "hourglass" : "info.circle")
                        .foregroundStyle(Palette.cherry)
                    Text(message).lineLimit(2).minimumScaleFactor(0.9)
                    Spacer(minLength: 0)
                }
                .font(.soft(11.5, .semibold))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Palette.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .fixedSize(horizontal: false, vertical: true)
                .help(message)
                .transition(.opacity)
            }
            ForEach(0..<2, id: \.self) { i in
                let reading = fans.readings.indices.contains(i) ? fans.readings[i] : nil
                let ready = fans.canControl && !fans.busy && reading != nil
                FanCard(title: i == 0 ? "左风扇" : "右风扇",
                        reading: reading, mode: fans.mode, target: fans.percentages[i],
                        enabled: ready && fans.mode == .manual,
                        canActivateManual: ready && fans.mode != .manual,
                        adjust: { next in
                            if linked {
                                fans.adjustBoth(percent: next)
                            } else {
                                fans.adjust(i, percent: next)
                            }
                        },
                        activateManual: { next in
                            fans.enterManual(index: i, percent: next, linked: linked)
                        })
            }
        }
        .animation(reduceMotion ? nil : Motion.spring, value: fans.mode)
        .animation(reduceMotion ? nil : Motion.micro, value: fans.message)
        .onAppear { fans.setVisible(true) }
        .onDisappear { fans.setVisible(false) }
    }

    private var modeBar: some View {
        HStack(spacing: 2) {
            ForEach(FanMode.allCases, id: \.self) { mode in
                let selected = fans.mode == mode
                let blocked = mode != .system && (!fans.canControl || fans.busy)
                let dimmed = mode != .system && (!fans.showsControlAvailable || fans.busy)
                Button {
                    Haptics.tap()
                    fans.select(mode)
                } label: {
                    Text(mode.rawValue)
                        .font(.soft(13.5, .semibold))
                        .foregroundStyle(modeForeground(mode, selected: selected))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background {
                            if selected {
                                modeBackground(mode)
                                    .matchedGeometryEffect(id: "fanModePill", in: modeSpace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .disabled(blocked)
                .opacity(dimmed && !selected ? 0.45 : 1)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Palette.rail, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("风扇控制模式")
    }

    private func modeForeground(_ mode: FanMode, selected: Bool) -> Color {
        guard selected else { return Palette.muted }
        return mode == .system ? Palette.ink : .white
    }

    @ViewBuilder
    private func modeBackground(_ mode: FanMode) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9.5, style: .continuous)
        switch mode {
        case .system:
            shape.fill(Palette.paper)
                .overlay { shape.strokeBorder(Palette.border, lineWidth: 0.8) }
                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        case .maximum:
            shape.fill(LinearGradient(
                colors: [Color(0xE85772, 0xFF6B81), Color(0xCB385B, 0xDF4266)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
        case .manual:
            shape.fill(LinearGradient(
                colors: [Color(0xDF5A7E, 0x2F8CFF), Color(0xC23D67, 0x26D0F2)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private var telemetryStrip: some View {
        HStack(spacing: 8) {
            HStack(spacing: 10) {
                thermalBadge("CPU", value: thermal.current.cpu, accent: Resource.cpu.color)
                Circle().fill(Palette.border).frame(width: 3, height: 3)
                thermalBadge("GPU", value: thermal.current.gpu, accent: Resource.gpu.color)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Palette.rail, in: Capsule())
            .help("实时芯片温区均值，方便调速时观察降温效果")

            Spacer(minLength: 4)

            if fans.mode == .manual {
                Button {
                    Haptics.align()
                    withAnimation(reduceMotion ? nil : Motion.micro) { linked.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: linked ? "link" : "link.badge.plus")
                            .font(.soft(11, .bold))
                        Text(linked ? "双扇联动" : "独立调节")
                            .font(.soft(11.5, .semibold))
                    }
                    .foregroundStyle(linked ? Palette.cherry : Palette.muted)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(linked ? Palette.rose.opacity(0.14) : Palette.rail, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(linked ? Palette.rose.opacity(0.35) : .clear, lineWidth: 0.8)
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .help(linked ? "拖动任意一侧将同步左右风扇" : "左右风扇可分别设定不同转速")
            }
        }
    }

    private func thermalBadge(_ name: String, value: Double?, accent: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(Temperatures.plotColor(value, fallback: accent))
                .frame(width: 5.5, height: 5.5)
            Text(name)
                .font(.soft(11, .semibold))
                .foregroundStyle(Palette.muted)
            Text(Temperatures.label(value))
                .font(.soft(11.5, .bold))
                .foregroundStyle(Temperatures.thermalColor(value))
                .monospacedDigit()
                .contentTransition(.numericText(value: value ?? 0))
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: value)
    }

    private var presetStrip: some View {
        HStack(spacing: 6) {
            ForEach(presets, id: \.value) { preset in
                let matched = fans.percentages.count == 2
                    && abs(fans.percentages[0] - preset.value) < 1.5
                    && abs(fans.percentages[1] - preset.value) < 1.5
                Button {
                    Haptics.align()
                    fans.adjustBoth(percent: preset.value)
                } label: {
                    Text(preset.label)
                        .font(.soft(11.5, .semibold))
                        .foregroundStyle(matched ? Palette.cherry : Palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(matched ? Palette.rose.opacity(0.15) : Palette.rail, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(matched ? Palette.rose.opacity(0.42) : .clear, lineWidth: 0.8)
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .disabled(fans.busy)
            }
        }
    }
}

private struct FanCard: View {
    let title: String
    let reading: FanReading?
    let mode: FanMode
    let target: Double
    let enabled: Bool
    let canActivateManual: Bool
    let adjust: (Double) -> Void
    let activateManual: (Double) -> Void

    @State private var isDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    private var statusBadge: (text: String, tint: Color) {
        switch mode {
        case .system:
            if let reading, reading.rpm == 0 { return ("静音待机", Palette.mint) }
            return ("自动温控", Palette.muted)
        case .maximum:
            return ("全速散热", Palette.hot)
        case .manual:
            return (isDragging ? "正在调节" : "手动锁定", Palette.cherry)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(title).font(.soft(15, .bold))
                Spacer()
                Text(statusBadge.text)
                    .font(.soft(11, .semibold))
                    .foregroundStyle(statusBadge.tint)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(statusBadge.tint.opacity(0.13), in: Capsule())
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(reading.map { String($0.rpm) } ?? "—")
                    .font(.soft(31, .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(reading?.rpm ?? 0)))
                Text("RPM").font(.soft(13.5, .semibold)).foregroundStyle(Palette.muted)
            }
            .animation(reduceMotion ? nil : Motion.snappy, value: reading?.rpm)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                FanRotor(level: percent / 100,
                         angle: (enabled && !reduceMotion) ? percent * 2.4 : 0)
                    .frame(width: 50, height: 50)
                FanSlider(title: title, value: percent, minimum: minimum,
                          enabled: enabled, canActivateManual: canActivateManual,
                          isDragging: $isDragging, adjust: adjust, activateManual: activateManual)
                Text(reading == nil ? "—" : String(format: "%.0f%%", percent))
                    .font(.soft(14.5, .bold))
                    .foregroundStyle(isDragging ? Palette.cherry : Palette.ink)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: percent.rounded()))
                    .frame(width: 46, alignment: .trailing)
                    .animation(reduceMotion ? nil : Motion.snappy, value: percent.rounded())
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .panel(tint: enabled ? Palette.rose : (mode == .maximum ? Palette.hot : .clear),
               selected: isDragging, radius: 16)
    }
}

struct FanScrollAccumulator {
    let preciseThreshold: CGFloat
    private var buffer: CGFloat = 0

    init(preciseThreshold: CGFloat = 10) {
        self.preciseThreshold = preciseThreshold
    }

    mutating func reset() {
        buffer = 0
    }

    /// Maps both vertical and horizontal wheel/trackpad gestures to integer
    /// percentage steps (1% normally, 5% with Shift), ignoring momentum coasting.
    mutating func consume(deltaX: CGFloat,
                          deltaY: CGFloat,
                          precise: Bool,
                          inverted: Bool,
                          momentum: Bool,
                          ended: Bool,
                          shift: Bool) -> Int {
        if momentum || ended {
            buffer = 0
            return 0
        }
        let stepSize = shift ? 5 : 1
        let useHorizontal = abs(deltaX) > abs(deltaY)
        let signed: CGFloat
        if useHorizontal {
            signed = inverted ? deltaX : -deltaX
        } else {
            signed = inverted ? -deltaY : deltaY
        }
        guard signed != 0 else { return 0 }
        if !precise {
            buffer = 0
            return signed > 0 ? stepSize : -stepSize
        }
        buffer += signed
        let units = Int((buffer / preciseThreshold).rounded(.towardZero))
        guard units != 0 else { return 0 }
        buffer -= CGFloat(units) * preciseThreshold
        return units * stepSize
    }
}

private struct ScrollWheelCatcher: NSViewRepresentable {
    let active: Bool
    let onStep: (Int) -> Void

    @MainActor
    final class Coordinator {
        weak var view: NSView?
        var active = false
        var onStep: (Int) -> Void = { _ in }
        var accumulator = FanScrollAccumulator()
        nonisolated(unsafe) private var monitor: Any?

        func sync() {
            if active && monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, self.active, let view = self.view,
                          event.window === view.window else { return event }
                    let local = view.convert(event.locationInWindow, from: nil)
                    guard view.bounds.contains(local) else { return event }
                    let delta = self.accumulator.consume(
                        deltaX: event.scrollingDeltaX,
                        deltaY: event.scrollingDeltaY,
                        precise: event.hasPreciseScrollingDeltas,
                        inverted: event.isDirectionInvertedFromDevice,
                        momentum: !event.momentumPhase.isEmpty,
                        ended: event.phase == .ended || event.phase == .cancelled,
                        shift: event.modifierFlags.contains(.shift)
                    )
                    if delta != 0 {
                        self.onStep(delta)
                    }
                    return nil
                }
            } else if !active, let token = monitor {
                NSEvent.removeMonitor(token)
                monitor = nil
                accumulator.reset()
            }
        }

        deinit {
            if let token = monitor { NSEvent.removeMonitor(token) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.active = active
        context.coordinator.onStep = onStep
        context.coordinator.sync()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.view = nsView
        context.coordinator.active = active
        context.coordinator.onStep = onStep
        context.coordinator.sync()
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.active = false
        coordinator.sync()
    }
}

/// Map the full rail to 0–100% so its fill always agrees with the percentage.
/// The firmware minimum constrains both keyboard and pointer input.
private struct FanSlider: View {
    let title: String
    let value: Double
    let minimum: Double
    let enabled: Bool
    let canActivateManual: Bool
    @Binding var isDragging: Bool
    let adjust: (Double) -> Void
    let activateManual: (Double) -> Void

    @State private var grabOffset: CGFloat?
    @State private var lastDetent: Int?
    @State private var hovered = false
    @State private var didRequestManual = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func set(_ input: Double, withHaptics: Bool = false) {
        guard enabled, input.isFinite else { return }
        let next = min(100, max(minimum, input.rounded()))
        if next != value {
            if withHaptics { fireDetentIfNeeded(next) }
            adjust(next)
        }
    }

    private func fireDetentIfNeeded(_ next: Double) {
        let floorStep = Int(minimum.rounded(.up))
        let rounded = Int(next.rounded())
        let detent: Int? = if rounded == floorStep || rounded == 100 {
            rounded
        } else if rounded.isMultiple(of: 10) {
            rounded
        } else {
            nil
        }
        if let detent, detent != lastDetent {
            lastDetent = detent
            Haptics.align()
        } else if detent == nil {
            lastDetent = nil
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let clamped = min(1, max(0, value / 100))
            let minFraction = min(1, max(0, minimum / 100))
            let travel = max(1, width - 22)
            let position = travel * clamped
            let floorX = 11 + travel * minFraction

            ZStack(alignment: .leading) {
                if enabled {
                    Capsule()
                        .fill(Palette.rail)
                        .overlay {
                            Capsule().strokeBorder(
                                isFocused ? Palette.rose.opacity(0.65)
                                          : (hovered ? Palette.rose.opacity(0.45) : Palette.border),
                                lineWidth: isFocused ? 1.2 : 1
                            )
                        }
                        .frame(height: 22)
                        .animation(reduceMotion ? nil : Motion.micro, value: isFocused)
                    if minFraction > 0.04 && minFraction < 0.95 {
                        Rectangle()
                            .fill(Palette.muted.opacity(0.28))
                            .frame(width: 1.5, height: 10)
                            .offset(x: floorX)
                            .allowsHitTesting(false)
                    }
                    Capsule()
                        .fill(Palette.memoryGradient)
                        .frame(width: max(20, position + 21), height: 20)
                        .padding(.leading, 1)
                    Circle()
                        .fill(LinearGradient(colors: [.white, Color(0xEFF3FA)], startPoint: .top, endPoint: .bottom))
                        .overlay { Circle().strokeBorder(.black.opacity(0.10), lineWidth: 0.7) }
                        .shadow(color: .black.opacity(isDragging ? 0.28 : 0.18),
                                radius: isDragging ? 3 : 1.5, y: isDragging ? 1.5 : 1)
                        .frame(width: 22, height: 22)
                        .scaleEffect(isDragging ? 1.12 : (hovered ? 1.05 : 1))
                        .offset(x: position)
                        .animation(reduceMotion ? nil : Motion.micro, value: isDragging)
                        .animation(reduceMotion ? nil : Motion.micro, value: hovered)
                } else {
                    // System / Maximum telemetry gauge; clickable/draggable to enter Manual directly.
                    Capsule()
                        .fill(Palette.rail)
                        .overlay {
                            Capsule().strokeBorder(
                                (canActivateManual && hovered) ? Palette.rose.opacity(0.55) : Palette.border,
                                lineWidth: (canActivateManual && hovered) ? 1.2 : 0.9
                            )
                        }
                        .frame(height: (canActivateManual && hovered) ? 14 : 12)
                    if clamped > 0.005 {
                        Capsule()
                            .fill(Palette.memoryGradient)
                            .frame(width: max(12, width * clamped), height: (canActivateManual && hovered) ? 14 : 12)
                            .animation(reduceMotion ? nil : Motion.bar, value: clamped)
                    }
                    HStack(spacing: 0) {
                        ForEach(1..<4, id: \.self) { _ in
                            Spacer()
                            Rectangle()
                                .fill(Palette.paper.opacity(0.45))
                                .frame(width: 1, height: 6)
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(height: 36)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : Motion.micro, value: hovered)
            .background {
                ScrollWheelCatcher(active: enabled && hovered) { delta in
                    set(value.rounded() + Double(delta), withHaptics: true)
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if enabled {
                        if !isDragging { isDragging = true }
                        let delta = drag.startLocation.x - position - 11
                        let offset = grabOffset ?? (abs(delta) <= 11 ? delta : 0)
                        if grabOffset == nil { grabOffset = offset }
                        set(100 * (drag.location.x - offset - 11) / travel, withHaptics: true)
                    } else if canActivateManual && !didRequestManual {
                        didRequestManual = true
                        isDragging = true
                        grabOffset = 0
                        Haptics.tap()
                        let raw = (100 * (drag.location.x - 11) / travel).rounded()
                        activateManual(min(100, max(minimum, raw)))
                    }
                }
                .onEnded { _ in
                    grabOffset = nil
                    isDragging = false
                    didRequestManual = false
                    lastDetent = nil
                })
            .onHover { hovered = $0 }
            .onChange(of: enabled) { _, active in
                if !active {
                    grabOffset = nil
                    isDragging = false
                    didRequestManual = false
                }
            }
        }
        .frame(height: 36)
        .focusable(enabled)
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.leftArrow) { set(value.rounded() - 1, withHaptics: true); return .handled }
        .onKeyPress(.rightArrow) { set(value.rounded() + 1, withHaptics: true); return .handled }
        .help(enabled ? "拖动或滚动微调转速（1% 步进，按住 ⇧ 为 5%）"
                      : (canActivateManual ? "点击或拖动直接切入手动调速" : title + "当前转速"))
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { set($0) }), in: 0...100, step: 1) {
                Text(title + "转速")
            }
            .accessibilityValue(String(format: "%.0f%%", value))
        }
        .disabled(!enabled && !canActivateManual)
    }
}

/// A single static blade path repeated around the hub. No animation timer;
/// rotation only responds to direct user slider drag.
private struct FanRotor: View {
    var level: Double = 0
    var angle: Double = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = scheme == .dark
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
            if dark {
                context.fill(disk(49), with: metal([Color(0xA1ACB9), Color(0x1A202A), Color(0x596571)], 36))
                if level > 0.05 {
                    context.stroke(disk(48.2), with: .color(Palette.rose.opacity(min(0.65, level * 0.65))), lineWidth: 1.8)
                }
                context.fill(disk(45), with: .color(Color(0x0D1219)))
            } else {
                context.fill(disk(49), with: metal([Color(0xF6EFE8), Color(0xBEB0A4), Color(0xE8DDD3)], 36))
                context.stroke(disk(48.5), with: .color(Color(0x8C5E44).opacity(0.22)), lineWidth: 1.2)
                context.fill(disk(44.5), with: .color(Color(0xEAE0D7)))
            }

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
            var bladeContext = context
            bladeContext.rotate(by: .degrees(angle))
            if dark {
                bladeContext.fill(blades, with: metal([Color(0x9EABB9), Color(0x465263), Color(0x223043), Color(0x83919C)], 35))
                context.fill(disk(15), with: .color(Color(0x151B25)))
                context.fill(disk(12.5), with: metal([.white, Color(0xAFBAC9), Color(0x667482)], 9))
            } else {
                bladeContext.fill(blades, with: metal([Color(0xA99B90), Color(0x7C6E64), Color(0x9D8E82), Color(0xC5B8AD)], 35))
                context.fill(disk(15), with: .color(Color(0xD8CCC2)))
                context.fill(disk(12.5), with: metal([.white, Color(0xF0E6DC), Color(0xC8B9AC)], 9))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: angle)
        .accessibilityHidden(true)
    }
}
