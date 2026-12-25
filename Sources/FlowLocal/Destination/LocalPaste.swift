import AppKit
import Carbon.HIToolbox

/// A private in-memory snapshot. Never replace unreadable, concealed or promised
/// data, and never restore over a newer copy made by the user.
@MainActor
final class ClipboardLease {
    private let board: NSPasteboard
    private var original: [NSPasteboardItem] = []
    private var generation: Int
    private var owned = false
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    init?(_ board: NSPasteboard) {
        self.board = board
        generation = board.changeCount
        guard board.accessBehavior != .alwaysDeny, let items = board.pasteboardItems else { return nil }
        var budget = 32 * 1024 * 1024
        for item in items {
            guard !item.types.isEmpty, !item.types.contains(where: {
                $0.rawValue == "org.nspasteboard.ConcealedType" ||
                $0.rawValue.localizedCaseInsensitiveContains("filepromise") ||
                $0.rawValue.localizedCaseInsensitiveContains("file-promise")
            }) else { return nil }
            let stored = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= budget,
                      stored.setData(data, forType: type) else { return nil }
                budget -= data.count
            }
            original.append(stored)
        }
        guard board.changeCount == generation else { return nil }
    }

    func stage(_ text: String) -> Bool {
        let item = NSPasteboardItem()
        guard !owned, item.setString(text, forType: .string),
              item.setData(Data(), forType: Self.transient),
              board.changeCount == generation else { return false }
        generation = board.prepareForNewContents(with: .currentHostOnly)
        owned = true
        guard board.writeObjects([item]) else { restore(); return false }
        generation = board.changeCount
        return true
    }

    var isCurrent: Bool { owned && generation == board.changeCount }

    func restore() {
        guard isCurrent else { return }
        owned = false
        board.prepareForNewContents(with: .currentHostOnly)
        if !original.isEmpty { board.writeObjects(original) }
        original.removeAll()
    }
}

@MainActor
enum LocalPaste {
    private static var current: ClipboardLease?
    private static var shortcutReleased: Bool {
        let held = CGEventSource.flagsState(.hidSystemState)
        return held.isDisjoint(with: [.maskControl, .maskAlternate, .maskCommand, .maskShift])
    }

    static func restoreIfNeeded() {
        current?.restore()
        current = nil
    }

    /// Do not spend the two-second release timeout on another dictation.
    /// It is common to press again while a previous final result is arriving.
    struct ReleaseWait {
        private var deadline: ContinuousClock.Instant
        init(start: ContinuousClock.Instant) { deadline = start + .seconds(2) }

        mutating func expired(at now: ContinuousClock.Instant, anotherHold: Bool) -> Bool {
            if anotherHold { deadline = now + .seconds(2) }
            return now >= deadline
        }
    }

    /// Keyboard events are directed only to the verified local process.
    /// Never send Return and never fall back to a second write after posting.
    static func perform(_ text: String, pid: pid_t, validate: () -> Bool, anotherHold: () -> Bool,
                        didPaste: () -> Bool) async -> InsertionResult {
        var wait = ReleaseWait(start: .now)
        while !shortcutReleased {
            if Task.isCancelled { return .refused }
            if wait.expired(at: .now, anotherHold: anotherHold()) {
                return .blocked("Release all shortcut keys to paste.")
            }
            do { try await Task.sleep(for: .milliseconds(15)) } catch { return .refused }
        }
        guard !Task.isCancelled, validate() else { return .refused }
        guard CGPreflightPostEventAccess() else {
            return .blocked("Enable Accessibility for Flow Local to paste.")
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return .blocked("Couldn’t create the Paste shortcut.") }
        down.flags = .maskCommand
        up.flags = .maskCommand

        guard current == nil, let lease = ClipboardLease(.general) else {
            return .blocked("Couldn’t preserve the clipboard. Check paste access.")
        }
        // Reading the clipboard can display a system prompt. Check focus again.
        guard !Task.isCancelled, shortcutReleased, validate() else { return .refused }
        guard lease.stage(text) else { return .blocked("The clipboard changed before paste.") }
        current = lease
        defer { restoreIfNeeded() }
        guard !Task.isCancelled, validate(), shortcutReleased, lease.isCurrent else { return .refused }
        down.postToPid(pid)
        up.postToPid(pid)

        // Editor processes service Paste asynchronously. For opaque fields
        // allow time for consumption before restoring prior clipboard contents.
        for delay in [50, 80, 120, 200] {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return .posted }
            if didPaste() { return .inserted }
            if !lease.isCurrent { return .unverified }
        }
        return .posted
    }
}
