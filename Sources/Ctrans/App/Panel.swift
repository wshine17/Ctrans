import AppKit
import SwiftUI

final class TranslatePanel: NSPanel {
    var onEscape: (() -> Void)?
    var onShortcut: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let text = firstResponder as? NSTextView, text.hasMarkedText() {
            return super.performKeyEquivalent(with: event)
        }
        if onShortcut?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

enum WindowPosition {
    /// Prefer the side of the pointer with enough room; never place controls behind the menu bar or Dock.
    static func near(_ point: NSPoint, size: NSSize, on frame: NSRect, gap: CGFloat = 15) -> NSPoint {
        var x = point.x + gap
        var y = point.y - gap - size.height
        if x + size.width > frame.maxX && point.x - gap - size.width >= frame.minX {
            x = point.x - size.width - gap
        }
        if y < frame.minY && point.y + gap + size.height <= frame.maxY {
            y = point.y + gap
        }
        return NSPoint(
            x: max(frame.minX, min(x, frame.maxX - size.width)),
            y: max(frame.minY, min(y, frame.maxY - size.height)))
    }

    @MainActor
    static func screen(at point: NSPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main ?? NSScreen.screens.first
    }
}

@MainActor
final class SelectionBadge {
    private let panel: NSPanel
    private var dismissTask: Task<Void, Never>?
    private var outsideEvents: Any?
    private var click: (() -> Void)?

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 34, height: 34),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.panel = panel
        panel.isOpaque = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.animationBehavior = .none
        panel.contentView = NSHostingView(
            rootView: BadgeButton { [weak self] in
                guard let self, let click = self.click else { return }
                self.hide()
                click()
            })
    }

    func present(at point: NSPoint, action: @escaping () -> Void) {
        hide()
        guard let screen = WindowPosition.screen(at: point) else { return }
        click = action
        panel.setFrameOrigin(WindowPosition.near(point, size: panel.frame.size, on: screen.visibleFrame, gap: 9))
        panel.orderFrontRegardless()
        outsideEvents = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved,
        ]) { [weak self] event in
            guard let self else { return }
            if event.type != .mouseMoved || !self.panel.frame.insetBy(dx: -95, dy: -72).contains(NSEvent.mouseLocation)
            {
                self.hide()
            }
        }
        dismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.hide()
        }
    }

    func hide() {
        panel.orderOut(nil)
        dismissTask?.cancel()
        dismissTask = nil
        if let outsideEvents { NSEvent.removeMonitor(outsideEvents) }
        outsideEvents = nil
        click = nil
    }
}

private struct BadgeButton: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text("译").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Ink.paper)
                .frame(width: 32, height: 32)
                .background(Ink.solid.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.6), lineWidth: 1)
                )
                .brightness(hover ? 0.06 : 0)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel("翻译选中的文字")
    }
}

@MainActor
final class BriefNotice {
    private var panel: NSPanel?
    private var dismiss: Task<Void, Never>?

    func show(_ message: String, success: Bool = true) {
        dismiss?.cancel()
        panel?.orderOut(nil)
        let screen = WindowPosition.screen(at: NSEvent.mouseLocation)?.visibleFrame ?? .zero
        let content = NSHostingView(
            rootView:
                Label(message, systemImage: success ? "checkmark.circle.fill" : "info.circle.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 11)
                .background(.black.opacity(0.84), in: Capsule())
        )
        let size = content.fittingSize
        let rectangle = NSRect(
            x: screen.midX - size.width / 2, y: screen.minY + 80, width: size.width, height: size.height)
        let panel = NSPanel(
            contentRect: rectangle, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = content
        panel.orderFrontRegardless()
        self.panel = panel
        dismiss = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
            self?.panel?.orderOut(nil)
            self?.panel = nil
        }
    }
}
