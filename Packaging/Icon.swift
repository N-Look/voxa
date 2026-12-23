// Generate all icon sizes locally, without a design tool or external assets.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let dimension = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: dimension, pixelsHigh: dimension,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        let factor = CGFloat(dimension) / 1024
        context.scaleBy(x: factor, y: factor)
        let base = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832),
                                xRadius: 192, yRadius: 192)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -14 * factor), blur: 28 * factor,
                          color: NSColor.black.withAlphaComponent(0.24).cgColor)
        NSColor.black.setFill()
        base.fill()
        context.restoreGState()
        NSGradient(
            starting: NSColor(srgbRed: 0.08, green: 0.12, blue: 0.16, alpha: 1),
            ending: NSColor(srgbRed: 0.16, green: 0.29, blue: 0.31, alpha: 1)
        )!.draw(in: base, angle: 74)
        base.lineWidth = 5
        NSColor.white.withAlphaComponent(0.15).setStroke()
        base.stroke()
        for (index, height) in [144, 326, 480, 260, 172].enumerated() {
            let rect = NSRect(x: 237 + 118 * index, y: 512 - height / 2, width: 78, height: height)
            let bar = NSBezierPath(roundedRect: rect, xRadius: 39, yRadius: 39)
            NSGradient(
                starting: NSColor(srgbRed: 0.27, green: 0.84, blue: 0.69, alpha: 1),
                ending: NSColor(srgbRed: 0.75, green: 1, blue: 0.92, alpha: 1)
            )!.draw(in: bar, angle: 90)
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
