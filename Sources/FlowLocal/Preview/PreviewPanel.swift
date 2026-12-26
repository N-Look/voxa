import AppKit

/// The destination app keeps keyboard focus for the entire hold.
@MainActor
final class PreviewPanel {
    private let panel = PassivePanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: true
    )
    private let transcript = TranscriptView()
    private let meter = MicrophoneView()
    private var screen: NSScreen?
    private var handsFree = false

    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.isRestorable = false
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView?.addSubview(transcript)
        panel.contentView?.addSubview(meter)
    }

    func show(on screen: NSScreen?) {
        self.screen = screen ?? pointerScreen
        transcript.clear()
        meter.isHidden = false
        meter.state = .preparing
        place()
        panel.orderFrontRegardless()
    }

    func listening(handsFree: Bool, matchingVoice: Bool = false) {
        self.handsFree = handsFree
        meter.state = matchingVoice ? .matching : (handsFree ? .handsFree : .listening)
    }
    func move(to screen: NSScreen?) {
        guard let screen, screen != self.screen else { return }
        self.screen = screen
        place()
    }
    func sample() { meter.state = .sample }
    func finishing() { meter.state = .finishing }
    func setLevel(_ value: Float) { meter.sample(value) }

    func update(text: String, settled: String) {
        guard !meter.isHidden else { return }
        if meter.state == .matching, !text.isEmpty { meter.state = handsFree ? .handsFree : .listening }
        transcript.update(text: text, settled: settled, width: width)
        place()
    }

    func notice(_ message: String) {
        if !panel.isVisible { screen = pointerScreen }
        meter.isHidden = true
        transcript.render(message, provisional: 0, width: width, notice: true)
        place()
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
        transcript.clear()
        screen = nil
    }

    private var pointerScreen: NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }

    private var width: CGFloat { min(440, (screen?.visibleFrame.width ?? 480) - 40) }

    private func place() {
        guard let visible = screen?.visibleFrame else { return }
        // Anchor the pill. Additional lines grow upwards, away from the Dock.
        let pill = meter.isHidden ? .zero : meter.frame.size
        let bubble = transcript.isHidden ? .zero : transcript.frame.size
        let gap: CGFloat = pill.height > 0 && bubble.height > 0 ? 8 : 0
        let width = max(pill.width, bubble.width)
        let frame = NSRect(x: (visible.midX - width / 2).rounded(), y: visible.minY + 18,
                           width: width, height: pill.height + gap + bubble.height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        meter.setFrameOrigin(NSPoint(x: (width - pill.width) / 2, y: 0))
        transcript.setFrameOrigin(NSPoint(x: 0, y: pill.height + gap))
        panel.invalidateShadow()
    }
}

private final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

class Surface: NSView {
    override var isFlipped: Bool { true }

    init(size: NSSize, radius: CGFloat) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = NSColor(srgbRed: 0.105, green: 0.118, blue: 0.134, alpha: 1).cgColor
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        layer?.borderColor = NSColor.white.withAlphaComponent(contrast ? 0.7 : 0.16).cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private final class MicrophoneView: Surface {
    enum State: String {
        case sample = "Example"
        case preparing = "Starting…"
        case matching = "My Voice"
        case listening = "Listening"
        case handsFree = "Hands-free"
        case finishing = "Finishing…"
    }

    var state: State = .preparing {
        didSet {
            samples = Array(repeating: 0, count: 9)
            setAccessibilityValue(state.rawValue)
            needsDisplay = true
        }
    }
    private var samples = [CGFloat](repeating: 0, count: 9)
    private let mint = NSColor(srgbRed: 0.40, green: 0.94, blue: 0.78, alpha: 1)

    init() {
        super.init(size: NSSize(width: 140, height: 38), radius: 19)
    }

    func sample(_ value: Float) {
        guard state == .listening || state == .matching || state == .handsFree || state == .sample, value.isFinite,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        samples.removeFirst()
        samples.append(CGFloat(min(1, max(0, value))))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let active = state == .listening || state == .matching || state == .handsFree || state == .sample
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let label = state.rawValue as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attrs)
        let start = (bounds.midX - (size.width + 45) / 2).rounded()
        (active ? mint : NSColor.lightGray).setFill()
        for (i, amplitude) in samples.enumerated() {
            let quiet: CGFloat = reduced && active ? (i.isMultiple(of: 2) ? 0.3 : 0.65) : 0
            let energy = reduced ? quiet : amplitude
            let height = 3 + (energy * (18 - 2.5 * CGFloat(abs(4 - i)))).rounded()
            let bar = NSRect(x: start + CGFloat(i) * 4, y: bounds.midY - height / 2, width: 2.5, height: height)
            NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()
        }
        label.draw(at: NSPoint(x: start + 45, y: (bounds.midY - size.height / 2).rounded()),
                   withAttributes: attrs)
    }
}

/// Use the same TextKit layout for measuring and drawing. Clipping by line
/// fragments preserves word wrapping, long unbroken names and composed characters.
final class TranscriptView: Surface {
    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let container = NSTextContainer()
    private var glyphs = NSRange()
    private var origin = NSPoint.zero

    init() {
        super.init(size: .zero, radius: 16)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
    }

    func clear() {
        isHidden = true
        glyphs = NSRange()
        storage.setAttributedString(NSAttributedString())
        setAccessibilityValue(nil)
    }

    func update(text: String, settled: String, width: CGFloat) {
        // Trim in chunks so appending a word doesn't rewrap the entire preview.
        // Only shape a small suffix, starting on a complete character boundary.
        let bytes = text.utf8
        let skip = max(0, bytes.count / 512 - 1) * 512
        var start = bytes.index(bytes.startIndex, offsetBy: skip)
        while start > bytes.startIndex && String.Index(start, within: text) == nil {
            bytes.formIndex(before: &start)
        }
        let tail = String(text[start...])
        let live = tail.utf8.suffix(max(0, bytes.count - settled.utf8.count))
        let provisional = String(decoding: live, as: UTF8.self).utf16.count
        render(tail, provisional: provisional, width: width)
    }

    func render(_ text: String, provisional: Int, width: CGFloat, notice: Bool = false) {
        guard !text.isEmpty else { clear(); return }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.alignment = .left
        let display = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: notice ? 15 : 17),
            .paragraphStyle: style,
            .foregroundColor: NSColor.white
        ])
        let length = min(provisional, display.length)
        if length > 0 {
            display.addAttributes([
                .underlineStyle: NSUnderlineStyle.single.union(.patternDot).rawValue,
                .underlineColor: NSColor.white.withAlphaComponent(0.56)
            ], range: NSRange(location: display.length - length, length: length))
        }
        container.size = NSSize(width: width - 36, height: .greatestFiniteMagnitude)
        storage.setAttributedString(display)
        let end = NSMaxRange(layout.glyphRange(for: container))
        guard end > 0 else { clear(); return }

        var start = end
        var rect = NSRect.null
        var lines = 0
        while start > 0 && (notice || lines < 3) {
            var range = NSRange()
            rect = rect.union(layout.lineFragmentUsedRect(forGlyphAt: start - 1, effectiveRange: &range))
            start = range.location
            lines += 1
        }
        glyphs = NSRange(location: start, length: end - start)
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        setAccessibilityValue((text as NSString).substring(with: chars))
        let multiline = lines > 1
        let bubbleWidth = multiline ? width : min(width, max(140, ceil(rect.width) + 36))
        setFrameSize(NSSize(width: bubbleWidth, height: ceil(rect.height) + 24))
        let leftInset: CGFloat = multiline ? 18 : ((bubbleWidth - rect.width) / 2).rounded()
        origin = NSPoint(x: leftInset - rect.minX, y: 12 - rect.minY)
        isHidden = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
    }
}
