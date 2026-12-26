import SwiftUI

struct HistoryPage: View {
    @ObservedObject var app: AppController
    @ObservedObject var history: DictationHistory
    @State private var query = ""
    @State private var deletion: Deletion?
    @State private var expanded = Set<UUID>()
    @State private var today = Date()
    @Environment(\.calendar) private var calendar

    private enum Deletion: Equatable { case one(UUID), all }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingRow(history.enabled ? "Save dictations" : "History paused",
                       detail: history.enabled
                        ? "Only final text and time, encrypted on this Mac for 7 days."
                        : "New dictations won’t be saved. Existing entries still expire after 7 days.") {
                Toggle("Save dictations", isOn: Binding(get: { history.enabled }, set: history.setEnabled))
                    .flowSwitch()
            }.flowGroup()

            if let issue = history.issue {
                HStack {
                    Label(issue, systemImage: "exclamationmark.circle").font(.callout)
                    Spacer()
                    Button("Retry", action: history.refresh)
                }
            }
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search dictations", text: $query).textFieldStyle(.plain)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10).frame(height: 31)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.11)))
                Button("Clear all…") { deletion = .all }
                    .disabled(history.entries.isEmpty && history.issue == nil)
            }

            let days = DictationEntry.days(history.entries, matching: query, calendar: calendar)
            if days.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days) { day in
                            HStack(spacing: 8) {
                                Text(dayTitle(day.id)).font(.system(size: 15, weight: .semibold))
                                Text(day.entries.count, format: .number)
                                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(.top, day.id == days.first?.id ? 1 : 17).padding(.bottom, 9)
                            ForEach(day.entries) { entry in
                                row(entry)
                                Divider()
                            }
                        }
                    }
                    .padding(.trailing, 10)
                }
            }
        }
        .disabled(history.suspended)
        .onAppear { today = Date(); history.refresh() }
        .onChange(of: history.suspended) { _, suspended in
            if suspended { resetView() } else { today = Date() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = Date() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in today = Date() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in today = Date() }
        .alert(deletion == .all ? "Clear all dictation history?" : "Delete this dictation?",
               isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
               presenting: deletion) { choice in
            Button(choice == .all ? "Clear All" : "Delete", role: .destructive) {
                switch choice {
                case .all: history.clear(); resetView()
                case .one(let id): history.delete(id); expanded.remove(id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { choice in
            Text(choice == .all
                 ? "This permanently removes every saved entry, including those outside your search."
                 : "This permanently removes the entry from History. Text in the original app is unchanged.")
        }
    }

    private func resetView() { query = ""; deletion = nil; expanded.removeAll() }

    private func dayTitle(_ date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: today) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).month().day())
    }

    private func row(_ entry: DictationEntry) -> some View {
        let time = entry.time.formatted(date: .omitted, time: .shortened)
        return HStack(alignment: .top, spacing: 12) {
            Text(time).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 73, alignment: .leading).lineLimit(1).minimumScaleFactor(0.85)
                .padding(.top, 1)
                .help(entry.time.formatted(date: .long, time: .standard))
            HistoryText(text: entry.text, open: Binding(
                get: { expanded.contains(entry.id) },
                set: { if $0 { expanded.insert(entry.id) } else { expanded.remove(entry.id) } }))
            Button { _ = app.copyText(entry.text) } label: { Image(systemName: "doc.on.doc") }
                .foregroundStyle(Color.flowAccent).help("Copy dictation")
                .accessibilityLabel("Copy dictation from " + time)
            Button { deletion = .one(entry.id) } label: { Image(systemName: "trash") }
                .foregroundStyle(.secondary).help("Delete dictation")
                .accessibilityLabel("Delete dictation from " + time)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 13)
    }

    private var empty: some View {
        let searching = !history.entries.isEmpty
        return VStack(spacing: 11) {
            Image(systemName: searching ? "magnifyingglass" : "clock.arrow.circlepath")
                .font(.system(size: 30)).foregroundStyle(Color.flowAccent)
            Text(searching ? "No matching dictations" : history.issue != nil ? "History unavailable"
                 : history.enabled ? "No dictations yet" : "History is paused").font(.headline)
            Text(searching ? "Try a different word or clear the search."
                 : history.issue != nil ? "Retry to load your saved entries."
                 : history.enabled ? "Finish a dictation and it will appear here."
                 : "Turn on Save dictations to start a new log.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Shows up to three lines, with a link to the rest only when some of it is cut off.
struct HistoryText: View {
    let text: String
    @Binding var open: Bool
    @State private var shortHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            words.lineLimit(open ? nil : 3).textSelection(.enabled)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !open { shortHeight = $0 } }
                .background(alignment: .top) {
                    words.hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
            if open || fullHeight > shortHeight + 1 {
                Button(open ? "Show less" : "Show more") { open.toggle() }
                    .buttonStyle(.link).font(.callout)
            }
        }
    }

    private var words: some View {
        Text(verbatim: text).font(.system(size: 14)).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
