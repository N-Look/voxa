import Foundation

/// Operate only on this hold. Prefer a repeated phrase or a matched value
/// (a day, number, etc.) to guessing where an abandoned thought begins.
enum Backtrack {
    private static let marker = try! NSRegularExpression(
        pattern: #"\b(?:actually[\s,–—-]+no(?:[,.!?\s]+(?:make that|I mean(?:t)?|let['’]s do))?|no[,\s]+I mean(?:t)?|sorry[,\s]+I mean(?:t)?|scratch that|never mind|make that|I mean(?:t)?|actually)\b"#,
        options: .caseInsensitive)
    private static let token = try! NSRegularExpression(
        pattern: #"[\p{L}\p{M}\p{N}]+(?:['’:\-][\p{L}\p{M}\p{N}]+)*"#)
    private static let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.?!;:–—-…"))
    private static let groups: [Set<String>] = [
        ["monday","tuesday","wednesday","thursday","friday","saturday","sunday","today","tomorrow","yesterday"],
        ["january","february","march","april","may","june","july","august","september","october","november","december"],
        ["morning","afternoon","evening","night","noon","midnight","tonight"],
        ["red","blue","green","yellow","orange","purple","pink","grey","gray","black","white","brown"],
        ["left","right","up","down","north","south","east","west"],
        ["zero","one","two","three","four","five","six","seven","eight","nine","ten","eleven","twelve",
         "thirteen","fourteen","fifteen","sixteen","seventeen","eighteen","nineteen","twenty","thirty",
         "forty","fifty","sixty","seventy","eighty","ninety","hundred","thousand","million","billion"]
    ]
    private static let restarts: Set<String> = [
        "i","i'm","i'd","i'll","i've","we","we're","we'll","we'd","you","you'll","it's","it",
        "can","could","would","please","let's","let","don't","do","there","that","send","change",
        "move","book","call","make","cancel","use","go","take","add","remove","write","start"
    ]

    private struct Word {
        let value: String
        let location: Int
        var category: Int? {
            if value.first?.isNumber == true { return groups.count - 1 }
            return groups.firstIndex { $0.contains(value) }
        }
    }

    private static func words(_ text: String) -> [Word] {
        let source = text as NSString
        return token.matches(in: text, range: NSRange(location: 0, length: source.length)).map {
            Word(value: SpokenRule.key(source.substring(with: $0.range)), location: $0.range.location)
        }
    }

    static func apply(_ input: String) -> String {
        let source = input as NSString
        let matches = marker.matches(in: input, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return input }
        var result = ""
        var cursor = 0
        for (index, match) in matches.enumerated() {
            let loc = match.range.location
            guard loc >= cursor else { continue }
            result += source.substring(with: NSRange(location: cursor, length: loc - cursor))
            cursor = NSMaxRange(match.range)
            let original = source.substring(with: match.range)
            let end = index + 1 < matches.count ? matches[index + 1].range.location : source.length
            let following = source.substring(with: NSRange(location: cursor, length: end - cursor))
            let after = following.drop(while: { $0.unicodeScalars.allSatisfy(trim.contains) })
            let spoken = original.lowercased()
            let phrase = firstPhrase(after)
            guard let revised = revise(result, marker: spoken, after: String(phrase.prefix(200)),
                                       trailing: end == source.length,
                                       hasPause: following.first(where: { !$0.isWhitespace })?.isPunctuation == true)
            else { result += original; continue }
            if let substituted = substituteValue(in: result, keeping: revised, replacement: phrase) {
                result = substituted + after[phrase.endIndex...]
                cursor = end
                continue
            }
            result = revised
            cursor += following.utf16.count - after.utf16.count
            let previousEnd = revised.last(where: { !$0.isWhitespace })
            if previousEnd == nil || previousEnd.map({ ".?!".contains($0) }) == true {
                if let last = result.last, !last.isWhitespace, !after.isEmpty { result += " " }
                if let first = after.first, first.isLowercase {
                    result += first.uppercased()
                    cursor += String(first).utf16.count
                }
            }
        }
        return result + source.substring(from: cursor)
    }

    /// Unrelated sentences later in a long hold must not change how a short
    /// revision is interpreted. Keep decimal points and dotted names intact.
    private static func firstPhrase(_ text: Substring) -> Substring {
        for i in text.prefix(200).indices where ".!?;".contains(text[i]) {
            let end = text.index(after: i)
            if end == text.endIndex || text[end].isWhitespace { return text[..<end] }
        }
        return text
    }

    /// If only a value was restated, keep its existing qualifiers.
    /// "Tuesday at three, actually no, Thursday" retains "at three".
    private static func substituteValue(in original: String, keeping prefix: String,
                                        replacement: Substring) -> String? {
        guard replacement.utf16.count <= 80 else { return nil }
        let right = String(replacement) as NSString
        guard let match = token.firstMatch(in: right as String, range: NSRange(location: 0, length: right.length)),
              match.range.location == 0 else { return nil }
        let punctuation = right.substring(from: NSMaxRange(match.range))
        guard punctuation.trimmingCharacters(in: trim).isEmpty else { return nil }

        let removed = String(original.dropFirst(prefix.count)).trimmingCharacters(in: trim)
        let word = right.substring(with: match.range)
        guard let category = words(word).first?.category,
              words(removed).first?.category == category,
              let prior = token.firstMatch(in: removed, range: NSRange(removed.startIndex..., in: removed))
        else { return nil }
        let suffix = (removed as NSString).substring(from: NSMaxRange(prior.range))
        guard suffix.first == " ", !suffix.contains(where: { ",;.!?".contains($0) }) else { return nil }
        let value = removed.first?.isUppercase == true ? word.prefix(1).uppercased() + word.dropFirst() : word
        return prefix + value + suffix + punctuation
    }

    /// Return only the prefix to keep. The caller reuses the original right
    /// side byte for byte, so a correction cannot invent replacement words.
    private static func revise(_ previous: String, marker: String, after: String,
                               trailing: Bool, hasPause: Bool) -> String? {
        let nearby = String(previous.suffix(400))
        let left = nearby.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = left.last, !"\"“‘'".contains(last) else { return nil }
        let paused = ",.?!;:–—-…".contains(last)
        let scratch = marker == "scratch that" || marker == "never mind"
        let soft = ["actually", "make that", "i mean", "i meant"].contains(marker)
        if soft && !paused { return nil }
        let body = String(left.reversed().drop(while: { ",.?!;:–—-…".contains($0) }).reversed())
        let boundary = body.lastIndex(where: { ".?!;\n".contains($0) })
        let start = boundary.map { body.index(after: $0) } ?? body.startIndex
        let clause = String(body[start...])
        let old = words(clause), new = words(after)
        guard let tail = old.last, !["say","says","saying","said","called","phrase","words","type",
                                  "write","literal","mean","spell","is","was","can","could","to"].contains(tail.value)
        else { return nil }
        if marker.hasPrefix("actually") && !paused &&
            ["there's","there","are","were","has","have","had","it's","that's","be","with","and",
             "make","makes","made","get","got","see","found","want","wanting"].contains(tail.value) {
            return nil
        }
        if scratch && !hasPause && !new.isEmpty { return nil }
        if marker == "never mind" && !paused { return nil }
        let leading = String(nearby.prefix(while: \.isWhitespace))
        let base = String(previous.dropLast(nearby.count)) + leading + String(body[..<start])
        func keep(_ word: Word) -> String {
            base + (clause as NSString).substring(to: word.location)
        }
        guard let first = new.first else {
            return scratch && trailing && (paused || hasPause) ? base : nil
        }
        // Retry of the same phrase, e.g. "send it to Pat, actually send it to Sam".
        if new.count >= 2, old.count >= 2 {
            for i in (0..<(old.count - 1)).reversed()
                where old[i].value == first.value && old[i + 1].value == new[1].value {
                return keep(old[i])
            }
        }
        // "Meet at two, make that at four" or "take the red, no I meant the blue".
        if ["at","to","on","in","for","from","a","an","the","next","this","by","with"].contains(first.value),
           let match = old.suffix(7).last(where: { $0.value == first.value }) {
            return keep(match)
        }
        if let category = first.category,
           let match = old.suffix(6).last(where: { $0.category == category }) {
            return keep(match)
        }
        if soft { return nil }
        if restarts.contains(first.value) || scratch {
            // Avoid deleting an arbitrarily long unpunctuated thought.
            guard boundary != nil || previous.count <= nearby.count else { return nil }
            return base
        }
        if new.count <= 3, paused || hasPause || !soft {
            if old.count > 1, ["to","in","on","at","for","with","from","by","is","was","the","a","an","and"]
                .contains(old[old.count - 2].value) { return keep(tail) }
            if old.count == 1 || (!soft && !scratch && new.count == 1) { return keep(tail) }
        }
        return nil
    }
}
