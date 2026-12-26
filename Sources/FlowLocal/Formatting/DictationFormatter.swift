import Foundation

/// Deterministic English cleanup. The preview remains the spoken text.
/// Process only a completed take, and expand literal snippets last.
struct DictationFormatter {
    private var settings: DictationSettings
    private let vocabulary: Vocabulary

    init(_ settings: DictationSettings) {
        self.settings = settings
        vocabulary = Vocabulary(settings)
    }

    func canObserve(_ text: String) -> Bool { settings.canObserve(text) }

    /// Snapshot the style at key down, without recompiling the vocabulary or
    /// reading any document content. It never changes during this hold.
    func forApplication(_ bundleID: String?) -> Self {
        guard let bundleID, let rule = settings.appStyles?.first(where: { $0.id == bundleID }) else {
            return self
        }
        var result = self
        result.settings.style = rule.style
        return result
    }

    func format(_ input: String) -> String {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.cleanup != .verbatim, !raw.isEmpty else { return raw }
        var text = Self.removeHesitations(raw)
        if settings.cleanup == .smart {
            text = Backtrack.apply(text).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return "" }
        if settings.spokenBreaks {
            text = text.replacingMatches(Self.breaks) { match in
                match.lowercased().contains("paragraph") ? "\n\n" : "\n"
            }
            .replacingOccurrences(of: #"[ \t]+\n"#, with: "\n", options: .regularExpression)
        }
        if settings.spokenMarks {
            text = Self.punctuate(text)
        }
        if settings.numberedLists {
            text = text.components(separatedBy: "\n").map(Self.formatList).joined(separator: "\n")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.style != .standard, text.hasSuffix("."), !text.hasSuffix("..") {
            text.removeLast()
        }
        if settings.style == .lowercase { text = text.lowercased() }
        return vocabulary.expand(text)
    }

    private static let hesitation = try! NSRegularExpression(
        pattern: #"(?:,[ \t]+)?(?<![\p{L}\p{N}_'’“"-])(?:u+h+m*|u+m+|e+rm+)(?![- ]huh\b)(?![\p{L}\p{N}_'’”"-])(?:[,;…]|\.{1,3})?[ \t]*"#,
        options: .caseInsensitive)
    private static let restart = try! NSRegularExpression(
        pattern: #"\b(I|I'm|I’m|we|you|they|he|she|it's|it’s|let's|let’s)(?:[ ,—–-]+\1)+\b"#,
        options: .caseInsensitive)
    private static let breaks = try! NSRegularExpression(
        pattern: #"(?<!\bthe )(?<!\ba )(?<!\ban )(?<!\bon )(?<!\bin )(?<!\beach )(?<!\bsay )(?<!\btype )(?<!["“])(?<![\p{L}\p{N}_])[, \t]*(?:new paragraph|next paragraph|new line|next line|line break|skip a line)\b[.,! \t]*"#,
        options: .caseInsensitive)
    private static let punctuation = try! NSRegularExpression(
        pattern: #"[ \t,]*\b(?:question mark|exclamation (?:point|mark)|full stop|period|comma|semi[ -]?colon|colon|em[ -]?dash)\b[.,!? \t]*"#,
        options: .caseInsensitive)
    private static let ordinals = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_])(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|number (?:one|two|three|four|five|six|seven|eight|nine|ten|\d+)|(?:[1-9]|10)(?=[.)][ \t]))\b[,.): \t]*"#,
        options: .caseInsensitive)

    private static func removeHesitations(_ input: String) -> String {
        var text = input.replacingMatches(hesitation) { $0.hasPrefix(",") ? " " : "" }
        if text != input {
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.last == "," { text.removeLast() }
            if input.first?.isUppercase == true { text = capitalizedStart(text) }
        }
        return restart.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                withTemplate: "$1")
    }

    private static func punctuate(_ input: String) -> String {
        let marks = ["question mark": "?", "exclamation point": "!", "exclamation mark": "!",
                     "period": ".", "full stop": ".", "comma": ",", "semicolon": ";",
                     "semi colon": ";", "semi-colon": ";", "colon": ":", "em dash": " —",
                     "em-dash": " —", "emdash": " —"]
        return input.replacingMatches(punctuation) { raw in
            let name = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t,.!?")).lowercased()
            return marks[name].map { $0 + " " } ?? raw
        }.trimmingCharacters(in: .whitespaces)
    }

    private static func capitalizedStart(_ input: String) -> String {
        guard let first = input.first, first.isLowercase else { return input }
        return first.uppercased() + input.dropFirst()
    }

    /// Only a sequence of two or more markers in order can form a list.
    /// Require a pause before each, so "the first time ... the second time"
    /// stays a sentence.
    private static func formatList(_ input: String) -> String {
        let names = ["first","second","third","fourth","fifth","sixth","seventh","eighth","ninth","tenth"]
        let numbers = ["one","two","three","four","five","six","seven","eight","nine","ten"]
        let source = input as NSString
        var markers: [NSRange] = []
        for match in ordinals.matches(in: input, range: NSRange(location: 0, length: source.length)) {
            let trigger = source.substring(with: match.range).lowercased()
            let name = trigger.trimmingCharacters(in: CharacterSet(charactersIn: ".,): \t"))
            let i = markers.count
            guard i < names.count else { break }
            guard name == names[i] || name == "number " + numbers[i] ||
                    name == "number \(i + 1)" || name == String(i + 1) else {
                continue
            }
            let before = source.substring(to: match.range.location).trimmingCharacters(in: .whitespaces)
            guard before.isEmpty || before.last.map({ ":.,;!?".contains($0) }) == true else { continue }
            guard name.hasPrefix("number") || trigger.contains(where: \.isPunctuation) ||
                    !markers.isEmpty || before.hasSuffix(":") else { continue }
            markers.append(match.range)
        }
        guard let head = markers.first, markers.count >= 2 else { return input }
        let lead = source.substring(to: head.location).trimmingCharacters(in: .whitespaces)
        var lines = lead.isEmpty ? [] : [lead]
        for (i, marker) in markers.enumerated() {
            let start = NSMaxRange(marker)
            let end = i + 1 == markers.count ? source.length : markers[i + 1].location
            let item = source.substring(with: NSRange(location: start, length: end - start))
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t,;"))
            guard !item.isEmpty else { return input }
            lines.append("\(i + 1). \(capitalizedStart(item))")
        }
        return lines.joined(separator: "\n")
    }
}
