import Foundation

struct TranslationRecord: Identifiable, Codable, Equatable {
    var id = UUID()
    let original: String
    let translation: String
    let source: TranslateLanguage
    let target: TranslateLanguage
    let provider: TranslationProvider
    var createdAt = Date()
    var favorite = false

    var result: TranslationResult { .init(text: translation, source: source, target: target, provider: provider) }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || original.localizedCaseInsensitiveContains(query)
            || translation.localizedCaseInsensitiveContains(query)
    }
}

/// A small, device-only journal. Starred items have a separate lifetime from recent queries.
struct HistoryBook {
    private(set) var records: [TranslationRecord]
    let url: URL?
    static let recentLimit = 100
    static let standardURL = URL.applicationSupportDirectory
        .appending(path: "app.ctrans.mac", directoryHint: .isDirectory)
        .appending(path: "History.json")

    init(url: URL? = Self.standardURL) throws {
        self.url = url
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            records = []
            return
        }
        records = try JSONDecoder().decode([TranslationRecord].self, from: Data(contentsOf: url))
    }

    mutating func add(_ value: TranslationRecord) throws {
        var stored = value
        var next = records
        if let index = next.firstIndex(where: {
            $0.original == value.original && $0.source == value.source && $0.target == value.target
                && $0.provider == value.provider
        }) {
            let old = next.remove(at: index)
            stored.id = old.id
            stored.favorite = old.favorite || value.favorite
        }
        next.insert(stored, at: 0)
        try replace(next)
    }

    mutating func toggle(_ item: TranslationRecord, keepRecents: Bool) throws {
        if let index = records.firstIndex(where: {
            $0.original == item.original && $0.source == item.source && $0.target == item.target
                && $0.provider == item.provider
        }) {
            var next = records
            next[index].favorite.toggle()
            if !keepRecents, !next[index].favorite { next.remove(at: index) }
            try replace(next)
        } else {
            var saved = item
            saved.favorite = true
            try add(saved)
        }
    }

    mutating func remove(_ id: UUID) throws { try replace(records.filter { $0.id != id }) }
    mutating func clearRecents() throws { try replace(records.filter(\.favorite)) }

    private mutating func replace(_ next: [TranslationRecord]) throws {
        var count = 0
        let trimmed = next.filter { item in
            if item.favorite { return true }
            count += 1
            return count <= Self.recentLimit
        }
        if let url {
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let bytes = try JSONEncoder().encode(trimmed)
            try bytes.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        records = trimmed
    }
}
