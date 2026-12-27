import CoreGraphics
import Foundation
import Vision

/// Every job owns a separate Vision request. Only VNRequest.cancel() crosses
/// threads. It can interrupt synchronous recognition when a newer action wins.
final class ScreenTextRecognizer: @unchecked Sendable {
    private let request = VNRecognizeTextRequest()

    func cancel() { request.cancel() }

    func read(_ image: CGImage) throws -> String {
        try Task.checkCancellation()
        guard image.width >= 4, image.height >= 4 else { throw CaptureFailure.noText }
        guard image.width <= 16_384, image.height <= 16_384,
            image.width * image.height <= 48_000_000
        else { throw CaptureFailure.tooLarge }

        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let preferred = [
            "zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR", "fr-FR",
            "de-DE", "es-ES", "pt-BR", "it-IT", "ru-RU",
        ]
        if let supported = try? request.supportedRecognitionLanguages() {
            let languages = preferred.filter(supported.contains)
            if !languages.isEmpty { request.recognitionLanguages = languages }
        }
        do {
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            try Task.checkCancellation()
            throw CaptureFailure.recognition
        }
        try Task.checkCancellation()
        let fragments = (request.results ?? []).compactMap { observation -> OCRFragment? in
            guard
                let text = observation.topCandidates(1).first?.string
                    .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
            else { return nil }
            return OCRFragment(text: text, box: observation.boundingBox)
        }
        let result = OCRFragment.assemble(fragments)
        guard !result.isEmpty else { throw CaptureFailure.noText }
        return result
    }
}

struct OCRFragment {
    let text: String
    let box: CGRect

    /// Vision returns normalized boxes measured from the bottom left. Group
    /// words on the same baseline before unwrapping prose. Preserve short UI
    /// labels, lists and paragraph breaks instead of flattening all newlines.
    static func assemble(_ fragments: [Self]) -> String {
        var rows: [[Self]] = []
        for item in fragments.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first,
                abs(first.box.midY - item.box.midY) < min(first.box.height, item.box.height) * 0.5
            {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        let lines = rows.map { row -> Self in
            let sorted = row.sorted { $0.box.minX < $1.box.minX }
            var text = ""
            var area = CGRect.null
            for fragment in sorted {
                if !text.isEmpty { text += separator(from: text, to: fragment.text) }
                text += fragment.text
                area = area.union(fragment.box)
            }
            return Self(text: text, box: area)
        }
        guard let first = lines.first else { return "" }
        let widest = lines.map(\.box.width).max() ?? first.box.width
        var result = first.text
        var previous = first
        for line in lines.dropFirst() {
            let gap = previous.box.minY - line.box.maxY
            let height = max(previous.box.height, line.box.height)
            let aligned = abs(previous.box.minX - line.box.minX) < 0.08
            let paragraphBreak = gap > height * 1.15
            if paragraphBreak {
                result += "\n\n"
            } else if aligned, previous.text.hasSuffix("-"),
                previous.text.dropLast().last?.isLowercase == true, line.text.first?.isLowercase == true
            {
                result.removeLast()
            } else if aligned, previous.box.width >= widest * 0.78,
                continuesProse(previous.text, with: line.text)
            {
                result += separator(from: previous.text, to: line.text)
            } else {
                result += "\n"
            }
            result += line.text
            previous = line
        }
        return result
    }

    private static func continuesProse(_ left: String, with right: String) -> Bool {
        guard left.count >= 10, let before = left.unicodeScalars.last, let after = right.unicodeScalars.first,
            !".!?。！？：:；;".contains(left.last ?? " "), !"•●▪◦-—".contains(right.first ?? " "),
            isCompactScript(before) == isCompactScript(after)
        else { return false }
        let digits = right.prefix(while: { $0.isNumber })
        if !digits.isEmpty, let marker = right.dropFirst(digits.count).first, ".)、）".contains(marker) {
            return false
        }
        return true
    }

    private static func isCompactScript(_ character: Unicode.Scalar) -> Bool {
        switch character.value {
        case 0x3000...0x30ff, 0x3400...0x9fff, 0xf900...0xfaff, 0xff00...0xffef, 0x20000...0x2ffff:
            return true
        default: return false
        }
    }

    private static func separator(from left: String, to right: String) -> String {
        guard let before = left.unicodeScalars.last, let after = right.unicodeScalars.first else { return "" }
        return isCompactScript(before) && isCompactScript(after) ? "" : " "
    }
}
