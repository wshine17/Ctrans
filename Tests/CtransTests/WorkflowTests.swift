import AppKit
import XCTest

@testable import Ctrans

final class WorkflowTests: XCTestCase {
    private func sample(_ text: String, favorite: Bool = false) -> TranslationRecord {
        .init(
            original: text, translation: "译文 " + text, source: .en, target: .zhHans,
            provider: .apple, favorite: favorite)
    }

    func testBookKeepsFavoritesWhenRecentItemsRollOver() throws {
        var book = try HistoryBook(url: nil)
        let saved = sample("first", favorite: true)
        try book.add(saved)
        for i in 1...105 { try book.add(sample("entry \(i)")) }
        XCTAssertEqual(book.records.count, HistoryBook.recentLimit + 1)
        XCTAssertEqual(book.records.last?.id, saved.id)
        XCTAssertEqual(book.records.first?.original, "entry 105")
        try book.clearRecents()
        XCTAssertEqual(book.records, [saved])
        try book.remove(saved.id)
        XCTAssertTrue(book.records.isEmpty)
    }

    func testDeduplicationPreservesStarAndIdentityButRefreshesTranslation() throws {
        var book = try HistoryBook(url: nil)
        let saved = sample("test", favorite: true)
        try book.add(saved)
        let newValue = TranslationRecord(
            original: "test", translation: "测试", source: .en,
            target: .zhHans, provider: .apple)
        try book.add(newValue)
        XCTAssertEqual(book.records.count, 1)
        XCTAssertEqual(book.records.first?.id, saved.id)
        XCTAssertEqual(book.records.first?.translation, "测试")
        XCTAssertTrue(book.records[0].favorite)
        try book.toggle(newValue, keepRecents: false)
        XCTAssertTrue(book.records.isEmpty)
    }

    func testHistoryStoresOnlyLocalDataAndCanRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("records.json")
        var book = try HistoryBook(url: url)
        try book.add(sample("TEST"))
        let local = try HistoryBook(url: url)
        XCTAssertEqual(local.records, book.records)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        XCTAssertTrue(local.records[0].matches(" test "))
        XCTAssertTrue(local.records[0].matches("译文"))
        XCTAssertFalse(local.records[0].matches("no match"))
    }

    func testMalformedHistoryIsNotOverwritten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data("broken".utf8)
        try bytes.write(to: url)
        XCTAssertThrowsError(try HistoryBook(url: url))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testShortcutsAreUniqueAndUserConfigurationSurvivesRestart() throws {
        let name = "app.ctrans.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var options = Preferences()
        let bindings = QuickAction.allCases.map { options[$0] }
        XCTAssertEqual(Set(bindings).count, QuickAction.allCases.count)
        XCTAssertEqual(options[.selection].display, "⌃⌥D")
        XCTAssertEqual(options[.screenshot].display, "⌃⌥S")
        options[.selection].letter = "Y"
        options[.ocrOnly].modifiers = .off
        options.saveHistory = false
        options.save(to: defaults)
        XCTAssertEqual(Preferences.load(from: defaults), options)
    }

    func testFloatingWindowFollowsPointerAndStaysOnSecondaryScreen() {
        let screen = NSRect(x: -2160, y: 120, width: 2160, height: 1320)
        let size = NSSize(width: 510, height: 480)
        for point in [NSPoint(x: -1, y: 122), NSPoint(x: -2159, y: 1439), NSPoint(x: -1090, y: 700)] {
            let frame = NSRect(origin: WindowPosition.near(point, size: size, on: screen), size: size)
            XCTAssertTrue(screen.contains(frame))
            XCTAssertFalse(frame.contains(point))
        }
    }

    func testRemoteOrInvalidImagesAreRejected() {
        XCTAssertThrowsError(try ImageLoader.read(URL(string: "https://example.org/test.png")!))
        XCTAssertThrowsError(try ImageLoader.read(data: Data("not an image".utf8)))
    }

    @MainActor
    func testOnlineConsentDoesNotSurviveRestartOrChangeFromSettingsWithoutConsent() throws {
        let name = "app.ctrans.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = TranslatorModel(defaults: defaults, historyURL: nil)
        var requested = false
        model.perform = { if case .confirmOnline = $0 { requested = true } }
        model.selectProvider(.online)
        XCTAssertTrue(requested)
        XCTAssertEqual(model.provider, .apple)
        model.selectProvider(.online, confirmed: true)
        XCTAssertEqual(model.provider, .online)
        let relaunched = TranslatorModel(defaults: defaults, historyURL: nil)
        XCTAssertEqual(relaunched.provider, .apple)
    }

    @MainActor
    func testManualEditsCancelLookupAndClearStaleResults() async throws {
        let model = isolatedModel()
        model.preferences.source = .zhHant
        model.preferences.target = .zhHans
        model.accept("簡體測試")
        model.edit("新的文字")
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertEqual(model.input, "新的文字")
        XCTAssertNil(model.result)
        XCTAssertNil(model.dictionary)
        XCTAssertEqual(model.state, .ready)
        XCTAssertTrue(model.history.records.isEmpty)
    }

    @MainActor
    func testCompleteLocalTranslationAndHistoryFlow() async throws {
        let model = isolatedModel()
        model.preferences.source = .zhHant
        model.preferences.target = .zhHans
        model.accept("閱讀讓我們看見更大的世界。", fromImage: true)
        try await settle(model)
        let result = try XCTUnwrap(model.result)
        XCTAssertEqual(result.translation, "阅读让我们看见更大的世界。")
        XCTAssertTrue(model.transcription)
        XCTAssertEqual(model.history.records.count, 1)
        model.toggleFavorite(result)
        XCTAssertTrue(model.currentIsFavorite)
        model.clear()
        XCTAssertFalse(model.transcription)
        XCTAssertNil(model.result)
        model.load(result)
        XCTAssertTrue(model.currentIsFavorite)
        model.swap()
        try await settle(model)
        XCTAssertEqual(model.input, "阅读让我们看见更大的世界。")
        XCTAssertEqual(model.result?.target, .zhHant)
        XCTAssertEqual(model.result?.translation, "閱讀讓我們看見更大的世界。")
        model.clearRecent()
        XCTAssertEqual(model.history.records.count, 1)
    }

    @MainActor
    func testDisabledHistoryDoesNotPreventExplicitFavorites() async throws {
        let model = isolatedModel()
        model.preferences.saveHistory = false
        model.preferences.source = .zhHant
        model.preferences.target = .zhHans
        model.accept("翻譯")
        try await settle(model)
        XCTAssertTrue(model.history.records.isEmpty)
        let item = try XCTUnwrap(model.result)
        model.toggleFavorite(item)
        XCTAssertTrue(model.currentIsFavorite)
        model.toggleFavorite(item)
        XCTAssertTrue(model.history.records.isEmpty)
    }

    @MainActor
    func testAcquisitionErrorDoesNotRetryLastQueryOrSendIt() {
        let model = isolatedModel()
        model.edit("old text")
        model.fail("没有选中文字。")
        XCTAssertFalse(model.canRetryTranslation)
        model.selectProvider(.online, confirmed: true)
        XCTAssertEqual(model.state, .failed("没有选中文字。"))
        XCTAssertTrue(model.history.records.isEmpty)
    }

    @MainActor
    func testExternalReadInvalidatedByEditingAndClearing() {
        let model = isolatedModel()
        var calls = 0
        model.invalidateExternalRead = { calls += 1 }
        model.edit("new")
        model.clear()
        model.resetWork()
        XCTAssertEqual(calls, 3)
    }

    @MainActor
    private func isolatedModel() -> TranslatorModel {
        let suite = "app.ctrans.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return TranslatorModel(defaults: defaults, historyURL: nil)
    }

    @MainActor
    private func settle(_ model: TranslatorModel) async throws {
        for _ in 0..<100 where model.state.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.state.busy)
    }
}
