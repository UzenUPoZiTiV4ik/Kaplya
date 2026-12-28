import AppKit
import Carbon.HIToolbox

/// Store physical keys, not typed characters: the same shortcut works in every layout.
struct Shortcut: Equatable, Codable {
    let key: UInt16
    let modifiers: UInt32

    static let standard = Shortcut(key: UInt16(kVK_ANSI_E), modifiers: UInt32(cmdKey))

    private static let modifierKeys: [(NSEvent.ModifierFlags, Int, String)] = [
        (.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
        (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")
    ]

    private static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J",
        39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
        49: "Пробел", 50: "`", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ].map { UInt16($0) }

    static func mask(for flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        for (flag, bit, _) in modifierKeys where flags.contains(flag) { mask |= UInt32(bit) }
        return mask
    }

    static func symbols(for mask: UInt32) -> [String] {
        modifierKeys.compactMap { mask & UInt32($0.1) == 0 ? nil : $0.2 }
    }

    private var name: String? {
        if let index = Self.functionKeys.firstIndex(of: key) { return "F\(index + 1)" }
        return Self.names[key]
    }

    var keys: [String] { Self.symbols(for: modifiers) + [name ?? "?"] }
    var label: String { keys.joined() }

    var problem: String? {
        let allowed = Self.mask(for: [.control, .option, .shift, .command])
        guard name != nil, modifiers & ~allowed == 0 else { return "Выбери букву, цифру, стрелку или F-клавишу." }
        if !Self.functionKeys.contains(key), modifiers & UInt32(controlKey | optionKey | cmdKey) == 0 {
            return "Добавь ⌘, ⌥ или ⌃, чтобы не мешать набору текста."
        }
        if ["⌘Q", "⌘W", "⌘H", "⌘M", "⌘Пробел", "⌘C", "⌘V", "⌘X", "⌘Z", "⌘S", "⇧⌘Z"].contains(label) {
            return "Это сочетание нужно для обычных команд. Выбери другое."
        }
        return nil
    }
}

@MainActor
final class CaptureHotKey {
    private let defaults: UserDefaults
    private let preference = "captureShortcut"
    private var reference: EventHotKeyRef?
    private(set) var current = Shortcut.standard
    var isActive: Bool { reference != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: preference),
           let saved = try? JSONDecoder().decode(Shortcut.self, from: data), saved.problem == nil {
            current = saved
        }
    }

    /// Register first. If another app owns this combination, the old one keeps working.
    func activate(_ shortcut: Shortcut) -> Bool {
        guard shortcut.problem == nil else { return false }
        if shortcut == current && isActive { return true }
        var next: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.key), shortcut.modifiers, EventHotKeyID(signature: 0x4B50_4C59, id: 1),
            GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &next
        )
        guard status == noErr, let next else { return false }
        if let reference { UnregisterEventHotKey(reference) }
        reference = next
        current = shortcut
        defaults.set(try? JSONEncoder().encode(shortcut), forKey: preference)
        return true
    }
}
