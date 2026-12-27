import AppKit
import Carbon.HIToolbox

/// Used only for an explicit shortcut/menu action in applications missing AXSelectedText.
/// Never clear the pasteboard to detect a copy. A failed Cmd-C must leave it untouched.
@MainActor
enum SelectionClipboard {
    static func readCopy(from pid: pid_t) async throws -> String {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        else {
            throw SelectionError.noSelection
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        let activity = PhysicalActivity()
        return try await retrieve(
            board: .general,
            isCurrent: {
                !IsSecureEventInputEnabled() && AXIsProcessTrusted()
                    && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                    && activity == PhysicalActivity()
            },
            copy: {
                // Target the process selected by the user. Do not type into a newly focused app.
                down.postToPid(pid)
                up.postToPid(pid)
            }
        )
    }

    /// This boundary also allows exercising the real pasteboard protocol with a private test board.
    static func retrieve(
        board: NSPasteboard,
        timeout: Duration = .milliseconds(520),
        isCurrent: () -> Bool,
        copy: () -> Void
    ) async throws -> String {
        try Task.checkCancellation()
        guard isCurrent() else { throw SelectionError.changed }
        let previous = try Snapshot(board)
        try Task.checkCancellation()
        guard isCurrent(), board.changeCount == previous.version else { throw SelectionError.changed }
        copy()

        // A cancellation after sending the key must still let us restore our copy.
        // Use a non-cancellable delay here, and honour cancellation after cleanup.
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        let expected = previous.version &+ 1
        repeat {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(12)) { continuation.resume() }
            }
            guard isCurrent() else { throw SelectionError.changed }
            let version = board.changeCount
            if version == previous.version { continue }
            // If more than one writer took ownership, leave their latest content alone.
            guard version == expected else { throw SelectionError.changed }
            if (board.types ?? []).isEmpty && clock.now < deadline { continue }
            let isSensitive = Snapshot.isSensitive(board.types ?? [])
            let value = isSensitive ? nil : board.string(forType: .string)
            guard isCurrent(), board.changeCount == expected else { throw SelectionError.changed }
            try previous.restore(to: board, replacing: expected)
            try Task.checkCancellation()
            if isSensitive { throw SelectionError.protectedInput }
            guard let text = SelectionText.cleaned(value) else { throw SelectionError.noSelection }
            return text
        } while clock.now < deadline
        try Task.checkCancellation()
        throw SelectionError.noSelection
    }

    private struct PhysicalActivity: Equatable {
        // Ignore modifier releases and our own per-process synthetic events.
        let key = CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown)
        let left = CGEventSource.counterForEventType(.hidSystemState, eventType: .leftMouseDown)
        let right = CGEventSource.counterForEventType(.hidSystemState, eventType: .rightMouseDown)
        let other = CGEventSource.counterForEventType(.hidSystemState, eventType: .otherMouseDown)
    }

    private struct Snapshot {
        let version: Int
        private let items: [NSPasteboardItem]
        private static let sensitiveTypes: Set<String> = [
            "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
            "de.petermaurer.TransientPasteboardType", "com.agilebits.onepassword",
            "com.typeit4me.clipping", "com.apple.pasteboard.promised-file-url",
            "com.apple.pasteboard.promised-file-content-type", "NSFilesPromisePboardType",
        ]

        static func isSensitive(_ types: [NSPasteboard.PasteboardType]) -> Bool {
            types.contains { sensitiveTypes.contains($0.rawValue) }
        }

        @MainActor init(_ board: NSPasteboard) throws {
            version = board.changeCount
            // Avoid materializing promised files, confidential entries and unbounded multi-item data.
            guard let originals = board.pasteboardItems, originals.count <= 64,
                !Self.isSensitive(board.types ?? [])
            else { throw SelectionError.clipboardUnavailable }
            var remaining = 16 * 1024 * 1024
            var stored: [NSPasteboardItem] = []
            for item in originals {
                let types = item.types
                guard !types.isEmpty, !Self.isSensitive(types) else { throw SelectionError.clipboardUnavailable }
                let duplicate = NSPasteboardItem()
                for type in types {
                    guard let data = item.data(forType: type), data.count <= remaining,
                        duplicate.setData(data, forType: type)
                    else { throw SelectionError.clipboardUnavailable }
                    remaining -= data.count
                }
                stored.append(duplicate)
            }
            guard board.changeCount == version else { throw SelectionError.changed }
            items = stored
        }

        @MainActor func restore(to board: NSPasteboard, replacing expected: Int) throws {
            guard board.changeCount == expected else { throw SelectionError.changed }
            let restoredVersion = board.prepareForNewContents(with: .currentHostOnly)
            guard restoredVersion == expected &+ 1, board.changeCount == restoredVersion else {
                throw SelectionError.changed
            }
            if !items.isEmpty, !board.writeObjects(items) { throw SelectionError.restoreFailed }
        }
    }
}
