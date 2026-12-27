import Foundation

struct DictationSettings: Equatable, Codable {
    enum Cleanup: String, Codable, CaseIterable {
        case verbatim = "Verbatim", light = "Light", smart = "Smart"
        var detail: String {
            switch self {
            case .verbatim: "Use the recognizer’s original words. Skip formatting, dictionary and snippets."
            case .light: "Remove clear hesitations like “um” and “uh”. Keep spoken corrections."
            case .smart: "Also follow clear restarts like “Tuesday, actually no, Thursday”."
            }
        }
    }

    enum Style: String, Codable, CaseIterable {
        case standard = "Standard", casual = "Casual", lowercase = "Lowercase"
    }

    struct AppStyle: Codable, Equatable, Identifiable {
        let id: String // Bundle identifier of an app explicitly chosen in Settings.
        let name: String
        var style: Style
    }

    var cleanup: Cleanup = .smart
    var style: Style = .standard
    // Optional so older saved settings and personal dictionaries still decode.
    var appStyles: [AppStyle]?
    var developerVocabulary = true
    var spokenBreaks = true
    var spokenMarks = false
    var numberedLists = true
    var recoverLast = true
    var rules: [SpokenRule] = []
    var learnCorrections: Bool?
    var pendingCorrections: [CorrectionEvidence]?
    var fastSpeech: Bool?

    var reviewsSpeech: Bool {
        get { fastSpeech ?? true }
        set { fastSpeech = newValue }
    }

    private static let key = "dictation.v1"

    static func read(_ defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    func validationError(for rule: SpokenRule) -> String? {
        let spoken = rule.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = rule.written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard spoken.contains(where: { $0.isLetter || $0.isNumber }) else { return "Enter a spoken word or phrase." }
        guard !result.isEmpty else { return "Enter the text to insert." }
        guard spoken.count <= 100, !spoken.contains(where: \.isNewline) else {
            return "Keep the spoken phrase to one line of up to 100 characters."
        }
        if result.count > (rule.kind == .snippet ? 4_000 : 100) {
            return rule.kind == .snippet ? "Limit a snippet to 4,000 characters." : "Limit a spelling to 100 characters."
        }
        if rules.contains(where: { $0.id != rule.id && $0.key == rule.key }) {
            return "That phrase already has a spelling or snippet."
        }
        return nil
    }
}

struct SpokenRule: Equatable, Codable, Identifiable {
    enum Kind: String, Codable { case word, snippet }
    var id = UUID()
    var kind: Kind
    var spoken: String
    var written: String
    var learned: Bool?

    var key: String { Self.key(spoken) }

    static func key(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'").lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Literal, Unicode-aware phrase matching. A single pass gives longer matches
/// priority and prevents an expansion from triggering another replacement.
struct Vocabulary {
    struct FileRule: Decodable {
        let spoken: String
        let written: String
        let skipQuoted: Bool?
        // When present, match only an opening phrase followed by one of
        // these words or by the end of the utterance.
        let initialBefore: Set<String>?

        static let local: [Self] = {
            let url = URL.applicationSupportDirectory.appending(path: "local.flowclone.FlowLocal/Vocabulary.json")
            guard let data = try? Data(contentsOf: url) else { return [] }
            return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
        }()

        func matches(_ range: Range<String.Index>, in text: String) -> Bool {
            if skipQuoted == true, let previous = text[..<range.lowerBound].last,
               "‘“\"'\u{0060}".contains(previous) { return false }
            guard let initialBefore else { return true }
            guard range.lowerBound == text.startIndex else { return false }
            let rest = text[range.upperBound...].drop(while: \.isWhitespace)
            let next = rest.prefix(while: \.isLetter).lowercased()
            return rest.allSatisfy { ".,!?…".contains($0) } || initialBefore.contains(next)
        }
    }

    private static let spellings = [
        "API", "APIs", "ChatGPT", "Claude Code", "Codex", "Core ML", "CSS", "GitHub",
        "GitLab", "HTML", "HTTP", "HTTPS", "iOS", "iPadOS", "JavaScript", "JSON", "macOS",
        "Markdown", "Node.js", "OpenAI", "Parakeet", "PostgreSQL", "Python", "React Native",
        "SQL", "SwiftUI", "TypeScript", "URL", "URLs", "VS Code", "WebKit", "Wi-Fi",
        "Wispr Flow", "Xcode", "YAML"
    ]
    private static let variants = [
        "chat gpt": "ChatGPT", "git hub": "GitHub", "open ai": "OpenAI", "swift ui": "SwiftUI",
        "mac os": "macOS", "type script": "TypeScript", "java script": "JavaScript",
        "whisper flow": "Wispr Flow", "wisprflow": "Wispr Flow", "perikeet": "Parakeet",
        "whisperflow": "Wispr Flow", "wisperflow": "Wispr Flow",
        "x code": "Xcode", "vs code": "VS Code"
    ]

    private let entries: [String: String]
    private let expression: NSRegularExpression?
    private let standalone: [String: String]
    private let local: [String: FileRule]

    init(_ settings: DictationSettings, fileRules: [FileRule] = FileRule.local) {
        var phrases: [String: String] = [:]
        if settings.developerVocabulary {
            for name in Self.spellings { phrases[SpokenRule.key(name)] = name }
            for (key, value) in Self.variants { phrases[key] = value }
        }
        var overrides: [String: FileRule] = [:]
        for rule in fileRules {
            let key = SpokenRule.key(rule.spoken)
            guard !key.isEmpty, !rule.written.isEmpty else { continue }
            overrides[key] = rule
            phrases[key] = rule.written
        }
        var snippets: [String: String] = [:]
        for rule in settings.rules where !rule.key.isEmpty {
            overrides.removeValue(forKey: rule.key)
            phrases[rule.key] = rule.written
            if rule.kind == .snippet { snippets[rule.key] = rule.written }
        }
        entries = phrases
        local = overrides
        standalone = snippets
        let alternatives = phrases.keys.sorted { $0.count > $1.count }.map { key in
            NSRegularExpression.escapedPattern(for: key)
                .replacingOccurrences(of: " ", with: #"[ \t]+"#)
                .replacingOccurrences(of: "'", with: "['’]")
        }.joined(separator: "|")
        let word = #"[\p{L}\p{M}\p{N}_]"#
        expression = alternatives.isEmpty ? nil : try? NSRegularExpression(
            pattern: "(?<!\(word))(?:\(alternatives))(?!\(word))", options: .caseInsensitive
        )
    }

    func expand(_ text: String, lowercase: Bool = false) -> String {
        let cue = text.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?…").union(.whitespacesAndNewlines))
        if let snippet = standalone[SpokenRule.key(cue)] { return snippet }
        guard let expression else { return text }
        return text.replacingMatches(expression) { match, range in
            let key = SpokenRule.key(match)
            guard let rule = local[key] else { return entries[key] ?? match }
            guard let bounds = Range(range, in: text), rule.matches(bounds, in: text) else { return match }
            return lowercase ? rule.written.lowercased() : rule.written
        }
    }
}

extension String {
    func replacingMatches(_ regex: NSRegularExpression, with transform: (String) -> String) -> String {
        replacingMatches(regex) { value, _ in transform(value) }
    }

    func replacingMatches(_ regex: NSRegularExpression, with transform: (String, NSRange) -> String) -> String {
        let source = self as NSString
        let matches = regex.matches(in: self, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return self }
        var result = ""
        var index = 0
        for match in matches {
            result += source.substring(with: NSRange(location: index, length: match.range.location - index))
            result += transform(source.substring(with: match.range), match.range)
            index = NSMaxRange(match.range)
        }
        result += source.substring(from: index)
        return result
    }
}
