import Foundation
import Testing
@testable import PatchbeamCore

@Suite("Global shortcut")
struct ShortcutTests {
    func scratchDefaults() throws -> (UserDefaults, String) {
        let name = "pb-shortcut-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func displayUsesMenuOrder() {
        #expect(ShortcutCombo.standard.display == "⌃⌥Space")
        #expect(ShortcutCombo(keyCode: 35, modifiers: [.command, .shift, .control], keyLabel: "P").display == "⌃⇧⌘P")
    }

    @Test func singleModifierIsRefused() {
        #expect(ShortcutCombo(keyCode: 8, modifiers: .command, keyLabel: "C").problem != nil)
        #expect(ShortcutCombo(keyCode: 8, modifiers: [], keyLabel: "C").problem != nil)
        #expect(ShortcutCombo(keyCode: 8, modifiers: [.control, .command], keyLabel: "C").problem == nil)
    }

    @Test func keysGetReadableLabels() {
        #expect(ShortcutCombo.label(keyCode: 49, characters: " ") == "Space")
        #expect(ShortcutCombo.label(keyCode: 35, characters: "p") == "P")
        #expect(ShortcutCombo.label(keyCode: 105, characters: "\u{F710}").isEmpty, "unnamed function keys are refused")
    }

    @Test func savedShortcutSurvivesAndResets() throws {
        let (defaults, name) = try scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(ShortcutCombo.load(from: defaults) == .standard)
        let custom = ShortcutCombo(keyCode: 35, modifiers: [.control, .command], keyLabel: "P")
        custom.save(to: defaults)
        #expect(ShortcutCombo.load(from: defaults) == custom)
        ShortcutCombo.standard.save(to: defaults)
        #expect(defaults.object(forKey: ShortcutCombo.defaultsKey) == nil)
    }

    @Test func damagedSettingFallsBackToStandard() throws {
        let (defaults, name) = try scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("junk".utf8), forKey: ShortcutCombo.defaultsKey)
        #expect(ShortcutCombo.load(from: defaults) == .standard)
    }
}
