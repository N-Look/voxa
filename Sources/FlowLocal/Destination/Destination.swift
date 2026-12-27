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
    /// False when the app names only its window or a container, not the text field.
    private let exact: Bool
    private let route: Route
    /// Each line pasted into a spreadsheet's cell grid would fill another cell.
    private let grid: Bool
    var selection: NSRange?
    var point: InsertionPoint?
    private var attempted = false
    var inserted: InsertionPoint?
    var insertedRange: NSRange?
    private var replacement: String?
    var anotherHold: () -> Bool = { false }
    var adaptToSentence = false

    init(pid: pid_t, window: AXUIElement, field: AXUIElement, exact: Bool, route: Route, grid: Bool,
                 selection: NSRange?, point: InsertionPoint?) {
        self.pid = pid
        self.window = window
        self.field = field
        self.exact = exact
        self.route = route
        self.grid = grid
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
        guard isTrusted else { return Capture("Enable Accessibility for Voxa to paste.") }
        guard let front, front.processIdentifier > 0, front.processIdentifier != getpid()
        else { return Capture("Click a text field before finishing.") }
        guard !remoteScreens.contains(front.bundleIdentifier ?? "") else {
            return Capture("Voxa can’t paste into a remote screen.", blocksHistory: true)
        }

        let pid = front.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        let focused = app.element(kAXFocusedUIElementAttribute)
            ?? AXUIElementCreateSystemWide().element(kAXFocusedUIElementAttribute)
        let host = app.element(kAXFocusedWindowAttribute) ?? focused?.element(kAXWindowAttribute)
        guard let window = host else { return Capture("Couldn’t identify the active window.") }
        // Chrome, Electron and other custom editors often report no focused field.
        // Keep the window's identity and let the app route Command-V to its cursor.
        let field = focused ?? window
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
        guard accepts(role: role, subrole: subrole, enabled: enabled) else {
            return Capture("The focused control can’t receive dictation.", blocksHistory: true)
        }

        // A container's range describes the page, not the insertion point.
        let exact = textRoles.contains(role), grid = role == gridRole
        let selection = exact ? field.selectedRange : nil
        if exact, field.hasMultipleSelections { return Capture("Select only one insertion point.") }
        let point = selection.flatMap { field.point(for: $0) }
        let route = route(isWeb: field.isWebContent, canReplace: field.canSet(kAXSelectedTextAttribute),
                          hasExactPoint: point != nil)
        guard !secureInput, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            return Capture("Focus changed while finishing.", blocksHistory: true)
        }
        return Capture(Destination(pid: pid, window: window, field: field, exact: exact, route: route,
                                   grid: grid, selection: selection, point: point))
    }

    nonisolated static func route(isWeb: Bool, canReplace: Bool, hasExactPoint: Bool) -> Route {
        // Web editors advertise AXSelectedText, but WebKit ignores the write.
        // Pasting runs the page's normal input and undo handlers.
        !isWeb && canReplace && hasExactPoint ? .direct : .paste
    }

    /// Chromium, WebKit and Gecko add DOM attributes to everything inside a page.
    nonisolated static func isWeb(attributes: [String]) -> Bool { attributes.contains { $0.hasPrefix("AXDOM") } }

    private nonisolated static let textRoles: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]
    private nonisolated static let containerRoles: Set<String> = [
        "AXWebArea", "AXGroup", "AXScrollArea", "AXWindow", "AXApplication", "AXUnknown", gridRole
    ]
    private nonisolated static let gridRole = "AXLayoutArea" // Excel reports this for a selected cell.
    /// Command-V would arrive before the text reached the other machine's clipboard.
    private nonisolated static let remoteScreens: Set<String> = [
        "com.apple.ScreenSharing", "com.apple.ScreenContinuity", "com.carriez.rustdesk", "com.microsoft.rdc.macos"
    ]

    /// Containers stand in for editors that don't expose their field. Buttons,
    /// lists and other known controls can't take text.
    nonisolated static func accepts(role: String, subrole: CFTypeRef?, enabled: CFTypeRef? = nil) -> Bool {
        if let enabled, enabled as? Bool != true { return false }
        guard textRoles.contains(role) || containerRoles.contains(role) else { return false }
        guard let subrole else { return true }
        guard let name = subrole as? String else { return false }
        return !name.localizedCaseInsensitiveContains("secure")
            && !name.localizedCaseInsensitiveContains("password")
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
        pid == other.pid && Self.matches(window: window, field: field, exact: exact,
                                         now: (other.window, other.field))
    }

    static func matches(window: AXUIElement, field: AXUIElement, exact: Bool,
                        now: (window: AXUIElement, field: AXUIElement)) -> Bool {
        // The first query can wake a browser's accessibility tree, so the
        // window or page seen at release may resolve to its field a moment later.
        CFEqual(window, now.window) && (!exact || CFEqual(field, now.field))
    }

    private func isCurrent() -> Bool {
        guard let now = Self.capture().target, sameField(as: now) else { return false }
        if let selection, selection != now.selection { return false }
        if let point, point != now.point { return false }
        return true
    }

    func rebase(after previous: Destination) {
        guard !attempted, previous.sameField(as: self) else { return }
        let sameCaret = selection == previous.selection && point == previous.point
        if let end = previous.insertedRange {
            guard sameCaret else { return }
            selection = end
            point = previous.inserted
        } else if !previous.exact || previous.selection == nil || sameCaret {
            // That paste moved the caret but Voxa couldn't confirm where.
            // The window and any known field are still checked.
            selection = nil
            point = nil
        }
    }

    func insert(_ text: String) async -> InsertionResult {
        guard !attempted, !Task.isCancelled else { return .refused }
        attempted = true
        guard isCurrent() else { return .refused }

        let text = grid ? InsertionPoint.singleLine(text) : text
        // Spacing uses only adjacent characters.
        let left = selection.flatMap { field.character(at: $0.location - 1, length: point?.documentLength) }
        let right = selection.flatMap { field.character(at: NSMaxRange($0), length: point?.documentLength) }
        let before = adaptToSentence && left == " " ? selection.flatMap {
            field.character(at: $0.location - 2, length: point?.documentLength)
        } : nil
        guard let replacement = InsertionPoint.spaced(text, left: left, right: right, beforeSpace: before,
                                                      adapt: adaptToSentence) else { return .refused }
        let end = point?.afterInserting(replacement)
        if route == .paste || point == nil {
            let expectedRange = selection.map { NSRange(location: $0.location + replacement.utf16.count, length: 0) }
            return await LocalPaste.perform(replacement, pid: pid, validate: isCurrent, anotherHold: anotherHold) {
                guard let expectedRange, let result = Self.capture().target,
                      self.sameField(as: result), result.selection == expectedRange,
                      end.map({ $0.isReached(by: result.point) }) ?? true else { return false }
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

    var isWebContent: Bool {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(self, &names) == .success else { return false }
        return Destination.isWeb(attributes: names as? [String] ?? [])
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
