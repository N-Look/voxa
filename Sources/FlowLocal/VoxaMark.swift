import AppKit

/// A monochrome, optically sized version of the Voxa mark. Let macOS tint
/// the template for the current menu bar, including a selected menu item.
@MainActor
enum VoxaMark {
    static let menuImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for (index, height) in [5, 9, 13].enumerated() {
                let bar = NSRect(x: CGFloat(index * 4) + 0.5, y: 9 - CGFloat(height) / 2,
                                 width: 2.5, height: CGFloat(height))
                NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()
            }
            NSRect(x: 14, y: 2, width: 2, height: 14).fill()
            for y in [1, 15] {
                let cap = NSRect(x: 12.5, y: CGFloat(y), width: 5, height: 2)
                NSBezierPath(roundedRect: cap, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Voxa"
        return image
    }()
}
