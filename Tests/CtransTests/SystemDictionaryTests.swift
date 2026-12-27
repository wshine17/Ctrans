import XCTest

@testable import Ctrans

final class SystemDictionaryTests: XCTestCase {
    func testQueryAcceptsWordsAndShortPhrases() {
        XCTAssertEqual(SystemDictionary.query(from: "  “Hello!”\n"), "Hello")
        XCTAssertEqual(SystemDictionary.query(from: " light   bulb  "), "light bulb")
        XCTAssertEqual(SystemDictionary.query(from: "re\u{301}sume\u{301}"), "résumé")
        XCTAssertEqual(SystemDictionary.query(from: "won’t"), "won’t")
        XCTAssertEqual(SystemDictionary.query(from: "翻译"), "翻译")
        XCTAssertEqual(SystemDictionary.query(from: "C++"), "C++")
    }

    func testRejectsMultiLineTextLongSentencesAndLinks() {
        for input in [
            "  ", "123", "🧭", "Type\nSomething", "one\rtwo",
            "one two three four five six", "https://example.com", "abc@example.com",
            String(repeating: "a", count: 65), String(repeating: "字", count: 200),
        ] {
            XCTAssertNil(SystemDictionary.query(from: input), input)
        }
    }

    func testDictionaryPreviewRemovesDuplicateHeadingButKeepsPronunciation() {
        let result = SystemDictionary.preview(
            "Light light 1 | sound | A. noun ① bright ② lamp B. verb to illuminate", for: "light")
        XCTAssertEqual(result, "sound\nA. noun ① bright\n② lamp\nB. verb to illuminate")
        XCTAssertNil(SystemDictionary.preview("light", for: "light"))
        XCTAssertNil(SystemDictionary.preview("   ", for: "light"))
        XCTAssertEqual(SystemDictionary.preview("lightly adverb", for: "light"), "lightly adverb")
        XCTAssertEqual(SystemDictionary.preview("C++ noun programming", for: "C++"), "noun programming")
    }

    func testLongExamplesDoNotHideLaterSenses() {
        let raw = "term | sound | ① one▸ " + String(repeating: "example ", count: 100) + "② two▸ next ③ three"
        XCTAssertEqual(SystemDictionary.preview(raw, for: "term"), "sound\n① one\n② two\n③ three")
        XCTAssertEqual(SystemDictionary.preview("term noun▸  example", for: "term"), "noun\n▸ example")
    }

    func testPreviewLimitsLongEntriesWithoutBreakingCharacters() throws {
        let text = String(repeating: "🍎", count: 1000)
        let long = try XCTUnwrap(SystemDictionary.preview(text, for: "test"))
        XCTAssertEqual(long.count, 520)
        XCTAssertTrue(long.hasSuffix("🍎…"))
        let senses = "term one " + String(repeating: "② two ", count: 14)
        let many = try XCTUnwrap(SystemDictionary.preview(senses, for: "term"))
        XCTAssertEqual(many.split(separator: "\n").count, 8)
        XCTAssertTrue(many.hasSuffix("…"))
    }

    func testInvalidInputSkipsSystemLookup() async {
        let result = await SystemDictionary.definition(for: "one\ntwo")
        XCTAssertNil(result)
    }
}
