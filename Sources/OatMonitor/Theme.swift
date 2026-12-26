import AppKit
import SwiftUI

extension Color {
    init(_ cream: UInt32, _ midnight: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? midnight : cream
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }

    init(_ hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255, opacity: 1)
    }
}

enum Motion {
    static let spring = Animation.spring(duration: 0.28, bounce: 0.16)
    static let snappy = Animation.snappy(duration: 0.22)
    static let micro = Animation.easeOut(duration: 0.16)
    static let bar = Animation.easeOut(duration: 0.34)
}

enum Haptics {
    @MainActor static func align() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    @MainActor static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
}

enum Palette {
    static let canvas = Color(0xFBF5EA, 0x070F20)
    static let paper = Color(0xFFFDFA, 0x101D33)
    static let ink = Color(0x442F2A, 0xF2F8FF)
    static let muted = Color(0x674D42, 0xC0D4EE)
    static let border = Color(0x8C5E44, 0xBEDBFF).opacity(0.19)
    static let rail = Color(0x78442D, 0xABCCFF).opacity(0.14)
    static let rose = Color(0xDB587B, 0x3FE7FB)
    static let cherry = Color(0x932B49, 0x71F6FF)
    static let mint = Color(0x407658, 0x62F9B8)
    static let green = Color(0x78B792, 0x3BF2B3)
    static let warm = Color(0xC96F1C, 0xFFBE64)
    static let powerInput = Color(0x536F8E, 0xBCD2EB)
    static let powerDisplay = Color(0x6E5ED8, 0x8B7CFF)
    static let powerTotal = Color(0x2F7CF6, 0x3FE7FB)
    static let hot = Color(0xC83354, 0xFF6F87)
    static let memoryApp = Color(0xF37C70, 0x3FE7FB)
    static let memoryWired = Color(0xE05688, 0x5293FF)
    static let memoryCompressed = Color(0xA785D4, 0xB380FF)
    static let memoryGradient = LinearGradient(
        colors: [Color(0xF88C6B, 0x4286FF), Color(0xE95786, 0x3DEBFE)],
        startPoint: .leading, endPoint: .trailing)
}

extension Resource {
    var color: Color {
        switch self {
        case .memory: Palette.rose
        case .cpu: Color(0xE8954C, 0x5B9BFF)
        case .gpu: Color(0x9985D2, 0xC088FF)
        }
    }
    var symbol: String {
        switch self {
        case .memory: "memorychip.fill"
        case .cpu: "cpu.fill"
        case .gpu: "square.3.layers.3d"
        }
    }
}

extension Pressure {
    var ink: Color {
        switch self {
        case .normal: Palette.mint
        case .warning: Color(0x8D5219, 0xFFDA77)
        case .critical: Color(0xA02A43, 0xFFA8B4)
        case .unknown: Palette.muted
        }
    }
    var light: Color {
        switch self {
        case .normal: Color(0xE4F1DF, 0x123D41)
        case .warning: Color(0xFFE5AD, 0x523E20)
        case .critical: Color(0xFFCED4, 0x5A263D)
        case .unknown: Palette.rail
        }
    }
}

extension Font {
    static func soft(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

enum Art {
    static let bunny: NSImage = {
        if let url = Bundle.main.url(forResource: "Bunny", withExtension: "png"), let image = NSImage(contentsOf: url) {
            return image
        }
        let local = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Artwork/Bunny.png")
        return NSImage(contentsOf: local) ?? NSImage(systemSymbolName: "hare.fill", accessibilityDescription: nil) ?? NSImage()
    }()

    @MainActor static let icons = NSCache<NSString, NSImage>()
    @MainActor static func icon(_ url: URL) -> NSImage {
        let key = url.path as NSString
        if let cached = icons.object(forKey: key) { return cached }
        icons.countLimit = 20
        let source = NSWorkspace.shared.icon(forFile: url.path)
        let rect = NSRect(x: 0, y: 0, width: 72, height: 72)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                          isPlanar: false, colorSpaceName: .deviceRGB,
                                          bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return source }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        let icon = NSImage(size: rect.size)
        icon.addRepresentation(rep)
        icons.setObject(icon, forKey: key)
        return icon
    }
}

struct AppIcon: View {
    var app: AppReading?
    var size: CGFloat = 32
    var body: some View {
        Group {
            if let url = app?.bundleURL {
                Image(nsImage: Art.icon(url)).resizable().interpolation(.high)
            } else {
                let window = app?.name == "WindowServer"
                Image(systemName: app == nil ? "square.grid.2x2.fill" : (window ? "macwindow.on.rectangle" : "terminal.fill"))
                    .font(.soft(size * 0.48, .bold))
                    .foregroundStyle(window ? Color(0x627A9C, 0x98CEF7) : Palette.muted)
                    .frame(width: size * 0.86, height: size * 0.86)
                    .background(window ? Color(0xE1EBF6, 0x173663) : Palette.rail, in: RoundedRectangle(cornerRadius: size * 0.25))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, scale: scale)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let scale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? scale : 1)
                .animation(reduceMotion ? nil : Motion.micro, value: configuration.isPressed)
        }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var selected = false
    var badge: Color? = nil
    var size: CGFloat = 15
    let action: () -> Void
    @State private var hover = false
    @State private var taps = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dark: Bool { scheme == .dark }
    private var solid: Bool { reduceTransparency || contrast == .increased }

    private var fill: Color {
        if selected {
            return solid ? Color(0xFFE0E4, 0x113E59)
                         : Palette.rose.opacity(dark ? (hover ? 0.28 : 0.20) : (hover ? 0.22 : 0.16))
        }
        if solid { return Color(0xF0E4D5, 0x1A304E) }
        return dark ? Color.white.opacity(0.14) : Color(0x8C5E44).opacity(0.12)
    }

    private var stroke: Color {
        if solid { return .clear }
        if selected {
            return Palette.rose.opacity(dark ? (hover ? 0.44 : 0.30) : (hover ? 0.34 : 0.24))
        }
        return dark ? Color.white.opacity(0.16) : Color.white.opacity(0.45)
    }

    var body: some View {
        let active = selected || hover
        let hoverAnimation: Animation? = reduceMotion ? nil : (hover ? nil : .easeOut(duration: 0.10))
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: symbol)
                .font(.soft(size, .semibold))
                .foregroundStyle(selected ? Palette.cherry : (hover ? Palette.ink : Palette.muted))
                .symbolEffect(.bounce, value: reduceMotion ? 0 : taps)
                .frame(width: 30, height: 30)
                .background {
                    Circle()
                        .fill(fill)
                        .overlay { Circle().strokeBorder(stroke, lineWidth: selected ? 0.75 : 0.6) }
                        .opacity(active ? 1 : 0)
                }
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Circle()
                            .fill(badge)
                            .frame(width: 6, height: 6)
                            .overlay { Circle().stroke(Palette.paper, lineWidth: 1) }
                            .offset(x: -3, y: 3)
                    }
                }
                .contentShape(Circle())
                .animation(hoverAnimation, value: hover)
                .animation(reduceMotion ? nil : Motion.micro, value: selected)
        }
        .buttonStyle(PressScaleStyle(scale: 0.91))
        .contentShape(Circle())
        .onHover { hover = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct CapsuleAction: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, primary: primary)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let primary: Bool
        @State private var hover = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let base = primary ? Color(0xFFC9D3, 0x53E5FF) : Color(0xF4EBDD, 0x203450)
            configuration.label
                .font(.soft(13, .semibold))
                .foregroundStyle(primary ? Color(0x75344A, 0x031B37) : Palette.ink)
                .padding(.horizontal, 16)
                .frame(height: 35)
                .background(base.opacity(hover ? 0.90 : 1), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(primary ? Color.white.opacity(0.32) : Palette.border, lineWidth: 1)
                }
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .opacity(configuration.isPressed ? 0.82 : 1)
                .animation(reduceMotion ? nil : Motion.micro, value: configuration.isPressed)
                .animation(reduceMotion ? nil : Motion.micro, value: hover)
                .onHover { hover = $0 }
        }
    }
}
