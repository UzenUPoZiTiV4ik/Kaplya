import SwiftUI
import Carbon.HIToolbox

/// Only this window listens for keys, and only while it has focus.
@MainActor
final class ShortcutPanel: NSPanel {
    private let draft: ShortcutDraft
    private let save: (Shortcut) -> Bool

    /// `backdrop` is a small picture of the screen for the painted header. Without it there are only letters.
    init(hotKey: CaptureHotKey, backdrop: Picture? = nil, save: @escaping (Shortcut) -> Bool) {
        draft = ShortcutDraft(hotKey)
        self.save = save
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Сочетание клавиш"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        appearance = NSAppearance(named: .darkAqua)
        let editor = ShortcutEditor(draft: draft, backdrop: backdrop, submit: { [weak self] in self?.submit() }, cancel: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: editor)
        let glass = NSVisualEffectView(frame: CGRect(origin: .zero, size: host.fittingSize))
        glass.material = .hudWindow
        glass.state = .active
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        contentView = glass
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
    let backdrop: Picture?
    let submit: () -> Void
    let cancel: () -> Void

    private static let header = CGSize(width: 406, height: 176)

    var body: some View {
        VStack(spacing: 0) {
            Painting(title: title, size: ShortcutEditor.header, fontSize: 62) {
                backdrop.map { Painting.strip(of: $0, accents: $0.findAccents(), size: ShortcutEditor.header) }
            }
            VStack(spacing: 6) {
                Text("Нажми новое сочетание клавиш").font(.system(size: 15, weight: .semibold))
                Group {
                    if let error = draft.error { Text(error).foregroundStyle(Color(red: 1, green: 0.55, blue: 0.55)) }
                    else { Text("Например, ⇧⌘E. Esc отменяет изменения.").foregroundStyle(.secondary) }
                }
                .font(.callout)
                .multilineTextAlignment(.center)
                .frame(height: 34, alignment: .top)
            }
            .padding(.horizontal, 20)
            HStack(spacing: 8) {
                Button("Вернуть ⌘E") {
                    draft.choice = .standard
                    draft.error = nil
                }
                .buttonStyle(PillStyle())
                Spacer()
                Button("Отмена", action: cancel).buttonStyle(PillStyle())
                Button("Сохранить", action: submit).buttonStyle(PillStyle(isMain: true)).disabled(!draft.canSave)
            }
            .padding(18)
        }
        .frame(width: ShortcutEditor.header.width)
        .background(Look.glass)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    /// Held keys twinkle until the whole shortcut is there.
    private var title: PaintedTitle {
        if draft.held.isEmpty { return PaintedTitle(text: draft.choice.label, fill: .done) }
        return PaintedTitle(text: draft.held.joined() + "…", fill: .waiting)
    }
}