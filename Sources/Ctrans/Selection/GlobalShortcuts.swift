import AppKit
import Carbon.HIToolbox

/// Carbon delivers only these registered combinations. There is no global key event tap.
@MainActor
final class GlobalShortcuts {
    // "CaTr". IDs are process-wide so two registries can coexist during reconfiguration.
    private static let signature: OSType = 0x43615472
    private static var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?
    private var entries: [UInt32: (reference: EventHotKeyRef, action: () -> Void)] = [:]

    @discardableResult
    func register(key: String, modifiers: NSEvent.ModifierFlags, handler: @escaping () -> Void) -> Bool {
        guard let code = ShortcutKey.code(for: key),
            let mask = ShortcutKey.mask(for: modifiers),
            installHandlerIfNeeded()
        else { return false }

        let id = Self.nextID
        Self.nextID &+= 1
        let identifier = EventHotKeyID(signature: Self.signature, id: id)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            code, mask, identifier, GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else { return false }
        entries[id] = (reference, handler)
        return true
    }

    func unregisterAll() {
        for entry in entries.values { UnregisterEventHotKey(entry.reference) }
        entries.removeAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
    }

    deinit {
        for entry in entries.values { UnregisterEventHotKey(entry.reference) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    private func installHandlerIfNeeded() -> Bool {
        if eventHandler != nil { return true }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        // Application event handlers are invoked synchronously on the main event loop.
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard status == noErr else { return OSStatus(eventNotHandledErr) }
                return MainActor.assumeIsolated {
                    let registry = Unmanaged<GlobalShortcuts>.fromOpaque(context).takeUnretainedValue()
                    guard key.signature == GlobalShortcuts.signature, let entry = registry.entries[key.id] else {
                        return OSStatus(eventNotHandledErr)
                    }
                    entry.action()
                    return noErr
                }
            }, 1, &eventType, context, &eventHandler)
        return status == noErr && eventHandler != nil
    }
}

enum ShortcutKey {
    // The shortcut picker uses physical ANSI key names, like the macOS virtual-key constants.
    private static let codes: [Int] = [
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
        kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L,
        kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
        kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
        kVK_ANSI_Y, kVK_ANSI_Z,
    ]

    static func code(for key: String) -> UInt32? {
        guard key.utf8.count == 1, let byte = key.utf8.first else { return nil }
        let lower = byte | 0x20
        guard (97...122).contains(lower) else { return nil }
        return UInt32(codes[Int(lower - 97)])
    }

    static func mask(for flags: NSEvent.ModifierFlags) -> UInt32? {
        let allowed: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        let requested = flags.intersection(.deviceIndependentFlagsMask)
        guard requested.isSubset(of: allowed),
            !requested.intersection([.command, .control, .option]).isEmpty
        else { return nil }
        var mask: UInt32 = 0
        if requested.contains(.command) { mask |= UInt32(cmdKey) }
        if requested.contains(.control) { mask |= UInt32(controlKey) }
        if requested.contains(.option) { mask |= UInt32(optionKey) }
        if requested.contains(.shift) { mask |= UInt32(shiftKey) }
        return mask
    }
}
