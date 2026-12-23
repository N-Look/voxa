import AppKit
import ApplicationServices

/// A single-use destination captured at key down. Only the selection can be written.
@MainActor
final class Destination {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    private let pid: pid_t
    private let window: AXUIElement
    private let field: AXUIElement
    private var point: InsertionPoint
    private var attempted = false
    private var inserted: InsertionPoint?

    private init(pid: pid_t, window: AXUIElement, field: AXUIElement, point: InsertionPoint) {
        self.pid = pid
        self.window = window
        self.field = field
        self.point = point
    }

    static func capture() -> Destination? {
        guard isTrusted, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid > 0, pid != getpid() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        guard let field = app.element(kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(field, 0.2)

        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
              field.isWritableText,
              let window = field.element(kAXWindowAttribute),
              let frontWindow = app.element(kAXFocusedWindowAttribute),
              CFEqual(window, frontWindow),
              let point = field.insertionPoint,
              let stillFocused = app.element(kAXFocusedUIElementAttribute),
              CFEqual(field, stillFocused),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        return Destination(pid: pid, window: window, field: field, point: point)
    }

    /// Reject secure fields and unfamiliar custom subroles before inspecting ranges.
    nonisolated static func accepts(role: String, subrole: CFTypeRef?, enabled: CFTypeRef? = nil) -> Bool {
        guard role == kAXTextFieldRole || role == kAXTextAreaRole else { return false }
        if let enabled, enabled as? Bool != true { return false }
        guard let subrole else { return true }
        guard let name = subrole as? String else { return false }
        return name == kAXUnknownSubrole || name == kAXSearchFieldSubrole
    }

    /// Accessibility coordinates start at the top left of the primary display.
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

    func rebase(after previous: Destination) {
        guard !attempted else { return }
        let same = sameField(as: previous)
        point.rebase(sameField: same, from: previous.point, to: previous.inserted)
    }

    func insert(_ text: String) -> InsertionResult {
        guard !attempted else { return .refused }
        attempted = true
        guard let current = Self.capture(), sameField(as: current), point == current.point else {
            return .refused
        }

        // Never request the document or the selected text. Only the two boundary
        // characters are useful for joining consecutive holds and manual edits.
        let left = field.character(at: point.range.location - 1, length: point.documentLength)
        let right = field.character(at: NSMaxRange(point.range), length: point.documentLength)
        guard let replacement = InsertionPoint.spaced(text, left: left, right: right),
              let end = point.afterInserting(replacement),
              let verified = Self.capture(), sameField(as: verified), point == verified.point else {
            return .refused
        }
        guard AXUIElementSetAttributeValue(
                field, kAXSelectedTextAttribute as CFString, replacement as CFString
              ) == .success else { return .unverified }

        // Most controls move the caret themselves. Some leave the inserted text
        // selected. Collapse that exact selection only, never a different one.
        guard let result = Self.capture(), sameField(as: result),
              result.point.documentLength == end.documentLength else { return .unverified }
        if result.point != end {
            let selection = NSRange(location: point.range.location, length: replacement.utf16.count)
            guard result.point.range == selection, field.collapseSelection(at: end.range.location),
                  field.insertionPoint == end else { return .unverified }
        }
        inserted = end
        return .inserted
    }
}

private extension AXUIElement {
    func attribute(_ name: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(self, name as CFString, &value) {
        case .success: return value
        case .attributeUnsupported, .noValue: return nil
        default: throw ReadError.unavailable
        }
    }

    enum ReadError: Error { case unavailable }

    func element(_ name: String) -> AXUIElement? {
        guard let value = try? attribute(name), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    var isWritableText: Bool {
        do {
            guard let role = try attribute(kAXRoleAttribute) as? String,
                  try Destination.accepts(role: role, subrole: attribute(kAXSubroleAttribute),
                                          enabled: attribute(kAXEnabledAttribute)) else { return false }
            return canSet(kAXSelectedTextAttribute)
        } catch {
            // A failed subrole read is different from the absence of a subrole.
            return false
        }
    }

    func canSet(_ name: String) -> Bool {
        var writable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, name as CFString, &writable) == .success
            && writable.boolValue
    }

    var insertionPoint: InsertionPoint? {
        do {
            guard let length = try attribute(kAXNumberOfCharactersAttribute) as? Int,
                  let raw = try attribute(kAXSelectedTextRangeAttribute),
                  let range = Self.range(raw) else { return nil }
            if let rawRanges = try attribute(kAXSelectedTextRangesAttribute) {
                guard let ranges = rawRanges as? [CFTypeRef], ranges.count == 1,
                      Self.range(ranges[0]) == range else { return nil }
            }
            return InsertionPoint(range: range, documentLength: length)
        } catch {
            return nil
        }
    }

    static func range(_ value: CFTypeRef) -> NSRange? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    func character(at index: Int, length: Int) -> Character? {
        guard index >= 0, index < length else { return nil }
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
