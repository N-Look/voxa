import Combine
import Foundation

struct DictationEntry: Identifiable, Codable, Sendable {
    // Keep UI identity out of the file. Even identical dictations made in
    // the same second must be independently selectable and deletable.
    let id = UUID()
    let time: Date
    let text: String
    private enum CodingKeys: CodingKey { case time, text }
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60
    var expires: Date { time.addingTimeInterval(Self.lifetime) }

    struct Day: Identifiable {
        let id: Date
        var entries: [DictationEntry]
    }

    static func days(_ entries: [Self], matching search: String, calendar: Calendar = .current) -> [Day] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var days = [Day]()
        for entry in entries where query.isEmpty || entry.text.localizedStandardContains(query) {
            let day = calendar.startOfDay(for: entry.time)
            if days.last?.id != day { days.append(Day(id: day, entries: [])) }
            days[days.count - 1].entries.append(entry)
        }
        return days
    }
}

/// All Keychain access, JSON encoding and file writes run off the UI and
/// recognition paths. Keep the last committed snapshot on a failed write.
actor HistoryStore {
    enum Change: Sendable {
        case refresh, append(DictationEntry), delete(UUID), clear, suspend
    }

    private let vault: LocalVault
    private var cached: [DictationEntry]?

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "local.flowclone.FlowLocal/History"),
         keys: any LocalKeyStore = FlowKeychainKey.history) {
        vault = LocalVault(directory: directory, fileName: "Dictations.v1", context: "Flow Local / History / 1", keys: keys)
    }

    func apply(_ change: Change, now: Date = Date()) throws -> [DictationEntry] {
        switch change {
        case .suspend:
            cached = nil
            return []
        case .clear:
            // Also works if the file is damaged or its key was removed.
            try vault.forget()
            cached = []
            return []
        default: break
        }
        if cached == nil {
            cached = vault.exists ? try JSONDecoder().decode([DictationEntry].self, from: vault.read()) : []
        }
        var entries = cached ?? []
        var changed = false
        switch change {
        case .append(let entry):
            entries.insert(entry, at: 0)
            // Preserve order on identical timestamps and on clock changes.
            if entries.count > 1, entry.time < entries[1].time { entries.sort { $0.time > $1.time } }
            changed = true
        case .delete(let id):
            entries.removeAll { $0.id == id }
        default: break
        }
        entries.removeAll { $0.expires <= now }
        if changed || entries.count != cached?.count {
            if entries.isEmpty { try vault.forget() }
            else { try vault.save(JSONEncoder().encode(entries)) }
            cached = entries
        }
        return entries
    }
}

@MainActor
final class DictationHistory: ObservableObject {
    typealias Recorder = (String, Date) -> Void
    @Published private(set) var entries: [DictationEntry] = []
    @Published private(set) var issue: String?
    @Published private(set) var enabled: Bool
    @Published private(set) var suspended = false
    private let store: HistoryStore
    private let defaults: UserDefaults
    private var pending: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var generation = UUID()
    private var lastChange = UUID()
    private static let preference = "historyPaused"

    init(store: HistoryStore = HistoryStore(), defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        enabled = !defaults.bool(forKey: Self.preference)
    }

    deinit { expiry?.cancel() }

    func setEnabled(_ save: Bool) {
        guard save != enabled else { return }
        generation = UUID()
        enabled = save
        defaults.set(!save, forKey: Self.preference)
    }

    /// Take a ticket at key-down. Pause, clear and lock invalidate holds
    /// already in progress, even if saving is switched back on before release.
    func recorder() -> Recorder? {
        guard enabled, !suspended else { return nil }
        return { [weak self, generation] text, time in
            guard let self, generation == self.generation, self.enabled, !self.suspended,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self.enqueue(.append(DictationEntry(time: time, text: text)))
        }
    }

    func delete(_ id: UUID) { if !suspended { enqueue(.delete(id)) } }

    func clear() {
        guard !suspended else { return }
        generation = UUID()
        enqueue(.clear)
    }

    func refresh() { if !suspended { enqueue(.refresh) } }

    func suspend() {
        guard !suspended else { return }
        suspended = true
        generation = UUID()
        entries = []
        expiry?.cancel()
        enqueue(.suspend)
    }

    func wake() {
        suspended = false
        refresh()
    }

    var hasPendingChanges: Bool { pending != nil }

    func flush() async {
        while let task = pending { await task.value }
    }

    private func enqueue(_ change: HistoryStore.Change) {
        // Tasks entering an actor are not FIFO. Chain them so that Clear
        // always runs after earlier dictations and before subsequent holds.
        let token = UUID()
        lastChange = token
        pending = Task { [weak self, previous = pending, store] in
            await previous?.value
            let result: Result<[DictationEntry], Error>
            do { result = .success(try await store.apply(change)) }
            catch { result = .failure(error) }
            guard let self, self.lastChange == token else { return }
            self.pending = nil
            guard !self.suspended else { return }
            self.expiry?.cancel()
            let now = Date()
            switch result {
            case .success(let saved):
                self.entries = saved.filter { $0.expires > now }
                self.issue = nil
                if let next = saved.last?.expires { self.scheduleExpiry(after: next.timeIntervalSince(now)) }
            case .failure:
                self.entries.removeAll { $0.expires <= now }
                self.issue = "Couldn’t update history. Check your Mac’s keychain and disk space."
                // Don't loop on a locked keychain. Retry on explicit refresh,
                // wake, or the next dictation. Never display expired text.
                if let next = self.entries.last?.expires { self.scheduleExpiry(after: next.timeIntervalSince(now)) }
            }
        }
    }

    private func scheduleExpiry(after delay: TimeInterval) {
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0.1, delay))) } catch { return }
            self?.refresh()
        }
    }
}
