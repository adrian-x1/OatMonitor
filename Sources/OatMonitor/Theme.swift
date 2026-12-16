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

enum Palette {
    static let canvas = Color(0xFBF5EA, 0x070F20)
    static let paper = Color(0xFFFDFA, 0x101D33)
    static let ink = Color(0x513A32, 0xEDF6FF)
    static let muted = Color(0x856B5C, 0x9BB2CF)
    static let border = Color(0xEDDFCF, 0x243A59)
    static let rail = Color(0xF3EDE5, 0x203452)
    static let rose = Color(0xE77490, 0x3FE7FB)
    static let cherry = Color(0xA4425D, 0x71F6FF)
    static let mint = Color(0x407658, 0x62F9B8)
    static let green = Color(0x78B792, 0x3BF2B3)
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

extension View {
    func panel(_ color: Color = Palette.paper, border: Color = Palette.border, radius: CGFloat = 22) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(color)
                .shadow(color: Color(0xAB6938).opacity(0.045), radius: 5, y: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border, lineWidth: 1))
    }
}

enum Art {
    static let bunny: NSImage = {
        if let url = Bundle.main.url(forResource: "Bunny", withExtension: "png"), let image = NSImage(contentsOf: url) {
            return image
        }
        let local = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Artwork/Bunny.png")
        return NSImage(contentsOf: local) ?? NSImage(systemSymbolName: "hare.fill", accessibilityDescription: nil)!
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

struct IconButton: View {
    let symbol: String
    let label: String
    var selected = false
    var size: CGFloat = 15
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.soft(size, .semibold))
                .foregroundStyle(selected ? Palette.cherry : Palette.muted)
                .frame(width: 30, height: 30)
                .background(selected ? Color(0xFFE0E4, 0x113E59) : (hover ? Color(0xF0E4D5, 0x1A304E) : .clear), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct CapsuleAction: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.soft(13, .semibold))
            .foregroundStyle(primary ? Color(0x75344A, 0x031B37) : Palette.ink)
            .padding(.horizontal, 16)
            .frame(height: 35)
            .background(primary ? Color(0xFFC9D3, 0x53E5FF) : Color(0xF4EBDD, 0x203450), in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}
