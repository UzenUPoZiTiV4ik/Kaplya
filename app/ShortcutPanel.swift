import SwiftUI
import Carbon.HIToolbox

/// Only this window listens for keys, and only while it has focus.
@MainActor
final class ShortcutPanel: NSPanel {
    private let draft: ShortcutDraft
    private let save: (Shortcut) -> Bool

    init(hotKey: CaptureHotKey, save: @escaping (Shortcut) -> Bool) {
        draft = ShortcutDraft(hotKey)
        self.save = save
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Сочетание клавиш"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        let editor = ShortcutEditor(draft: draft, submit: { [weak self] in self?.submit() }, cancel: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: editor)
        contentView = host
        setContentSize(host.fittingSize)
        center()
    }

    override var canBecomeKey: Bool { true }

    func select(_ shortcut: Shortcut) {
        draft.held = []
        draft.error = shortcut.problem
        if draft.error == nil { draft.choice = shortcut }
    }

    private func submit() {
        guard draft.canSave else { return }
        if save(draft.choice) { close() }
        else { draft.error = "\(draft.choice.label) занято или недоступно. Нажми другое сочетание." }
    }

    // AppKit tries menu shortcuts before delivering ordinary key events.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        record(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged {
            draft.held = Shortcut.symbols(for: Shortcut.mask(for: event.modifierFlags))
        }
        if !record(event) { super.sendEvent(event) }
    }

    private func record(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, Int(event.keyCode) != kVK_Tab else { return false }
        if event.isARepeat { return true }
        switch Int(event.keyCode) {
        case kVK_Escape: close()
        case kVK_Return, kVK_ANSI_KeypadEnter: submit()
        default: select(Shortcut(key: event.keyCode, modifiers: Shortcut.mask(for: event.modifierFlags)))
        }
        return true
    }

    override func resignKey() {
        draft.held = []
        super.resignKey()
    }
}

@MainActor @Observable
private final class ShortcutDraft {
    let previous: Shortcut?
    var choice: Shortcut
    var held: [String] = []
    var error: String?
    var canSave: Bool { previous != choice && error == nil }

    init(_ hotKey: CaptureHotKey) {
        previous = hotKey.isActive ? hotKey.current : nil
        choice = hotKey.current
        if previous == nil { error = "\(choice.label) недоступно. Нажми другое сочетание." }
    }
}

private struct ShortcutEditor: View {
    let draft: ShortcutDraft
    let submit: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Label("Снимок экрана", systemImage: "camera.viewfinder")
                .font(.system(size: 19, weight: .bold, design: .rounded))
            Text("Нажми новое сочетание клавиш")
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                let keys = draft.held.isEmpty ? draft.choice.keys : draft.held + ["…"]
                ForEach(keys, id: \.self) { key in
                    Text(key)
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 12)
                        .frame(minWidth: 48, minHeight: 46)
                        .glassEffect(.regular, in: .rect(cornerRadius: 13))
                }
            }
            .padding(.vertical, 4)
            Group {
                if let error = draft.error { Text(error).foregroundStyle(.red) }
                else { Text("Например, ⇧⌘E. Esc отменяет изменения.").foregroundStyle(.secondary) }
            }
            .font(.callout)
            .multilineTextAlignment(.center)
            .frame(height: 34)
            Divider()
            HStack {
                Button("Вернуть ⌘E") {
                    draft.choice = .standard
                    draft.error = nil
                }
                Spacer()
                Button("Отмена", action: cancel)
                Button("Сохранить", action: submit)
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.44, green: 0.33, blue: 0.78))
                    .disabled(!draft.canSave)
            }
        }
        .padding(22)
        .padding(.top, 8)
        .frame(width: 406)
    }
}
