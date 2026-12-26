import AppKit

/// The transcript and waveform are click-through. Only the resting capsule
/// and the two hands-free buttons have mouse targets.
@MainActor
final class PreviewPanel {
    private enum Mode { case hidden, idle, active, finishing, notice }
    private var mode = Mode.hidden
    private let panel = PassivePanel()
    private let actionPanel = PassivePanel()
    private let cancelPanel = PassivePanel()
    private let start = PillButton(.start)
    private let cancel = PillButton(.cancel)
    private let finish = PillButton(.finish)
    private let transcript = TranscriptView()
    private let meter = MicrophoneView()
    private let dock: DockTracker?
    private var dockFrame: CGRect?
    private var screen: NSScreen? {
        didSet { dock?.watch(screen) }
    }
    private let present: @MainActor (NSPanel) -> Void

    var onStartHandsFree: () -> Void = {}
    var onCancel: () -> Void = {}
    var onFinish: () -> Void = {}
    var isReady: Bool {
        get { start.isEnabled }
        set {
            start.isEnabled = newValue
            start.setAccessibilityLabel(newValue ? "Start hands-free dictation" : "Voxa unavailable")
            if mode == .idle { actionPanel.ignoresMouseEvents = !newValue }
        }
    }

    init(dock: DockTracker? = nil,
         present: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.dock = dock
        self.present = present
        dock?.onChange = { [weak self] in self?.dockMoved(to: $0) }
        panel.ignoresMouseEvents = true
        panel.contentView?.addSubview(transcript)
        panel.contentView?.addSubview(meter)
        isReady = false
        start.onPress = { [weak self] in
            guard let self, self.mode == .idle, self.isReady else { return }
            self.onStartHandsFree()
        }
        cancel.onPress = { [weak self] in
            guard let self, self.mode == .active, self.meter.showsActions else { return }
            self.onCancel()
        }
        finish.onPress = { [weak self] in
            guard let self, self.mode == .active, self.meter.showsActions else { return }
            self.onFinish()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func idle() {
        panel.orderOut(nil)
        cancelPanel.orderOut(nil)
        transcript.clear()
        meter.showsActions = false
        mode = .idle
        screen = pointerScreen
        place()
    }

    func show(on screen: NSScreen?) {
        let initialSize = mode == .idle ? start.faceSize : nil
        hideActions()
        mode = .active
        self.screen = screen ?? pointerScreen
        transcript.clear()
        meter.isHidden = false
        meter.showsActions = false
        meter.state = .preparing
        place()
        if let initialSize { meter.expand(from: initialSize) }
        present(panel)
    }

    func listening(handsFree: Bool, matchingVoice: Bool = false) {
        guard mode == .active else { return }
        meter.state = matchingVoice ? .matching : .listening
        setHandsFree(handsFree)
    }

    func setHandsFree(_ enabled: Bool) {
        guard mode == .active else { return }
        if meter.state == .listening || meter.state == .handsFree {
            meter.state = enabled ? .handsFree : .listening
        }
        guard meter.showsActions != enabled else { return }
        meter.showsActions = enabled
        place()
    }

    func move(to screen: NSScreen?) {
        guard let screen, screen != self.screen else { return }
        self.screen = screen
        place()
    }

    func sample(handsFree: Bool = false) {
        guard mode == .active else { return }
        meter.state = .sample
        setHandsFree(handsFree)
    }

    func finishing() {
        guard mode == .active else { return }
        mode = .finishing
        meter.isHidden = true
        meter.showsActions = false
        place()
    }

    func setLevel(_ value: Float) {
        guard mode == .active else { return }
        meter.sample(value)
    }

    func update(text: String, settled: String) {
        guard mode == .active || mode == .finishing else { return }
        if mode == .active, meter.state == .matching, !text.isEmpty {
            meter.state = meter.showsActions ? .handsFree : .listening
        }
        transcript.update(text: text, settled: settled, width: width)
        place()
    }

    func notice(_ message: String) {
        if mode != .active && mode != .finishing { screen = pointerScreen }
        mode = .notice
        meter.isHidden = true
        meter.showsActions = false
        transcript.render(message, provisional: 0, width: width, notice: true)
        place()
        present(panel)
    }

    func hide() {
        mode = .hidden
        hideActions()
        panel.orderOut(nil)
        transcript.clear()
        screen = nil
        dockFrame = nil
    }

    private var pointerScreen: NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }

    @objc private func screensChanged(_ notification: Notification) {
        guard mode != .hidden else { return }
        screen = NSScreen.screens.first(where: { $0 == screen }) ?? pointerScreen
        place()
    }

    func dockMoved(to frame: CGRect?) {
        guard mode != .hidden else { return }
        dockFrame = frame
        place()
    }

    private var width: CGFloat { min(440, (screen?.visibleFrame.width ?? 480) - 40) }

    private func place() {
        guard mode != .hidden, let screen else { return }
        let visible = screen.visibleFrame
        let base = DockPosition.baseline(display: screen.frame, visible: visible, dock: dockFrame)
        if mode == .idle {
            placeButton(start, x: visible.midX, y: base + start.size.height / 2)
            return
        }
        // Keep the transcript at the same height after the meter disappears
        // so the final words can settle without jumping down toward the Dock.
        let pill = mode == .notice ? .zero : meter.frame.size
        let bubble = transcript.isHidden ? .zero : transcript.frame.size
        let gap: CGFloat = pill.height > 0 && bubble.height > 0 ? 8 : 0
        let width = max(pill.width, bubble.width)
        let frame = NSRect(x: (visible.midX - width / 2).rounded(), y: base,
                           width: width, height: pill.height + gap + bubble.height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        meter.setFrameOrigin(NSPoint(x: (width - pill.width) / 2, y: 0))
        transcript.setFrameOrigin(NSPoint(x: (width - bubble.width) / 2, y: pill.height + gap))
        panel.invalidateShadow()
        if meter.showsActions {
            let offset = (pill.width - pill.height) / 2
            let y = base + pill.height / 2
            placeButton(cancel, x: visible.midX - offset, y: y)
            placeButton(finish, x: visible.midX + offset, y: y)
        } else {
            hideActions()
        }
    }

    private func hideActions() {
        if actionPanel.isVisible { actionPanel.orderOut(nil) }
        if cancelPanel.isVisible { cancelPanel.orderOut(nil) }
    }

    private func placeButton(_ button: PillButton, x: CGFloat, y: CGFloat) {
        let target = button === cancel ? cancelPanel : actionPanel
        let size = button.size
        let frame = NSRect(x: (x - size.width / 2).rounded(), y: (y - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        if target.contentView !== button {
            target.contentView = button
            target.hasShadow = button === start
        }
        target.ignoresMouseEvents = !button.isEnabled
        if target.frame != frame { target.setFrame(frame, display: false) }
        if !target.isVisible { present(target) }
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
        // Stay below the Dock even between measurements or without AX access.
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PillButton: NSButton {
    enum Purpose { case start, cancel, finish }
    private let purpose: Purpose
    private var hovered = false {
        didSet { if oldValue != hovered { needsDisplay = true } }
    }
    let size: NSSize
    var onPress: () -> Void = {}

    // The visible shapes can change on hover without moving the click targets.
    var faceSize: NSSize {
        let hover = hovered && isEnabled && !isHighlighted
        switch purpose {
        case .start:
            return hover ? NSSize(width: 50, height: 12) : NSSize(width: 46, height: 10)
        case .cancel, .finish:
            let diameter: CGFloat = hover ? 24 : 22
            return NSSize(width: diameter, height: diameter)
        }
    }

    init(_ purpose: Purpose) {
        self.purpose = purpose
        size = purpose == .start ? NSSize(width: 54, height: 18) : NSSize(width: 34, height: 34)
        super.init(frame: NSRect(origin: .zero, size: size))
        title = ""
        isBordered = false
        refusesFirstResponder = true
        target = self
        action = #selector(pressed)
        // No control activates its window, even when the pointer enters.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        if purpose != .start {
            let label = purpose == .cancel ? "Cancel dictation" : "Finish and paste"
            toolTip = label
            setAccessibilityLabel(label)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func pressed() { onPress() }
    @objc private func displayOptionsChanged(_ notification: Notification) { needsDisplay = true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hovered = false }
    }

    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let hover = hovered && isEnabled
        let face = faceSize
        let x = bounds.midX - face.width / 2
        switch purpose {
        case .start:
            // Keep the bottom edge anchored to the Dock. Leave the inside empty.
            let rect = NSRect(x: x, y: bounds.maxY - face.height, width: face.width, height: face.height)
            let radius = (face.height - 1) / 2
            let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                                       xRadius: radius, yRadius: radius)
            Surface.backdrop(hovered: hover).setFill()
            outline.fill()
            let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            NSColor.white.withAlphaComponent(contrast ? 0.75 : hover ? 0.28 : 0.16).setStroke()
            outline.stroke()
        case .cancel, .finish:
            let color = purpose == .cancel
                ? NSColor(white: isHighlighted ? 0.18 : hover ? 0.38 : 0.26, alpha: 1)
                : (isHighlighted ? NSColor.white : hover ? Surface.highlight : Surface.azure)
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - face.height / 2,
                                        width: face.width, height: face.height)).fill()
            let mark = NSBezierPath()
            mark.lineWidth = 2
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            if purpose == .cancel {
                NSColor.white.setStroke()
                mark.move(to: NSPoint(x: bounds.midX - 3.5, y: bounds.midY - 3.5))
                mark.line(to: NSPoint(x: bounds.midX + 3.5, y: bounds.midY + 3.5))
                mark.move(to: NSPoint(x: bounds.midX + 3.5, y: bounds.midY - 3.5))
                mark.line(to: NSPoint(x: bounds.midX - 3.5, y: bounds.midY + 3.5))
            } else {
                NSColor.black.setStroke()
                mark.move(to: NSPoint(x: bounds.midX - 4.5, y: bounds.midY))
                mark.line(to: NSPoint(x: bounds.midX - 1.5, y: bounds.midY + 3.25))
                mark.line(to: NSPoint(x: bounds.midX + 4.5, y: bounds.midY - 3.25))
            }
            mark.stroke()
        }
    }

    override var isFlipped: Bool { true }
}

class Surface: NSView {
    static let azure = NSColor(srgbRed: 0.46, green: 0.73, blue: 1, alpha: 1)
    static let highlight = NSColor(srgbRed: 0.70, green: 0.86, blue: 1, alpha: 1)
    override var isFlipped: Bool { true }

    static func backdrop(hovered: Bool = false) -> NSColor {
        let workspace = NSWorkspace.shared
        if workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast {
            return .black
        }
        return .black.withAlphaComponent(hovered ? 0.84 : 0.74)
    }

    init(size: NSSize, radius: CGFloat) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        displayOptionsChanged()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @objc private func displayOptionsChanged(_ notification: Notification? = nil) {
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        layer?.backgroundColor = Self.backdrop().cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(contrast ? 0.7 : 0.16).cgColor
        needsDisplay = true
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
    }

    var state: State = .preparing {
        didSet {
            samples = Array(repeating: 0, count: Self.barCount)
            setAccessibilityValue(state.rawValue)
            needsDisplay = true
        }
    }
    private static let barCount = 10
    private var samples = [CGFloat](repeating: 0, count: MicrophoneView.barCount)
    var showsActions = false {
        didSet {
            guard showsActions != oldValue else { return }
            // Include both actions immediately, even when a quick second
            // press arrives before the initial reveal has finished.
            layer?.mask = nil
            needsDisplay = true
        }
    }

    init() {
        super.init(size: NSSize(width: 100, height: 38), radius: 19)
    }

    /// Reveal the meter without moving the hit target during a quick tap.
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
        guard state == .listening || state == .matching || state == .handsFree || state == .sample,
              value.isFinite else { return }
        // AudioFeed maps -60…-10 dBFS to 0…1. Ignore quiet room noise below
        // -48 dBFS for display only. Never filter audio sent to recognition.
        let level = value >= 0.24 ? CGFloat(min(1, value)) : 0
        if level == 0 && samples.allSatisfy({ $0 == 0 }) { return }
        samples.removeFirst()
        samples.append(level)
        // Bridge short gaps between syllables, then settle back to the low bars.
        if samples.suffix(3).allSatisfy({ $0 == 0 }) {
            samples = Array(repeating: 0, count: Self.barCount)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // The first tap can still become a double tap. Turn blue only when
        // recording starts, and keep the resting shape visible in silence.
        (state == .preparing ? NSColor.lightGray : Self.azure).setFill()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let hasSound = samples.contains { $0 > 0 }
        let count = showsActions ? 7 : 2 * Self.barCount - 1
        let center = count / 2
        let start = bounds.midX - CGFloat(center) * 4 - 1.25
        for i in 0..<count {
            // Mirror the held waveform. Scroll the newest samples between × and ✓.
            let distance = abs(center - i)
            let amplitude = samples[showsActions ? samples.count - count + i : samples.count - 1 - distance]
            let energy = reduced && hasSound ? (i.isMultiple(of: 2) ? 0.3 : 0.65) : amplitude
            let taper = CGFloat(distance) / CGFloat(center)
            let resting: CGFloat = i.isMultiple(of: 2) ? 4 : 6
            let height = max(resting, 3 + (energy * (18 - 10 * taper)).rounded())
            let bar = NSRect(x: start + CGFloat(i) * 4, y: bounds.midY - height / 2, width: 2.5, height: height)
            NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()
        }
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
