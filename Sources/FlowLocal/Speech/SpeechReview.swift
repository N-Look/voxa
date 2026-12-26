import Foundation

/// Check hurried or uncertain speech against two pitch-preserving replays.
/// Only return a complete transcription actually heard by the local model.
/// Never invent a hybrid sentence from individual candidate words.
enum SpeechReview {
    typealias Word = ParakeetStream.Word
    typealias Token = ParakeetModel.Token
    typealias Recognize = ParakeetStream.Recognize

    struct Reading {
        let words: [Word]
        let score: Float

        init(tokens: [Token]) {
            var parsed: [Word] = []
            var separated = false
            var total: Float = 0
            for token in tokens {
                total += token.probability
                let piece = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if token.text.hasPrefix(" ") { separated = true }
                if piece.isEmpty { continue }
                if parsed.isEmpty || separated {
                    parsed.append(Word(text: piece, sample: token.sample))
                } else {
                    parsed[parsed.count - 1].text.append(piece)
                }
                separated = false
            }
            words = parsed
            score = total / Float(max(1, tokens.count))
        }

        init(words: [Word], score: Float) {
            self.words = words
            self.score = score
        }

        var keys: [String] { words.map(\.key).filter { !$0.isEmpty } }
    }

    static func review(_ original: Reading, audio: [Float], recognize: Recognize) throws -> [Word] {
        let raw = original.keys
        guard !raw.isEmpty, audio.count >= 4_800,
              original.score < 0.95 || Double(raw.count * ParakeetModel.rate) >= 2.7 * Double(audio.count)
        else { return original.words }
        do {
            let first = try replay(audio, factor: 1.12, recognize: recognize)
            let alternative = first.keys
            guard alternative != raw, !alternative.isEmpty,
                  isClose(raw, alternative) else { return original.words }
            let second = try replay(audio, factor: 1.25, recognize: recognize)
            guard alternative == second.keys, max(first.score, second.score) >= original.score - 0.003
            else { return original.words }
            return first.score >= second.score ? first.words : second.words
        } catch {
            // Failure of optional review must not discard the completed take.
            try Task.checkCancellation()
            return original.words
        }
    }

    private static let protected: Set<String> = [
        "no", "not", "never", "none", "nothing", "cannot", "cant", "dont", "doesnt", "didnt",
        "isnt", "arent", "wasnt", "werent", "wont", "wouldnt", "shouldnt", "couldnt", "mustnt",
        "havent", "hasnt", "hadnt", "neither", "nor", "without", "dunno",
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
        "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy",
        "eighty", "ninety", "hundred", "thousand", "million", "billion", "trillion"
    ]

    static func isClose(_ a: [String], _ b: [String]) -> Bool {
        let limit = max(1, a.count / 4)
        func important(_ words: [String]) -> [String] {
            words.filter { protected.contains($0) || $0.contains(where: \.isNumber) }
        }
        guard abs(a.count - b.count) <= limit, important(a) == important(b) else { return false }
        // Require most of the original words in order. For a one-word hold,
        // retain the original instead of guessing a different word.
        guard a.count >= 2, b.count >= 2 else { return false }
        var costs = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var next = [i + 1]
            for (j, y) in b.enumerated() {
                next.append(min(next[j] + 1, costs[j + 1] + 1, costs[j] + (x == y ? 0 : 1)))
            }
            costs = next
        }
        return costs[b.count] <= limit
    }

    private static func replay(_ audio: [Float], factor: Double, recognize: Recognize) throws -> Reading {
        try Task.checkCancellation()
        let slow = Tempo.stretch(audio, factor: factor)
        let reading: Reading
        if slow.count <= ParakeetModel.capacity {
            reading = try Reading(tokens: recognize(slow))
        } else {
            // Reuse the streaming stitcher. A stretched 15 s window needs
            // two overlapping decodes to retain the end of the sentence.
            let overlap = 3 * ParakeetModel.rate
            let start = (slow.count - overlap) / 2
            let left = try Reading(tokens: recognize(Array(slow.prefix(start + overlap))))
            let right = try Reading(tokens: recognize(Array(slow.dropFirst(start))))
            let fixed = left.words.prefix { $0.sample < start }
            let carry = left.words.dropFirst(fixed.count).map { Word(text: $0.text, sample: $0.sample - start) }
            let joined = ParakeetStream.stitch(previous: carry, current: right.words, overlap: overlap)
            let words = Array(fixed) + joined.map { Word(text: $0.text, sample: $0.sample + start) }
            reading = Reading(words: words, score: (left.score + right.score) / 2)
        }
        return Reading(words: reading.words.map {
            Word(text: $0.text, sample: Int(Double($0.sample) / factor))
        }, score: reading.score)
    }
}
