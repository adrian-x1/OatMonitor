import AppKit

/// Menu bar display options. Temperature is always visible; memory percentage,
/// active fan RPM and whole-system watts can each be toggled independently.
struct StatusBarPreferences: Equatable {
    static let showMemoryKey = "statusShowMemory"
    static let showFanRPMKey = "statusShowFanRPM"
    static let showPowerWattsKey = "statusShowPowerWatts"
    static let legacyCompactKey = "compactStatus"

    var showMemory: Bool
    var showFanRPM: Bool
    var showPowerWatts = false

    static func load(from defaults: UserDefaults = .standard) -> StatusBarPreferences {
        let showMemory: Bool
        if defaults.object(forKey: showMemoryKey) != nil {
            showMemory = defaults.bool(forKey: showMemoryKey)
        } else {
            showMemory = !defaults.bool(forKey: legacyCompactKey)
        }
        let showFanRPM: Bool
        if defaults.object(forKey: showFanRPMKey) != nil {
            showFanRPM = defaults.bool(forKey: showFanRPMKey)
        } else {
            showFanRPM = true
        }
        return StatusBarPreferences(showMemory: showMemory, showFanRPM: showFanRPM,
                                    showPowerWatts: defaults.bool(forKey: showPowerWattsKey))
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(showMemory, forKey: Self.showMemoryKey)
        defaults.set(showFanRPM, forKey: Self.showFanRPMKey)
        defaults.set(showPowerWatts, forKey: Self.showPowerWattsKey)
        defaults.set(!showMemory, forKey: Self.legacyCompactKey)
    }
}

/// Template ink follows the system menu bar. Rounding memory and temperature
/// before comparison avoids redrawing on fractional changes, while active fan
/// RPM is displayed exactly to the single digit.
struct StatusBadge: Equatable {
    let used: Int?
    let pressure: Pressure
    let temperature: String
    let temperatureValue: Double?
    let paused: Bool
    let showMemory: Bool
    let fanRPM: Int?
    let fanOverride: String?
    static let powerWidth: CGFloat = 60
    let showPowerWatts: Bool
    let powerWatts: Int?

    init(system: SystemReading?,
         temperatures: Temperatures,
         paused: Bool,
         showMemory: Bool = true,
         fanRPM: Int? = nil,
         fanOverride: String? = nil,
         showPowerWatts: Bool = false,
         powerWatts: Double? = nil) {
        used = system?.memory.map { Int(($0.fraction * 100).rounded()) }
        pressure = system?.pressure ?? .unknown
        let hotter = [temperatures.cpu, temperatures.gpu].compactMap { $0 }.filter(\.isFinite).max()
        temperatureValue = hotter
        temperature = hotter.map { String(format: "%.0f°C", $0) } ?? "—"
        self.paused = paused
        self.showMemory = showMemory
        self.fanRPM = (fanRPM ?? 0) > 0 ? fanRPM : nil
        self.fanOverride = fanOverride
        self.showPowerWatts = showPowerWatts
        if showPowerWatts, !paused, let powerWatts, powerWatts > 0, powerWatts <= 1000 {
            self.powerWatts = Int(powerWatts.rounded())
        } else {
            self.powerWatts = nil
        }
    }

    static func == (lhs: StatusBadge, rhs: StatusBadge) -> Bool {
        lhs.used == rhs.used
            && lhs.pressure == rhs.pressure
            && lhs.temperature == rhs.temperature
            && lhs.paused == rhs.paused
            && lhs.showMemory == rhs.showMemory
            && lhs.fanRPM == rhs.fanRPM
            && lhs.fanOverride == rhs.fanOverride
            && lhs.showPowerWatts == rhs.showPowerWatts
            && lhs.powerWatts == rhs.powerWatts
    }

    var width: CGFloat {
        if paused { return 48 }
        let memWidth: CGFloat = showMemory ? 58 : 0
        let tempWidth: CGFloat = 48
        let fanWidth: CGFloat = fanRPM != nil ? 56 : 0
        return memWidth + tempWidth + fanWidth + (showPowerWatts ? Self.powerWidth : 0)
    }

    init(system: SystemReading?, temperatures: Temperatures, paused: Bool, compact: Bool, fanOverride: String? = nil) {
        self.init(system: system, temperatures: temperatures, paused: paused,
                  showMemory: !compact, fanRPM: nil, fanOverride: fanOverride)
    }

    var description: String {
        if paused { return "糯米监视器 · 已暂停" }
        var parts = ["糯米监视器"]
        if showMemory {
            parts.append("内存 \(memoryText)")
            parts.append("压力\(pressure.caption)")
        }
        parts.append("温度 \(temperature)")
        if showPowerWatts {
            parts.append("整机功耗 " + (powerWatts.map { "\($0) W" } ?? "—"))
        }
        if let fanOverride, let fanRPM {
            parts.append("风扇\(fanOverride) · \(fanRPM) RPM")
        } else if let fanOverride {
            parts.append("风扇\(fanOverride)")
        } else if let fanRPM {
            parts.append("风扇 \(fanRPM) RPM")
        }
        return parts.joined(separator: " · ")
    }

    private var memoryText: String { used.map { "\($0)%" } ?? "—" }

    @MainActor func image() -> NSImage {
        let width = self.width

        let result = NSImage(size: .init(width: width, height: 21), flipped: false) { _ in
            func draw(_ value: String, center: CGFloat, size: CGFloat = 12.5, weight: NSFont.Weight = .semibold) {
                let text = value as NSString
                let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.black, .font: font]
                let bounds = text.size(withAttributes: attrs)
                text.draw(at: .init(x: (center - bounds.width / 2).rounded(), y: (21 - bounds.height) / 2),
                          withAttributes: attrs)
            }
            func drawDivider(at x: CGFloat) {
                NSColor.black.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: 4.5, width: 1, height: 12), xRadius: 0.5, yRadius: 0.5).fill()
            }

            if paused {
                draw("已暂停", center: width / 2, size: 12, weight: .medium)
                return true
            }

            var cursor: CGFloat = 0

            if showMemory {
                let center = NSPoint(x: 9, y: 10.5)
                let track = NSBezierPath(ovalIn: .init(x: 2.2, y: 3.7, width: 13.6, height: 13.6))
                track.lineWidth = 2.1
                NSColor.black.withAlphaComponent(0.24).setStroke()
                track.stroke()
                if let used, used > 0 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: 6.8, startAngle: 90,
                                  endAngle: 90 - CGFloat(used) * 3.6, clockwise: true)
                    arc.lineCapStyle = .round
                    arc.lineWidth = 2.1
                    NSColor.black.setStroke()
                    arc.stroke()
                }
                if pressure != .normal {
                    draw(pressure == .unknown ? "?" : "!", center: center.x, size: 8.5, weight: .black)
                }
                draw(memoryText, center: 35, size: used == 100 ? 11 : 12.5)
                drawDivider(at: 55.5)
                cursor = 58
            }

            // Temperature segment (always visible)
            let thermX = cursor + 6
            if let symbol = NSImage(systemSymbolName: "thermometer.medium", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) {
                let size = symbol.size
                symbol.draw(in: NSRect(x: (thermX - size.width / 2).rounded(),
                                       y: ((21 - size.height) / 2).rounded(),
                                       width: size.width, height: size.height),
                            from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                let outline = NSBezierPath()
                outline.appendArc(withCenter: .init(x: thermX, y: 16), radius: 2, startAngle: 0, endAngle: 180)
                outline.appendArc(withCenter: .init(x: thermX, y: 6.5), radius: 3.5, startAngle: 125, endAngle: 55)
                outline.close()
                outline.lineWidth = 1.4
                NSColor.black.setStroke()
                outline.stroke()
                NSColor.black.setFill()
                NSBezierPath(ovalIn: .init(x: thermX - 1.6, y: 4.9, width: 3.2, height: 3.2)).fill()
                NSBezierPath(roundedRect: .init(x: thermX - 0.65, y: 6, width: 1.3, height: 7),
                             xRadius: 0.65, yRadius: 0.65).fill()
            }
            draw(temperature, center: cursor + 31, size: temperature.count >= 5 ? 11 : 12.5)
            cursor += 48

            if showPowerWatts {
                drawDivider(at: cursor + 0.5)
                if let bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold)) {
                    let size = bolt.size
                    bolt.draw(in: NSRect(x: cursor + 10 - size.width / 2, y: (21 - size.height) / 2,
                                         width: size.width, height: size.height))
                }
                draw(powerWatts.map { "\($0)W" } ?? "—", center: cursor + 37, size: (powerWatts ?? 0) >= 1000 ? 11 : 12.5)
                cursor += Self.powerWidth
            }

            // Dynamic fan RPM segment (pops out only when spinning and enabled)
            if let fanRPM {
                drawDivider(at: cursor + 0.5)
                cursor += 2
                let fanX = cursor + 9
                if let symbol = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold)) {
                    let size = symbol.size
                    symbol.draw(in: NSRect(x: (fanX - size.width / 2).rounded(),
                                           y: ((21 - size.height) / 2).rounded(),
                                           width: size.width, height: size.height),
                                from: .zero, operation: .sourceOver, fraction: 1)
                }
                let rpmText = String(fanRPM)
                draw(rpmText, center: cursor + 34, size: rpmText.count >= 4 ? 11.5 : 12.5)
            }

            if fanOverride != nil {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: width - 4.5, y: 15.5, width: 3.2, height: 3.2)).fill()
            }
            return true
        }
        result.isTemplate = true
        return result
    }
}
