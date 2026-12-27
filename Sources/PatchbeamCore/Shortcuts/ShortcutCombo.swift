import Foundation

/// A global shortcut the user picked. Kept free of AppKit/Carbon so the rules can be unit-tested.
public struct ShortcutCombo: Codable, Sendable, Equatable {
    public struct Modifiers: OptionSet, Codable, Sendable, Equatable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)

        /// Symbols in the order macOS menus use.
        public var symbols: String {
            (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "") + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
        }

        var count: Int { rawValue.nonzeroBitCount }
    }

    /// Virtual key code (`kVK_*`), independent of keyboard layout.
    public var keyCode: UInt32
    public var modifiers: Modifiers
    /// What to call the key on screen, e.g. "Space" or "P".
    public var keyLabel: String

    public init(keyCode: UInt32, modifiers: Modifiers, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    public static let standard = ShortcutCombo(keyCode: 49, modifiers: [.control, .option], keyLabel: "Space")

    public var display: String { modifiers.symbols + keyLabel }

    /// Why this combination can't be used, or nil if it's fine. A global shortcut takes the keys
    /// away from every other app, so a single modifier (⌘C, ⌃C, ⌥E) is refused.
    public var problem: String? {
        if keyLabel.isEmpty { return "That key can't be used in a shortcut." }
        if modifiers.count < 2 { return "Use at least two of ⌃ ⌥ ⇧ ⌘ so the shortcut doesn't block typing or common commands." }
        return nil
    }

    public static func label(keyCode: UInt32, characters: String?) -> String {
        if let special = specialKeys[keyCode] { return special }
        let text = (characters ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard let scalar = text.unicodeScalars.first, !(0xF700...0xF8FF).contains(scalar.value) else { return "" }
        return text
    }

    private static let specialKeys: [UInt32: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    // MARK: Storage

    public static let defaultsKey = "globalShortcut"

    /// The saved shortcut, or the standard one when nothing usable is stored.
    public static func load(from defaults: UserDefaults) -> ShortcutCombo {
        guard let data = defaults.data(forKey: defaultsKey), let combo = try? JSONDecoder().decode(ShortcutCombo.self, from: data),
              combo.problem == nil else { return .standard }
        return combo
    }

    public func save(to defaults: UserDefaults) {
        if self == .standard { defaults.removeObject(forKey: Self.defaultsKey); return }
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
