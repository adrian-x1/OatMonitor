import AppKit

/// Only integer changes invalidate the menu image. Template ink follows the
/// system menu bar even when the monitor uses the opposite appearance.
struct StatusBadge: Equatable {
    let used: Int?
    let pressure: Pressure
    let cpu: String
    let gpu: String
    let paused: Bool
    let compact: Bool

    init(system: SystemReading?, temperatures: Temperatures, paused: Bool, compact: Bool) {
        used = system?.memory.map { Int(($0.fraction * 100).rounded()) }
        pressure = system?.pressure ?? .unknown
        cpu = Temperatures.label(temperatures.cpu, compact: true)
        gpu = Temperatures.label(temperatures.gpu, compact: true)
        self.paused = paused
        self.compact = compact
    }

    var description: String {
        if paused { return "糯米监视器 · 已暂停" }
        return "糯米监视器 · 内存 \(memoryText) · 压力\(pressure.caption) · CPU \(cpu) · GPU \(gpu)"
    }

    private var memoryText: String { used.map { "\($0)%" } ?? "—" }

    @MainActor func image() -> NSImage {
        let width: CGFloat = compact ? 47 : 105
        let result = NSImage(size: .init(width: width, height: 21), flipped: false) { _ in
            func draw(_ value: String, at x: CGFloat, center y: CGFloat,
                      size: CGFloat, weight: NSFont.Weight, right: Bool = false) {
                let text = value as NSString
                let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.black, .font: font]
                let bounds = text.size(withAttributes: attrs)
                text.draw(at: .init(x: right ? x - bounds.width : x, y: y - bounds.height / 2),
                          withAttributes: attrs)
            }
            if paused {
                draw("已暂停", at: width / 2 - 18, center: 10.5, size: 12, weight: .medium)
                return true
            }
            if !compact {
                let center = NSPoint(x: 9, y: 10.5)
                let track = NSBezierPath(ovalIn: .init(x: 2, y: 3.5, width: 14, height: 14))
                track.lineWidth = 2.3
                NSColor.black.withAlphaComponent(0.27).setStroke()
                track.stroke()
                if let used, used > 0 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: 7, startAngle: 90,
                                  endAngle: 90 - CGFloat(used) * 3.6, clockwise: true)
                    arc.lineCapStyle = .round
                    arc.lineWidth = 2.3
                    NSColor.black.setStroke()
                    arc.stroke()
                }
                if pressure != .normal {
                    draw(pressure == .unknown ? "?" : "!", at: 7.2, center: 10.5, size: 9, weight: .black)
                }
                draw(memoryText, at: 20, center: 10.5, size: 12, weight: .semibold)
                NSColor.black.withAlphaComponent(0.32).setFill()
                NSBezierPath(rect: NSRect(x: 54, y: 3, width: 1, height: 15)).fill()
            }
            for (name, value, y) in [("CPU", cpu, 15.5), ("GPU", gpu, 5.5)] {
                draw(name, at: width - 46, center: y, size: 8.5, weight: .bold)
                draw(value, at: width - 1, center: y, size: 10, weight: .semibold, right: true)
            }
            return true
        }
        result.isTemplate = true
        return result
    }
}
