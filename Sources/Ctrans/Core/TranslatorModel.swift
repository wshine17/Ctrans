import AppKit
import Combine

enum Page { case translate, history, settings }
enum PrivacyAccess: String { case selection = "辅助功能", screen = "屏幕录制" }
enum AppAction {
    case quick(QuickAction), paste, openImage, drop(URL), pasteImage(CGImage)
    case requestAccess(PrivacyAccess), openPrivacy(PrivacyAccess)
    case pin, close, quit, guide, shortcutsChanged, monitorChanged, confirmOnline
}

enum WorkState: Equatable {
    case ready, readingImage, translating, preparing, needsLanguages(TranslateLanguage, TranslateLanguage), failed(
        String)
    var busy: Bool {
        switch self {
        case .readingImage, .translating, .preparing: true;
        default: false
        }
    }
}

@MainActor
final class TranslatorModel: ObservableObject {
    let engine = TranslationEngine()
    let reader = Reader()
    private let defaults: UserDefaults
    var perform: (AppAction) -> Void = { _ in }
    var invalidateExternalRead: () -> Void = {}
    private(set) var selectAllOnFocus = false

    @Published var page: Page = .translate
    @Published var preferences: Preferences {
        didSet {
            preferences.save(to: defaults)
            if oldValue.keys != preferences.keys { perform(.shortcutsChanged) }
            if oldValue.showSelectionButton != preferences.showSelectionButton { perform(.monitorChanged) }
        }
    }
    @Published private(set) var provider: TranslationProvider = .apple
    @Published private(set) var history: HistoryBook
    @Published private(set) var input = ""
    @Published private(set) var result: TranslationRecord?
    @Published private(set) var dictionary: String?
    @Published private(set) var state: WorkState = .ready
    @Published private(set) var toast: String?
    @Published private(set) var focusToken = 0
    @Published var authorizedSelection = false
    @Published var authorizedScreen = false
    @Published var conflicts = Set<QuickAction>()
    @Published var pinned = false
    @Published var compact = false
    @Published var permissionHint: PrivacyAccess?
    @Published var applePairInstalled: Bool?
    @Published var appleStatusText: String?
    @Published var transcription = false

    private var operation: Task<Void, Never>?
    private var dictionaryOperation: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var generation: UInt = 0
    private var lastFailedQuery = false

    init(defaults: UserDefaults = .standard, historyURL: URL? = HistoryBook.standardURL) {
        self.defaults = defaults
        preferences = Preferences.load(from: defaults)
        do {
            history = try HistoryBook(url: historyURL)
        } catch {
            history = try! HistoryBook(url: nil)
            toast = "无法读取原有记录，本次记录仅保留在内存中。"
        }
    }

    func retry() {
        if case .needsLanguages = state { translate(allowDownload: true) } else { translate() }
    }

    var trimmed: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
    var inputSize: CGFloat { preferences.largerText ? 21 : 17 }
    var outputSize: CGFloat { preferences.largerText ? 23 : 19 }
    var currentIsFavorite: Bool {
        guard let result else { return false }
        return history.records.contains { isSame($0, as: result) && $0.favorite }
    }

    var canRetryTranslation: Bool { lastFailedQuery && !trimmed.isEmpty }

    func focus(selectAll: Bool = false) {
        selectAllOnFocus = selectAll
        focusToken &+= 1
    }

    func edit(_ text: String) {
        guard text != input else { return }
        resetWork()
        input = text
        result = nil
        dictionary = nil
        transcription = false
        lastFailedQuery = false
        permissionHint = nil
    }

    func clear() {
        resetWork()
        result = nil
        dictionary = nil
        input = ""
        transcription = false
        lastFailedQuery = false
        permissionHint = nil
        focus()
    }

    func accept(_ text: String, fromImage: Bool = false) {
        page = .translate
        edit(text)
        transcription = fromImage
        translate()
    }

    func useExample() {
        preferences.source = .auto
        preferences.target = .auto
        accept("light")
    }

    func setLanguage(_ lang: TranslateLanguage, source: Bool) {
        guard lang != (source ? preferences.source : preferences.target) else { return }
        let shouldRun = result != nil || state == .translating || lastFailedQuery
        if source {
            preferences.source = lang
            if lang != .auto, lang == preferences.target { preferences.target = .auto }
        } else {
            preferences.target = lang
            if lang != .auto, lang == preferences.source { preferences.source = .auto }
        }
        if shouldRun { translate() }
    }

    func swap() {
        if let result {
            let old = result
            resetWork()
            preferences.source = old.target
            preferences.target = old.source
            input = old.translation
            // A reverse query must be retranslated. The original is not a verified reverse result.
            self.result = nil
            transcription = false
            translate()
        } else {
            let shouldRun = state == .translating || lastFailedQuery
            let detected = preferences.source == .auto ? TranslateLanguage.detect(trimmed) : preferences.source
            let from = detected == .auto ? TranslateLanguage.en : detected
            let to =
                preferences.target == .auto ? (from.isChinese ? .en : TranslateLanguage.zhHans) : preferences.target
            preferences.source = to
            preferences.target = from
            if shouldRun { translate() }
        }
    }

    func selectProvider(_ value: TranslationProvider, confirmed: Bool = false) {
        guard provider != value else { return }
        if value == .online, !confirmed { perform(.confirmOnline); return }
        let shouldRetry = page == .translate && (result != nil || state == .translating || lastFailedQuery)
        if state == .translating || state == .preparing { resetWork() }
        provider = value
        if shouldRetry { translate() }
    }

    func translate(allowDownload: Bool = false) {
        let sourceText = trimmed
        guard !sourceText.isEmpty else { focus(); return }
        resetWork()
        let ticket = generation
        let source = preferences.source, target = preferences.target, service = provider
        page = .translate
        result = nil
        dictionary = nil
        permissionHint = nil
        lastFailedQuery = false
        guard sourceText.utf8.count <= 60_000 else {
            fail("原文过长，请拆成较短的段落再翻译。")
            return
        }
        lookup(sourceText, generation: ticket)
        if let pair = try? TranslateLanguage.resolve(sourceText, from: source, to: target),
            let matching = history.records.first(where: {
                $0.original == sourceText && $0.provider == service && $0.source == pair.source
                    && $0.target == pair.target && Date().timeIntervalSince($0.createdAt) < 86_400
            }), preferences.saveHistory
        {
            result = matching
            return
        }
        state = .translating
        operation = Task { [weak self, engine] in
            do {
                if service == .apple, !allowDownload,
                    let pair = try? TranslateLanguage.resolve(sourceText, from: source, to: target)
                {
                    let availability = await engine.availability(from: pair.source, to: pair.target)
                    guard let self, self.generation == ticket, !Task.isCancelled else { return }
                    switch availability {
                    case .download:
                        self.state = .needsLanguages(pair.source, pair.target)
                        self.lastFailedQuery = true
                        return
                    case .unsupported:
                        throw TranslationFailure.unsupportedPair
                    case .installed, .unknown: break
                    }
                }
                try Task.checkCancellation()
                let response = try await engine.translate(sourceText, from: source, to: target, using: service)
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                self.receive(response, for: sourceText)
            } catch {
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                self.lastFailedQuery = true
                if error is CancellationError {
                    self.state = .failed("翻译已取消。可以重新翻译，或选择其他服务。")
                } else {
                    self.state = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func receive(_ response: TranslationResult, for text: String) {
        let item = TranslationRecord(
            original: text, translation: response.text, source: response.source,
            target: response.target, provider: response.provider)
        result = item
        state = .ready
        if preferences.saveHistory { updateHistory { try $0.add(item) } }
    }

    private func lookup(_ text: String, generation ticket: UInt) {
        guard text.count <= 64 else { return }
        dictionaryOperation = Task { [weak self] in
            let meaning = await SystemDictionary.definition(for: text)
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.dictionary = meaning
        }
    }

    func recognize(_ image: CGImage, capture: CaptureService) {
        resetWork()
        let ticket = generation
        page = .translate
        permissionHint = nil
        result = nil
        dictionary = nil
        lastFailedQuery = false
        state = .readingImage
        operation = Task { [weak self] in
            do {
                let text = try await capture.recognize(image)
                guard let self, ticket == self.generation, !Task.isCancelled else { return }
                self.accept(text, fromImage: true)
            } catch {
                guard let self, ticket == self.generation, !Task.isCancelled else { return }
                self.fail(error.localizedDescription)
            }
        }
    }

    func prepareLanguages() {
        resetWork()
        let ticket = generation
        state = .preparing
        appleStatusText = nil
        operation = Task { [weak self, engine] in
            do {
                try await engine.prepare(from: .en, to: .zhHans)
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                self.state = .ready
                let installed = await engine.isInstalled(from: .en, to: .zhHans)
                guard self.generation == ticket, !Task.isCancelled else { return }
                self.applePairInstalled = installed
                self.appleStatusText = self.applePairInstalled == true ? "中英语言包已就绪" : "语言包尚未就绪，请稍后再试。"
            } catch {
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                self.state = .ready
                self.appleStatusText = error is CancellationError ? "已取消下载" : error.localizedDescription
            }
        }
    }

    func refreshLanguages() async {
        let installed = await engine.isInstalled(from: .en, to: .zhHans)
        if !Task.isCancelled { applePairInstalled = installed }
    }

    func resetWork() {
        invalidateExternalRead()
        generation &+= 1
        operation?.cancel()
        operation = nil
        dictionaryOperation?.cancel()
        dictionaryOperation = nil
        engine.cancel()
        reader.stop()
        lastFailedQuery = false
        state = .ready
    }

    func fail(_ message: String, access: PrivacyAccess? = nil) {
        resetWork()
        page = .translate
        result = nil
        dictionary = nil
        lastFailedQuery = false
        permissionHint = access
        state = .failed(message)
    }

    func load(_ item: TranslationRecord) {
        resetWork()
        page = .translate
        input = item.original
        transcription = false
        result = item
        permissionHint = nil
        lastFailedQuery = false
        dictionary = nil
        lookup(item.original, generation: generation)
    }

    func toggleFavorite(_ item: TranslationRecord) {
        let keep = preferences.saveHistory
        updateHistory { try $0.toggle(item, keepRecents: keep) }
    }

    func remove(_ item: TranslationRecord) { updateHistory { try $0.remove(item.id) } }
    func clearRecent() { updateHistory { try $0.clearRecents() } }

    private func isSame(_ first: TranslationRecord, as second: TranslationRecord) -> Bool {
        first.original == second.original && first.source == second.source && first.target == second.target
            && first.provider == second.provider
    }

    private func updateHistory(_ action: (inout HistoryBook) throws -> Void) {
        do { try action(&history) } catch { notify("记录写入失败，请检查剩余磁盘空间和文件权限。") }
    }

    func notify(_ text: String) {
        toast = text
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.2)) } catch { return }
            self?.toast = nil
        }
    }

    @discardableResult
    func copy(_ text: String, message: String = "已复制") -> Bool {
        guard !text.isEmpty else { return false }
        let board = NSPasteboard.general
        board.clearContents()
        let success = board.setString(text, forType: .string)
        notify(success ? message : "复制失败，请重试。")
        return success
    }
}
