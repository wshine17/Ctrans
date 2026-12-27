import AppKit
import SwiftUI

/// Behind-window compositing belongs to AppKit. Only the foreground controls use
/// Liquid Glass on macOS 26, keeping the text surface still while the wallpaper changes.
final class FrostedPanelContent: NSVisualEffectView {
    init<Content: View>(content: Content, frame: NSRect) {
        super.init(frame: frame)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        isEmphasized = false
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        hosting.translatesAutoresizingMaskIntoConstraints = true
        addSubview(hosting)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

struct PanelFinish: View {
    @Environment(\.colorScheme) var mode
    @Environment(\.accessibilityReduceTransparency) var reduce
    var body: some View {
        let dark = mode == .dark
        if reduce {
            Ink.base
        } else {
            LinearGradient(
                colors: dark
                    ? [Color(white: 0.18).opacity(0.35), Color(white: 0.12).opacity(0.35)]
                    : [Color(white: 0.99).opacity(0.24), Color(white: 0.83).opacity(0.19)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
    }
}

/// A quieter surface for editing. This remains legible against high-contrast content behind the panel.
struct WritingSurface: View {
    @Environment(\.colorScheme) var mode
    @Environment(\.accessibilityReduceTransparency) var reduce
    var body: some View {
        let dark = mode == .dark
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        shape.fill(reduce ? Ink.paper : (dark ? Color(white: 0.08).opacity(0.49) : .white.opacity(0.62)))
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(dark ? 0.15 : 0.97),
                            .white.opacity(dark ? 0.05 : 0.38),
                        ], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8
                )
            }
            .overlay(shape.inset(by: -0.45).strokeBorder(.black.opacity(dark ? 0.18 : 0.055), lineWidth: 0.5))
            .shadow(color: .black.opacity(dark ? 0.055 : 0.035), radius: 6, y: 2)
    }
}

private struct FloatingSurface: ViewModifier {
    @Environment(\.colorScheme) var mode
    @Environment(\.accessibilityReduceTransparency) var reduce
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduce {
            content.glassEffect(.regular, in: .capsule)
        } else {
            let dark = mode == .dark
            content.background {
                Capsule()
                    .fill(reduce ? Ink.paper : .white.opacity(dark ? 0.09 : 0.47))
                    .overlay(
                        Capsule().strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(dark ? 0.17 : 0.94), .white.opacity(dark ? 0.05 : 0.26)],
                                startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
                    )
                    .overlay(Capsule().inset(by: -0.5).strokeBorder(.black.opacity(dark ? 0.14 : 0.06), lineWidth: 0.5))
                    .shadow(color: .black.opacity(dark ? 0.1 : 0.045), radius: 3, y: 1.5)
            }
        }
    }
}

extension View {
    func floatingSurface() -> some View { modifier(FloatingSurface()) }
}
