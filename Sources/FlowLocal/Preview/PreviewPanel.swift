import AppKit

/// The large transcript window is always click-through. Only the resting
/// capsule or a hands-free checkmark gets its own tiny mouse target.
@MainActor
final class PreviewPanel {
    private enum Mode { case hidden, idle, active, notice }
    private var mode = Mode.hidden
    private let panel = PassivePanel()
    private let actionPanel = PassivePanel()
    private let start = PillButton(.start)
    private let finish = PillButton(.finish)
    private let transcript = TranscriptView()
    private let meter = MicrophoneView()
    private var screen: NSScreen?
    private let present: @MainActor (NSPanel) -> Void

    var onStartHandsFree: () -> Void = {}
    var onFinish: () -> Void = {}
    var isReady: Bool {
        get { start.isEnabled }
        set {
            start.isEnabled = newValue
            start.toolTip = newValue ? "Start hands-free dictation" : nil
            start.setAccessibilityLabel(newValue ? "Start hands-free dictation" : "Flow Local unavailable")
            if mode == .idle { actionPanel.ignoresMouseEvents = !newValue }
        }
    }

    init(present: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.present = present
        panel.ignoresMouseEvents = true
        panel.contentView?.addSubview(transcript)
        panel.contentView?.addSubview(meter)
        isReady = false
        start.onPress = { [weak self] in
            guard let self, self.mode == .idle, self.isReady else { return }
            self.onStartHandsFree()
        }
        finish.onPress = { [weak self] in
            guard let self, self.mode == .active, self.meter.showsFinish else { return }
            self.onFinish()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func idle() {
        panel.orderOut(nil)
        transcript.clear()
        meter.showsFinish = false
        mode = .idle
        screen = pointerScreen
        place()
    }

    func show(on screen: NSScreen?) {
        let expanding = mode == .idle
        actionPanel.orderOut(nil)
        mode = .active
        self.screen = screen ?? pointerScreen
        transcript.clear()
        meter.isHidden = false
        meter.showsFinish = false
        meter.state = .preparing
        place()
        if expanding { meter.expand(from: start.size) }
        present(panel)
    }

    func listening(handsFree: Bool, matchingVoice: Bool = false) {
        guard mode == .active, meter.state != .finishing else { return }
        meter.state = matchingVoice ? .matching : .listening
        setHandsFree(handsFree)
    }

    func setHandsFree(_ enabled: Bool) {
        guard mode == .active, meter.state != .finishing else { return }
        if meter.state == .listening || meter.state == .handsFree {
            meter.state = enabled ? .handsFree : .listening
        }
        guard meter.showsFinish != enabled else { return }
        meter.showsFinish = enabled
        place()
    }

    func move(to screen: NSScreen?) {
        guard let screen, screen != self.screen else { return }
        self.screen = screen
        place()
    }

    func sample(handsFree: Bool = false) {
        guard mode == .active, meter.state != .finishing else { return }
        meter.state = .sample
        setHandsFree(handsFree)
    }

    func finishing() {
        guard mode == .active else { return }
        meter.state = .finishing
        meter.showsFinish = false
        place()
    }

    func setLevel(_ value: Float) { meter.sample(value) }

    func update(text: String, settled: String) {
        guard mode == .active else { return }
        if meter.state == .matching, !text.isEmpty {
            meter.state = meter.showsFinish ? .handsFree : .listening
        }
        transcript.update(text: text, settled: settled, width: width)
        place()
    }

    func notice(_ message: String) {
        if mode != .active { screen = pointerScreen }
        mode = .notice
        meter.isHidden = true
        meter.showsFinish = false
        transcript.render(message, provisional: 0, width: width, notice: true)
        place()
        present(panel)
    }

    func hide() {
        mode = .hidden
        actionPanel.orderOut(nil)
        panel.orderOut(nil)
        transcript.clear()
        screen = nil
    }

    private var pointerScreen: NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }

    @objc private func screensChanged(_ notification: Notification) {
        guard mode != .hidden else { return }
        if !NSScreen.screens.contains(where: { $0 == screen }) { screen = pointerScreen }
        place()
    }

    private var width: CGFloat { min(440, (screen?.visibleFrame.width ?? 480) - 40) }

    private func place() {
        guard mode != .hidden, let visible = screen?.visibleFrame else { return }
        let base = visible.minY + 18
        if mode == .idle {
            placeButton(start, x: visible.midX, y: base + start.size.height / 2)
            return
        }
        // Anchor the pill. Additional lines grow upwards, away from the Dock.
        let pill = meter.isHidden ? .zero : meter.frame.size
        let bubble = transcript.isHidden ? .zero : transcript.frame.size
        let gap: CGFloat = pill.height > 0 && bubble.height > 0 ? 8 : 0
        let width = max(pill.width, bubble.width)
        let frame = NSRect(x: (visible.midX - width / 2).rounded(), y: base,
                           width: width, height: pill.height + gap + bubble.height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        meter.setFrameOrigin(NSPoint(x: (width - pill.width) / 2, y: 0))
        transcript.setFrameOrigin(NSPoint(x: (width - bubble.width) / 2, y: pill.height + gap))
        panel.invalidateShadow()
        if meter.showsFinish {
            placeButton(finish, x: visible.midX + pill.width / 2 - pill.height / 2, y: base + pill.height / 2)
        } else if actionPanel.isVisible {
            actionPanel.orderOut(nil)
        }
    }

    private func placeButton(_ button: PillButton, x: CGFloat, y: CGFloat) {
        let size = button.size
        let frame = NSRect(x: (x - size.width / 2).rounded(), y: (y - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        if actionPanel.contentView !== button {
            actionPanel.contentView = button
            actionPanel.hasShadow = button === start
            // An auto-hidden Dock can rise over the idle control.
            actionPanel.level = button === start ? .floating : panel.level
        }
        actionPanel.ignoresMouseEvents = !button.isEnabled
        if actionPanel.frame != frame { actionPanel.setFrame(frame, display: false) }
        if !actionPanel.isVisible { present(actionPanel) }
    }
}

private final class PassivePanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        isExcludedFromWindowsMenu = true
        isRestorable = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PillButton: NSButton {
    enum Purpose { case start, finish }
    private let purpose: Purpose
    let size: NSSize
    var onPress: () -> Void = {}

    init(_ purpose: Purpose) {
        self.purpose = purpose
        size = purpose == .start ? NSSize(width: 54, height: 18) : NSSize(width: 34, height: 34)
        super.init(frame: NSRect(origin: .zero, size: size))
        title = ""
        isBordered = false
        refusesFirstResponder = true
        target = self
        action = #selector(pressed)
        if purpose == .finish {
            toolTip = "Finish and paste"
            setAccessibilityLabel("Finish and paste")
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func pressed() { onPress() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = isHighlighted ? NSColor.white : Surface.mint
        switch purpose {
        case .start:
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
            Surface.ink.setFill()
            outline.fill()
            let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            NSColor.white.withAlphaComponent(contrast ? 0.75 : 0.24).setStroke()
            outline.stroke()
            if isEnabled {
                accent.setFill()
                for (i, h) in [4, 7, 10, 6, 4].enumerated() {
                    let bar = NSRect(x: bounds.midX + CGFloat(i - 2) * 4 - 1,
                                     y: bounds.midY - CGFloat(h) / 2, width: 2, height: CGFloat(h))
                    NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
                }
            } else {
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: bounds.insetBy(dx: (bounds.width - 6) / 2, dy: (bounds.height - 6) / 2)).fill()
            }
        case .finish:
            accent.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3)).fill()
            Surface.ink.setStroke()
            let tick = NSBezierPath()
            tick.lineWidth = 2.4
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            tick.move(to: NSPoint(x: 11, y: 17))
            tick.line(to: NSPoint(x: 15.5, y: 21.5))
            tick.line(to: NSPoint(x: 23, y: 13))
            tick.stroke()
        }
    }

    override var isFlipped: Bool { true }
}

class Surface: NSView {
    static let ink = NSColor(srgbRed: 0.105, green: 0.118, blue: 0.134, alpha: 1)
    static let mint = NSColor(srgbRed: 0.40, green: 0.94, blue: 0.78, alpha: 1)
    override var isFlipped: Bool { true }

    init(size: NSSize, radius: CGFloat) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = Self.ink.cgColor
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
    private static let base = NSSize(width: 140, height: 38)
    var showsFinish = false {
        didSet {
            guard showsFinish != oldValue else { return }
            // Include the whole tick immediately, even when a quick second
            // press arrives before the initial reveal has finished.
            layer?.mask = nil
            setFrameSize(NSSize(width: Self.base.width + (showsFinish ? 34 : 0), height: Self.base.height))
            needsDisplay = true
        }
    }

    init() {
        super.init(size: Self.base, radius: 19)
    }

    /// Reveal the meter without stretching its type or animating the native
    /// window frame, which would move the hit target during a quick tap.
    func expand(from size: NSSize) {
        guard let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let mask = CAShapeLayer()
        mask.frame = bounds
        let initial = NSRect(x: (bounds.width - size.width) / 2, y: bounds.height - size.height,
                             width: size.width, height: size.height)
        let radius = size.height / 2
        let animation = CABasicAnimation(keyPath: "path")
        animation.fromValue = CGPath(roundedRect: initial, cornerWidth: radius, cornerHeight: radius, transform: nil)
        mask.path = CGPath(roundedRect: bounds, cornerWidth: 19, cornerHeight: 19, transform: nil)
        animation.toValue = mask.path
        animation.duration = 0.16
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.mask = mask
        mask.add(animation, forKey: "expand")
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
        let start = ((Self.base.width - size.width - 45) / 2).rounded()
        (active ? Self.mint : NSColor.lightGray).setFill()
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
