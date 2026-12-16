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
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        let solid = reduceTransparency || contrast == .increased
        let edge = Color.white.opacity(dark ? 0.22 : 0.82)
        let outline = contrast == .increased ? Palette.muted : Palette.border
        shape
            .fill(Palette.paper.opacity(solid ? 1 : (dark ? 0.45 : 0.50)))
            .overlay(shape.fill(LinearGradient(
                colors: [.white.opacity(dark ? 0.054 : 0.26), tint.opacity(selected ? 0.14 : 0.075)],
                startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay {
                if selected {
                    shape.strokeBorder(tint, lineWidth: 1.5)
                } else {
                    shape.strokeBorder(LinearGradient(
                        colors: [solid ? outline : edge, outline, solid ? outline : edge.opacity(0.55)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                }
            }
            .allowsHitTesting(false)
    }
}

extension View {
    func panel(tint: Color = .clear, selected: Bool = false, radius: CGFloat = 22) -> some View {
        background { CardBackground(tint: tint, selected: selected, radius: radius) }
    }
}
