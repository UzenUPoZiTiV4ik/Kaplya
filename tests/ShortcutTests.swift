import AppKit
import Carbon.HIToolbox

// This test links the app without main.swift. Never touch the real clipboard.
enum Clipboard {
    static func write(_ value: String) {}
}

/// Uses an isolated preference domain. Never touches the installed app's shortcut.
@main
struct ShortcutTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "Kaplya.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let hotKey = CaptureHotKey(defaults: defaults)
        precondition(hotKey.current == .standard && hotKey.current.label == "⌘E")
        precondition(Shortcut(key: 14, modifiers: UInt32(shiftKey)).problem != nil)
        precondition(Shortcut(key: 8, modifiers: UInt32(cmdKey)).problem != nil)
        precondition(Shortcut(key: UInt16(kVK_F8), modifiers: 0).label == "F8")

        let flags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let first = Shortcut(key: 14, modifiers: Shortcut.mask(for: flags))
        let second = Shortcut(key: 15, modifiers: Shortcut.mask(for: flags))
        precondition(first.label == "⌃⌥⇧⌘E")
        precondition(hotKey.activate(first))
        precondition(hotKey.activate(first))

        // Simulate an existing owner. Changing to that shortcut must not discard the old one.
        var owner: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x54455354, id: 2)
        let status = RegisterEventHotKey(UInt32(second.key), second.modifiers, id, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &owner)
        precondition(status == noErr)
        precondition(!hotKey.activate(second))
        precondition(hotKey.isActive && hotKey.current == first)
        precondition(CaptureHotKey(defaults: defaults).current == first)
        UnregisterEventHotKey(owner!)

        func press(_ key: Int, in panel: ShortcutPanel, modifiers: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                         windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                                         isARepeat: false, keyCode: UInt16(key))!
            if modifiers.contains(.command) {
                precondition(panel.performKeyEquivalent(with: event))
            } else {
                panel.sendEvent(event)
            }
        }

        let cancel = ShortcutPanel(hotKey: hotKey, save: hotKey.activate)
        press(kVK_ANSI_R, in: cancel, modifiers: flags)
        press(kVK_Escape, in: cancel)
        precondition(hotKey.current == first)

        let editor = ShortcutPanel(hotKey: hotKey, save: hotKey.activate)
        press(kVK_ANSI_R, in: editor, modifiers: flags)
        press(kVK_Return, in: editor)
        precondition(hotKey.current == second)
        precondition(CaptureHotKey(defaults: defaults).current == second)
        print("OK: validation, conflict, cancel, save, restore")
    }
}
