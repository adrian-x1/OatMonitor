import AppKit
import QuartzCore

/// Pure stepper that maps an active fan RPM reading to a single finite rotation
/// delta. Driven only by actual 1-second sensor updates rather than a 60fps
/// continuous loop so WindowServer stays idle between readings.
struct FanSpinStepper: Equatable {
    static let defaultMaxRPM = 6000
    static let minRatio = 0.25
    static let maxRatio = 1.0
    static let minStepDegrees = 45.0
    static let maxStepDegrees = 150.0

    static func stepAngle(for rpm: Int?, maxRPM: Int?) -> Double {
        guard let rpm, rpm > 0 else { return 0 }
        let effectiveMax = Double(maxRPM.flatMap { $0 > 0 ? $0 : nil } ?? defaultMaxRPM)
        let ratio = min(maxRatio, max(minRatio, Double(rpm) / effectiveMax))
        let normalized = (ratio - minRatio) / (maxRatio - minRatio)
        return minStepDegrees + normalized * (maxStepDegrees - minStepDegrees)
    }
}

/// Pure layout math for a vertical 0–9 digit strip rendered top-to-bottom (`0` at top, `9` at bottom)
/// inside a standard non-flipped AppKit `CALayer` (`+y` points upward).
struct DigitStripLayout {
    static func digits(of value: Int) -> [Int] {
        let clamped = max(0, value)
        if clamped == 0 { return [0] }
        var result: [Int] = []
        var n = clamped
        while n > 0 {
            result.append(n % 10)
            n /= 10
        }
        return result.reversed()
    }

    /// Target `position.y` for a strip layer (`bounds.height == 10 * slotHeight`, `anchorPoint.y == 0.5`)
    /// so that `digit` (`0...9`) aligns with the center of a viewport of height `slotHeight`.
    /// Increasing digits move `position.y` upward (odometer roll-up).
    static func stripPositionY(for digit: Int, slotHeight: CGFloat) -> CGFloat {
        let d = min(9, max(0, digit))
        return slotHeight * (CGFloat(d) - 4.0)
    }
}

/// Pure transition planner for per-digit spring rolling. Compares digits from the
/// least-significant (rightmost) place so unchanged high-order digits remain still.
struct RollingDigitsPlan: Equatable {
    struct SlotUpdate: Equatable {
        let fromDigit: Int?
        let digit: Int
        let shouldAnimate: Bool
    }

    let slots: [SlotUpdate]

    static func plan(from oldDigits: [Int]?, to newDigits: [Int], animated: Bool) -> RollingDigitsPlan {
        guard animated, let oldDigits else {
            return RollingDigitsPlan(slots: newDigits.map { SlotUpdate(fromDigit: nil, digit: $0, shouldAnimate: false) })
        }
        let newCount = newDigits.count
        let oldCount = oldDigits.count
        var updates: [SlotUpdate] = []
        updates.reserveCapacity(newCount)
        for index in 0..<newCount {
            let fromRight = newCount - 1 - index
            let oldIndex = oldCount - 1 - fromRight
            if oldIndex >= 0 {
                let previous = oldDigits[oldIndex]
                updates.append(SlotUpdate(fromDigit: previous, digit: newDigits[index], shouldAnimate: previous != newDigits[index]))
            } else {
                updates.append(SlotUpdate(fromDigit: nil, digit: newDigits[index], shouldAnimate: false))
            }
        }
        return RollingDigitsPlan(slots: updates)
    }
}

@MainActor
final class StatusBarModel {
    private(set) var badge: StatusBadge
    private(set) var fanSpinAngle: Double = 0

    init(badge: StatusBadge) {
        self.badge = badge
    }

    @discardableResult
    func update(badge: StatusBadge, maxFanRPM: Int? = nil) -> Double {
        let delta: Double
        if let rpm = badge.fanRPM, rpm > 0 {
            delta = FanSpinStepper.stepAngle(for: rpm, maxRPM: maxFanRPM)
            fanSpinAngle += delta
        } else {
            delta = 0
        }
        self.badge = badge
        return delta
    }
}

/// Pre-rasterized Retina texture atlas rendered strictly under an identity transform
/// (scale-only, zero rotation/skew) so CoreGraphics never accumulates per-frame
/// `CGGlyphBuilderLockBitmaps` entries during animations.
@MainActor
final class StatusBarGlyphAtlas {
    enum DigitStyle: CaseIterable, Hashable {
        case regular   // 12.5pt semibold monospaced
        case medium    // 11.5pt semibold monospaced (4-digit RPM)
        case compact   // 11.0pt semibold monospaced (100% / 100°C)

        var pointSize: CGFloat {
            switch self {
            case .regular: 12.5
            case .medium: 11.5
            case .compact: 11.0
            }
        }
    }

    struct AppearanceKey: Equatable {
        let scale: CGFloat
        let red: Int
        let green: Int
        let blue: Int
        let alpha: Int
    }

    struct StripTexture {
        let image: CGImage
        let digitWidth: CGFloat
        let slotHeight: CGFloat
    }

    struct SpriteTexture {
        let image: CGImage
        let size: CGSize
    }

    let key: AppearanceKey
    let scale: CGFloat
    let inkColor: CGColor
    let trackColor: CGColor
    let dividerColor: CGColor

    let strips: [DigitStyle: StripTexture]
    let percentSprites: [DigitStyle: SpriteTexture]
    let wattSprites: [DigitStyle: SpriteTexture]
    let celsiusSprites: [DigitStyle: SpriteTexture]
    let dashSprite: SpriteTexture
    let warningSprite: SpriteTexture
    let unknownSprite: SpriteTexture
    let thermometerSprite: SpriteTexture
    let boltSprite: SpriteTexture
    let fanSprite: SpriteTexture

    static func resolveAppearance(for appearance: NSAppearance, scale rawScale: CGFloat) -> (AppearanceKey, NSColor) {
        let scale = max(1, min(4, rawScale.isFinite && rawScale > 0 ? rawScale : 2))
        var resolved = NSColor.black
        appearance.performAsCurrentDrawingAppearance {
            resolved = NSColor.labelColor.usingColorSpace(.sRGB) ?? NSColor.black
        }
        let key = AppearanceKey(
            scale: scale,
            red: Int((resolved.redComponent * 255).rounded()),
            green: Int((resolved.greenComponent * 255).rounded()),
            blue: Int((resolved.blueComponent * 255).rounded()),
            alpha: Int((resolved.alphaComponent * 255).rounded())
        )
        return (key, resolved)
    }

    init(appearance: NSAppearance, scale rawScale: CGFloat) {
        let (key, ink) = Self.resolveAppearance(for: appearance, scale: rawScale)
        self.key = key
        self.scale = key.scale
        self.inkColor = ink.cgColor
        self.trackColor = ink.withAlphaComponent(0.24).cgColor
        self.dividerColor = ink.withAlphaComponent(0.22).cgColor

        var builtStrips: [DigitStyle: StripTexture] = [:]
        var builtPercent: [DigitStyle: SpriteTexture] = [:]
        var builtWatts: [DigitStyle: SpriteTexture] = [:]
        var builtCelsius: [DigitStyle: SpriteTexture] = [:]

        for style in DigitStyle.allCases {
            let font = NSFont.monospacedDigitSystemFont(ofSize: style.pointSize, weight: .semibold)
            builtStrips[style] = Self.renderDigitStrip(font: font, ink: ink, scale: key.scale)
            builtPercent[style] = Self.renderText("%", font: font, ink: ink, scale: key.scale)
            builtWatts[style] = Self.renderText("W", font: font, ink: ink, scale: key.scale)
            builtCelsius[style] = Self.renderText("°C", font: font, ink: ink, scale: key.scale)
        }
        self.strips = builtStrips
        self.percentSprites = builtPercent
        self.wattSprites = builtWatts
        self.celsiusSprites = builtCelsius

        let regularFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        let badgeFont = NSFont.systemFont(ofSize: 8.5, weight: .black)

        self.dashSprite = Self.renderText("—", font: regularFont, ink: ink, scale: key.scale)
        self.warningSprite = Self.renderText("!", font: badgeFont, ink: ink, scale: key.scale)
        self.unknownSprite = Self.renderText("?", font: badgeFont, ink: ink, scale: key.scale)
        self.thermometerSprite = Self.renderSymbol("thermometer.medium", pointSize: 13, weight: .medium, ink: ink, scale: key.scale)
        self.boltSprite = Self.renderSymbol("bolt.fill", pointSize: 11.5, weight: .semibold, ink: ink, scale: key.scale)
        self.fanSprite = Self.renderSymbol("fanblades.fill", pointSize: 11.5, weight: .semibold, ink: ink, scale: key.scale)
    }

    fileprivate static func makeBitmapContext(size: CGSize, scale: CGFloat) -> CGContext? {
        let width = max(1, Int(ceil(size.width * scale)))
        let height = max(1, Int(ceil(size.height * scale)))
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(false)
        ctx.setShouldSubpixelPositionFonts(true)
        return ctx
    }

    private static func emptyImage() -> CGImage {
        let ctx = makeBitmapContext(size: CGSize(width: 1, height: 1), scale: 1)!
        return ctx.makeImage()!
    }

    private static func renderDigitStrip(font: NSFont, ink: NSColor, scale: CGFloat) -> StripTexture {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        var maxW: CGFloat = 6
        var maxH: CGFloat = 12
        for d in 0...9 {
            let s = (String(d) as NSString).size(withAttributes: attrs)
            maxW = max(maxW, s.width)
            maxH = max(maxH, s.height)
        }
        let digitWidth = ceil(maxW)
        let slotHeight = ceil(maxH) + 2
        let totalSize = CGSize(width: digitWidth, height: slotHeight * 10)
        guard let ctx = makeBitmapContext(size: totalSize, scale: scale) else {
            return StripTexture(image: emptyImage(), digitWidth: digitWidth, slotHeight: slotHeight)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for d in 0...9 {
            let text = String(d) as NSString
            let s = text.size(withAttributes: attrs)
            let cellBottom = CGFloat(9 - d) * slotHeight
            let origin = CGPoint(
                x: ((digitWidth - s.width) / 2).rounded(),
                y: cellBottom + (slotHeight - s.height) / 2
            )
            text.draw(at: origin, withAttributes: attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
        return StripTexture(
            image: ctx.makeImage() ?? emptyImage(),
            digitWidth: digitWidth,
            slotHeight: slotHeight
        )
    }

    private static func renderText(_ value: String, font: NSFont, ink: NSColor, scale: CGFloat) -> SpriteTexture {
        let text = value as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        let raw = text.size(withAttributes: attrs)
        let size = CGSize(width: ceil(raw.width) + 2, height: ceil(raw.height) + 2)
        guard let ctx = makeBitmapContext(size: size, scale: scale) else {
            return SpriteTexture(image: emptyImage(), size: size)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        text.draw(at: CGPoint(x: ((size.width - raw.width) / 2).rounded(), y: (size.height - raw.height) / 2),
                  withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        return SpriteTexture(image: ctx.makeImage() ?? emptyImage(), size: size)
    }

    private static func renderSymbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, ink: NSColor, scale: CGFloat) -> SpriteTexture {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            return SpriteTexture(image: emptyImage(), size: CGSize(width: pointSize, height: pointSize))
        }
        let raw = symbol.size
        // Pad slightly so rotating fan blades never clip against texture bounds.
        let side = ceil(max(raw.width, raw.height)) + 2
        let size = CGSize(width: side, height: side)
        guard let ctx = makeBitmapContext(size: size, scale: scale) else {
            return SpriteTexture(image: emptyImage(), size: size)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let drawRect = NSRect(
            x: (size.width - raw.width) / 2,
            y: (size.height - raw.height) / 2,
            width: raw.width,
            height: raw.height
        )
        symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(ink.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        return SpriteTexture(image: ctx.makeImage() ?? emptyImage(), size: size)
    }
}

/// GPU-composited per-digit spring rolling counter backed by a pre-rasterized `0...9` strip.
/// Zero `CATextLayer` creation and zero CoreGraphics glyph rasterization during value updates.
@MainActor
final class RollingDigitsLayer: CALayer {
    enum Suffix {
        case none
        case percent
        case celsius
        case watts
    }

    private final class DigitSlot {
        let viewport = CALayer()
        let strip = CALayer()
        let fadeMask = CAGradientLayer()

        init() {
            viewport.masksToBounds = true
            viewport.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            strip.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            strip.contentsGravity = .resize

            fadeMask.colors = [
                CGColor(gray: 0, alpha: 0),
                CGColor(gray: 0, alpha: 1),
                CGColor(gray: 0, alpha: 1),
                CGColor(gray: 0, alpha: 0)
            ]
            fadeMask.locations = [0.0, 0.14, 0.86, 1.0]
            fadeMask.startPoint = CGPoint(x: 0.5, y: 0.0)
            fadeMask.endPoint = CGPoint(x: 0.5, y: 1.0)
            viewport.mask = fadeMask
            viewport.addSublayer(strip)
        }
    }

    private static let maxSlots = 5
    private let slots: [DigitSlot]
    private let suffixLayer = CALayer()
    private let dashLayer = CALayer()
    private var currentDigits: [Int]?
    private var currentStyle: StatusBarGlyphAtlas.DigitStyle = .regular
    private var currentSuffix: Suffix = .none

    override init() {
        self.slots = (0..<Self.maxSlots).map { _ in DigitSlot() }
        super.init()
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        for slot in slots {
            slot.viewport.isHidden = true
            addSublayer(slot.viewport)
        }
        suffixLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        suffixLayer.isHidden = true
        addSublayer(suffixLayer)

        dashLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        dashLayer.isHidden = true
        addSublayer(dashLayer)
    }

    override init(layer: Any) {
        self.slots = []
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    func applyAtlas(_ atlas: StatusBarGlyphAtlas) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        contentsScale = atlas.scale
        dashLayer.contents = atlas.dashSprite.image
        dashLayer.contentsScale = atlas.scale
        dashLayer.bounds = CGRect(origin: .zero, size: atlas.dashSprite.size)
        applyStyleAssets(atlas, style: currentStyle, suffix: currentSuffix)
        layoutSlots(for: currentDigits, atlas: atlas, style: currentStyle, suffix: currentSuffix)
    }

    func update(value: Int?,
                style: StatusBarGlyphAtlas.DigitStyle,
                suffix: Suffix,
                atlas: StatusBarGlyphAtlas,
                animated: Bool) {
        let styleChanged = (style != currentStyle) || (suffix != currentSuffix)
        currentStyle = style
        currentSuffix = suffix

        guard let value, value >= 0 else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for slot in slots {
                slot.strip.removeAllAnimations()
                slot.viewport.isHidden = true
            }
            suffixLayer.isHidden = true
            dashLayer.isHidden = false
            dashLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
            currentDigits = nil
            return
        }

        let newDigits = Array(DigitStripLayout.digits(of: value).suffix(Self.maxSlots))
        let previousDigits = currentDigits
        let sameCount = previousDigits?.count == newDigits.count
        let plan = RollingDigitsPlan.plan(from: styleChanged ? nil : previousDigits, to: newDigits, animated: animated)
        currentDigits = newDigits

        guard let stripTex = atlas.strips[style] else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dashLayer.isHidden = true
        applyStyleAssets(atlas, style: style, suffix: suffix)
        layoutSlots(for: newDigits, atlas: atlas, style: style, suffix: suffix, resetStrips: false)

        for (index, slotUpdate) in plan.slots.enumerated() {
            let slot = slots[index]
            let targetY = DigitStripLayout.stripPositionY(for: slotUpdate.digit, slotHeight: stripTex.slotHeight)
            let fromY: CGFloat
            if sameCount, let presentationY = slot.strip.presentation()?.position.y {
                fromY = presentationY
            } else if let fromDigit = slotUpdate.fromDigit {
                fromY = DigitStripLayout.stripPositionY(for: fromDigit, slotHeight: stripTex.slotHeight)
            } else {
                fromY = targetY
            }
            slot.strip.position = CGPoint(x: stripTex.digitWidth / 2, y: targetY)
            if slotUpdate.shouldAnimate, abs(fromY - targetY) > 0.1 {
                let spring = CASpringAnimation(keyPath: "position.y")
                spring.fromValue = fromY
                spring.toValue = targetY
                spring.mass = 1.0
                spring.stiffness = 280
                spring.damping = 19
                spring.duration = min(0.50, spring.settlingDuration)
                spring.isRemovedOnCompletion = true
                slot.strip.add(spring, forKey: "roll")
            } else {
                slot.strip.removeAnimation(forKey: "roll")
            }
        }
        CATransaction.commit()
    }

    private func applyStyleAssets(_ atlas: StatusBarGlyphAtlas,
                                  style: StatusBarGlyphAtlas.DigitStyle,
                                  suffix: Suffix) {
        guard let stripTex = atlas.strips[style] else { return }
        for slot in slots {
            slot.viewport.bounds = CGRect(x: 0, y: 0, width: stripTex.digitWidth, height: stripTex.slotHeight)
            slot.viewport.contentsScale = atlas.scale
            slot.fadeMask.frame = slot.viewport.bounds
            slot.strip.contents = stripTex.image
            slot.strip.contentsScale = atlas.scale
            slot.strip.bounds = CGRect(x: 0, y: 0, width: stripTex.digitWidth, height: stripTex.slotHeight * 10)
        }
        let sprite: StatusBarGlyphAtlas.SpriteTexture?
        switch suffix {
        case .none: sprite = nil
        case .percent: sprite = atlas.percentSprites[style]
        case .celsius: sprite = atlas.celsiusSprites[style]
        case .watts: sprite = atlas.wattSprites[style]
        }
        suffixLayer.contents = sprite?.image
        suffixLayer.contentsScale = atlas.scale
        suffixLayer.bounds = CGRect(origin: .zero, size: sprite?.size ?? .zero)
    }

    private func layoutSlots(for digits: [Int]?,
                             atlas: StatusBarGlyphAtlas,
                             style: StatusBarGlyphAtlas.DigitStyle,
                             suffix: Suffix,
                             resetStrips: Bool = true) {
        dashLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        guard let digits, let stripTex = atlas.strips[style] else { return }
        let suffixWidth: CGFloat = suffix == .none ? 0 : max(0, suffixLayer.bounds.width - 2)
        let digitsWidth = CGFloat(digits.count) * stripTex.digitWidth
        let totalWidth = digitsWidth + suffixWidth
        var cursorX = bounds.midX - totalWidth / 2
        let midY = bounds.midY

        for index in 0..<Self.maxSlots {
            let slot = slots[index]
            if index < digits.count {
                slot.viewport.isHidden = false
                slot.viewport.position = CGPoint(x: cursorX + stripTex.digitWidth / 2, y: midY)
                if resetStrips {
                    let targetY = DigitStripLayout.stripPositionY(for: digits[index], slotHeight: stripTex.slotHeight)
                    slot.strip.position = CGPoint(x: stripTex.digitWidth / 2, y: targetY)
                }
                cursorX += stripTex.digitWidth
            } else {
                slot.strip.removeAllAnimations()
                slot.viewport.isHidden = true
            }
        }
        if suffix != .none && suffixWidth > 0 {
            suffixLayer.isHidden = false
            suffixLayer.position = CGPoint(x: cursorX + suffixWidth / 2, y: midY)
        } else {
            suffixLayer.isHidden = true
        }
    }
}

/// Native AppKit `NSView` + `CALayer` menu bar renderer.
/// Leaves vibrancy and all mouse hit-testing (left click, right click, Command-drag,
/// overflow menu) to `NSStatusBarButton`, while running all rolling digit, ring, and
/// fan-blade animations strictly on the GPU with zero CoreGraphics glyph cache growth.
@MainActor
final class StatusBarContentView: NSView {
    override var allowsVibrancy: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var generation: UInt64 = 0
    private weak var statusButton: NSStatusBarButton?
    private let model: StatusBarModel
    private var atlas: StatusBarGlyphAtlas

    private let memoryContainer = CALayer()
    private let memoryTrackLayer = CAShapeLayer()
    private let memoryArcLayer = CAShapeLayer()
    private let memoryPressureLayer = CALayer()
    private let memoryDigits = RollingDigitsLayer()
    private let memoryDivider = CALayer()

    private let tempContainer = CALayer()
    private let thermometerLayer = CALayer()
    private let tempDigits = RollingDigitsLayer()

    private let powerContainer = CALayer()
    private let powerDivider = CALayer()
    private let boltLayer = CALayer()
    private let powerDigits = RollingDigitsLayer()
    private var lastShownPower = false
    private var lastWatts: Int?

    private let fanContainer = CALayer()
    private let fanDivider = CALayer()
    private let fanIconLayer = CALayer()
    private let fanDigits = RollingDigitsLayer()

    private let overrideDotLayer = CAShapeLayer()

    private var hasRenderedInitial = false
    private var lastShownMemory = false
    private var lastShownFan = false
    private var lastUsedPercent: Int?
    private var fanModelAngleRad: Double = 0

    init(model: StatusBarModel) {
        self.model = model
        let initialAppearance = NSApp?.effectiveAppearance ?? NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
        let initialScale = NSScreen.main?.backingScaleFactor ?? 2.0
        self.atlas = StatusBarGlyphAtlas(appearance: initialAppearance, scale: initialScale)
        super.init(frame: NSRect(x: 0, y: 0, width: model.badge.width, height: 21))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setupLayers()
        // An unattached view can inherit dark appearance before NSApp exists.
        let (key, _) = StatusBarGlyphAtlas.resolveAppearance(for: effectiveAppearance, scale: initialScale)
        if key != atlas.key { atlas = StatusBarGlyphAtlas(appearance: effectiveAppearance, scale: initialScale) }
        applyAtlasToLayers()
        applyBadge(model.badge, spinDeltaDegrees: 0, animated: false)
    }

    required init?(coder: NSCoder) { nil }

    var currentAtlasKey: StatusBarGlyphAtlas.AppearanceKey { atlas.key }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshAtlasIfNeeded()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAtlasIfNeeded()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshAtlasIfNeeded()
    }

    override func layout() {
        super.layout()
        layoutStaticGeometry(for: model.badge, animated: false)
    }

    func attach(to button: NSStatusBarButton) {
        statusButton = button
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        showTemplate(button)
    }

    private func showTemplate(_ button: NSStatusBarButton) {
        // Even hidden descendants receive appearance changes during replica
        // snapshots, which can rebuild the atlas and trigger another snapshot.
        isHidden = true
        if superview != nil { removeFromSuperview() }
        // Rasterize once per reading, not on each AppKit replica draw.
        let source = model.badge.image()
        guard let context = StatusBarGlyphAtlas.makeBitmapContext(size: source.size, scale: 2) else {
            button.image = source
            return
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        source.draw(at: .zero, from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let bitmap = context.makeImage() else {
            button.image = source
            return
        }
        let image = NSImage(cgImage: bitmap, size: source.size)
        image.isTemplate = true
        button.image = image
    }

    func update(badge: StatusBadge, maxFanRPM: Int? = nil, animated: Bool) {
        guard badge != model.badge else { return }
        generation &+= 1
        if animated, let statusButton {
            if superview !== statusButton {
                frame = statusButton.bounds
                autoresizingMask = [.width, .height]
                statusButton.addSubview(self)
            }
            refreshAtlasIfNeeded()
            statusButton.image = nil
            isHidden = false
        }
        let delta = model.update(badge: badge, maxFanRPM: maxFanRPM)
        applyBadge(badge, spinDeltaDegrees: delta, animated: animated)
        guard let statusButton else { return }
        guard animated else { showTemplate(statusButton); return }

        // A new sample supersedes the pending handoff, including width changes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, generation] in
            guard let self, self.generation == generation, let button = self.statusButton else { return }
            self.showTemplate(button)
        }
    }

    private func refreshAtlasIfNeeded() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let (nextKey, _) = StatusBarGlyphAtlas.resolveAppearance(for: effectiveAppearance, scale: scale)
        guard nextKey != atlas.key else { return }
        atlas = StatusBarGlyphAtlas(appearance: effectiveAppearance, scale: scale)
        applyAtlasToLayers()
        applyBadge(model.badge, spinDeltaDegrees: 0, animated: false)
    }

    private func setupLayers() {
        guard let root = layer else { return }
        root.masksToBounds = false

        // Memory segment (58 × 21)
        memoryContainer.anchorPoint = CGPoint(x: 0, y: 0.5)
        memoryContainer.bounds = CGRect(x: 0, y: 0, width: 58, height: 21)
        root.addSublayer(memoryContainer)

        let ringPath = Self.makeMemoryRingPath()
        memoryTrackLayer.path = ringPath
        memoryTrackLayer.fillColor = nil
        memoryTrackLayer.lineWidth = 2.1
        memoryTrackLayer.bounds = CGRect(x: 0, y: 0, width: 13.6, height: 13.6)
        memoryTrackLayer.position = CGPoint(x: 9, y: 10.5)
        memoryContainer.addSublayer(memoryTrackLayer)

        memoryArcLayer.path = ringPath
        memoryArcLayer.fillColor = nil
        memoryArcLayer.lineWidth = 2.1
        memoryArcLayer.lineCap = .round
        memoryArcLayer.strokeStart = 0
        memoryArcLayer.strokeEnd = 0
        memoryArcLayer.bounds = CGRect(x: 0, y: 0, width: 13.6, height: 13.6)
        memoryArcLayer.position = CGPoint(x: 9, y: 10.5)
        memoryContainer.addSublayer(memoryArcLayer)

        memoryPressureLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        memoryPressureLayer.position = CGPoint(x: 9, y: 10.5)
        memoryContainer.addSublayer(memoryPressureLayer)

        memoryDigits.bounds = CGRect(x: 0, y: 0, width: 38, height: 21)
        memoryDigits.position = CGPoint(x: 35, y: 10.5)
        memoryContainer.addSublayer(memoryDigits)

        memoryDivider.bounds = CGRect(x: 0, y: 0, width: 1, height: 12)
        memoryDivider.cornerRadius = 0.5
        memoryDivider.position = CGPoint(x: 56, y: 10.5)
        memoryContainer.addSublayer(memoryDivider)

        // Temperature segment (48 × 21)
        tempContainer.anchorPoint = CGPoint(x: 0, y: 0.5)
        tempContainer.bounds = CGRect(x: 0, y: 0, width: 48, height: 21)
        root.addSublayer(tempContainer)

        thermometerLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        thermometerLayer.position = CGPoint(x: 6, y: 10.5)
        tempContainer.addSublayer(thermometerLayer)

        tempDigits.bounds = CGRect(x: 0, y: 0, width: 38, height: 21)
        tempDigits.position = CGPoint(x: 31, y: 10.5)
        tempContainer.addSublayer(tempDigits)

        // The optional power segment always reserves space for its largest value.
        powerContainer.anchorPoint = CGPoint(x: 0, y: 0.5)
        powerContainer.bounds = CGRect(x: 0, y: 0, width: StatusBadge.powerWidth, height: 21)
        root.addSublayer(powerContainer)
        powerDivider.bounds = CGRect(x: 0, y: 0, width: 1, height: 12)
        powerDivider.cornerRadius = 0.5
        powerDivider.position = CGPoint(x: 1, y: 10.5)
        powerContainer.addSublayer(powerDivider)
        boltLayer.position = CGPoint(x: 10, y: 10.5)
        powerContainer.addSublayer(boltLayer)
        powerDigits.name = "powerDigits"
        powerDigits.bounds = CGRect(x: 0, y: 0, width: 44, height: 21)
        powerDigits.position = CGPoint(x: 37, y: 10.5)
        powerContainer.addSublayer(powerDigits)

        // Fan segment (56 × 21)
        fanContainer.anchorPoint = CGPoint(x: 0, y: 0.5)
        fanContainer.bounds = CGRect(x: 0, y: 0, width: 56, height: 21)
        root.addSublayer(fanContainer)

        fanDivider.bounds = CGRect(x: 0, y: 0, width: 1, height: 12)
        fanDivider.cornerRadius = 0.5
        fanDivider.position = CGPoint(x: 1, y: 10.5)
        fanContainer.addSublayer(fanDivider)

        fanIconLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        fanIconLayer.position = CGPoint(x: 11, y: 10.5)
        fanContainer.addSublayer(fanIconLayer)

        fanDigits.bounds = CGRect(x: 0, y: 0, width: 38, height: 21)
        fanDigits.position = CGPoint(x: 36, y: 10.5)
        fanContainer.addSublayer(fanDigits)

        // Top-right fan override indicator dot (3.2 × 3.2)
        overrideDotLayer.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 3.2, height: 3.2), transform: nil)
        overrideDotLayer.bounds = CGRect(x: 0, y: 0, width: 3.2, height: 3.2)
        overrideDotLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        root.addSublayer(overrideDotLayer)
    }

    static func makeMemoryRingPath() -> CGPath {
        let path = CGMutablePath()
        // In non-flipped macOS CoreGraphics coordinates (+y up), `clockwise: true`
        // sweeps decreasing angles from 12 o'clock (π/2 -> 0 -> -π/2 -> -π -> -3π/2).
        path.addArc(
            center: CGPoint(x: 6.8, y: 6.8),
            radius: 6.8,
            startAngle: .pi / 2,
            endAngle: .pi / 2 - 2 * .pi,
            clockwise: true
        )
        return path
    }

    private func applyAtlasToLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let scale = atlas.scale
        layer?.contentsScale = scale

        memoryTrackLayer.strokeColor = atlas.trackColor
        memoryTrackLayer.contentsScale = scale
        memoryArcLayer.strokeColor = atlas.inkColor
        memoryArcLayer.contentsScale = scale
        memoryDivider.backgroundColor = atlas.dividerColor

        thermometerLayer.contents = atlas.thermometerSprite.image
        thermometerLayer.contentsScale = scale
        thermometerLayer.bounds = CGRect(origin: .zero, size: atlas.thermometerSprite.size)

        powerDivider.backgroundColor = atlas.dividerColor
        boltLayer.contents = atlas.boltSprite.image
        boltLayer.contentsScale = scale
        boltLayer.bounds = CGRect(origin: .zero, size: atlas.boltSprite.size)

        fanDivider.backgroundColor = atlas.dividerColor
        fanIconLayer.contents = atlas.fanSprite.image
        fanIconLayer.contentsScale = scale
        fanIconLayer.bounds = CGRect(origin: .zero, size: atlas.fanSprite.size)

        overrideDotLayer.fillColor = atlas.inkColor
        overrideDotLayer.contentsScale = scale

        memoryDigits.applyAtlas(atlas)
        tempDigits.applyAtlas(atlas)
        powerDigits.applyAtlas(atlas)
        fanDigits.applyAtlas(atlas)
    }

    private func layoutStaticGeometry(for badge: StatusBadge, animated: Bool) {
        let midY = (bounds.height > 0 ? bounds.height : 21) / 2
        let tempX: CGFloat = badge.showMemory ? 58 : 0
        let powerX = tempX + 48
        let fanX = powerX + (badge.showPowerWatts ? StatusBadge.powerWidth : 0)
        let dotPos = CGPoint(x: badge.width - 2.9, y: midY + 6.6)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        memoryContainer.position = CGPoint(x: 0, y: midY)

        let oldTempX = (tempContainer.presentation()?.position.x) ?? tempContainer.position.x
        tempContainer.position = CGPoint(x: tempX, y: midY)
        if animated && abs(oldTempX - tempX) > 0.5 {
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = oldTempX
            move.toValue = tempX
            move.duration = 0.24
            move.timingFunction = CAMediaTimingFunction(name: .easeOut)
            move.isRemovedOnCompletion = true
            tempContainer.add(move, forKey: "slide")
        } else {
            tempContainer.removeAnimation(forKey: "slide")
        }

        powerContainer.position = CGPoint(x: powerX, y: midY)
        fanContainer.position = CGPoint(x: fanX, y: midY)
        overrideDotLayer.position = dotPos
        CATransaction.commit()
    }

    private func applyBadge(_ badge: StatusBadge, spinDeltaDegrees: Double, animated: Bool) {
        let allowAnim = animated && hasRenderedInitial
        layoutStaticGeometry(for: badge, animated: allowAnim)

        // Memory segment visibility + ring + digits
        let showMemory = badge.showMemory
        if !hasRenderedInitial || lastShownMemory != showMemory {
            animateSegment(memoryContainer, visible: showMemory, animated: allowAnim, scaleFrom: 0.90)
            lastShownMemory = showMemory
        }
        if badge.showMemory {
            updateMemoryRing(used: badge.used, pressure: badge.pressure, animated: allowAnim)
            let memStyle: StatusBarGlyphAtlas.DigitStyle = (badge.used == 100) ? .compact : .regular
            memoryDigits.update(value: badge.used, style: memStyle, suffix: .percent, atlas: atlas, animated: allowAnim)
        }

        // Temperature segment digits
        let tempInt: Int? = badge.temperatureValue.flatMap { value -> Int? in
            guard value.isFinite else { return nil }
            let rounded = Int(value.rounded())
            return rounded >= 0 ? rounded : nil
        }
        let tempStyle: StatusBarGlyphAtlas.DigitStyle = badge.temperature.count >= 5 ? .compact : .regular
        tempDigits.update(value: tempInt, style: tempStyle, suffix: .celsius, atlas: atlas, animated: allowAnim)

        let showPower = badge.showPowerWatts
        if !hasRenderedInitial || lastShownPower != showPower {
            animateSegment(powerContainer, visible: showPower, animated: allowAnim, scaleFrom: 0.90)
        }
        if showPower && (!lastShownPower || lastWatts != badge.powerWatts) {
            let style: StatusBarGlyphAtlas.DigitStyle = (badge.powerWatts ?? 0) >= 1000 ? .compact : .regular
            powerDigits.update(value: badge.powerWatts, style: style, suffix: .watts,
                               atlas: atlas, animated: allowAnim && lastShownPower)
            lastWatts = badge.powerWatts
        }
        lastShownPower = showPower

        // Fan segment visibility + pure GPU rotation + rolling RPM
        let showFan = badge.fanRPM != nil
        if !hasRenderedInitial || lastShownFan != showFan {
            animateSegment(fanContainer, visible: showFan, animated: allowAnim, scaleFrom: 0.86)
            lastShownFan = showFan
        }
        if let rpm = badge.fanRPM {
            let fanStyle: StatusBarGlyphAtlas.DigitStyle = rpm >= 1000 ? .medium : .regular
            fanDigits.update(value: rpm, style: fanStyle, suffix: .none, atlas: atlas, animated: allowAnim)
            if spinDeltaDegrees > 0 && allowAnim {
                animateFanSpin(byDegrees: spinDeltaDegrees)
            }
        }

        // Fan override dot
        let showDot = badge.fanOverride != nil
        animateOpacity(overrideDotLayer, to: showDot ? 1 : 0, duration: allowAnim ? 0.18 : 0)

        hasRenderedInitial = true
    }

    private func updateMemoryRing(used: Int?, pressure: Pressure, animated: Bool) {
        let clamped = CGFloat(max(0, min(100, used ?? 0))) / 100
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fromEnd = (memoryArcLayer.presentation()?.strokeEnd) ?? memoryArcLayer.strokeEnd
        memoryArcLayer.strokeEnd = clamped
        if animated && lastUsedPercent != used && abs(fromEnd - clamped) > 0.001 {
            let stroke = CABasicAnimation(keyPath: "strokeEnd")
            stroke.fromValue = fromEnd
            stroke.toValue = clamped
            stroke.duration = 0.35
            stroke.timingFunction = CAMediaTimingFunction(name: .easeOut)
            stroke.isRemovedOnCompletion = true
            memoryArcLayer.add(stroke, forKey: "strokeEnd")
        } else {
            memoryArcLayer.removeAnimation(forKey: "strokeEnd")
        }

        switch pressure {
        case .normal:
            memoryPressureLayer.isHidden = true
        case .unknown:
            memoryPressureLayer.isHidden = false
            memoryPressureLayer.contents = atlas.unknownSprite.image
            memoryPressureLayer.contentsScale = atlas.scale
            memoryPressureLayer.bounds = CGRect(origin: .zero, size: atlas.unknownSprite.size)
        case .warning, .critical:
            memoryPressureLayer.isHidden = false
            memoryPressureLayer.contents = atlas.warningSprite.image
            memoryPressureLayer.contentsScale = atlas.scale
            memoryPressureLayer.bounds = CGRect(origin: .zero, size: atlas.warningSprite.size)
        }
        CATransaction.commit()
        lastUsedPercent = used
    }

    private func animateFanSpin(byDegrees degrees: Double) {
        let deltaRad = -degrees * .pi / 180.0
        let currentRad = (fanIconLayer.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double)
            ?? fanModelAngleRad
        let targetRad = currentRad + deltaRad
        // Keep stored angle bounded in (-2π, 2π) while animating smoothly from currentRad -> targetRad.
        fanModelAngleRad = targetRad.truncatingRemainder(dividingBy: 2 * .pi)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fanIconLayer.transform = CATransform3DMakeRotation(CGFloat(fanModelAngleRad), 0, 0, 1)
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = currentRad
        spin.toValue = targetRad
        spin.duration = 0.42
        spin.timingFunction = CAMediaTimingFunction(name: .easeOut)
        spin.isRemovedOnCompletion = true
        fanIconLayer.add(spin, forKey: "fanSpin")
        CATransaction.commit()
    }

    private func animateOpacity(_ target: CALayer, to value: Float, duration: CFTimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fromValue = (target.presentation()?.opacity) ?? target.opacity
        target.opacity = value
        if duration > 0 && abs(fromValue - value) > 0.01 {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = fromValue
            fade.toValue = value
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.isRemovedOnCompletion = true
            target.add(fade, forKey: "opacity")
        } else {
            target.removeAnimation(forKey: "opacity")
        }
        CATransaction.commit()
    }

    private func animateSegment(_ target: CALayer, visible: Bool, animated: Bool, scaleFrom: CGFloat) {
        let targetOpacity: Float = visible ? 1 : 0
        let targetScale: CGFloat = visible ? 1 : scaleFrom

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fromOpacity = (target.presentation()?.opacity) ?? target.opacity
        let fromTransform = (target.presentation()?.transform) ?? target.transform
        let toTransform = CATransform3DMakeScale(targetScale, targetScale, 1)

        target.opacity = targetOpacity
        target.transform = toTransform

        if animated {
            let duration: CFTimeInterval = visible ? 0.28 : 0.20
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = fromOpacity
            fade.toValue = targetOpacity
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.isRemovedOnCompletion = true
            target.add(fade, forKey: "opacity")

            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = NSValue(caTransform3D: fromTransform)
            scale.toValue = NSValue(caTransform3D: toTransform)
            scale.duration = duration
            scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
            scale.isRemovedOnCompletion = true
            target.add(scale, forKey: "scale")
        } else {
            target.removeAnimation(forKey: "opacity")
            target.removeAnimation(forKey: "scale")
        }
        CATransaction.commit()
    }
}
