import Foundation

/// Preserve whitespace between requests and never split an extended grapheme.
/// MyMemory measures its input in UTF-8 bytes, not Swift Characters.
struct TranslationSegment: Equatable, Sendable {
    let prefix: String
    let text: String
    let suffix: String

    var original: String { prefix + text + suffix }

    func replacingText(with translation: String) -> String {
        prefix + translation.trimmingCharacters(in: .whitespacesAndNewlines) + suffix
    }

    private init(_ raw: Substring) {
        if let first = raw.firstIndex(where: { !$0.isWhitespace }),
            let last = raw.lastIndex(where: { !$0.isWhitespace })
        {
            prefix = String(raw[..<first])
            text = String(raw[first...last])
            suffix = String(raw[raw.index(after: last)...])
        } else {
            prefix = String(raw)
            text = ""
            suffix = ""
        }
    }

    static func split(_ input: String, byteLimit: Int) throws -> [Self] {
        let stops: Set<Character> = [".", "!", "?", "。", "！", "？", "；", ";", "…", "،", "؟"]
        var output = [Self]()
        var start = input.startIndex
        while start < input.endIndex {
            var index = start
            var used = 0
            var sentence: String.Index?
            var word: String.Index?
            while index < input.endIndex {
                let character = input[index]
                let bytes = character.utf8.count
                guard bytes <= byteLimit else { throw TranslationFailure.oversizedCharacter }
                if used + bytes > byteLimit { break }
                used += bytes
                input.formIndex(after: &index)
                if character.isWhitespace { word = index }
                if used >= byteLimit / 2, character.isNewline || stops.contains(character) {
                    sentence = index
                }
            }
            let end = index == input.endIndex ? index : (sentence ?? word ?? index)
            output.append(Self(input[start..<end]))
            start = end
        }
        return output
    }
}
