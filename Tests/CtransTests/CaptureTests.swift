import CoreGraphics
import CoreText
import XCTest

@testable import Ctrans

final class CaptureTests: XCTestCase {
    func testSecondaryScreenAboveAndLeftOfMainDisplay() throws {
        let drag = CGRect(x: -790.4, y: 1_100.2, width: 100.6, height: 25.4)
        let rect = CaptureArea.displayRect(for: drag, primaryTop: 1_080)
        XCTAssertEqual(rect, CGRect(x: -791, y: -46, width: 102, height: 26))

        let screen = CGRect(x: -1_440, y: -900, width: 1_440, height: 900)
        let area = try XCTUnwrap(CaptureArea(region: rect, display: screen, scale: 2))
        XCTAssertEqual(area.source, CGRect(x: 649, y: 854, width: 102, height: 26))
        XCTAssertEqual(area.destination, CGRect(x: 0, y: 0, width: 102, height: 26))
        XCTAssertEqual(area.scale, 2)
        XCTAssertNil(CaptureArea(region: rect, display: CGRect(x: 0, y: 0, width: 500, height: 500), scale: 1))
    }

    func testMixedScaleDisplaysUseLocalPointCoordinatesAndCorrectVerticalOrder() throws {
        let rect = CGRect(x: 150, y: -60, width: 300, height: 100)
        let above = try XCTUnwrap(
            CaptureArea(region: rect, display: CGRect(x: 0, y: -800, width: 1_280, height: 800), scale: 1))
        let main = try XCTUnwrap(
            CaptureArea(region: rect, display: CGRect(x: 0, y: 0, width: 1_920, height: 1_080), scale: 2))
        XCTAssertEqual(above.source, CGRect(x: 150, y: 740, width: 300, height: 60))
        XCTAssertEqual(main.source, CGRect(x: 150, y: 0, width: 300, height: 40))
        XCTAssertEqual(above.destination, CGRect(x: 0, y: 40, width: 300, height: 60))
        XCTAssertEqual(main.destination, CGRect(x: 0, y: 0, width: 300, height: 40))
        XCTAssertEqual(main.scale, 2)
        XCTAssertEqual(above.scale, 1)
    }

    func testOCRReadingOrderAndParagraphs() {
        let lines = [
            fragment("world.", x: 0.5, y: 0.72),
            fragment("Next paragraph.", y: 0.26),
            fragment("Hello", y: 0.721),
            fragment("Title", y: 0.8),
        ]
        XCTAssertEqual(OCRFragment.assemble(lines), "Title\nHello world.\n\nNext paragraph.")
        XCTAssertEqual(OCRFragment.assemble([]), "")
    }

    func testOCRRejoinsWrappedWordsAndPreservesListFormatting() {
        let lines = [
            fragment("A long transla-", y: 0.84),
            fragment("tion can occupy", y: 0.76),
            fragment("multiple lines.", y: 0.68),
            fragment("1. First item", y: 0.60),
            fragment("2. Second item", y: 0.52),
            fragment("中文标题", y: 0.44),
        ]
        XCTAssertEqual(
            OCRFragment.assemble(lines),
            "A long translation can occupy multiple lines.\n1. First item\n2. Second item\n中文标题")
    }

    func testChineseTextDoesNotGainSpacesWhereLinesWrap() {
        let lines = [
            fragment("这是一个需要在行尾换行的", y: 0.80, width: 0.78),
            fragment("中文", y: 0.72),
            fragment("段落。", x: 0.48, y: 0.72),
        ]
        XCTAssertEqual(OCRFragment.assemble(lines), "这是一个需要在行尾换行的中文段落。")
    }

    @MainActor
    func testRealVisionRecognizesSyntheticEnglishAndChinese() async throws {
        let image = try fixture(["Hello World", "截图翻译"])
        let text = try await CaptureService().recognize(image)
        let compact = text.filter { !$0.isWhitespace }.lowercased()
        XCTAssertTrue(compact.contains("helloworld"), text)
        XCTAssertTrue(compact.contains("截图翻译") || compact.contains("截圖翻譯"), text)
    }

    @MainActor
    func testBlankImageIsReportedAsEmpty() async throws {
        let image = try fixture([])
        do {
            _ = try await CaptureService().recognize(image)
            XCTFail("Blank image unexpectedly contained text.")
        } catch { XCTAssertEqual(error as? CaptureFailure, .noText) }
    }

    @MainActor
    func testCancelledRecognitionCannotPublishText() async throws {
        let image = try fixture(["Cancelled"])
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await CaptureService().recognize(image)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation.")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    private func fragment(_ text: String, x: CGFloat = 0.1, y: CGFloat, width: CGFloat = 0.35) -> OCRFragment {
        OCRFragment(text: text, box: CGRect(x: x, y: y, width: width, height: 0.06))
    }

    /// Draw only known strings. These tests never request access to the display,
    /// the clipboard, an image file, or a network service.
    private func fixture(_ strings: [String]) throws -> CGImage {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 1_100, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_100, height: 160))
        let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, 48, nil)
        for (index, string) in strings.enumerated() {
            let line = NSAttributedString(
                string: string,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
                ])
            context.textPosition = CGPoint(x: 16, y: 98 - index * 62)
            CTLineDraw(CTLineCreateWithAttributedString(line), context)
        }
        return try XCTUnwrap(context.makeImage())
    }
}
