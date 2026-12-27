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

    /// An empty rich-text box counts a placeholder newline that disappears with the first text.
    func isReached(by actual: InsertionPoint?) -> Bool {
        guard let actual, actual.range == range else { return false }
        return actual.documentLength == documentLength || actual.documentLength == documentLength - 1
    }

    static func singleLine(_ text: String) -> String {
        text.split { $0.isNewline || $0 == "\t" }.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Do not infer a new location from whatever cursor the user moved to.
    mutating func rebase(sameField: Bool, from original: Self, to inserted: Self?) {
        guard sameField, self == original, let inserted else { return }
        self = inserted
    }

    static func spaced(_ text: String, left: Character?, right: Character?,
                       beforeSpace: Character? = nil, adapt: Bool = false) -> String? {
        var words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if adapt {
            // Replacing a word in "Meet Tuesday." should not leave "Thursday..".
            if let right, let last = words.last, words.count > 1,
               ".?!,;:".contains(right), last == "." || last == right, !words.hasSuffix("..") {
                words.removeLast()
            }
            let previous = left == " " ? beforeSpace : left
            if let previous, previous.isLetter || previous.isNumber || ",;".contains(previous) {
                let first = String(words.prefix(while: \.isLetter))
                if continuations.contains(first) {
                    words.replaceSubrange(words.startIndex..<words.index(words.startIndex, offsetBy: first.count),
                                          with: first.lowercased())
                }
            }
        }
        guard let first = words.first, let last = words.last else { return nil }
        let prefix = needsSpace(left, first) ? " " : ""
        let suffix = needsSpace(last, right) ? " " : ""
        return prefix + words + suffix
    }

    // Lowercase only common continuation words. Avoid guessing names, acronyms
    // and user-defined capitalizations from a single neighbouring character.
    private static let continuations: Set<String> = [
        "A", "An", "And", "As", "At", "Because", "Before", "But", "By", "During",
        "For", "From", "If", "In", "Into", "Of", "On", "Or", "So", "That", "The",
        "Then", "To", "Until", "When", "Where", "Which", "While", "With", "Without"
    ]

    private static func needsSpace(_ left: Character?, _ right: Character?) -> Bool {
        guard let left, let right, !left.isWhitespace, !right.isWhitespace else { return false }
        return !"([{“‘\"'@#$£€¥/-".contains(left) && !".,;:?!…%)]}”’'/-".contains(right)
    }
}
