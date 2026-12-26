import SwiftUI

private let cardRadius: CGFloat = 10

/// Mask exactly the same outlines used by the translucent panel backgrounds.
private struct PowerFlowRibbonMask: Shape {
    let cardFrames: [CGRect]

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        let card = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
        for frame in cardFrames { path.addPath(card.path(in: frame)) }
        return path
    }
}

private extension PowerFlow.Kind {
    var label: String {
        switch self {
        case .charge: "充入电池"
        case .display: "内建屏幕"
        case .usb(let port): "USB 供电 · " + (port.name ?? "端口 \(port.channel)")
        case .system: "系统功耗"
        case .total: "整机功耗"
        }
    }

    var symbol: String {
        switch self {
        case .charge: "battery.100.bolt"
        case .display: "display"
        case .usb: "cable.connector"
        case .system: "cpu"
        case .total: "laptopcomputer"
        }
    }

    var tint: Color {
        switch self {
        case .charge: Palette.green
        case .display: Palette.powerDisplay
        case .usb: Palette.warm
        case .system, .total: Palette.powerTotal
        }
    }
}

struct PowerFlowView: View {
    let flow: PowerFlow
    let interface: String?

    // Scale cards, ribbons and mask together, keeping the chart within the available width.
    private let scale: CGFloat = 1.22
    private let gap: CGFloat = 6
    private let connectionOverlap: CGFloat = 6

    var body: some View {
        let layout = PowerFlowLayout(supply: flow.supply, watts: flow.rows.map(\.watts))
        let columnHeight = layout.rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, layout.rows.count - 1)) * gap
        let height = max(84, columnHeight)
        GeometryReader { proxy in
            let width = proxy.size.width / scale
            let source = CGRect(x: 0, y: (height - 84) / 2, width: flow.supplement == nil ? 62 : 76, height: 84)
            let targets = targetFrames(layout, right: width, top: (height - columnHeight) / 2)
            ZStack(alignment: .topLeading) {
                ZStack {
                    ForEach(flow.rows.indices, id: \.self) { i in
                        if layout.rows[i].thickness > 0.5 {
                            let tint = flow.rows[i].kind.tint
                            ribbon(layout, index: i, source: source, target: targets[i])
                                .fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.62)],
                                                     startPoint: .leading, endPoint: .trailing))
                        }
                    }
                }
                .frame(width: width, height: height)
                .mask {
                    PowerFlowRibbonMask(cardFrames: [source] + targets).fill(style: FillStyle(eoFill: true))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                sourceCard
                    .frame(width: source.width, height: source.height)
                    .panel(tint: sourceTint, radius: cardRadius)
                    .position(x: source.midX, y: source.midY)
                ForEach(flow.rows.indices, id: \.self) { i in
                    let frame = targets[i]
                    destination(flow.rows[i], density: layout.rows[i].density)
                        .frame(width: frame.width, height: frame.height)
                        .panel(tint: flow.rows[i].kind.tint, radius: cardRadius)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            .frame(width: width, height: height)
            .scaleEffect(scale, anchor: .topLeading)
            .lineLimit(1)
            .foregroundStyle(Palette.ink)
        }
        .frame(height: ceil(height * scale))
    }

    private func targetFrames(_ layout: PowerFlowLayout, right: CGFloat, top: CGFloat) -> [CGRect] {
        var y = top
        return layout.rows.map { row in
            defer { y += row.height + gap }
            return CGRect(x: right - 94, y: y, width: 94, height: row.height)
        }
    }

    private func ribbon(_ layout: PowerFlowLayout, index: Int, source: CGRect, target: CGRect) -> Path {
        let row = layout.rows[index]
        let x0 = source.maxX - connectionOverlap
        let x1 = target.minX + connectionOverlap
        let middle = (x0 + x1) / 2
        let top = layout.rows.prefix(index).reduce(source.midY - PowerFlowLayout.bundle / 2) { $0 + $1.thickness }
        let bottom = top + row.thickness
        let endTop = target.midY - row.end / 2
        let endBottom = target.midY + row.end / 2
        return Path { path in
            path.move(to: CGPoint(x: x0, y: top))
            path.addCurve(to: CGPoint(x: x1, y: endTop), control1: CGPoint(x: middle, y: top),
                          control2: CGPoint(x: middle, y: endTop))
            path.addLine(to: CGPoint(x: x1, y: endBottom))
            path.addCurve(to: CGPoint(x: x0, y: bottom), control1: CGPoint(x: middle, y: endBottom),
                          control2: CGPoint(x: middle, y: bottom))
            path.closeSubpath()
        }
    }

    private var sourceTint: Color {
        if case .adapter = flow.source { return Palette.powerInput }
        return Palette.warm
    }

    @ViewBuilder private var sourceCard: some View {
        switch flow.source {
        case .adapter(let input):
            if let supplement = flow.supplement {
                let split = min(53, max(30, 83 * input / flow.supply))
                VStack(spacing: 0) {
                    sourcePart("充电器输入", symbol: "powerplug.fill", watts: input,
                               tint: sourceTint, detail: interface, compact: true)
                        .frame(height: split)
                    Rectangle().fill(Palette.border).frame(height: 1)
                    sourcePart("电池补电", symbol: "battery.50", watts: supplement,
                               tint: Palette.warm, compact: true)
                        .frame(height: 83 - split)
                }
                .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
            } else {
                sourcePart("充电器输入", symbol: "powerplug.fill", watts: input, tint: sourceTint, detail: interface)
            }
        case .battery(let discharge):
            sourcePart("电池供电", symbol: "battery.50", watts: discharge, tint: sourceTint)
        }
    }

    private func sourcePart(_ title: String, symbol: String, watts: Double, tint: Color,
                            detail: String? = nil, compact: Bool = false) -> some View {
        let value = wattText(watts)
        let caption = [title, detail, value].compactMap { $0 }.joined(separator: " · ")
        return VStack(spacing: compact ? 0 : 3) {
            if !compact {
                Image(systemName: symbol).font(.soft(16, .semibold)).foregroundStyle(tint)
            }
            HStack(spacing: 3) {
                if compact {
                    Image(systemName: symbol).font(.soft(10, .semibold)).foregroundStyle(tint)
                }
                Text(value).font(.soft(compact ? 11 : 13, .bold)).monospacedDigit()
            }
            Text(title).font(.soft(10, .semibold))
            if !compact, let detail { Text(detail).font(.soft(10)).foregroundStyle(Palette.muted) }
        }
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(compact ? tint.opacity(0.09) : Color.clear)
        .help(caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }

    private func destination(_ row: PowerFlow.Row, density: PowerFlowLayout.Density) -> some View {
        let size: CGFloat = density == .double ? 13 : density == .single ? 11 : 10
        let kind = row.kind
        let value = wattText(row.watts)
        let caption = "\(kind.label) · \(value)"
        return VStack(spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: kind.symbol).foregroundStyle(kind.tint)
                Text(value).monospacedDigit()
            }
            .font(.soft(size, .bold))
            if density == .double { Text(kind.label).font(.soft(10)).foregroundStyle(Palette.muted) }
        }
        .minimumScaleFactor(0.85)
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .help(caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }

    private func wattText(_ watts: Double) -> String {
        String(format: watts >= 100 ? "%.0f W" : "%.2f W", watts)
    }
}
