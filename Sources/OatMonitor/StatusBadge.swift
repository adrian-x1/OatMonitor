import AppKit

/// Template ink follows the system menu bar. Rounding before comparison
/// avoids redrawing when only the cooler zone or fractional readings change.
struct StatusBadge: Equatable {
    let used: Int?
    let pressure: Pressure
    let temperature: String
    let paused: Bool
    let compact: Bool

    init(system: SystemReading?, temperatures: Temperatures, paused: Bool, compact: Bool) {
        used = system?.memory.map { Int(($0.fraction * 100).rounded()) }
        pressure = system?.pressure ?? .unknown
        let hotter = [temperatures.cpu, temperatures.gpu].compactMap { $0 }.filter(\.isFinite).max()
        temperature = hotter.map { String(format: "%.0f°C", $0) } ?? "—"
        self.paused = paused
        self.compact = compact
    }

    var description: String {
        if paused { return "糯米监视器 · 已暂停" }
        return "糯米监视器 · 内存 \(memoryText) · 压力\(pressure.caption) · 温度 \(temperature)"
    }

    private var memoryText: String { used.map { "\($0)%" } ?? "—" }

    @MainActor func image() -> NSImage {
        // Keep both widths stable through temperature and memory changes.
        let width: CGFloat = compact ? 48 : 105
        let result = NSImage(size: .init(width: width, height: 21), flipped: false) { _ in
            func draw(_ value: String, center: CGFloat, size: CGFloat = 12.5, weight: NSFont.Weight = .semibold) {
                let text = value as NSString
                let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.black, .font: font]
                let bounds = text.size(withAttributes: attrs)
                text.draw(at: .init(x: (center - bounds.width / 2).rounded(), y: (21 - bounds.height) / 2),
                          withAttributes: attrs)
            }
            if paused {
                draw("已暂停", center: width / 2, size: 12, weight: .medium)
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
                    draw(pressure == .unknown ? "?" : "!", center: center.x, size: 9, weight: .black)
                }
                draw(memoryText, center: 35, size: used == 100 ? 11 : 12.5)
                NSColor.black.withAlphaComponent(0.27).setFill()
                NSBezierPath(rect: NSRect(x: 55, y: 4, width: 1, height: 13)).fill()
            }
            let x = width - 42
            let outline = NSBezierPath()
            outline.appendArc(withCenter: .init(x: x, y: 16), radius: 2, startAngle: 0, endAngle: 180)
            outline.appendArc(withCenter: .init(x: x, y: 6.5), radius: 3.5,
                              startAngle: 125, endAngle: 55)
            outline.close()
            outline.lineWidth = 1.5
            NSColor.black.setStroke()
            outline.stroke()
            NSColor.black.setFill()
            NSBezierPath(ovalIn: .init(x: x - 1.7, y: 4.8, width: 3.4, height: 3.4)).fill()
            NSBezierPath(roundedRect: .init(x: x - 0.7, y: 6, width: 1.4, height: 7),
                         xRadius: 0.7, yRadius: 0.7).fill()
            draw(temperature, center: width - 17, size: temperature.count >= 5 ? 11 : 12.5)
            return true
        }
        result.isTemplate = true
        return result
    }
}
