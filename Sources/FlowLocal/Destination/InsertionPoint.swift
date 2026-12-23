import Foundation

/// Accessibility character offsets, like NSRange, count UTF-16 code units.
struct InsertionPoint: Equatable {
    let range: NSRange
    let documentLength: Int

    init?(range: NSRange, documentLength: Int) {
        guard documentLength >= 0, documentLength < NSNotFound,
              range.location >= 0, range.location <= documentLength,
              range.length >= 0, range.length <= documentLength - range.location else {
            return nil
        }
        self.range = range
        self.documentLength = documentLength
    }

    func afterInserting(_ text: String) -> InsertionPoint? {
        let added = text.utf16.count
        let remaining = documentLength - range.length
        guard added > 0, added < NSNotFound - remaining else { return nil }
        return InsertionPoint(
            range: NSRange(location: range.location + added, length: 0),
            documentLength: remaining + added
        )
    }

    /// Do not infer a new location from whatever cursor the user moved to.
    mutating func rebase(sameField: Bool, from original: Self, to inserted: Self?) {
        guard sameField, self == original, let inserted else { return }
        self = inserted
    }

    static func spaced(_ text: String, left: Character?, right: Character?) -> String? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = words.first, let last = words.last else { return nil }
        let prefix = needsSpace(left, first) ? " " : ""
        let suffix = needsSpace(last, right) ? " " : ""
        return prefix + words + suffix
    }

    private static func needsSpace(_ left: Character?, _ right: Character?) -> Bool {
        guard let left, let right, !left.isWhitespace, !right.isWhitespace else { return false }
        return !"([{“‘\"'@#$£€¥/-".contains(left) && !".,;:?!…%)]}”’'/-".contains(right)
    }
}
