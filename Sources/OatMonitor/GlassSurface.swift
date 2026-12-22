import SwiftUI

/// Render the desktop material once per window. Cards and frequently changing
/// values sit above this layer and never need separate backdrop filters.
struct GlassSurface: View {
    var cornerRadius: CGFloat = 16
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let wash = LinearGradient(
            colors: [Palette.canvas.opacity(scheme == .dark ? 0.38 : 0.34),
                     Color(0xFFE6D1, 0x122D58).opacity(0.24),
                     Palette.canvas.opacity(0.24)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        Group {
            if reduceTransparency || contrast == .increased {
                shape.fill(Palette.canvas)
            } else if #available(macOS 26, *) {
                shape.fill(wash).glassEffect(.regular, in: shape)
            } else {
                WindowMaterial().clipShape(shape).overlay(shape.fill(wash))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .popover
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct CardBackground: View {
    let tint: Color
    let selected: Bool
    let hovered: Bool
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        let solid = reduceTransparency || contrast == .increased
        let edge = Color.white.opacity(dark ? (hovered ? 0.30 : 0.22) : (hovered ? 0.94 : 0.84))
        let outline = contrast == .increased ? Palette.muted : Palette.border
        let fillOpacity: Double = solid ? 1 : (dark ? (hovered ? 0.54 : 0.47) : (hovered ? 0.64 : 0.56))
        let shadowColor = dark
            ? (selected ? tint.opacity(0.22) : Color.black.opacity(hovered ? 0.26 : 0.16))
            : (selected ? tint.opacity(0.16) : Color(0x5A3422).opacity(hovered ? 0.085 : 0.055))
        shape
            .fill(Palette.paper.opacity(fillOpacity))
            .overlay(shape.fill(LinearGradient(
                colors: [.white.opacity(dark ? (hovered ? 0.08 : 0.058) : (hovered ? 0.34 : 0.28)),
                         tint.opacity(selected ? (dark ? 0.16 : 0.13) : (hovered ? 0.095 : 0.065))],
                startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay {
                if !solid {
                    shape.strokeBorder(LinearGradient(
                        colors: [.white.opacity(dark ? 0.16 : 0.72), .clear],
                        startPoint: .top, endPoint: .center), lineWidth: 1)
                }
            }
            .overlay {
                if selected {
                    shape.strokeBorder(LinearGradient(
                        colors: [tint.opacity(dark ? 0.92 : 0.88),
                                 tint.opacity(dark ? 0.46 : 0.44),
                                 tint.opacity(dark ? 0.80 : 0.72)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.4)
                } else {
                    shape.strokeBorder(LinearGradient(
                        colors: [solid ? outline : edge, outline, solid ? outline : edge.opacity(0.55)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                }
            }
            .shadow(color: solid ? .clear : shadowColor,
                    radius: selected ? (dark ? 7 : 8) : (hovered ? 7 : 5),
                    y: selected ? (dark ? 1 : 2.5) : 2)
            .animation(reduceMotion ? nil : Motion.micro, value: selected)
            .animation(reduceMotion ? nil : Motion.micro, value: hovered)
            .allowsHitTesting(false)
    }
}

extension View {
    func panel(tint: Color = .clear, selected: Bool = false, hovered: Bool = false, radius: CGFloat = 22) -> some View {
        background { CardBackground(tint: tint, selected: selected, hovered: hovered, radius: radius) }
    }
}
