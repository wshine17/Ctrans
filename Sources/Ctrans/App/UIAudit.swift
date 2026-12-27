#if DEBUG
    import AppKit

    /// Debug-only, synthetic input only. Renders the app's own NSView without reading any screen pixels.
    @MainActor
    enum UIAudit {
        static func run(_ controller: ApplicationController) async {
            do {
                let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent(".work/ui", isDirectory: true)
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                let window = controller.panel
                let model = controller.model
                func render(_ name: String) async throws {
                    try await Task.sleep(for: .milliseconds(350))
                    guard let view = window.contentView,
                        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                    else { throw CocoaError(.fileWriteUnknown) }
                    view.layoutSubtreeIfNeeded()
                    view.cacheDisplay(in: view.bounds, to: rep)
                    let data = rep.representation(using: .png, properties: [:])
                    try data?.write(to: output.appendingPathComponent(name + ".png"))
                    print("RENDER", name, rep.pixelsWide, rep.pixelsHigh)
                }
                window.appearance = NSAppearance(named: .aqua)
                try await render("welcome")
                guard let editor = window.firstResponder as? NSTextView else { throw AuditError.focus }
                editor.insertText("First line", replacementRange: NSRange(location: NSNotFound, length: 0))
                try await key(.shift, code: 36, characters: "\r", to: window)
                editor.insertText("Second line", replacementRange: NSRange(location: NSNotFound, length: 0))
                guard model.input == "First line\nSecond line" else { throw AuditError.newline }
                try await key(.command, code: 40, characters: "k", to: window)
                guard model.input.isEmpty else { throw AuditError.clear }
                try await key(.command, code: 16, characters: "y", to: window)
                guard model.page == .history else { throw AuditError.history }
                try await key([], code: 53, characters: "\u{1b}", to: window)
                guard model.page == .translate else { throw AuditError.escape }
                model.useExample()
                try await Task.sleep(for: .milliseconds(650))
                try await render("dictionary")
                model.preferences.source = .zhHant
                model.preferences.target = .zhHans
                model.edit("閱讀讓我們看見更大的世界。")
                try await key([], code: 36, characters: "\r", to: window)
                try await render("result")
                guard let result = model.result, result.translation == "阅读让我们看见更大的世界。" else { throw AuditError.result }
                let testBoard = NSPasteboard.withUniqueName()
                testBoard.clearContents()
                testBoard.setString("翻譯文字", forType: .string)
                var serviceError: NSString?
                controller.translateSelection(testBoard, userData: nil, error: &serviceError)
                testBoard.releaseGlobally()
                try await Task.sleep(for: .milliseconds(180))
                guard serviceError == nil, model.result?.translation == "翻译文字" else {
                    throw AuditError.selectionService
                }
                try await render("compact-selection")
                controller.show()
                guard window.frame.width == 510, window.frame.height == 480 else { throw AuditError.restore }
                model.load(result)
                model.toggleFavorite(result)
                model.page = .history
                try await render("history")
                model.page = .settings
                try await render("settings")
                model.page = .translate
                model.clear()
                window.appearance = NSAppearance(named: .darkAqua)
                window.setContentSize(.init(width: 436, height: 433))
                try await render("compact-dark")
                window.appearance = NSAppearance(named: .aqua)
                window.setContentSize(.init(width: 510, height: 480))
                model.preferences.source = .auto
                model.preferences.target = .auto
                let sample = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("Packaging/OCR-Sample.png")
                let image = try ImageLoader.read(sample)
                model.recognize(image, capture: controller.capture)
                for _ in 0..<120 where model.state.busy { try await Task.sleep(for: .milliseconds(100)) }
                try await render("ocr")
                guard model.input.lowercased().contains("library opens at nine"), model.transcription else {
                    throw AuditError.ocr
                }
                if CommandLine.arguments.contains("--online-sample") {
                    window.appearance = NSAppearance(named: .aqua)
                    window.setContentSize(.init(width: 510, height: 480))
                    model.preferences.source = .auto
                    model.preferences.target = .auto
                    model.selectProvider(.online, confirmed: true)
                    for _ in 0..<200 where model.state.busy { try await Task.sleep(for: .milliseconds(100)) }
                    try await render("online")
                    guard let text = model.result?.translation, text.contains("图书馆") else { throw AuditError.online }
                    print("OCR → TRANSLATION", text)
                }
                print("PASS UI AUDIT")
                NSApp.terminate(nil)
            } catch {
                print("FAIL UI AUDIT", error)
                exit(2)
            }
        }

        private static func key(
            _ flags: NSEvent.ModifierFlags, code: UInt16,
            characters: String, to window: NSWindow
        ) async throws {
            guard
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero,
                    modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
            else { throw AuditError.keyEvent }
            if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
            try await Task.sleep(for: .milliseconds(120))
        }

        private enum AuditError: Error {
            case result, online, ocr, selectionService, focus, newline, clear, history, escape, keyEvent, restore
        }
    }
#endif
