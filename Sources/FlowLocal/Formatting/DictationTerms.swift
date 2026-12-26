/// A spoken self-correction can intentionally change a value for one
/// sentence. A similar-looking manual edit should not make that change
/// permanent in the automatic dictionary.
enum DictationTerms {
    static let negations: Set<String> = [
        "no", "not", "never", "none", "nothing", "cannot", "cant", "dont", "doesnt", "didnt",
        "isnt", "arent", "wasnt", "werent", "wont", "wouldnt", "shouldnt", "couldnt", "mustnt",
        "havent", "hasnt", "hadnt", "neither", "nor", "without", "dunno"
    ]
    private static let baseNumbers: Set<String> = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
        "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy",
        "eighty", "ninety", "hundred", "thousand", "million", "billion", "trillion"
    ]
    static let numbers: Set<String> = {
        var values = baseNumbers
        for tens in ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"] {
            for digit in ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"] {
                values.insert(tens + digit)
            }
        }
        return values
    }()
    static let groups: [Set<String>] = [
        ["monday","tuesday","wednesday","thursday","friday","saturday","sunday","today","tomorrow","yesterday"],
        ["january","february","march","april","may","june","july","august","september","october","november","december"],
        ["morning","afternoon","evening","night","noon","midnight","tonight"],
        ["red","blue","green","yellow","orange","purple","pink","grey","gray","black","white","brown"],
        ["left","right","up","down","north","south","east","west"],
        numbers
    ]

    static func changesMeaning(_ from: String, _ to: String) -> Bool {
        guard from != to else { return false }
        if negations.contains(from) || negations.contains(to) { return true }
        if (from == "am" && to == "pm") || (from == "pm" && to == "am") { return true }
        if (from == "grey" && to == "gray") || (from == "gray" && to == "grey") { return false }
        return groups.contains { $0.contains(from) && $0.contains(to) }
    }
}
