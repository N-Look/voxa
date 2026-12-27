import XCTest
@testable import FlowLocal

final class DictationFormatterTests: XCTestCase {
    private let formatter = DictationFormatter(DictationSettings())

    func check(_ examples: [(String, String)], using custom: DictationFormatter? = nil,
               file: StaticString = #filePath, line: UInt = #line) {
        for (input, expected) in examples {
            XCTAssertEqual((custom ?? formatter).format(input), expected, input, file: file, line: line)
        }
    }

    func testCorrectionScope() {
        check([
            ("Move it to Tuesday, actually no, Thursday at 3.", "Move it to Thursday at 3."),
            ("Let's meet on Tuesday. Actually, no. Thursday.", "Let's meet on Thursday."),
            ("Meet at 10, no I mean 11 tomorrow.", "Meet at 11 tomorrow."),
            ("We can meet Tuesday at three, actually no, Thursday.", "We can meet Thursday at three."),
            ("Order five tickets, no I meant six.", "Order six tickets."),
            ("Make a red button, actually no, blue.", "Make a blue button."),
            ("Meet Tuesday at three, actually no, Thursday at noon.", "Meet Thursday at noon."),
            ("Book the table for three, actually, make that four.", "Book the table for four."),
            ("The red jacket, actually no, the blue jacket.", "The blue jacket."),
            ("I need a taxi to London, actually no, Paris.", "I need a taxi to Paris."),
            ("Call Sam. Actually no, call Alex.", "Call Alex."),
            ("Keep the draft. Send it now. Scratch that. Save it instead.", "Keep the draft. Save it instead."),
            ("Send it. Scratch that.", ""),
            ("Meet Tuesday actually no Thursday actually no Friday.", "Meet Friday."),
            ("Use the small button, no, I meant the large button.", "Use the large button."),
            ("We should meet now, actually we should meet later.", "We should meet later."),
            ("Let’s meet Tuesday, actually Thursday.", "Let’s meet Thursday."),
            ("Yesterday I spoke to Maya. Please call her, actually no, send an email.",
             "Yesterday I spoke to Maya. Send an email.")
        ])
    }

    func testKeepQualifiersAndOtherSentencesInLongerDictation() {
        check([
            ("We can meet Tuesday at three, actually no, Thursday. I'll call you.",
             "We can meet Thursday at three. I'll call you."),
            ("Order five tickets, no I meant six! Pick them up tomorrow.",
             "Order six tickets! Pick them up tomorrow."),
            ("Use the red button, actually no, blue. Then change the text to green.",
             "Use the blue button. Then change the text to green."),
            ("Call Alex. Send the draft. Never mind. Keep it on my desk.",
             "Call Alex. Keep it on my desk."),
            ("Start with tea. Buy four cups. Never mind.", "Start with tea."),
            ("Turn it off. Actually no, turn it on. I need it for the meeting.",
             "Turn it on. I need it for the meeting."),
            ("Move the meeting to Tuesday at 3. Actually, no, Thursday. Send the new invite.",
             "Move the meeting to Thursday at 3. Send the new invite.")
        ])
    }

    func testKeepNaturalLanguageAndAmbiguousCorrections() {
        for input in [
            "I actually enjoyed that movie.", "Actually, I enjoyed it.", "There is actually no problem.",
            "There’s actually no reason to leave.", "There are actually no other changes.",
            "I will never mind the rain.", "Take the train, never mind the traffic.",
            "She said never mind.", "Never mind, I found it.", "Please, scratch that itch.",
            "I have actually no idea.", "Can you make that bigger?", "Can you scratch that itch?",
            "That makes actually no sense.", "We found actually no errors.",
            "Please type “scratch that” in the search box.", "I need to say actually no, not just no.",
            "I want to go on Tuesday, actually no...", "I meant what I said.",
            "Actually no, I don't want that.", "We really, really need two copies.",
            "Trust me, I mean it.", "When you're ready, make that change.",
            "It was very very quiet.", "The first time was different from the second time.",
            "The first thing I said was “um”.", "Is the next line blank?",
            "Insert a new line before each paragraph.", "Use a line break here."
        ] { XCTAssertEqual(formatter.format(input), input, input) }
    }

    func testHesitationsAndSpokenCommands() {
        check([
            ("Um, please, uh, check the preview.", "Please check the preview."),
            ("I, I think we should go.", "I think we should go."),
            ("I need, um, more time.", "I need more time."),
            ("Uh-huh, good.", "Uh-huh, good."),
            ("Hi Morgan, new line Please review this.", "Hi Morgan,\nPlease review this."),
            ("Hello. New paragraph. How are you?", "Hello.\n\nHow are you?"),
            ("One new line Two new paragraph Three", "One\nTwo\n\nThree"),
            ("First, make tea. Second, pour it. Third, enjoy it.", "1. Make tea.\n2. Pour it.\n3. Enjoy it."),
            ("Tasks: number one, open the app, number two, check the audio.",
             "Tasks:\n1. Open the app\n2. Check the audio."),
            ("Shopping list: 1. apples. 2. bananas. 3. oranges.",
             "Shopping list:\n1. Apples.\n2. Bananas.\n3. Oranges."),
            ("1) open the app. 2) check the mic.", "1. Open the app.\n2. Check the mic."),
            ("We shipped 1.2 and 2.0 yesterday.", "We shipped 1.2 and 2.0 yesterday."),
            ("1.5 times faster. 2.5 minutes later.", "1.5 times faster. 2.5 minutes later.")
        ])
        var settings = DictationSettings()
        settings.spokenMarks = true
        check([("Hey comma can you hear me question mark", "Hey, can you hear me?"),
               ("Hello em dash welcome exclamation point.", "Hello — welcome!")],
              using: DictationFormatter(settings))
    }

    func testLiteralReplacementsAreNotRecursiveOrCommands() {
        var settings = DictationSettings()
        settings.rules = [
            .init(kind: .word, spoken: "Sam", written: "Sâm"),
            .init(kind: .word, spoken: "Sam Wu", written: "Samu"),
            .init(kind: .word, spoken: "it's here", written: "✨"),
            .init(kind: .snippet, spoken: "my sign off", written: "Cheers,\nSam $1\\new line"),
            .init(kind: .word, spoken: "A+B", written: "A&B"),
            .init(kind: .word, spoken: "GitHub", written: "GitHub Enterprise")
        ]
        check([
            ("SAM and Samuel and Sam Wu. It’s here!", "Sâm and Samuel and Samu. ✨!"),
            ("My sign off.", "Cheers,\nSam $1\\new line"),
            ("A+B is on Github.", "A&B is on GitHub Enterprise."),
            ("Please paste my sign off here.", "Please paste Cheers,\nSam $1\\new line here."),
            ("I use codex and swift UI with perikeet.", "I use Codex and SwiftUI with Parakeet.")
        ], using: DictationFormatter(settings))
        XCTAssertNotNil(settings.validationError(for: .init(kind: .snippet, spoken: " Sam  WU ", written: "123")))
        XCTAssertNotNil(settings.validationError(for: .init(kind: .word, spoken: "?!", written: "Test")))
        XCTAssertNil(settings.validationError(for: settings.rules[0]))
    }

    func testOptionalFileRulesRespectContextAndExplicitDictionary() throws {
        let data = Data("""
        [
          {"spoken":"field notes","written":"Field Notes","skipQuoted":true},
          {"spoken":"recap","written":"Quick summary","initialBefore":["of"]}
        ]
        """.utf8)
        let rules = try JSONDecoder().decode([Vocabulary.FileRule].self, from: data)
        var settings = DictationSettings()
        settings.developerVocabulary = false
        XCTAssertEqual(Vocabulary(settings, fileRules: []).expand("recap of field notes"), "recap of field notes")
        let words = Vocabulary(settings, fileRules: rules)
        XCTAssertEqual(words.expand("Recap of field notes."), "Quick summary of Field Notes.")
        XCTAssertEqual(words.expand("Recap.", lowercase: true), "quick summary.")
        XCTAssertEqual(words.expand("Recap the “field notes”."), "Recap the “field notes”.")
        XCTAssertEqual(words.expand("A recap of today."), "A recap of today.")
        settings.rules = [.init(kind: .word, spoken: "recap", written: "RecapPro")]
        XCTAssertEqual(Vocabulary(settings, fileRules: rules).expand("my recap", lowercase: true), "my RecapPro")
    }

    func testStyleAndLiteralMode() {
        var settings = DictationSettings()
        settings.cleanup = .light
        settings.style = .lowercase
        let original = "Um, Tuesday, actually no, Thursday with Github."
        XCTAssertEqual(DictationFormatter(settings).format(original), "tuesday, actually no, thursday with GitHub")
        settings.cleanup = .verbatim
        XCTAssertEqual(DictationFormatter(settings).format(original), original)
        settings.cleanup = .smart
        settings.style = .casual
        XCTAssertEqual(DictationFormatter(settings).format("Um, hello there."), "Hello there")
        XCTAssertEqual(DictationFormatter(settings).format("Can you hear me?"), "Can you hear me?")
    }

    func testAppStyleUsesExactIdentifierAndPreservesExistingPreferences() throws {
        var settings = DictationSettings()
        settings.rules = [.init(kind: .word, spoken: "my project", written: "MyProject")]
        // Settings saved before per-app styles have no appStyles key.
        let old = try JSONEncoder().encode(settings)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("appStyles"))
        settings = try JSONDecoder().decode(DictationSettings.self, from: old)
        settings.appStyles = [
            .init(id: "test.chat", name: "Chat", style: .casual),
            .init(id: "test.other", name: "Other", style: .lowercase)
        ]
        let base = DictationFormatter(settings)
        let text = "Hello from my project."
        XCTAssertEqual(base.forApplication("test.chat").format(text), "Hello from MyProject")
        XCTAssertEqual(base.forApplication("test.other").format(text), "hello from MyProject")
        XCTAssertEqual(base.forApplication("test.chat.editor").format(text), "Hello from MyProject.")
        XCTAssertEqual(base.forApplication(nil).format(text), "Hello from MyProject.")
        settings.cleanup = .verbatim
        XCTAssertEqual(DictationFormatter(settings).forApplication("test.other").format(text), text)
        XCTAssertEqual(base.forApplication("test.other").format(text), "hello from MyProject")
        let encoded = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(DictationSettings.self, from: encoded), settings)
    }

    func testLocalDictionaryRoundTripAndLargeTranscript() throws {
        let suite = "FlowLocalTest-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = DictationSettings()
        settings.rules = [.init(kind: .word, spoken: "My widget", written: "MyWidget")]
        settings.save(defaults)
        XCTAssertEqual(DictationSettings.read(defaults), settings)
        let input = String(repeating: "Please test My widget on Monday. ", count: 700)
        let output = DictationFormatter(settings).format(input + "We can meet on Tuesday, actually no, Thursday.")
        XCTAssertEqual(output.components(separatedBy: "MyWidget").count - 1, 700)
        XCTAssertTrue(output.hasSuffix("We can meet on Thursday."))
        XCTAssertFalse(output.contains("Tuesday"))
    }
}
