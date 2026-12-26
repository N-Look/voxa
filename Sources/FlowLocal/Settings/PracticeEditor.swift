import AppKit
import SwiftUI

/// Only the dedicated practice field may receive text within Flow Local.
/// This works before Accessibility is granted, without simulating keystrokes.
@MainActor
enum EditorTarget: InsertionTarget {
    case external(Destination)
    case practice(PracticeInsertion)

    func insert(_ text: String) async -> InsertionResult {
        switch self {
        case .external(let destination): await destination.insert(text)
        case .practice(let field): field.insert(text)
        }
    }

    var correctionProbe: CorrectionProbe? {
        switch self {
        case .external(let destination): destination.correctionProbe
        case .practice(let field): field.correctionProbe
        }
    }

    func rebase(after previous: EditorTarget) {
        switch (self, previous) {
        case let (.external(target), .external(old)): target.rebase(after: old)
        case let (.practice(target), .practice(old)): target.rebase(after: old)
        default: break
        }
    }
}

@MainActor
final class PracticeInsertion {
    private weak var view: PracticeTextView?
    private var point: InsertionPoint
    private var inserted: InsertionPoint?
    private var replacement: String?
    private let adaptToSentence: Bool

    init?(_ editor: PracticeTextView, adaptToSentence: Bool = true) {
        guard editor.window?.firstResponder === editor, editor.window?.isKeyWindow == true,
              let point = editor.point else { return nil }
        self.view = editor
        self.point = point
        self.adaptToSentence = adaptToSentence
    }

    func insert(_ text: String) -> InsertionResult {
        guard !Task.isCancelled, let view, view.window?.isKeyWindow == true,
              view.window?.firstResponder === view, view.point == point else { return .refused }
        let backing = view.string as NSString
        let start = point.range.location, end = NSMaxRange(point.range)
        let left = start > 0 ? backing.substring(with: backing.rangeOfComposedCharacterSequence(at: start - 1)).first : nil
        let right = end < backing.length ? backing.substring(with: backing.rangeOfComposedCharacterSequence(at: end)).first : nil
        let before = left == " " && start > 1
            ? backing.substring(with: backing.rangeOfComposedCharacterSequence(at: start - 2)).first : nil
        guard let replacement = InsertionPoint.spaced(text, left: left, right: right, beforeSpace: before,
                                                      adapt: adaptToSentence) else { return .refused }
        view.insertTake(replacement, range: point.range)
        guard let actual = view.point, actual == point.afterInserting(replacement) else { return .unverified }
        inserted = actual
        self.replacement = replacement
        return .inserted
    }

    var correctionProbe: CorrectionProbe? {
        guard let inserted, let replacement,
              let span = CorrectionSpan(text: replacement, end: inserted) else { return nil }
        return CorrectionProbe(span: span) { [weak view] in
            guard let view, view.window?.isKeyWindow == true, view.window?.firstResponder === view,
                  !view.hasMarkedText(), view.selectedRanges.count == 1,
                  let current = view.point, let range = span.range(at: current) else { return nil }
            return (view.string as NSString).substring(with: range)
        }
    }

    func rebase(after previous: PracticeInsertion) {
        point.rebase(sameField: view === previous.view, from: previous.point, to: previous.inserted)
    }
}

final class PracticeTextView: NSTextView {
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
    var point: InsertionPoint? { InsertionPoint(range: selectedRange(), documentLength: string.utf16.count) }

    func insertTake(_ text: String, range: NSRange) {
        // Multiple queue completions can arrive within the same event. Keep
        // each dictation separate from typing and from its neighbours.
        breakUndoCoalescing()
        let independent = history.groupingLevel == 0
        if independent {
            history.groupsByEvent = false
            history.beginUndoGrouping()
        }
        insertText(text, replacementRange: range)
        breakUndoCoalescing()
        if independent {
            history.endUndoGrouping()
            history.groupsByEvent = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let hint = "Click here and use your shortcut…" as NSString
        hint.draw(at: NSPoint(x: 13, y: 11), withAttributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.placeholderTextColor
        ])
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    func clear() {
        string = ""
        history.removeAllActions()
        needsDisplay = true
    }
}

struct PracticeEditor: NSViewRepresentable {
    let app: AppController

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = PracticeTextView(frame: scroll.contentView.bounds)
        editor.font = .systemFont(ofSize: 15)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width: 8, height: 11)
        editor.setAccessibilityLabel("Practice dictation")
        scroll.documentView = editor
        app.practice = editor
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}

    static func dismantleNSView(_ view: NSScrollView, coordinator: ()) {
        (view.documentView as? PracticeTextView)?.clear()
    }
}
