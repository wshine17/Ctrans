import AppKit
@preconcurrency import ApplicationServices
import Carbon.HIToolbox

enum SelectionError: LocalizedError, Equatable {
    case permission, noSelection, protectedInput, changed, clipboardUnavailable, restoreFailed

    var errorDescription: String? {
        switch self {
        case .permission: return "请在「系统设置 → 隐私与安全性 → 辅助功能」中允许本应用读取选中文字。"
        case .noSelection: return "没有读到选中文字。请在其他应用中选中文字后重试，或改用截图翻译。"
        case .protectedInput: return "当前处于安全输入模式，已暂停取词。请退出密码框后重试。"
        case .changed: return "取词时焦点或剪贴板已变化，请重新选中文字后再试。"
        case .clipboardUnavailable: return "为保留剪贴板中的敏感或大型内容，已跳过模拟复制。请用截图翻译或手动粘贴。"
        case .restoreFailed: return "未能恢复原剪贴板，请检查剪贴板内容。"
        }
    }
}

@MainActor
final class SelectionService {
    private var monitor: Any?
    private var pendingRead: Task<Void, Never>?
    private var gesture = SelectionGesture()
    private var copyInProgress = false

    var isAuthorized: Bool { AXIsProcessTrusted() }

    func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Call while the source application is still frontmost, before presenting the translation UI.
    func selectedText() async throws -> String {
        pendingRead?.cancel()
        guard isAuthorized else { throw SelectionError.permission }
        guard !IsSecureEventInputEnabled() else { throw SelectionError.protectedInput }
        guard let pid = sourcePID else { throw SelectionError.noSelection }
        let result = await AccessibilitySelection.read(in: pid)
        try Task.checkCancellation()
        guard !IsSecureEventInputEnabled() else { throw SelectionError.protectedInput }
        guard sourcePID == pid, isAuthorized else { throw SelectionError.changed }
        switch result {
        case .text(let text):
            return text
        case .empty:
            throw SelectionError.noSelection
        case .protected:
            throw SelectionError.protectedInput
        case .unsupported:
            guard !copyInProgress else { throw SelectionError.changed }
            copyInProgress = true
            defer { copyInProgress = false }
            return try await SelectionClipboard.readCopy(from: pid)
        }
    }

    /// Mouse-only, opt-in monitoring. No keyboard hook, synthetic copy or clipboard read on this path.
    func startMonitoring(_ callback: @escaping (String, NSPoint) -> Void) {
        stopMonitoring()
        let events: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .otherMouseDown, .scrollWheel,
        ]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            guard let self else { return }
            if event.type != .leftMouseDragged { self.pendingRead?.cancel() }
            let location = NSEvent.mouseLocation
            guard
                self.gesture.handle(
                    event.type, at: location, clickCount: event.type == .leftMouseUp ? event.clickCount : 0),
                self.isAuthorized, !IsSecureEventInputEnabled(), let pid = self.sourcePID
            else { return }

            self.pendingRead = Task { [weak self] in
                // Wait for the source application's mouse-up handler to finish updating AX.
                do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                guard self?.sourcePID == pid, !IsSecureEventInputEnabled(), !Task.isCancelled else { return }
                let result = await AccessibilitySelection.read(in: pid)
                guard case .text(let text) = result, !Task.isCancelled,
                    self?.sourcePID == pid, self?.isAuthorized == true, !IsSecureEventInputEnabled()
                else { return }
                callback(text, location)
            }
        }
    }

    func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        gesture = SelectionGesture()
        pendingRead?.cancel()
        pendingRead = nil
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        pendingRead?.cancel()
    }

    private var sourcePID: pid_t? {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
            app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        return app.processIdentifier
    }
}

struct SelectionGesture {
    private var origin: NSPoint?
    private var didDrag = false

    mutating func handle(_ type: NSEvent.EventType, at point: NSPoint, clickCount: Int = 0) -> Bool {
        switch type {
        case .leftMouseDown:
            origin = point
            didDrag = false
        case .leftMouseDragged:
            if let origin, hypot(point.x - origin.x, point.y - origin.y) >= 3 { didDrag = true }
        case .leftMouseUp:
            defer { origin = nil; didDrag = false }
            return origin != nil && (didDrag || clickCount >= 2)
        default:
            origin = nil
            didDrag = false
        }
        return false
    }
}

enum SelectionText {
    static func cleaned(_ value: String?) -> String? {
        guard let value else { return nil }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

private enum AccessibilitySelection: Sendable {
    case text(String), empty, protected, unsupported

    static func read(in pid: pid_t) async -> Self {
        // AX messaging can block on an unresponsive target. Keep the UI and shortcut loop responsive.
        await Task.detached(priority: .userInitiated) { readSynchronously(in: pid) }.value
    }

    private static func readSynchronously(in pid: pid_t) -> Self {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.22)
        guard let object = attribute(kAXFocusedUIElementAttribute, on: application),
            CFGetTypeID(object) == AXUIElementGetTypeID()
        else { return .unsupported }
        let focused = object as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, 0.22)
        let subrole = attribute(kAXSubroleAttribute, on: focused) as? String
        if subrole == kAXSecureTextFieldSubrole || (attribute("AXProtectedContent", on: focused) as? Bool) == true {
            return .protected
        }

        let direct = attribute(kAXSelectedTextAttribute, on: focused)
        if let string = direct as? String ?? (direct as? NSAttributedString)?.string {
            return SelectionText.cleaned(string).map(Self.text) ?? .empty
        }
        // Ask only for the selected range, never for the entire contents of the field.
        guard let value = attribute(kAXSelectedTextRangeAttribute, on: focused),
            CFGetTypeID(value) == AXValueGetTypeID()
        else { return .unsupported }
        let rangeValue = value as! AXValue
        var range = CFRange()
        guard AXValueGetType(rangeValue) == .cfRange,
            AXValueGetValue(rangeValue, .cfRange, &range)
        else { return .unsupported }
        guard range.location >= 0, range.length > 0 else { return .empty }
        var selected: CFTypeRef?
        guard
            AXUIElementCopyParameterizedAttributeValue(
                focused, kAXStringForRangeParameterizedAttribute as CFString, value, &selected
            ) == .success, let string = selected as? String
        else { return .unsupported }
        return SelectionText.cleaned(string).map(Self.text) ?? .empty
    }

    private static func attribute(_ name: String, on element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }
}
