import SwiftUI

/// Static isometric artwork. All paths use a shared 200×120 coordinate system.
struct Chip: View {
    var body: some View {
        Canvas { c, size in
            let scale = min(size.width / 200, size.height / 120)
            c.translateBy(x: size.width / 2, y: size.height / 2)
            c.scaleBy(x: scale, y: scale)
            let cyan = Color(0x43F6FF), blue = Color(0x3673FF), violet = Color(0xAF62FF)
            func xy(_ a: CGFloat, _ b: CGFloat, _ y: CGFloat = 0) -> CGPoint {
                .init(x: a - b, y: (a + b) * 0.50 + y)
            }
            func polygon(_ points: [CGPoint]) -> Path {
                Path { p in p.addLines(points); p.closeSubpath() }
            }
            func diamond(_ s: CGFloat, _ y: CGFloat) -> Path {
                polygon([xy(-s, -s, y), xy(s, -s, y), xy(s, s, y), xy(-s, s, y)])
            }
            func gradient(_ colors: [Color]) -> GraphicsContext.Shading {
                .linearGradient(.init(colors: colors), startPoint: .init(x: -55, y: -20), endPoint: .init(x: 55, y: 12))
            }
            let glow = Path(ellipseIn: .init(x: -92, y: -60, width: 184, height: 120))
            c.fill(glow, with: .radialGradient(.init(colors: [blue.opacity(0.62), blue.opacity(0)]), center: .zero, startRadius: 0, endRadius: 79))
            // Board traces with alternating terminal pads.
            for sign in [-1.0, 1.0] {
                for i in -4...4 {
                    let tint = sign < 0 ? cyan : violet
                    let x = sign * (52 - Double(abs(i)) * 6)
                    let y = Double(i * 7) + 11
                    let tip = CGPoint(x: sign * (93 - Double(abs(i % 3)) * 7), y: y * 1.32 - 6)
                    var trace = Path()
                    trace.addLines([.init(x: x, y: y), .init(x: sign * 63, y: y),
                                    .init(x: sign * 74, y: tip.y), tip])
                    c.stroke(trace, with: .color(tint.opacity(0.36)), lineWidth: 0.8)
                    c.fill(Path(ellipseIn: CGRect(x: tip.x - 1.4, y: tip.y - 1.4, width: 2.8, height: 2.8)),
                           with: .color(tint.opacity(i % 2 == 0 ? 0.95 : 0.48)))
                }
            }
            let edge = gradient([cyan, .white, violet])
            for (index, y) in [15.0, 6.0, -4.0, -16.0].enumerated() {
                let s = 32.0 - Double(index) * 1.2
                let top = diamond(s, y)
                let side = polygon([xy(s, -s, y), xy(s, s, y), xy(-s, s, y), xy(-s, s, y + 6), xy(s, s, y + 6), xy(s, -s, y + 6)])
                c.fill(side, with: gradient([Color(0x0076B4), Color(0x013876), Color(0x6114AC)]))
                c.stroke(side, with: gradient([cyan, blue, violet]), lineWidth: 0.8)
                c.fill(top, with: gradient([Color(0x1989D8), Color(0x102B73), Color(0x611CB2)]))
                for j in -5...5 {
                    let k = Double(j) * 4.5
                    var wire = Path()
                    wire.move(to: xy(k, -s, y))
                    wire.addLine(to: xy(k, s, y))
                    wire.move(to: xy(-s, k, y))
                    wire.addLine(to: xy(s, k, y))
                    c.stroke(wire, with: .color(cyan.opacity(0.23)), lineWidth: 0.6)
                }
                c.stroke(top, with: edge, lineWidth: index == 3 ? 1.6 : 1)
            }
            c.stroke(diamond(22, -16), with: edge, lineWidth: 0.7)
            c.fill(diamond(15, -16), with: gradient([cyan, .white, violet]))
            c.fill(diamond(13, -16), with: gradient([blue, Color(0x153688), blue]))
            c.stroke(diamond(8, -16), with: .color(cyan), lineWidth: 1.1)
            c.fill(diamond(3, -16), with: .color(.white))
            for (x,y) in [(-52,-26),(-22,-42),(11,49),(37,-41),(73,-32),(-70,28)] {
                let v = CGPoint(x: x, y: y)
                c.fill(Path(ellipseIn: .init(x: v.x-5, y:v.y-5, width:10, height:10)),
                       with: .radialGradient(.init(colors: [.white, cyan.opacity(0.45), cyan.opacity(0)]),
                                             center: v, startRadius: 0, endRadius: 5))
            }
        }
        .accessibilityHidden(true)
    }
}
