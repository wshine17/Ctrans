import SwiftUI

/// A native text view keeps input methods, text selection, spell checking and undo intact.
@MainActor
struct SourceEditor: NSViewRepresentable {
    @ObservedObject var model: TranslatorModel

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let text = EntryTextView(frame: .zero)
        text.isRichText = false
        text.drawsBackground = false
        text.textColor = .labelColor
        text.insertionPointColor = NSColor(Ink.accent)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.allowsUndo = true
        text.textContainerInset = NSSize(width: 0, height: 1)
        text.textContainer?.lineFragmentPadding = 0
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.setAccessibilityLabel("翻译原文")
        text.font = NSFont.systemFont(ofSize: model.inputSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        text.defaultParagraphStyle = paragraph
        text.string = model.input
        text.delegate = context.coordinator
        text.onSubmit = { [weak model] in model?.retry() }
        text.onImage = { [weak model] image in model?.perform(.pasteImage(image)) }
        text.onDismiss = { [weak model] in model?.perform(.close) }
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? EntryTextView else { return }
        if text.font?.pointSize != model.inputSize { text.font = .systemFont(ofSize: model.inputSize) }
        if text.string != model.input && !text.hasMarkedText() {
            text.undoManager?.removeAllActions(withTarget: text)
            text.string = model.input
            text.setSelectedRange(NSRange(location: (model.input as NSString).length, length: 0))
            text.scrollToBeginningOfDocument(nil)
        }
        if context.coordinator.lastFocus != model.focusToken {
            context.coordinator.lastFocus = model.focusToken
            let focusToken = model.focusToken
            let selectAll = model.selectAllOnFocus
            DispatchQueue.main.async { [weak text, weak model] in
                guard let text, let model, let window = text.window, window.isVisible,
                    model.focusToken == focusToken
                else { return }
                window.makeFirstResponder(text)
                if selectAll { text.selectAll(nil) }
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: TranslatorModel
        var lastFocus = -1
        init(_ model: TranslatorModel) { self.model = model }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            model.edit(view.string)
        }
    }
}

private final class EntryTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onImage: ((CGImage) -> Void)?

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            if event.keyCode == 53 { onDismiss?(); return }
            if event.keyCode == 36 || event.keyCode == 76 {
                if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                    insertNewlineIgnoringFieldEditor(nil)
                } else {
                    onSubmit?()
                }
                return
            }
        }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        if board.string(forType: .string) == nil, let image = ImageLoader.pasteboardImage(board) {
            onImage?(image)
            return
        }
        super.pasteAsPlainText(sender)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)),
            NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
        {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }
}
