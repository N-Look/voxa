import AppKit
import CryptoKit
import SwiftUI
import XCTest
@testable import FlowLocal

struct TemporaryKey: LocalKeyStore {
    let secret = SymmetricKey(size: .bits256)
    func key(create: Bool) throws -> SymmetricKey { secret }
    func remove() throws {}
}

extension XCTestCase {
    @MainActor
    func testHistory(directory: URL? = nil, keys: TemporaryKey = TemporaryKey(),
                     defaults: UserDefaults? = nil) throws -> DictationHistory {
        let root = directory ?? FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        if directory == nil { addTeardownBlock { try? FileManager.default.removeItem(at: root) } }
        let suite = UUID().uuidString
        let settings = try XCTUnwrap(defaults ?? UserDefaults(suiteName: suite))
        if defaults == nil { addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) } }
        return DictationHistory(store: HistoryStore(directory: root, keys: keys), defaults: settings)
    }
}

final class HistoryTests: XCTestCase {
    private func directory() -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    @MainActor
    func testOnlyTimeAndFinalTextAreStoredEncryptedAcrossLaunches() async throws {
        let root = directory(), key = TemporaryKey()
        let history = try testHistory(directory: root, keys: key)
        history.refresh()
        await history.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        let time = Date(), phrase = "A very private line.\nCafé by the lake 🌅"
        history.recorder()?(phrase, time)
        await history.flush()
        XCTAssertNil(history.issue)
        let vault = LocalVault(directory: root, fileName: "Dictations.v1", context: "Flow Local / History / 1", keys: key)
        let sealed = try Data(contentsOf: vault.file)
        XCTAssertNil(sealed.range(of: Data(phrase.utf8)))
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: vault.read()) as? [[String: Any]])
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(Set(decoded[0].keys), ["time", "text"])
        XCTAssertEqual(decoded[0]["text"] as? String, phrase)
        let attrs = try FileManager.default.attributesOfItem(atPath: vault.file.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        XCTAssertTrue(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let relaunch = try testHistory(directory: root, keys: key)
        relaunch.refresh()
        await relaunch.flush()
        XCTAssertEqual(relaunch.entries.first?.text, phrase)
        XCTAssertEqual(relaunch.entries.first?.time, time)
        XCTAssertNotEqual(relaunch.entries.first?.id, history.entries.first?.id)
    }

    func testSevenDaysCutoffOnRelaunchRewritesTheFileAndRemovesItWhenEmpty() async throws {
        let root = directory(), key = TemporaryKey()
        let store = HistoryStore(directory: root, keys: key)
        let start = Date()
        _ = try await store.apply(.append(.init(time: start, text: "A")), now: start)
        _ = try await store.apply(.append(.init(time: start.addingTimeInterval(1), text: "B")), now: start)
        let end = start.addingTimeInterval(DictationEntry.lifetime)
        let first = try await store.apply(.refresh, now: end.addingTimeInterval(-0.01))
        XCTAssertEqual(first.map(\.text), ["B", "A"])
        let reopened = HistoryStore(directory: root, keys: key)
        let second = try await reopened.apply(.refresh, now: end)
        XCTAssertEqual(second.map(\.text), ["B"])
        let persisted = try await HistoryStore(directory: root, keys: key).apply(.refresh, now: start)
        XCTAssertEqual(persisted.map(\.text), ["B"])
        let expired = try await reopened.apply(.refresh, now: end.addingTimeInterval(1))
        XCTAssertTrue(expired.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @MainActor
    func testIdleAppExpiresAnEntryEvenWhenPaused() async throws {
        let history = try testHistory()
        history.recorder()?("Almost gone", Date().addingTimeInterval(0.8 - DictationEntry.lifetime))
        await history.flush()
        XCTAssertEqual(history.entries.count, 1)
        history.setEnabled(false)
        let end = ContinuousClock.now + .seconds(3)
        while !history.entries.isEmpty, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertTrue(history.entries.isEmpty)
    }

    @MainActor
    func testPauseClearAndLockInvalidateOutstandingHoldsAndPreserveOrdering() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = try testHistory(defaults: defaults)
        let now = Date()
        let first = try XCTUnwrap(history.recorder())
        history.setEnabled(false)
        XCTAssertNil(history.recorder())
        XCTAssertFalse(try testHistory(defaults: defaults).enabled)
        history.setEnabled(true)
        first("Do not resurrect", now)
        history.recorder()?("  \n", now)
        let beforeClear = try XCTUnwrap(history.recorder())
        for i in 1...20 { history.recorder()?("Earlier hold \(i)", now) }
        history.clear()
        beforeClear("Stale", now)
        for i in 1...6 { history.recorder()?("New \(i)", now) }
        await history.flush()
        let expected = (1...6).reversed().map { "New \($0)" }
        XCTAssertEqual(history.entries.map(\.text), expected)
        let beforeLock = history.recorder()
        history.suspend()
        XCTAssertNil(history.recorder())
        XCTAssertTrue(history.entries.isEmpty)
        history.wake()
        beforeLock?("While suspended", now)
        await history.flush()
        XCTAssertEqual(history.entries.map(\.text), expected)
        history.delete(history.entries[3].id)
        await history.flush()
        XCTAssertEqual(history.entries.map(\.text), expected.filter { $0 != "New 3" })
        history.clear()
        await history.flush()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(history.hasPendingChanges)
    }

    @MainActor
    func testWrongKeyDoesNotSilentlyOverwriteHistoryAndExplicitClearRecovers() async throws {
        let root = directory()
        let history = try testHistory(directory: root)
        history.recorder()?("Keep", Date())
        await history.flush()
        let file = root.appending(path: "Dictations.v1")
        let original = try Data(contentsOf: file)
        let other = try testHistory(directory: root)
        other.recorder()?("New", Date())
        await other.flush()
        XCTAssertNotNil(other.issue)
        XCTAssertTrue(other.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), original)
        other.clear()
        await other.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(other.issue)
        other.recorder()?("Fresh", Date())
        await other.flush()
        XCTAssertEqual(other.entries.map(\.text), ["Fresh"])
    }

    func testSearchGroupsLocalCalendarDaysAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Port_of_Spain"))
        let midnight = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 9, day: 20)))
        let entries = [DictationEntry(time: midnight, text: "Café downtown"),
                       DictationEntry(time: midnight.addingTimeInterval(-1), text: "Meet at the cafe"),
                       DictationEntry(time: midnight.addingTimeInterval(-10), text: "Other")]
        let days = DictationEntry.days(entries, matching: "  CAFE ", calendar: calendar)
        XCTAssertEqual(days.map(\.entries.count), [1, 1])
        XCTAssertEqual(days.first?.id, midnight)
        XCTAssertEqual(days.last?.entries.first?.text, "Meet at the cafe")
        XCTAssertEqual(DictationEntry.days(entries, matching: "", calendar: calendar).map(\.entries.count), [1, 2])
        XCTAssertTrue(DictationEntry.days(entries, matching: "not here", calendar: calendar).isEmpty)
    }

    @MainActor
    func testLongEntryLinkAppearsOnlyWhenTextIsCutOff() {
        _ = NSApplication.shared
        let width: CGFloat = 400
        func height<Content: View>(_ view: Content, then next: Content...) -> CGFloat {
            let host = NSHostingView(rootView: view.frame(width: width))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            for view in next {
                host.rootView = view.frame(width: width)
                host.layoutSubtreeIfNeeded()
            }
            return host.fittingSize.height
        }
        func lines(_ count: Int) -> String { (1...count).map { "\($0). Item" }.joined(separator: "\n") }
        func plain(_ count: Int) -> CGFloat {
            height(Text(verbatim: lines(count)).font(.system(size: 14)).lineSpacing(2))
        }
        func entry(_ text: String, open: Bool = false) -> CGFloat {
            height(HistoryText(text: text, open: .constant(open)))
        }
        // Over 150 characters, but it still wraps to three lines.
        let wrapped = String(repeating: "Fill it in. ", count: 15) + "Done."
        XCTAssertGreaterThan(wrapped.count, 150)
        for count in 1...3 { XCTAssertEqual(entry(lines(count)), plain(count), accuracy: 1) }
        XCTAssertEqual(entry(wrapped), plain(3), accuracy: 1)

        let link = entry(lines(4)) - plain(3)
        XCTAssertGreaterThan(link, 10)
        XCTAssertEqual(entry(lines(9)), plain(3) + link, accuracy: 1)
        XCTAssertEqual(entry(String(repeating: wrapped, count: 3)), plain(3) + link, accuracy: 1)
        XCTAssertEqual(entry(lines(9), open: true), plain(9) + link, accuracy: 1)
        let closed = HistoryText(text: lines(9), open: .constant(false))
        let opened = HistoryText(text: lines(9), open: .constant(true))
        XCTAssertEqual(height(closed, then: opened), plain(9) + link, accuracy: 1)
        XCTAssertEqual(height(closed, then: opened, closed), plain(3) + link, accuracy: 1)
    }
}
