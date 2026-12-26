import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// A single-use destination. Each route is chosen before the first write.
@MainActor
final class Destination {
    enum Route { case direct, paste }

    static var isTrusted: Bool { AXIsProcessTrusted() }
    static var secureInput: Bool { IsSecureEventInputEnabled() }
    static func requestAccess() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    private let pid: pid_t
    private let window: AXUIElement
    private let field: AXUIElement
    private let route: Route
    private var selection: NSRange?
    private var point: InsertionPoint?
    private var attempted = false
    private var inserted: InsertionPoint?
    private var insertedRange: NSRange?
    private var replacement: String?
    var anotherHold: () -> Bool = { false }
    var adaptToSentence = false

    private init(pid: pid_t, window: AXUIElement, field: AXUIElement, route: Route,
                 selection: NSRange?, point: InsertionPoint?) {
        self.pid = pid
        self.window = window
        self.field = field
        self.route = route
        self.selection = selection
        self.point = point
    }

    struct Capture {
        let target: Destination?
        let problem: String?
        let blocksHistory: Bool
        init(_ target: Destination) { self.target = target; problem = nil; blocksHistory = false }
        init(_ problem: String, blocksHistory: Bool = false) {
            target = nil
            self.problem = problem
            self.blocksHistory = blocksHistory
        }
    }

    static func capture(front: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) -> Capture {
        guard !secureInput else { return Capture("Secure input is active.", blocksHistory: true) }
        guard isTrusted else { return Capture("Enable Accessibility for Flow Local to paste.") }
        guard let front, front.processIdentifier > 0, front.processIdentifier != getpid()
        else { return Capture("Click a text field before finishing.") }

        let pid = front.processIdentifier
        let isCodex = front.bundleIdentifier == "com.openai.codex"
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        let focused = app.element(kAXFocusedUIElementAttribute)
            ?? AXUIElementCreateSystemWide().element(kAXFocusedUIElementAttribute)
        let host = app.element(kAXFocusedWindowAttribute) ?? focused?.element(kAXWindowAttribute)
        guard let window = host else { return Capture("Couldn’t identify the active window.") }
        // Some Codex builds expose the composer only as the focused web view.
        // Keep its window identity even if the text range isn't exposed.
        guard let field = focused ?? (isCodex ? window : nil) else {
            return Capture("No focused text field.")
        }
        AXUIElementSetMessagingTimeout(field, 0.2)
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid else {
            return Capture("Couldn’t verify the focused app.")
        }
        let role: String
        let subrole: CFTypeRef?
        do {
            guard let name = try field.attribute(kAXRoleAttribute) as? String else {
                return Capture("Couldn’t identify the focused control.", blocksHistory: true)
            }
            role = name
            subrole = try field.attribute(kAXSubroleAttribute)
        } catch {
            return Capture("Couldn’t verify the focused control.", blocksHistory: true)
        }
        let enabled = try? field.attribute(kAXEnabledAttribute)
        guard accepts(role: role, subrole: subrole, enabled: enabled, codex: isCodex) else {
            return Capture("The focused control can’t receive dictation.", blocksHistory: true)
        }

        let selection = field.selectedRange
        if field.hasMultipleSelections { return Capture("Select only one insertion point.") }
        let point = selection.flatMap { field.point(for: $0) }
        let route = route(isCodex: isCodex, canReplace: field.canSet(kAXSelectedTextAttribute),
                          hasExactPoint: point != nil)
        guard !secureInput, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            return Capture("Focus changed while finishing.", blocksHistory: true)
        }
        return Capture(Destination(pid: pid, window: window, field: field, route: route,
                                   selection: selection, point: point))
    }

    nonisolated static func route(isCodex: Bool, canReplace: Bool, hasExactPoint: Bool) -> Route {
        // A rich editor can advertise AXSelectedText yet ignore the write.
        // Pasting into Codex runs the composer's normal input and undo handlers.
        !isCodex && canReplace && hasExactPoint ? .direct : .paste
    }

    nonisolated static func accepts(role: String, subrole: CFTypeRef?,
                                    enabled: CFTypeRef? = nil, codex: Bool = false) -> Bool {
        if let enabled, enabled as? Bool != true { return false }
        let text = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
        let webContainer = codex && ["AXWebArea", "AXGroup", "AXScrollArea", "AXWindow",
                                      "AXApplication", "AXUnknown"].contains(role)
        guard text || webContainer else { return false }
        guard let subrole else { return true }
        guard let name = subrole as? String,
              !name.localizedCaseInsensitiveContains("secure"),
              !name.localizedCaseInsensitiveContains("password") else { return false }
        return codex || name == kAXUnknownSubrole || name == kAXSearchFieldSubrole
    }

    var screen: NSScreen? {
        guard let main = NSScreen.screens.first,
              let raw = try? field.attribute(kAXPositionAttribute),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(raw as! AXValue, .cgPoint, &point) else { return nil }
        let origin = NSPoint(x: point.x, y: main.frame.maxY - point.y)
        return NSScreen.screens.first { $0.frame.contains(origin) }
    }

    private func sameField(as other: Destination) -> Bool {
        pid == other.pid && CFEqual(window, other.window) && CFEqual(field, other.field)
    }

    private func isCurrent() -> Bool {
        guard let now = Self.capture().target, sameField(as: now) else { return false }
        if let selection, selection != now.selection { return false }
        if let point, point != now.point { return false }
        return true
    }

    func rebase(after previous: Destination) {
        guard !attempted, sameField(as: previous), selection == previous.selection,
              point == previous.point, let end = previous.insertedRange else { return }
        selection = end
        point = previous.inserted
    }

    func insert(_ text: String) async -> InsertionResult {
        guard !attempted, !Task.isCancelled else { return .refused }
        attempted = true
        guard isCurrent() else { return .refused }

        // Spacing uses only adjacent characters.
        let left = selection.flatMap { field.character(at: $0.location - 1, length: point?.documentLength) }
        let right = selection.flatMap { field.character(at: NSMaxRange($0), length: point?.documentLength) }
        let before = adaptToSentence && left == " " ? selection.flatMap {
            field.character(at: $0.location - 2, length: point?.documentLength)
        } : nil
        guard let replacement = InsertionPoint.spaced(text, left: left, right: right, beforeSpace: before,
                                                      adapt: adaptToSentence) else { return .refused }
        let end = point?.afterInserting(replacement)
        if route == .paste {
            let expectedRange = selection.map { NSRange(location: $0.location + replacement.utf16.count, length: 0) }
            return await LocalPaste.perform(replacement, pid: pid, validate: isCurrent, anotherHold: anotherHold) {
                guard let expectedRange, let result = Self.capture().target,
                      self.sameField(as: result), result.selection == expectedRange,
                      end == nil || result.point == end else { return false }
                self.inserted = result.point
                self.insertedRange = expectedRange
                self.replacement = replacement
                return true
            }
        }

        guard let point, let end, !Task.isCancelled, isCurrent() else { return .refused }
        guard AXUIElementSetAttributeValue(
            field, kAXSelectedTextAttribute as CFString, replacement as CFString
        ) == .success else { return .unverified }

        // Allow the editor to publish its new selection. Never retry a write.
        for delay in [0, 30, 80, 120] {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return .unverified }
            }
            guard let result = Self.capture().target, sameField(as: result) else { return .unverified }
            guard result.point?.documentLength == end.documentLength else { continue }
            if result.point != end {
                let range = NSRange(location: point.range.location, length: replacement.utf16.count)
                guard result.selection == range, field.collapseSelection(at: end.range.location),
                      field.selectedRange == end.range else { continue }
            }
            inserted = end
            insertedRange = end.range
            self.replacement = replacement
            return .inserted
        }
        return .unverified
    }

    var correctionProbe: CorrectionProbe? {
        guard let inserted, let replacement, let span = CorrectionSpan(text: replacement, end: inserted)
        else { return nil }
        let reader = FieldReader(pid: pid, window: window, field: field, span: span)
        return CorrectionProbe(span: span) { [pid] in
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  !IsSecureEventInputEnabled(), Self.isTrusted else { return nil }
            // A slow editor must never block the next key press or release.
            let work = Task.detached(priority: .utility) { reader.snapshot() }
            let value = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  !IsSecureEventInputEnabled(), !Task.isCancelled else { return nil }
            return value
        }
    }
}

/// A read-only identity snapshot. All AX calls for an observation run serially
/// off the main actor. No paste or full-document fallback for opaque editors.
private struct FieldReader: @unchecked Sendable {
    let pid: pid_t
    let window: AXUIElement
    let field: AXUIElement
    let span: CorrectionSpan

    func snapshot() -> String? {
        guard !Task.isCancelled else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let focused = app.element(kAXFocusedUIElementAttribute), CFEqual(focused, field),
              let host = app.element(kAXFocusedWindowAttribute), CFEqual(host, window) else { return nil }
        AXUIElementSetMessagingTimeout(focused, 0.08)
        do {
            guard let role = try focused.attribute(kAXRoleAttribute) as? String,
                  [kAXTextFieldRole, kAXTextAreaRole].contains(role),
                  try Destination.accepts(role: role, subrole: focused.attribute(kAXSubroleAttribute),
                                          enabled: focused.attribute(kAXEnabledAttribute)),
                  !focused.hasMultipleSelections, let selection = focused.selectedRange,
                  let point = focused.point(for: selection), let range = span.range(at: point),
                  !Task.isCancelled, !IsSecureEventInputEnabled() else { return nil }
            var bounds = CFRange(location: range.location, length: range.length)
            var value: CFTypeRef?
            guard let parameter = AXValueCreate(.cfRange, &bounds),
                  AXUIElementCopyParameterizedAttributeValue(focused, kAXStringForRangeParameterizedAttribute as CFString,
                                                            parameter, &value) == .success,
                  let text = value as? String, text.utf16.count == range.length else { return nil }
            return text
        } catch { return nil }
    }
}

private extension AXUIElement {
    enum ReadError: Error { case unavailable }

    func attribute(_ name: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(self, name as CFString, &value) {
        case .success: return value
        case .attributeUnsupported, .noValue: return nil
        default: throw ReadError.unavailable
        }
    }

    func element(_ name: String) -> AXUIElement? {
        guard let value = try? attribute(name), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    func canSet(_ name: String) -> Bool {
        var writable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, name as CFString, &writable) == .success
            && writable.boolValue
    }

    var hasMultipleSelections: Bool {
        guard let ranges = try? attribute(kAXSelectedTextRangesAttribute) as? [CFTypeRef] else { return false }
        return ranges.count > 1
    }

    var selectedRange: NSRange? {
        guard let value = try? attribute(kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range),
              range.location >= 0, range.length >= 0,
              range.location < NSNotFound - range.length else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    func point(for range: NSRange) -> InsertionPoint? {
        guard let length = try? attribute(kAXNumberOfCharactersAttribute) as? Int else { return nil }
        return InsertionPoint(range: range, documentLength: length)
    }

    func character(at index: Int, length: Int?) -> Character? {
        guard index >= 0, index < (length ?? NSNotFound - 1) else { return nil }
        var range = CFRange(location: index, length: 1)
        var raw: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(
                self, kAXStringForRangeParameterizedAttribute as CFString, parameter, &raw
              ) == .success else { return nil }
        return (raw as? String)?.first
    }

    func collapseSelection(at offset: Int) -> Bool {
        var range = CFRange(location: offset, length: 0)
        guard canSet(kAXSelectedTextRangeAttribute),
              let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(self, kAXSelectedTextRangeAttribute as CFString, value)
            == .success
    }
}
