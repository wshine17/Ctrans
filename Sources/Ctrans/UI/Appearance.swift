import SwiftUI

enum Ink {
    static let accent = color(0x333438, night: 0xF4F4F5)
    static let solid = color(0x37383C, night: 0xE5E5E7)
    static let deep = color(0x1D1D1F, night: 0xF8F8FA)
    static let primary = color(0x202124, night: 0xF2F2F3)
    static let muted = color(0x56585E, night: 0xC2C3C7)
    static let faint = color(0x76787D, night: 0xA6A7AC)
    static let rule = color(0x797B82, night: 0xB8BABF).opacity(0.24)
    static let paper = color(0xFEFEFF, night: 0x262629)
    static let base = color(0xECECEF, night: 0x2A2A2D)
    static let wash = color(0xF7F7F9, night: 0x242426)
    static let selection = color(0xCFD1D6, night: 0x55565D)
    static let illustration = color(0xA4A6AD, night: 0x85868D)
    static let ambient = color(0xD4D5D9, night: 0x525359).opacity(0.80)
    static let alert = color(0x694633, night: 0xF9C59A)

    static func color(_ light: UInt32, night: UInt32) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : light
                return NSColor(
                    srgbRed: CGFloat(rgb >> 16 & 255) / 255,
                    green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
            })
    }
}

struct ToolStyle: ButtonStyle {
    var selected: Bool = false
    var radius: CGFloat = 7
    func makeBody(configuration: Configuration) -> some View {
        ToolBody(configuration: configuration, selected: selected, radius: radius)
    }

    private struct ToolBody: View {
        let configuration: ButtonStyle.Configuration
        let selected: Bool
        let radius: CGFloat
        @State private var hovered = false
        @Environment(\.isEnabled) var enabled
        var body: some View {
            configuration.label
                .foregroundStyle(selected ? Ink.accent : (hovered ? Ink.primary : Ink.muted))
                .background {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(
                            selected
                                ? Ink.ambient
                                : Ink.muted.opacity(configuration.isPressed ? 0.2 : (hovered && enabled ? 0.11 : 0)))
                }
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.5)
                .onHover { hovered = $0 }
        }
    }
}

struct PrimaryStyle: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        Control(configuration: configuration, compact: compact)
    }
    private struct Control: View {
        let configuration: ButtonStyle.Configuration
        let compact: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) var enabled
        var body: some View {
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                .padding(.horizontal, compact ? 12 : 17)
                .frame(height: compact ? 29 : 33)
                .background {
                    Capsule()
                        .fill(Ink.solid.gradient)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.7))
                        .shadow(color: .black.opacity(0.10), radius: 3, y: 1.5)
                        .brightness(configuration.isPressed ? -0.08 : (hovered ? 0.05 : 0))
                }
                .foregroundStyle(Ink.paper)
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.58)
                .onHover { hovered = $0 }
        }
    }
}

struct SymbolButton: View {
    let name: String
    let help: String
    var selected = false
    var size: CGFloat = 14
    let action: () -> Void
    init(_ name: String, _ help: String, selected: Bool = false, size: CGFloat = 14, action: @escaping () -> Void) {
        self.name = name
        self.help = help
        self.selected = selected
        self.size = size
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .medium))
                .frame(width: 29, height: 29)
        }
        .buttonStyle(ToolStyle(selected: selected, radius: 15))
        .help(help)
        .accessibilityLabel(help)
    }
}

struct ReadButton: View {
    @ObservedObject var reader: Reader
    let text: String
    let language: TranslateLanguage
    let side: Reader.Side
    var body: some View {
        let active = reader.speaking == side
        SymbolButton(
            active ? "stop.fill" : "speaker.wave.2", active ? "停止朗读" : (side == .original ? "朗读原文" : "朗读译文"),
            selected: active
        ) {
            reader.play(text, language: language, side: side)
        }
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Ink.rule).frame(height: 1) }
}

struct KeyCap: View {
    let combo: String
    var body: some View {
        Text(combo)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .tracking(1.2)
            .foregroundStyle(Ink.muted)
            .padding(.horizontal, 7).frame(height: 21)
            .background(Ink.paper.opacity(0.62), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.rule))
            .fixedSize()
    }
}
