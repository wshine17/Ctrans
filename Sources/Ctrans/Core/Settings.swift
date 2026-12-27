import AppKit

enum QuickAction: String, CaseIterable, Identifiable, Codable {
    case selection, screenshot, input, ocrOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .selection: "划词翻译"
        case .screenshot: "截图翻译"
        case .input: "输入翻译"
        case .ocrOnly: "截图取字并复制"
        }
    }
    var symbol: String {
        switch self {
        case .selection: "selection.pin.in.out"
        case .screenshot: "viewfinder"
        case .input: "character.cursor.ibeam"
        case .ocrOnly: "text.viewfinder"
        }
    }
    var standard: KeyBinding {
        switch self {
        case .selection: .init(letter: "D")
        case .screenshot: .init(letter: "S")
        case .input: .init(letter: "A")
        case .ocrOnly: .init(letter: "C")
        }
    }
}

enum KeyModifiers: String, Codable, CaseIterable, Identifiable {
    case controlOption = "⌃⌥", optionShift = "⌥⇧", commandOption = "⌥⌘",
        controlShift = "⌃⇧", controlCommand = "⌃⌘", option = "⌥", off = "关闭"
    var id: String { rawValue }
    var flags: NSEvent.ModifierFlags {
        switch self {
        case .controlOption: [.control, .option]
        case .optionShift: [.shift, .option]
        case .commandOption: [.command, .option]
        case .controlShift: [.control, .shift]
        case .controlCommand: [.control, .command]
        case .option: [.option]
        case .off: []
        }
    }
}

struct KeyBinding: Codable, Hashable {
    var letter: String
    var modifiers = KeyModifiers.controlOption
    var display: String { modifiers == .off ? "已关闭" : modifiers.rawValue + letter }
}

struct Preferences: Codable, Equatable {
    var source = TranslateLanguage.auto
    var target = TranslateLanguage.auto
    var showSelectionButton = true
    var saveHistory = true
    var largerText = false
    var rememberPosition = true
    var keys: [String: KeyBinding] = [:]

    subscript(action: QuickAction) -> KeyBinding {
        get { keys[action.rawValue] ?? action.standard }
        set { keys[action.rawValue] = newValue }
    }

    static let defaultsKey = "preferences.v1"
    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: defaultsKey),
            let result = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return result
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
