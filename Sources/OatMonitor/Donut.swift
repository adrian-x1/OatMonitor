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

/// The first sector starts at twelve o'clock. The center is left clear for the readout.
struct Donut: View {
    let weights: [Double]
    let colors: [Color]
    let highlights: Int?
    let tech: Bool

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            guard radius > 0 else { return }
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let inner = radius * 0.62
            let outer = radius * (tech ? 0.88 : 0.94)
            if tech { drawScale(in: &context, radius: radius) }

            let indices = weights.indices.filter { weights[$0].isFinite && weights[$0] > 0 }
            let total = indices.reduce(0.0) { $0 + weights[$1] }
            guard total.isFinite, total > 0 else {
                context.fill(ring(inner, outer), with: .color(tech ? .cyan.opacity(0.14) : .brown.opacity(0.1)),
                             style: FillStyle(eoFill: true))
                return
            }
            let selected = highlights.flatMap { indices.contains($0) ? $0 : nil }
            var start = -Double.pi / 2
            for index in indices {
                let span = weights[index] / total * 2 * .pi
                let end = start + span
                let edge = outer + (selected == index ? radius * (tech ? 0.04 : 0.05) : 0)
                let color = colors.indices.contains(index) ? colors[index] : Color.gray
                let path = indices.count == 1
                    ? ring(inner, edge)
                    : sector(start: start, end: end, inner: inner, outer: edge)
                var layer = context
                layer.opacity = selected == nil || selected == index ? 1 : (tech ? 0.32 : 0.42)
                let ramp = Gradient(colors: tech
                    ? [color.opacity(0.48), color.opacity(0.84), color]
                    : [color.opacity(0.88), color, color.opacity(0.95)])
                layer.fill(path, with: .radialGradient(ramp, center: .zero, startRadius: inner, endRadius: edge),
                           style: FillStyle(eoFill: true))
                if selected == index {
                    layer.stroke(path, with: .color(tech ? .white.opacity(0.55) : .white.opacity(0.75)), lineWidth: 1.0)
                }
                start = end
            }
        }
    }

    private func ring(_ inner: Double, _ outer: Double) -> Path {
        Path { path in
            for r in [inner, outer] {
                path.addEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            }
        }
    }

    private func sector(start: Double, end: Double, inner: Double, outer: Double) -> Path {
        // Shrink the gap and corner rounding for small values. Never alter the
        // cumulative angles or the next sector's position to enforce a minimum.
        let gap = min((tech ? 0.69 : 0.95) / outer, (end - start) * 0.1)
        let a = start + gap, b = end - gap
        let round = min((outer - inner) * (tech ? 0.09 : 0.21), (b - a) * inner * 0.36)
        return Path { p in
            p.move(to: point(outer - round, a))
            p.addQuadCurve(to: point(outer, a + round / outer), control: point(outer, a))
            p.addArc(center: .zero, radius: outer, startAngle: .radians(a + round / outer),
                     endAngle: .radians(b - round / outer), clockwise: false)
            p.addQuadCurve(to: point(outer - round, b), control: point(outer, b))
            p.addLine(to: point(inner + round, b))
            p.addQuadCurve(to: point(inner, b - round / inner), control: point(inner, b))
            p.addArc(center: .zero, radius: inner, startAngle: .radians(b - round / inner),
                     endAngle: .radians(a + round / inner), clockwise: true)
            p.addQuadCurve(to: point(inner + round, a), control: point(inner, a))
            p.closeSubpath()
        }
    }

    private func drawScale(in context: inout GraphicsContext, radius: Double) {
        var major = Path(), minor = Path()
        for n in 0..<60 {
            let angle = Double(n) * .pi / 30
            if n.isMultiple(of: 5) {
                major.move(to: point(radius * 0.936, angle))
                major.addLine(to: point(radius * 0.99, angle))
            } else {
                minor.move(to: point(radius * 0.956, angle))
                minor.addLine(to: point(radius * 0.986, angle))
            }
        }
        let ice = Color(red: 0.39, green: 0.86, blue: 1)
        context.stroke(minor, with: .color(ice.opacity(0.42)), lineWidth: 0.75)
        context.stroke(major, with: .color(ice.opacity(0.88)), lineWidth: 1.3)
    }

    private func point(_ radius: Double, _ angle: Double) -> CGPoint {
        CGPoint(x: radius * cos(angle), y: radius * sin(angle))
    }
}
