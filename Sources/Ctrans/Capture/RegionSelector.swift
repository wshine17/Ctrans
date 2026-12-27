import AppKit

/// One non-activating panel per display, using a shared global drag rectangle.
/// This keeps the source app and its current Space in place during selection.
@MainActor
final class RegionSelector: NSObject {
    private var continuation: CheckedContinuation<CGRect, Error>?
    private var panels: [SelectionPanel] = []
    private var anchor: NSPoint?
    private var primaryTop: CGFloat = 0

    func select() async throws -> CGRect {
        try Task.checkCancellation()
        guard let first = NSScreen.screens.first else { throw CaptureFailure.unavailable }
        primaryTop = first.frame.maxY
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { result in
                continuation = result
                show()
            }
        } onCancel: {
            Task { @MainActor in self.finish(nil) }
        }
    }

    private func show() {
        let pointer = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let panel = SelectionPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.canHide = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let view = SelectionCanvas(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.selector = self
            panel.contentView = view
            panel.setFrame(screen.frame, display: false)
            panel.makeFirstResponder(view)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        let active = panels.first { $0.frame.contains(pointer) } ?? panels.first
        active?.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(
            self, selector: #selector(checkFocus(_:)),
            name: NSWindow.didResignKeyNotification, object: nil)
    }

    @objc private func displayChanged() { finish(nil) }

    @objc private func checkFocus(_ note: Notification) {
        guard let panel = note.object as? SelectionPanel, panels.contains(panel) else { return }
        // Making another display's panel key first resigns the previous one.
        Task { @MainActor [weak self] in
            guard let self, !self.panels.contains(where: { $0.isKeyWindow }) else { return }
            self.finish(nil)
        }
    }

    fileprivate func start(at point: NSPoint) {
        anchor = point
        update(to: point)
    }

    private func rectangle(to point: NSPoint) -> NSRect? {
        guard let anchor else { return nil }
        return NSRect(
            x: min(point.x, anchor.x), y: min(point.y, anchor.y),
            width: abs(anchor.x - point.x), height: abs(anchor.y - point.y))
    }

    fileprivate func update(to point: NSPoint) {
        guard let rect = rectangle(to: point) else { return }
        for panel in panels {
            (panel.contentView as? SelectionCanvas)?.selection = panel.convertFromScreen(rect)
        }
    }

    fileprivate func finish(_ point: NSPoint?) {
        guard let result = continuation else { return }
        continuation = nil
        NotificationCenter.default.removeObserver(self)
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
        guard let point, let rect = rectangle(to: point), rect.width >= 4, rect.height >= 4 else {
            result.resume(throwing: CancellationError())
            return
        }
        result.resume(returning: CaptureArea.displayRect(for: rect, primaryTop: primaryTop))
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class SelectionCanvas: NSView {
    weak var selector: RegionSelector?
    var selection: NSRect? {
        didSet {
            guard let previous = oldValue, let selection else {
                needsDisplay = true
                return
            }
            // Include the dimensions badge, but avoid repainting every pixel
            // on every attached display for a drag confined to a small area.
            for rect in [previous, selection] where bounds.intersects(rect) {
                setNeedsDisplay(bounds.intersection(rect.insetBy(dx: -150, dy: -55)))
            }
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cancelOperation(_ sender: Any?) { selector?.finish(nil) }
    override func rightMouseDown(with event: NSEvent) { selector?.finish(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { selector?.finish(nil) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        selector?.start(at: window.convertPoint(toScreen: event.locationInWindow))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        selector?.update(to: window.convertPoint(toScreen: event.locationInWindow))
    }

    override func mouseUp(with event: NSEvent) {
        selector?.finish(window?.convertPoint(toScreen: event.locationInWindow))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.23).setFill()
        bounds.fill(using: .copy)
        guard let selection else {
            badge("拖动框选文字   ·   Esc 取消", center: NSPoint(x: bounds.midX, y: bounds.maxY - 78))
            return
        }
        guard selection.intersects(bounds) else { return }
        // Fully transparent window pixels let secondary clicks fall through.
        NSColor.black.withAlphaComponent(0.01).setFill()
        selection.fill(using: .copy)
        NSColor.white.setStroke()
        let outline = NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5))
        outline.lineWidth = 1
        outline.stroke()
        let label = "\(Int(selection.width)) × \(Int(selection.height))"
        let y = selection.minY > 38 ? selection.minY - 20 : selection.maxY + 20
        badge(label, center: NSPoint(x: selection.maxX - 35, y: y))
    }

    private func badge(_ label: String, center: NSPoint) {
        let text = NSAttributedString(
            string: label,
            attributes: [
                .foregroundColor: NSColor.white,
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            ])
        let size = text.size()
        let width = size.width + 24
        let frame = NSRect(
            x: max(8, min(center.x - width / 2, bounds.width - width - 8)),
            y: max(8, min(center.y - 14, bounds.height - 36)), width: width, height: 28)
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 9, yRadius: 9).fill()
        text.draw(at: NSPoint(x: frame.minX + 12, y: frame.midY - size.height / 2))
    }
}
