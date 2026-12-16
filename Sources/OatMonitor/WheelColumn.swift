import SwiftUI

extension Ranking {
    var shares: [Double] {
        let sum = items.reduce(0.0) { $0 + $1.value }
        return items.map { sum > 0 ? 100 * $0.value / sum : 0 }
    }

    var chartTitle: String {
        switch resource {
        case .memory: "内存足迹分布"
        case .cpu: "CPU 负载分布"
        case .gpu: "GPU 时间占比"
        }
    }
}

struct WheelColumn: View {
    let ranking: Ranking
    let select: (AppReading) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var focus: String?
    private var tech: Bool { scheme == .dark }

    var body: some View {
        let items = ranking.items
        let shares = ranking.shares
        let colors = sectorColors
        let index = items.firstIndex { $0.id == focus }
        GeometryReader { geo in
            let row = min(26, max(20, (geo.size.height - 124) / 6))
            let diameter = min(168, geo.size.height - 6 * row - 2)
            VStack(spacing: 0) {
                Donut(weights: shares, colors: colors, highlights: index, tech: tech)
                    .frame(width: diameter, height: diameter)
                    .overlay {
                        if let active = index ?? items.indices.first {
                            let item = items[active]
                            VStack(spacing: 2) {
                                AppIcon(app: item.app, size: diameter * 0.22)
                                Text(ranking.resource.format(item.value))
                                    .font(.soft(diameter * 0.105, .bold)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.72)
                                    .frame(width: diameter * 0.56)
                            }
                        }
                    }
                    .contentShape(Circle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            let x = location.x - diameter / 2, y = location.y - diameter / 2
                            guard hypot(x, y) >= diameter * 0.30 else { focus = nil; return }
                            let angle = atan2(x, -y) / (2 * .pi)
                            let fraction = angle < 0 ? angle + 1 : angle
                            var boundary = 0.0
                            focus = items.indices.first { i in
                                boundary += shares[i] / 100
                                return boundary > fraction
                            }.map { items[$0].id }
                        case .ended: focus = nil
                        }
                    }
                    .onTapGesture {
                        if let index, let app = items[index].app { select(app) }
                    }
                    .accessibilityHidden(true)
                Spacer(minLength: 2)
                ForEach(items.indices, id: \.self) { i in
                    let item = items[i]
                    Button {
                        if let app = item.app { select(app) }
                    } label: {
                        HStack(spacing: 7) {
                            Circle().fill(colors[i]).frame(width: 8, height: 8)
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 2)
                            Text(Resource.gpu.format(shares[i])).fontWeight(.semibold).monospacedDigit()
                                .fixedSize()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: row)
                        .font(.soft(12.5, .medium))
                        .foregroundStyle(item.app == nil ? Palette.muted : Palette.ink)
                        .background(index == i ? colors[i].opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { over in
                        if over { focus = item.id }
                        else if focus == item.id { focus = nil }
                    }
                    .help("\(item.name) · \(ranking.resource.format(item.value))")
                    .accessibilityLabel("\(item.name)，占比 \(percent(shares[i]))，\(ranking.resource.format(item.value))")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var sectorColors: [Color] {
        var hues = tech
            ? [Color(0x39E5FF), Color(0x758AFF), Color(0xD392FF), Color(0x3BEBB5), Color(0xFFBA61)]
            : [Color(0xF5829E), Color(0xFCAB61), Color(0xAC94E2), Color(0x6DC4AE), Color(0x7DABEB)]
        let leading = ranking.resource == .memory ? 0 : (ranking.resource == .cpu ? 1 : 2)
        hues.swapAt(0, leading)
        return ranking.items.enumerated().map { i, item in
            item.app == nil ? (tech ? Color(0x4A6283) : Color(0xD9CBBE)) : hues[i % hues.count]
        }
    }
}
