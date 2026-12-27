import CoreServices
import Foundation

/// A short, local dictionary preview. The full input is already displayed by the caller.
enum SystemDictionary {
    private static let reader = Reader()

    static func definition(for text: String) async -> String? {
        guard !Task.isCancelled, let term = query(from: text) else { return nil }
        guard let result = await reader.lookup(term), !Task.isCancelled else { return nil }
        return result
    }

    /// Serialize the synchronous DictionaryServices calls away from the main actor.
    private actor Reader {
        func lookup(_ term: String) -> String? {
            guard !Task.isCancelled else { return nil }
            let source = term as CFString
            let range = CFRange(location: 0, length: CFStringGetLength(source))
            guard let value = DCSCopyTextDefinition(nil, source, range)?.takeRetainedValue() else { return nil }
            return SystemDictionary.preview(value as String, for: term)
        }
    }

    static func query(from text: String) -> String? {
        guard text.utf8.count <= 384 else { return nil }
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "“”‘’\"「」『』《》()（）!?！？,，。;；:："))
        let value = text.trimmingCharacters(in: trim).precomposedStringWithCanonicalMapping
        guard !value.isEmpty, value.count <= 64, !value.contains(where: \.isNewline),
            value.rangeOfCharacter(from: .letters) != nil
        else { return nil }
        let allowed = CharacterSet.alphanumerics.union(.nonBaseCharacters).union(.whitespaces)
            .union(CharacterSet(charactersIn: ".'’-‐‑+#・"))
        guard value.rangeOfCharacter(from: allowed.inverted) == nil else { return nil }
        let words = value.split(whereSeparator: \.isWhitespace)
        guard words.count <= 5 else { return nil }
        return words.joined(separator: " ")
    }

    static func preview(_ raw: String, for term: String) -> String? {
        var body = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !body.isEmpty, !term.isEmpty else { return nil }

        // Some dictionaries repeat the headword or add a homograph index before the pronunciation.
        let escaped = NSRegularExpression.escapedPattern(for: term)
        body = body.replacingOccurrences(
            of: "^(?i:(?:" + escaped + "(?: +|$)){1,2})(?:[0-9]+ +(?=[|]))?",
            with: "", options: .regularExpression)
        guard !body.isEmpty else { return nil }
        body = body.replacingOccurrences(of: #"^\|\s*([^|]+?)\s*\|\s*"#, with: "$1\n", options: .regularExpression)

        // In longer bilingual entries, examples can hide all later senses. Keep the senses first.
        if body.count > 480 {
            body = body.replacingOccurrences(
                of: #"▸[^\n]*?(?=[①-⑳]| [A-Z]\. [a-z]|\n|$)"#,
                with: "", options: .regularExpression)
        }
        body = body.replacingOccurrences(of: #" (?=[A-Z]\. [a-z])"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #" *([②-⑳])"#, with: "\n$1", options: .regularExpression)
            .replacingOccurrences(of: #" *▸ *"#, with: "\n▸ ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        let lines = body.split(separator: "\n")
        let excerpt = lines.prefix(8).joined(separator: "\n")
        if excerpt.count > 520 || (lines.count > 8 && excerpt.count == 520) {
            let prefix = excerpt.prefix(519)
            let boundary = prefix.suffix(55).lastIndex(where: \.isWhitespace) ?? prefix.endIndex
            return String(prefix[..<boundary]) + "…"
        }
        return lines.count > 8 ? excerpt + "…" : excerpt
    }
}
