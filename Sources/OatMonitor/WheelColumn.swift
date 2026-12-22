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

extension Report {
    // A process keeps the same hue across all three wheels in a single sample.
    var colorIndices: [String: Int] {
        var slots: [String: Int] = [:]
        for item in memory.leaders + cpu.leaders + gpu.leaders where slots[item.id] == nil {
            slots[item.id] = slots.count
        }
        return slots
    }
}

struct WheelColumn: View {
    let colorIndices: [String: Int]
    let ranking: Ranking
    let select: (AppReading) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focus: String?
    private var tech: Bool { scheme == .dark }

    var body: some View {
        let items = ranking.items
        let shares = ranking.shares
        let colors = ranking.sectorColors(indices: colorIndices, tech: tech)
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
                                if ranking.resource == .cpu {
                                    Text("整机")
                                        .font(.soft(max(9, diameter * 0.062), .semibold))
                                        .foregroundStyle(Palette.muted)
                                }
                            }
                            .allowsHitTesting(false)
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
                            let next = items.indices.first { i in
                                boundary += shares[i] / 100
                                return boundary > fraction
                            }.map { items[$0].id }
                            if next != focus {
                                focus = next
                                if next != nil { Haptics.align() }
                            }
                        case .ended: focus = nil
                        }
                    }
                    .onTapGesture {
                        if let index = index ?? items.indices.first, let app = items[index].app {
                            Haptics.tap()
                            select(app)
                        }
                    }
                    .accessibilityHidden(true)
                Spacer(minLength: 2)
                ForEach(items.indices, id: \.self) { i in
                    let item = items[i]
                    Button {
                        if let app = item.app {
                            Haptics.tap()
                            select(app)
                        }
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
                        .background(index == i ? colors[i].opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                        .animation(reduceMotion ? nil : Motion.micro, value: index)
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

}

extension Ranking {
    func sectorColors(indices: [String: Int], tech: Bool) -> [Color] {
        let hues: [UInt32] = tech
            ? [0x39E5FF, 0xBF85FF, 0x6489FF, 0x3BEBB5, 0xFFBA61, 0xFF7298, 0xE3EE76, 0x64BEE9,
               0xD7A7FB, 0x43B295, 0xFF926A, 0x81A7F9, 0xF25FCE, 0x9CC377, 0xB6DEFA]
            : [0xF5829E, 0xAC94E2, 0xFCAB61, 0x6DC4AE, 0x7DABEB, 0xD96BB5, 0xD3BB5E, 0x88BC65,
               0x557BB9, 0xBF7971, 0x81CBDD, 0xE098CC, 0xCEC166, 0x65A182, 0xE38562]
        return items.map { item in
            guard let i = indices[item.id], item.app != nil else {
                return tech ? Color(0x4A6283) : Color(0xD9CBBE)
            }
            return Color(hues[i % hues.count])
        }
    }
}
