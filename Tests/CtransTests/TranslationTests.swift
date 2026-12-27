import Combine
import Foundation
import XCTest

@testable import Ctrans

final class TranslationTests: XCTestCase {
    func testScriptDetectionAndShortSelections() {
        let examples: [(String, TranslateLanguage)] = [
            ("你好世界", .zhHans), ("用 Swift 写应用", .zhHans), ("OpenAI 你好", .zhHans),
            ("螢幕截圖與翻譯", .zhHant), ("貓", .zhHant),
            ("こんにちは世界", .ja), ("新しい写真", .ja), ("안녕하세요", .ko),
            ("Hello world!", .en), ("C++", .en), ("API", .en), ("light", .en),
            ("An English sentence with 中文 characters and several more words.", .en),
            ("¡Hola, mundo!", .es), ("Bonjour tout le monde.", .fr), ("   123 🙌", .auto),
        ]
        for (input, expected) in examples {
            XCTAssertEqual(TranslateLanguage.detect(input), expected, input)
        }
    }

    func testDirectionUsesExplicitLanguageAndChineseEnglishDefaults() throws {
        let forward = try TranslateLanguage.resolve("hello", from: .auto, to: .auto)
        XCTAssertEqual(forward.source, .en)
        XCTAssertEqual(forward.target, .zhHans)
        let reverse = try TranslateLanguage.resolve("謝謝", from: .auto, to: .auto)
        XCTAssertEqual(reverse.source, .zhHant)
        XCTAssertEqual(reverse.target, .en)
        let explicit = try TranslateLanguage.resolve("明日", from: .ja, to: .ko)
        XCTAssertEqual(explicit.source, .ja)
        XCTAssertEqual(explicit.target, .ko)
        XCTAssertThrowsError(try TranslateLanguage.resolve("123", from: .auto, to: .en)) {
            XCTAssertEqual($0 as? TranslationFailure, .unknownLanguage)
        }
        XCTAssertThrowsError(try TranslateLanguage.resolve("hello", from: .en, to: .en)) {
            XCTAssertEqual($0 as? TranslationFailure, .identicalLanguages)
        }
    }

    func testByteLimitedSegmentationPreservesEveryScalarAndWhitespace() throws {
        let text = String(repeating: "  请翻译这一行 👩🏽‍💻。它包含 a\u{301} 和 𠮷。\n\nNext line. \r\n", count: 40)
        let parts = try TranslationSegment.split(text, byteLimit: 500)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.map(\.original).joined().utf8.map { $0 }, Array(text.utf8))
        XCTAssertTrue(parts.allSatisfy { $0.original.utf8.count <= 500 })
        XCTAssertEqual(parts.map { $0.replacingText(with: $0.text) }.joined(), text)
        XCTAssertThrowsError(try TranslationSegment.split("👩🏽‍💻", byteLimit: 3)) {
            XCTAssertEqual($0 as? TranslationFailure, .oversizedCharacter)
        }
    }

    func testOnlineRequestKeepsLiteralPlusAndUnicodeAndUsesGetOnly() throws {
        let text = "C++ & C# 中的 ? a=b / 100% + #片段\n下一行"
        let request = try MyMemoryClient.request(text, from: .zhHant, to: .en)
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "api.mymemory.translated.net")
        XCTAssertEqual(url.path, "/get")
        XCTAssertTrue(url.absoluteString.contains("C%2B%2B"))
        XCTAssertFalse(url.absoluteString.contains("+"))
        XCTAssertNil(url.fragment)
        XCTAssertEqual(
            components.queryItems,
            [
                URLQueryItem(name: "q", value: text), URLQueryItem(name: "langpair", value: "zh-TW|en"),
            ])
        XCTAssertNil(request.httpBody)
    }

    func testOnlineEnvelopeRejectsQuotaWarningsAndMalformedResponses() throws {
        let success = Data(#"{"responseStatus":"200","responseData":{"translatedText":"确实如此。"}} "#.utf8)
        XCTAssertEqual(try MyMemoryClient.parse(success, httpStatus: 200), "确实如此。")
        let errors: [(String, Int, TranslationFailure)] = [
            ("", 429, .quota), ("", 503, .onlineUnavailable),
            (#"{"responseStatus":429}"#, 200, .quota),
            (#"{"responseStatus":200,"quotaFinished":true}"#, 200, .quota),
            (#"{"responseStatus":200,"responseData":{"translatedText":"MYMEMORY WARNING: limit"}}"#, 200, .quota),
            (#"{"responseStatus":400}"#, 200, .unsupportedPair),
            (#"{"responseStatus":200,"responseData":{"translatedText":"   "}}"#, 200, .invalidResponse),
            ("<html>unavailable</html>", 200, .invalidResponse),
        ]
        for (body, status, expected) in errors {
            XCTAssertThrowsError(try MyMemoryClient.parse(Data(body.utf8), httpStatus: status)) {
                XCTAssertEqual($0 as? TranslationFailure, expected)
            }
        }
    }

    func testConcurrentOnlineResponsesStayInOrder() async throws {
        let text = String(repeating: "a", count: 500) + String(repeating: "b", count: 500) + "c"
        let client = MyMemoryClient { request in
            let query = try Self.query(request)
            if query.first == "a" { try await Task.sleep(for: .milliseconds(35)) }
            return try Self.response(request, translation: query.uppercased())
        }
        let translated = try await client.translate(text, from: .en, to: .zhHans)
        XCTAssertEqual(translated, text.uppercased())
    }

    func testOnlineFailureIsLocalizedWithoutEchoingInput() async {
        let client = MyMemoryClient { request in
            throw URLError(.notConnectedToInternet, userInfo: [NSURLErrorFailingURLErrorKey: request.url!])
        }
        do {
            _ = try await client.translate("PrivateExample", from: .en, to: .zhHans)
            XCTFail("A network error must not succeed")
        } catch {
            XCTAssertEqual(error as? TranslationFailure, .noNetwork)
            XCTAssertFalse(error.localizedDescription.contains("PrivateExample"))
        }
    }

    func testOversizedQueryIsRejectedBeforeNetworkAccess() async {
        let client = MyMemoryClient { _ in
            XCTFail("No partial upload is allowed for oversized input")
            throw URLError(.badURL)
        }
        do {
            _ = try await client.translate(String(repeating: "汉", count: 5001), from: .zhHans, to: .en)
            XCTFail("Should reject oversized input")
        } catch {
            XCTAssertEqual(error as? TranslationFailure, .inputTooLong)
        }
    }

    @MainActor
    func testChineseScriptConversionIsLocalAndEmptyInputIsRejected() async throws {
        let engine = TranslationEngine(
            online: MyMemoryClient { _ in
                XCTFail("Chinese script conversion must stay local")
                throw URLError(.badURL)
            })
        let converted = try await engine.translate("繁體中文的翻譯。", to: .zhHans, using: .online)
        XCTAssertEqual(converted.text, "繁体中文的翻译。")
        XCTAssertEqual(converted.provider, .apple)
        let ready = await engine.isInstalled(from: .zhHans, to: .zhHant)
        XCTAssertTrue(ready)
        do {
            _ = try await engine.translate(" \n\t")
            XCTFail("An empty query should not create a translation session")
        } catch {
            XCTAssertEqual(error as? TranslationFailure, .empty)
        }
    }

    @MainActor
    func testReplacingAnInFlightQueryCancelsTheOldResult() async throws {
        let started = expectation(description: "First query started")
        let engine = TranslationEngine(
            online: MyMemoryClient { request in
                let query = try Self.query(request)
                if query == "first" {
                    started.fulfill()
                    try await Task.sleep(for: .seconds(5))
                }
                return try Self.response(request, translation: query + "!")
            })
        let old = Task { try await engine.translate("first", from: .en, using: .online) }
        await fulfillment(of: [started], timeout: 2)
        let latest = try await engine.translate("second", from: .en, using: .online)
        XCTAssertEqual(latest.text, "second!")
        do {
            _ = try await old.value
            XCTFail("A superseded result must be discarded")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    @MainActor
    func testAppleCancellationReleasesContinuationWithoutFallback() async throws {
        let engine = TranslationEngine(
            online: MyMemoryClient { _ in
                XCTFail("Apple must never fall back to an online provider implicitly")
                throw URLError(.badURL)
            })
        let started = expectation(description: "Apple request published")
        let token = engine.objectWillChange.first().sink { _ in started.fulfill() }
        defer { token.cancel() }
        let task = Task { try await engine.translate("hello", from: .en, to: .zhHans) }
        await fulfillment(of: [started], timeout: 2)
        engine.cancel()
        engine.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation should resume the pending Apple request")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    private static func query(_ request: URLRequest) throws -> String {
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        return try XCTUnwrap(components.queryItems?.first(where: { $0.name == "q" })?.value)
    }

    private static func response(_ request: URLRequest, translation: String) throws -> (Data, URLResponse) {
        let data = try JSONSerialization.data(withJSONObject: [
            "responseStatus": 200, "responseData": ["translatedText": translation],
        ])
        let response = try XCTUnwrap(
            HTTPURLResponse(
                url: XCTUnwrap(request.url), statusCode: 200,
                httpVersion: "HTTP/1.1", headerFields: nil))
        return (data, response)
    }
}
