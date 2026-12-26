// Render the selected Voxa mark at every native size from the same geometry.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: Int) -> CGColor {
    let components = [16, 8, 0].map { CGFloat((rgb >> $0) & 255) / 255 }
    return CGColor(colorSpace: space, components: components + [1])!
}

// Design coordinates follow the 624 pt face of the approved icon, top to bottom.
func tile(inset: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let side: CGFloat = 624 - 2 * inset
    let radius = 196 - inset
    let control = 76 - inset * 0.38
    var transform = CGAffineTransform(translationX: inset, y: inset)
    path.move(to: CGPoint(x: radius, y: 0), transform: transform)
    for _ in 0..<4 {
        path.addLine(to: CGPoint(x: side - radius, y: 0), transform: transform)
        path.addCurve(to: CGPoint(x: side, y: radius),
                      control1: CGPoint(x: side - control, y: 0),
                      control2: CGPoint(x: side, y: control), transform: transform)
        transform = transform.translatedBy(x: side, y: 0).rotated(by: .pi / 2)
    }
    path.closeSubpath()
    return path
}

func render(_ pixels: Int) -> CGImage {
    let cg = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                       bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 768
    cg.translateBy(x: 72 * scale, y: 696 * scale)
    cg.scaleBy(x: scale, y: -scale)

    func shade(_ shape: CGPath, _ colors: [Int], stops: [CGFloat]? = nil) {
        let bounds = shape.boundingBoxOfPath
        let gradient = CGGradient(colorsSpace: space, colors: colors.map(color) as CFArray, locations: stops)!
        cg.saveGState()
        cg.addPath(shape)
        cg.clip()
        cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.minY),
                              end: CGPoint(x: 0, y: bounds.maxY), options: [])
        cg.restoreGState()
    }
    let base = tile(inset: 0)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -15 * scale), blur: 26 * scale,
                 color: color(0x000000).copy(alpha: 0.26))
    cg.addPath(base)
    cg.fillPath()
    cg.restoreGState()
    shade(base, [0x23529f, 0x112346, 0x060f23, 0x010411], stops: [0, 0.27, 0.88, 1])
    shade(tile(inset: 4), [0x315ba8, 0x12274b, 0x0c1934, 0x14284d], stops: [0, 0.21, 0.51, 1])
    shade(tile(inset: 9), [0x152b53, 0x0b1b39, 0x07132b, 0x061127, 0x060f25],
          stops: [0, 0.2, 0.44, 0.67, 1])

    func capsule(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGPath {
        let radius = min(width, height) / 2
        return CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
                      cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    // Keep a full pixel of air between the bars at Finder's smallest size.
    if pixels == 16 {
        cg.setFillColor(color(0x74b6ff))
        for i in 0..<3 {
            cg.addPath(capsule(120 + CGFloat(i) * 96, 264 - CGFloat(i) * 48, 48, 96 + CGFloat(i) * 96))
        }
        cg.fillPath()
        cg.fill(CGRect(x: 408, y: 120, width: 48, height: 384))
        cg.fill(CGRect(x: 360, y: 120, width: 144, height: 48))
        cg.fill(CGRect(x: 360, y: 456, width: 144, height: 48))
    } else {
        shade(capsule(143, 271, 57, 102), [0x80bfff, 0x509bfc, 0x2170fc])
        shade(capsule(227, 226, 58, 179), [0x8dc9fe, 0x4595fd, 0x1e69fc])
        shade(capsule(312, 176, 58, 266), [0x8dc9fe, 0x80bffe, 0x3889fc, 0x1e69fc],
              stops: [0, 0.18, 0.6, 1])
        let cursor = CGMutablePath()
        cursor.addPath(capsule(399, 153, 86, 21))
        cursor.addRect(CGRect(x: 428, y: 163, width: 27, height: 280))
        cursor.addPath(capsule(399, 434, 86, 21))
        shade(cursor, [0x90cbfe, 0x63adfd, 0x2c80fc])
    }
    return cg.makeImage()!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let bitmap = NSBitmapImageRep(cgImage: render(size * scale))
        bitmap.size = NSSize(width: size, height: size)
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
