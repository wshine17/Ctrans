import AppKit
import Carbon.HIToolbox
import XCTest

@testable import Ctrans

final class SelectionTests: XCTestCase {
    func testOnlyCompletedDragsAndMultipleClicksTriggerPassiveSelection() {
        var gesture = SelectionGesture()
        let start = NSPoint(x: -120, y: 30)
        let end = NSPoint(x: -110, y: 30)
        XCTAssertFalse(gesture.handle(.leftMouseUp, at: start, clickCount: 2))
        XCTAssertFalse(gesture.handle(.leftMouseDown, at: start))
        XCTAssertFalse(gesture.handle(.leftMouseDragged, at: NSPoint(x: -119, y: 30)))
        XCTAssertFalse(gesture.handle(.leftMouseUp, at: start, clickCount: 1))
        XCTAssertFalse(gesture.handle(.leftMouseDown, at: start))
        XCTAssertTrue(gesture.handle(.leftMouseUp, at: start, clickCount: 2))
        XCTAssertFalse(gesture.handle(.leftMouseDown, at: start))
        XCTAssertFalse(gesture.handle(.leftMouseDragged, at: end))
        XCTAssertTrue(gesture.handle(.leftMouseUp, at: end, clickCount: 1))
        XCTAssertFalse(gesture.handle(.leftMouseUp, at: end, clickCount: 1))
    }

    func testScrollingOrSecondaryClickCancelsPendingDrag() {
        for interrupt in [NSEvent.EventType.scrollWheel, .rightMouseDown, .otherMouseDown] {
            var gesture = SelectionGesture()
            _ = gesture.handle(.leftMouseDown, at: .zero)
            _ = gesture.handle(.leftMouseDragged, at: NSPoint(x: 12, y: 8))
            XCTAssertFalse(gesture.handle(interrupt, at: .zero))
            XCTAssertFalse(gesture.handle(.leftMouseUp, at: .zero))
        }
    }

    func testSelectionCleaningPreservesInternalFormatting() {
        XCTAssertNil(SelectionText.cleaned(nil))
        XCTAssertNil(SelectionText.cleaned(" \n\t\u{3000}"))
        XCTAssertEqual(SelectionText.cleaned("\n  翻译   👩🏻‍💻\nline 2\t"), "翻译   👩🏻‍💻\nline 2")
    }

    func testShortcutMappingIsCaseInsensitiveAndOnlyAcceptsLetters() {
        let lower = "abcdefghijklmnopqrstuvwxyz".map { ShortcutKey.code(for: String($0)) }
        let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { ShortcutKey.code(for: String($0)) }
        XCTAssertEqual(lower, upper)
        XCTAssertEqual(Set(lower.compactMap { $0 }).count, 26)
        XCTAssertEqual(ShortcutKey.code(for: "D"), UInt32(kVK_ANSI_D))
        XCTAssertEqual(ShortcutKey.code(for: "S"), UInt32(kVK_ANSI_S))
        for invalid in ["", " ", "3", "é", "Ａ", "译", "AB", "💬"] {
            XCTAssertNil(ShortcutKey.code(for: invalid))
        }
    }

    func testShortcutModifiersDoNotConsumeNormalTyping() {
        XCTAssertNil(ShortcutKey.mask(for: []))
        XCTAssertNil(ShortcutKey.mask(for: .shift))
        XCTAssertNil(ShortcutKey.mask(for: [.command, .function]))
        XCTAssertEqual(ShortcutKey.mask(for: [.option, .shift]), UInt32(optionKey | shiftKey))
        XCTAssertEqual(ShortcutKey.mask(for: [.command, .control]), UInt32(cmdKey | controlKey))
    }

    @MainActor
    func testCopyRecoversMultipleOriginalItemsAndBinaryFormats() async throws {
        let board = try temporaryBoard()
        defer { board.releaseGlobally() }
        let original = NSPasteboardItem()
        let custom = NSPasteboard.PasteboardType("com.ctrans.test.rich")
        let data = Data([0, 1, 228, 252, 67])
        XCTAssertTrue(original.setData(data, forType: custom))
        XCTAssertTrue(original.setString("before", forType: .string))
        let second = NSPasteboardItem()
        XCTAssertTrue(second.setString("second", forType: .string))
        board.clearContents()
        XCTAssertTrue(board.writeObjects([original, second]))
        let result = try await SelectionClipboard.retrieve(board: board, isCurrent: { true }) {
            board.clearContents()
            XCTAssertTrue(board.setString("  selection 💬\n", forType: .string))
        }
        XCTAssertEqual(result, "selection 💬")
        let items = try XCTUnwrap(board.pasteboardItems)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first?.string(forType: .string), "before")
        XCTAssertEqual(items.first?.data(forType: custom), data)
        XCTAssertEqual(items.last?.string(forType: .string), "second")
    }

    @MainActor
    func testNoClipboardChangeNeverReturnsOldText() async throws {
        let board = try temporaryBoard()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setString("old text", forType: .string))
        let oldVersion = board.changeCount
        do {
            _ = try await SelectionClipboard.retrieve(board: board, timeout: .milliseconds(30), isCurrent: { true }) {}
            XCTFail("Stale clipboard content was returned")
        } catch { XCTAssertEqual(error as? SelectionError, .noSelection) }
        XCTAssertEqual(board.changeCount, oldVersion)
        XCTAssertEqual(board.string(forType: .string), "old text")
    }

    @MainActor
    func testTwoWritersKeepTheUsersLatestClipboard() async throws {
        let board = try temporaryBoard()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setString("old text", forType: .string))
        do {
            _ = try await SelectionClipboard.retrieve(board: board, isCurrent: { true }) {
                board.clearContents()
                _ = board.setString("intermediate", forType: .string)
                board.clearContents()
                _ = board.setString("user copy", forType: .string)
            }
            XCTFail("A competing copy was used")
        } catch { XCTAssertEqual(error as? SelectionError, .changed) }
        XCTAssertEqual(board.string(forType: .string), "user copy")
    }

    @MainActor
    func testFocusChangeDoesNotRestoreOverNewContent() async throws {
        let board = try temporaryBoard()
        defer { board.releaseGlobally() }
        var active = true
        do {
            _ = try await SelectionClipboard.retrieve(board: board, isCurrent: { active }) {
                active = false
                board.clearContents()
                _ = board.setString("new owner", forType: .string)
            }
            XCTFail("A copy from the new target was used")
        } catch { XCTAssertEqual(error as? SelectionError, .changed) }
        XCTAssertEqual(board.string(forType: .string), "new owner")
    }

    @MainActor
    func testSensitiveClipboardIsNotTouchedOrCopied() async throws {
        let board = try temporaryBoard()
        defer { board.releaseGlobally() }
        let marker = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        board.clearContents()
        XCTAssertTrue(board.setData(Data(), forType: marker))
        let before = board.changeCount
        do {
            _ = try await SelectionClipboard.retrieve(board: board, isCurrent: { true }) {
                XCTFail("Simulated copy attempted")
            }
            XCTFail("Concealed content was accepted")
        } catch { XCTAssertEqual(error as? SelectionError, .clipboardUnavailable) }
        XCTAssertEqual(board.changeCount, before)
    }

    @MainActor
    func testCancellationAfterCopyCompletesRestoration() async throws {
        let board = try temporaryBoard()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setString("original", forType: .string))
        let task = Task { @MainActor in
            try await SelectionClipboard.retrieve(board: board, isCurrent: { true }) {
                board.clearContents()
                _ = board.setString("selection", forType: .string)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Cancellation was ignored")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(board.string(forType: .string), "original")
    }

    @MainActor
    func testNonTextCopyRestoresInitiallyEmptyClipboard() async throws {
        let board = try temporaryBoard()
        defer { board.releaseGlobally() }
        board.clearContents()
        do {
            _ = try await SelectionClipboard.retrieve(board: board, isCurrent: { true }) {
                board.clearContents()
                _ = board.setData(Data([0, 1]), forType: .init("com.ctrans.test.nontext"))
            }
            XCTFail("Non-text content was returned")
        } catch { XCTAssertEqual(error as? SelectionError, .noSelection) }
        XCTAssertEqual(board.pasteboardItems?.count, 0)
    }

    @MainActor private func temporaryBoard() throws -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        guard board.pasteboardItems != nil else {
            board.releaseGlobally()
            throw XCTSkip("当前沙盒无法连接 macOS 粘贴板服务，独立粘贴板测试需在本机登录会话中运行。")
        }
        return board
    }
}
