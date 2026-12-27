import Foundation

/// Anonymous GET requests only. No translation-memory contributions, credentials,
/// persistent disk cache, or redirects containing selected text.
struct MyMemoryClient: Sendable {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let fetch: Fetch

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    init(fetch: @escaping Fetch = { try await MyMemoryClient.session.data(for: $0) }) {
        self.fetch = fetch
    }

    func translate(_ text: String, from: TranslateLanguage, to: TranslateLanguage) async throws -> String {
        // Validate the complete input before sending any part of an oversized request.
        guard text.unicodeScalars.count <= 5_000 else { throw TranslationFailure.inputTooLong }
        let parts = try TranslationSegment.split(text, byteLimit: 500)
        return try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var results = Array(repeating: "", count: parts.count)
            var scheduled = 0
            // At most two active requests. Keep their original order even when the
            // second one finishes first, and fail the whole query on partial failure.
            func enqueue(_ index: Int) {
                let part = parts[index]
                group.addTask {
                    try Task.checkCancellation()
                    guard !part.text.isEmpty else { return (index, part.original) }
                    let output = try await fetchSegment(part.text, from: from, to: to)
                    return (index, part.replacingText(with: output))
                }
            }
            while scheduled < min(parts.count, 2) {
                enqueue(scheduled)
                scheduled += 1
            }
            while let (index, value) = try await group.next() {
                try Task.checkCancellation()
                results[index] = value
                if scheduled < parts.count {
                    enqueue(scheduled)
                    scheduled += 1
                }
            }
            return results.joined()
        }
    }

    static func request(_ text: String, from: TranslateLanguage, to: TranslateLanguage) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.mymemory.translated.net"
        components.path = "/get"
        components.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: from.serviceCode + "|" + to.serviceCode),
        ]
        // PHP interprets an unescaped plus as a space (for example, "C++").
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw TranslationFailure.onlineUnavailable }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        return request
    }

    private func fetchSegment(_ text: String, from: TranslateLanguage, to: TranslateLanguage) async throws -> String {
        let request = try Self.request(text, from: from, to: to)
        do {
            let (data, response) = try await fetch(request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw TranslationFailure.invalidResponse }
            return try Self.parse(data, httpStatus: http.statusCode)
        } catch let error as TranslationFailure {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw TranslationFailure.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost:
                throw TranslationFailure.noNetwork
            default: throw TranslationFailure.onlineUnavailable
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Underlying network errors may contain the query URL and source text.
            throw TranslationFailure.onlineUnavailable
        }
    }

    static func parse(_ data: Data, httpStatus: Int) throws -> String {
        guard httpStatus != 429 else { throw TranslationFailure.quota }
        guard (200..<300).contains(httpStatus) else { throw TranslationFailure.onlineUnavailable }
        guard data.count <= 2_000_000,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw TranslationFailure.invalidResponse
        }
        let status = (json["responseStatus"] as? Int) ?? Int(json["responseStatus"] as? String ?? "")
        if status == 429 || json["quotaFinished"] as? Bool == true { throw TranslationFailure.quota }
        if status == 403 || status == 400 || json["mtLangSupported"] as? Bool == false {
            throw TranslationFailure.unsupportedPair
        }
        guard status == 200,
            let payload = json["responseData"] as? [String: Any],
            let output = payload["translatedText"] as? String,
            !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw TranslationFailure.invalidResponse
        }
        if output.uppercased().hasPrefix("MYMEMORY WARNING:") { throw TranslationFailure.quota }
        return output
    }
}
