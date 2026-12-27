import Foundation
import NaturalLanguage

/// Stable BCP 47 values are also used for saving preferences and history.
enum TranslateLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en, ja, ko, fr, de, es, it, pt, ru, ar, nl, hi
    case indonesian = "id"
    case pl, th, tr, uk, vi

    var id: String { rawValue }
    var code: String { rawValue }

    var title: String {
        switch self {
        case .auto: "自动检测"
        case .zhHans: "简体中文"
        case .zhHant: "繁體中文"
        case .en: "英语"
        case .ja: "日语"
        case .ko: "韩语"
        case .fr: "法语"
        case .de: "德语"
        case .es: "西班牙语"
        case .it: "意大利语"
        case .pt: "葡萄牙语"
        case .ru: "俄语"
        case .ar: "阿拉伯语"
        case .nl: "荷兰语"
        case .hi: "印地语"
        case .indonesian: "印度尼西亚语"
        case .pl: "波兰语"
        case .th: "泰语"
        case .tr: "土耳其语"
        case .uk: "乌克兰语"
        case .vi: "越南语"
        }
    }

    var isChinese: Bool { self == .zhHans || self == .zhHant }

    var appleLanguage: Locale.Language {
        Locale.Language(identifier: self == .ar ? "ar-AE" : code)
    }

    var serviceCode: String {
        switch self {
        case .zhHans: "zh-CN"
        case .zhHant: "zh-TW"
        default: code
        }
    }

    /// Keep script evidence for short selections. NaturalLanguage alone often
    /// labels English acronyms as unrelated languages and shared Han as Japanese.
    static func detect(_ text: String) -> Self {
        let sample = String(text.prefix(1_500))
        var han = 0, kana = 0, hangul = 0, latin = 0, letters = 0
        for scalar in sample.unicodeScalars where CharacterSet.letters.contains(scalar) {
            letters += 1
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: han += 1
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: kana += 1
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: hangul += 1
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: latin += 1
            default: break
            }
        }
        guard letters > 0 else { return .auto }
        if hangul > 0, hangul >= kana, hangul * 4 >= letters || latin <= 6 { return .ko }
        if kana > 0, (han + kana) * 4 >= letters || latin <= 6 { return .ja }
        if han > 0, han * 4 >= letters || latin <= 6 {
            if let simplified = sample.applyingTransform(.init("Traditional-Simplified"), reverse: false),
                simplified != sample
            {
                return .zhHant
            }
            return .zhHans
        }
        if latin == letters, sample.unicodeScalars.allSatisfy(\.isASCII) {
            if letters < 4 || sample == sample.uppercased() { return .en }
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        let guesses = recognizer.languageHypotheses(withMaximum: 3)
        let best = guesses.max { $0.value < $1.value }
        guard let best, let language = Self(rawValue: best.key.rawValue) else {
            return latin > 0 ? .en : .auto
        }
        if latin == letters, sample.unicodeScalars.allSatisfy(\.isASCII), best.value < 0.65 {
            return .en
        }
        return language
    }

    static func resolve(
        _ text: String, from: Self, to: Self
    ) throws -> (source: Self, target: Self) {
        let source = from == .auto ? detect(text) : from
        guard source != .auto else { throw TranslationFailure.unknownLanguage }
        let target: Self = to == .auto ? (source.isChinese ? .en : .zhHans) : to
        guard source != target else { throw TranslationFailure.identicalLanguages }
        return (source, target)
    }
}

enum TranslationProvider: String, Identifiable, CaseIterable, Codable, Sendable {
    case apple, online
    var id: String { rawValue }
    var title: String { self == .apple ? "Apple 翻译" : "MyMemory" }
    var detail: String {
        switch self {
        case .apple: "在此 Mac 上翻译。首次使用需下载对应的语言包。"
        case .online: "将原文发送至 MyMemory，不上传图片。匿名额度每天约 5,000 字符，请勿发送敏感内容。"
        }
    }
}

struct TranslationResult: Equatable, Sendable {
    let text: String
    let source: TranslateLanguage
    let target: TranslateLanguage
    let provider: TranslationProvider
}

enum TranslationFailure: LocalizedError, Equatable {
    case empty, unknownLanguage, identicalLanguages, unsupportedPair
    case hostUnavailable, appleUnavailable, invalidResponse, noNetwork, timedOut
    case onlineUnavailable, quota, inputTooLong, oversizedCharacter

    var errorDescription: String? {
        switch self {
        case .empty: "请输入或选中需要翻译的文字。"
        case .unknownLanguage: "无法判断原文语言，请手动选择后再试。"
        case .identicalLanguages: "原文与目标语言相同，请更换目标语言或选择自动互译。"
        case .unsupportedPair: "当前服务不支持这组语言，请调整语言或切换服务。"
        case .hostUnavailable: "未能启动系统翻译，请重新打开翻译窗口后再试。"
        case .appleUnavailable: "系统翻译未完成。请检查语言包是否已下载，或切换翻译服务。"
        case .invalidResponse: "翻译服务没有返回有效译文，请稍后再试。"
        case .noNetwork: "网络连接不可用。请检查连接，或使用已下载的 Apple 翻译语言包。"
        case .timedOut: "在线翻译超时，请稍后再试。"
        case .onlineUnavailable: "MyMemory 暂时不可用，请稍后再试或切换到 Apple 翻译。"
        case .quota: "MyMemory 的免费额度已用完或请求过于频繁，请稍后再试或切换到 Apple 翻译。"
        case .inputTooLong: "原文超过 MyMemory 的每日匿名额度，请分段处理或改用 Apple 翻译。"
        case .oversizedCharacter: "原文包含过长的组合字符，请缩短后再试。"
        }
    }
}
