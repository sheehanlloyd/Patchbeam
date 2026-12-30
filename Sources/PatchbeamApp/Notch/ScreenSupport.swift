import AppKit
import Carbon.HIToolbox
import PatchbeamCore

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Value snapshot for the pure geometry engine.
    var descriptor: ScreenDescriptor {
        ScreenDescriptor(
            id: String(displayID),
            localizedName: localizedName,
            frame: frame,
            visibleFrame: visibleFrame,
            safeAreaTop: safeAreaInsets.top,
            auxiliaryTopLeft: auxiliaryTopLeftArea,
            auxiliaryTopRight: auxiliaryTopRightArea,
            backingScale: backingScaleFactor,
            isBuiltIn: CGDisplayIsBuiltin(displayID) != 0
        )
    }
}

extension WindowSnapshot {
    /// Bounds, layer, owner and alpha of on-screen windows. These need no permission.
    static func onScreen() -> [WindowSnapshot] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary),
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32 else { return nil }
            return WindowSnapshot(bounds: bounds, layer: layer, ownerPID: pid, alpha: info[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }
}

/// Global hotkey via Carbon `RegisterEventHotKey`, a public API that needs no Accessibility
/// or Input Monitoring permission. Default ⌃⌥Space; the user can change it in Settings.
@MainActor
final class GlobalHotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private static var action: (@MainActor () -> Void)?

    private(set) var lastError: String?

    /// Returns false, with `lastError` set, when the keys are already taken.
    @discardableResult
    func register(_ combo: ShortcutCombo, action: @escaping @MainActor () -> Void) -> Bool {
        unregister()
        if Self.isUsedBySystem(combo) {
            lastError = "macOS already uses \(combo.display). Choose another shortcut, or use the menu bar item."
            return false
        }
        GlobalHotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in GlobalHotKey.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x5042_4D4B), id: 1)  // 'PBMK'
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers.carbon, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else {
            // e.g. eventHotKeyExistsErr when another app owns the shortcut (conflict check).
            unregister()
            lastError = "\(combo.display) is already used by another app (error \(status)). Choose another shortcut, or use the menu bar item."
            return false
        }
        lastError = nil
        return true
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil
        handler = nil
    }

    /// Shortcuts enabled in System Settings → Keyboard (Spotlight, input sources, …).
    private static func isUsedBySystem(_ combo: ShortcutCombo) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains { key in
            (key[kHISymbolicHotKeyEnabled as String] as? Bool) == true
                && (key[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value == combo.keyCode
                && (key[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value == combo.modifiers.carbon
        }
    }
}

extension ShortcutCombo.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }

    var carbon: UInt32 {
        var m = 0
        if contains(.control) { m |= controlKey }
        if contains(.option) { m |= optionKey }
        if contains(.shift) { m |= shiftKey }
        if contains(.command) { m |= cmdKey }
        return UInt32(m)
    }
}
