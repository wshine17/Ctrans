import Foundation
import SwiftUI
import Translation

/// One engine per translation window. The latest request owns the result.
/// No Apple session escapes the lifetime of SwiftUI's translationTask closure.
@MainActor
final class TranslationEngine: ObservableObject {
    fileprivate struct AppleWork {
        let id: UUID
        let configuration: TranslationSession.Configuration
        // nil means the user explicitly requested language pack preparation.
        let text: String?
    }

    @Published fileprivate private(set) var appleWork: AppleWork?
    private var continuation: CheckedContinuation<String, Error>?
    private var pendingHost: Task<Void, Never>?
    private var runningSession: UUID?
    private var currentID: UUID?
    private var currentTask: Task<String, Error>?
    private let online: MyMemoryClient

    init(online: MyMemoryClient = .init()) { self.online = online }

    func translate(
        _ text: String, from: TranslateLanguage = .auto, to: TranslateLanguage = .auto,
        using provider: TranslationProvider = .apple
    ) async throws -> TranslationResult {
        try Task.checkCancellation()
        cancel()
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw TranslationFailure.empty }
        let (source, target) = try TranslateLanguage.resolve(input, from: from, to: to)

        // Apple Translation treats the two Chinese scripts as one language.
        // Convert using the system ICU tables, even if online mode was chosen.
        if source.isChinese && target.isChinese {
            let transform = target == .zhHans ? "Traditional-Simplified" : "Simplified-Traditional"
            guard let output = input.applyingTransform(.init(transform), reverse: false) else {
                throw TranslationFailure.unsupportedPair
            }
            return TranslationResult(text: output, source: source, target: target, provider: .apple)
        }
        let output = try await run { [self] id in
            switch provider {
            case .apple:
                return try await waitForApple(id: id, text: input, from: source, to: target)
            case .online:
                return try await online.translate(input, from: source, to: target)
            }
        }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationFailure.invalidResponse
        }
        return TranslationResult(text: output, source: source, target: target, provider: provider)
    }

    func prepare(from: TranslateLanguage, to: TranslateLanguage) async throws {
        try Task.checkCancellation()
        cancel()
        guard from != .auto, to != .auto else { throw TranslationFailure.unknownLanguage }
        guard from != to else { throw TranslationFailure.identicalLanguages }
        if from.isChinese && to.isChinese { return }
        _ = try await run { [self] id in
            try await waitForApple(id: id, text: nil, from: from, to: to)
        }
    }

    enum Availability { case installed, download, unsupported, unknown }

    func isInstalled(from: TranslateLanguage, to: TranslateLanguage) async -> Bool {
        await availability(from: from, to: to) == .installed
    }

    func availability(from: TranslateLanguage, to: TranslateLanguage) async -> Availability {
        guard from != .auto, to != .auto, from != to else { return .unsupported }
        if from.isChinese && to.isChinese { return .installed }
        // Keep an XPC timeout distinct from missing language packages.
        let (stream, sink) = AsyncStream<Availability>.makeStream()
        let check = Task {
            let status = await LanguageAvailability().status(from: from.appleLanguage, to: to.appleLanguage)
            switch status {
            case .installed: sink.yield(.installed)
            case .supported: sink.yield(.download)
            case .unsupported: sink.yield(.unsupported)
            @unknown default: sink.yield(.unknown)
            }
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(4))
            sink.yield(.unknown)
        }
        defer { check.cancel(); timeout.cancel(); sink.finish() }
        for await status in stream { return status }
        return .unknown
    }

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        currentID = nil
        if let request = appleWork { finish(request.id, .failure(CancellationError())) }
    }

    private func run(_ operation: @escaping @MainActor (UUID) async throws -> String) async throws -> String {
        let id = UUID()
        let task = Task { @MainActor in
            try Task.checkCancellation()
            let output = try await operation(id)
            try Task.checkCancellation()
            return output
        }
        currentTask = task
        currentID = id
        defer {
            if currentID == id { currentID = nil; currentTask = nil }
        }
        return try await withTaskCancellationHandler {
            let output = try await task.value
            try Task.checkCancellation()
            guard currentID == id else { throw CancellationError() }
            return output
        } onCancel: {
            task.cancel()
        }
    }

    private func waitForApple(
        id: UUID, text: String?, from: TranslateLanguage, to: TranslateLanguage
    ) async throws -> String {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { waiting in
                let configuration = TranslationSession.Configuration(
                    source: from.appleLanguage, target: to.appleLanguage
                )
                continuation = waiting
                appleWork = AppleWork(id: id, configuration: configuration, text: text)
                pendingHost = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    self?.finish(id, .failure(TranslationFailure.hostUnavailable))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(id, .failure(CancellationError())) }
        }
    }

    fileprivate func process(_ session: TranslationSession, id: UUID) async {
        guard let work = appleWork, work.id == id, runningSession != id else { return }
        runningSession = id
        pendingHost?.cancel()
        pendingHost = nil
        do {
            try Task.checkCancellation()
            if let text = work.text {
                let pieces = try TranslationSegment.split(text, byteLimit: 4_096)
                var output = ""
                for part in pieces {
                    try Task.checkCancellation()
                    guard appleWork?.id == id else { return }
                    if part.text.isEmpty { output += part.original; continue }
                    let response = try await session.translate(part.text)
                    guard !response.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw TranslationFailure.invalidResponse
                    }
                    output += part.replacingText(with: response.targetText)
                }
                finish(id, .success(output))
            } else {
                try await session.prepareTranslation()
                finish(id, .success(""))
            }
        } catch {
            finish(id, .failure(Self.localizedAppleError(error)))
        }
    }

    private func finish(_ id: UUID, _ result: Result<String, Error>) {
        guard appleWork?.id == id else { return }
        let waiting = continuation
        continuation = nil
        pendingHost?.cancel()
        pendingHost = nil
        runningSession = nil
        appleWork = nil
        waiting?.resume(with: result)
    }

    private static func localizedAppleError(_ error: Error) -> Error {
        if let failure = error as? TranslationFailure { return failure }
        if error is CancellationError || (error as? CocoaError)?.code == .userCancelled {
            return CancellationError()
        }
        switch error {
        case TranslationError.unsupportedLanguagePairing, TranslationError.unsupportedSourceLanguage,
            TranslationError.unsupportedTargetLanguage:
            return TranslationFailure.unsupportedPair
        case TranslationError.unableToIdentifyLanguage: return TranslationFailure.unknownLanguage
        case TranslationError.nothingToTranslate: return TranslationFailure.empty
        default: return TranslationFailure.appleUnavailable
        }
    }
}

@MainActor
private struct TranslationHost: ViewModifier {
    @ObservedObject var engine: TranslationEngine

    func body(content: Content) -> some View {
        // macOS 15 can coalesce rapid nil → configuration updates for the
        // same pair even after invalidate(). Give only the background worker
        // a new identity. The visible editor retains selection and focus.
        content.background {
            if let work = engine.appleWork {
                Color.clear
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .translationTask(work.configuration) { session in
                        await engine.process(session, id: work.id)
                    }
                    .id(work.id)
            }
        }
    }
}

extension View {
    /// Attach once to a persistent, visible root that can present Apple's download sheet.
    @MainActor
    func translationHost(_ engine: TranslationEngine) -> some View {
        modifier(TranslationHost(engine: engine))
    }
}
