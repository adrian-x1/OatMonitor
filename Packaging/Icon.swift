import AppKit

let mascot = NSImage(contentsOfFile: "Artwork/Bunny.png")!
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let top = NSColor(srgbRed: 1, green: 0.94, blue: 0.80, alpha: 1)
let bottom = NSColor(srgbRed: 1, green: 0.69, blue: 0.76, alpha: 1)
for dimension in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = dimension * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        context.cgContext.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840),
                                xRadius: 192, yRadius: 192)
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -15)
        shadow.shadowBlurRadius = 17
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.19)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        top.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: bottom, ending: top)!.draw(in: tile, angle: 80)
        NSColor.white.withAlphaComponent(0.68).setStroke()
        tile.lineWidth = 7
        tile.stroke()
        mascot.draw(in: NSRect(x: 62, y: 212, width: 900, height: 600))
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(dimension)x\(dimension)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
