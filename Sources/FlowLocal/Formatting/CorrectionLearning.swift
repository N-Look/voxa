import CryptoKit
import Foundation

/// A correction is one local spelling change. Keep punctuation, other words,
/// and all surrounding text out of the evidence and out of the dictionary.
struct SpellingCorrection: Equatable {
    let heard: String
    let written: String

    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+(?:['’\-][\p{L}\p{M}]+)*"#)

    static func detect(original: String, edited: String) -> Self? {
        guard original != edited, !original.isEmpty, !edited.isEmpty,
              original.utf16.count <= CorrectionSpan.limit,
              abs(original.utf16.count - edited.utf16.count) <= 32 else { return nil }
        func ranges(_ text: String) -> [NSRange] {
            words.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range)
        }
        let before = original as NSString, after = edited as NSString
        let a = ranges(original), b = ranges(edited)
        var start = 0, endA = a.count, endB = b.count
        while start < min(endA, endB), before.substring(with: a[start]) == after.substring(with: b[start]) {
            start += 1
        }
        while min(endA, endB) > start,
              before.substring(with: a[endA - 1]) == after.substring(with: b[endB - 1]) {
            endA -= 1
            endB -= 1
        }
        guard (1...3).contains(endA - start), (1...3).contains(endB - start),
              min(endA, endB) - start == 1 else { return nil }
        let oldRange = NSUnionRange(a[start], a[endA - 1])
        let newRange = NSUnionRange(b[start], b[endB - 1])
        let prefix = before.substring(to: oldRange.location)
        let suffix = before.substring(from: NSMaxRange(oldRange))
        guard prefix == after.substring(to: newRange.location),
              suffix == after.substring(from: NSMaxRange(newRange)) else { return nil }
        // Exclude identifiers, URLs, emails, numbers and other non-prose.
        if let left = prefix.last, !left.isWhitespace, !"“‘\"([{".contains(left) { return nil }
        if let right = suffix.first, !right.isWhitespace, !"”’\".,!?:;)]}".contains(right) { return nil }
        if suffix.first == ".", suffix.dropFirst().first?.isLetter == true { return nil }
        let old = before.substring(with: oldRange), new = after.substring(with: newRange)
        for text in [old, new] {
            guard (2...40).contains(text.count), text.allSatisfy({ $0.isLetter || " '’-".contains($0) }) else {
                return nil
            }
        }
        let fold: (String) -> String = {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
                .filter(\.isLetter)
        }
        let lhs = fold(old), rhs = fold(new)
        guard lhs.count >= 2, rhs.count >= 2, old != new,
              !DictationTerms.changesMeaning(lhs, rhs) else { return nil }
        // Joining/splitting a name is fine. Don't turn a rewrite, deletion,
        // or a change of plans into a permanent substitution.
        let longest = max(lhs.count, rhs.count)
        let allowance = min(4, max(1, longest * 2 / 5))
        let edits = distance(lhs, rhs)
        guard edits <= allowance, endA == endB || edits <= 1 else { return nil }
        return Self(heard: old, written: new)
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var next = [i + 1]
            for (j, y) in b.enumerated() {
                next.append(min(row[j] + (x == y ? 0 : 1), row[j + 1] + 1, next[j] + 1))
            }
            row = next
        }
        return row[b.count]
    }
}

struct CorrectionEvidence: Equatable, Codable {
    let digest: Data
    let observed: Date
}

extension DictationSettings {
    var learnsCorrections: Bool {
        get { learnCorrections ?? true }
        set {
            learnCorrections = newValue
            if !newValue { pendingCorrections = nil }
        }
    }

    var canLearn: Bool { learnsCorrections && cleanup != .verbatim }

    func canObserve(_ text: String) -> Bool {
        canLearn && !rules.contains { $0.kind == .snippet && text.contains($0.written) }
    }

    /// Called at most once per confirmed insertion. A first observation stores
    /// only a fingerprint. A second identical change saves a normal editable rule.
    @discardableResult
    mutating func observe(_ change: SpellingCorrection, now: Date = Date()) -> SpokenRule? {
        let rule = SpokenRule(kind: .word, spoken: change.heard, written: change.written, learned: true)
        guard canLearn, validationError(for: rule) == nil,
              !rules.contains(where: { SpokenRule.key($0.written) == rule.key }) else { return nil }
        let digest = Data(SHA256.hash(data: Data((rule.key + "\0" + rule.written.precomposedStringWithCanonicalMapping).utf8)))
        var recent = (pendingCorrections ?? []).filter {
            (0...30 * 86_400).contains(now.timeIntervalSince($0.observed))
        }
        if let index = recent.firstIndex(where: { $0.digest == digest }) {
            recent.remove(at: index)
            pendingCorrections = recent.isEmpty ? nil : recent
            rules.append(rule)
            return rule
        }
        recent.append(CorrectionEvidence(digest: digest, observed: now))
        pendingCorrections = Array(recent.suffix(64))
        return nil
    }
}

/// Delimit a verified insertion using UTF-16 offsets, keeping only its tail
/// for long holds. Never ask for the field's value or for selected text.
struct CorrectionSpan: Equatable {
    static let limit = 1_024
    let original: String
    let start: Int
    private let trailingLength: Int

    init?(text: String, end: InsertionPoint) {
        guard !text.isEmpty, end.range.length == 0, end.range.location >= text.utf16.count else { return nil }
        if text.utf16.count > Self.limit {
            let tail = String(decoding: text.utf16.suffix(Self.limit), as: UTF16.self)
            guard let first = tail.firstIndex(where: \.isWhitespace) else { return nil }
            original = String(tail[first...])
        } else {
            original = text
        }
        start = end.range.location - original.utf16.count
        trailingLength = end.documentLength - end.range.location
    }

    func range(at current: InsertionPoint) -> NSRange? {
        let end = current.documentLength - trailingLength
        guard end >= start, current.range.location >= start, NSMaxRange(current.range) <= end,
              abs(end - start - original.utf16.count) <= 32 else { return nil }
        return NSRange(location: start, length: end - start)
    }
}

struct CorrectionProbe {
    let span: CorrectionSpan
    let read: @MainActor () async -> String?
}

@MainActor
final class CorrectionObserver {
    private var task: Task<Void, Never>?
    private var verified: CorrectionProbe?
    private var accepted: ((SpellingCorrection) -> Void)?
    private let interval: Duration
    private let settle: Duration
    private let timeout: Duration

    init(interval: Duration = .milliseconds(300), settle: Duration = .milliseconds(1200),
         timeout: Duration = .seconds(15)) {
        self.interval = interval
        self.settle = settle
        self.timeout = timeout
    }

    func watch(_ probe: CorrectionProbe, onCorrection: @escaping (SpellingCorrection) -> Void) {
        stop()
        accepted = onCorrection
        task = Task { [weak self, interval, settle, timeout] in
            let deadline = ContinuousClock.now + timeout
            guard await probe.read() == probe.span.original, !Task.isCancelled else {
                if !Task.isCancelled { self?.stop() }
                return
            }
            self?.verified = probe
            var previous = probe.span.original
            var candidate: SpellingCorrection?
            var changed = ContinuousClock.now
            while !Task.isCancelled, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, let current = await probe.read(), !Task.isCancelled else { break }
                if previous != current {
                    changed = .now
                    previous = current
                    candidate = SpellingCorrection.detect(original: probe.span.original, edited: current)
                } else if let candidate, ContinuousClock.now - changed >= settle {
                    self.stop()
                    onCorrection(candidate)
                    return
                }
            }
            if !Task.isCancelled { self?.stop() }
        }
    }

    /// A new hold can arrive between polls, immediately after the user
    /// finished typing or undid a change. Verify the latest text without
    /// delaying the microphone or using a half-typed cached candidate.
    func finishEditing() {
        guard let probe = verified, let handler = accepted else { stop(); return }
        stop()
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let text = await probe.read()
            guard let self, !Task.isCancelled else { return }
            self.stop()
            if let text, let edit = SpellingCorrection.detect(original: probe.span.original, edited: text) {
                handler(edit)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        verified = nil
        accepted = nil
    }
}
