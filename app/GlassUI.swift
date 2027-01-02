import SwiftUI
import Translation

extension View {
    /// Our own glass: the system glass blurs what is behind, a dark tint and light on the rim go on top.
    func crystal(_ shape: some InsettableShape, tint: Color = .black.opacity(0.35)) -> some View {
        background {
            Color.clear.glassEffect(.regular, in: shape)
            shape.fill(tint)
            shape.fill(LinearGradient(colors: [.white.opacity(0.13), .clear], startPoint: .top, endPoint: .center))
        }
        .overlay {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.1), .white.opacity(0.32)], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
            .allowsHitTesting(false)
        }
    }
}

/// All the glass that floats over the picture.
struct GlassOverlay: View {
    let session: Session

    var body: some View {
        ZStack(alignment: .topLeading) {
            if session.phase == .selecting { SizeBadge(session: session) }
            if session.phase == .ready {
                Toolbar(session: session)
                if session.panel != .hidden { TextCard(session: session) }
            }
        }
        .frame(width: session.size.width, height: session.size.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .translationTask(downloadRequest) { translation in
            // Shows the system's own download window.
            try? await translation.prepareTranslation()
            await MainActor.run {
                session.download = nil
                session.translate()
            }
        }
    }

    private var downloadRequest: TranslationSession.Configuration? {
        session.download.map { TranslationSession.Configuration(source: $0.source, target: $0.target) }
    }
}

private extension View {
    /// Tells the canvas where glass is, so it doesn't draw underneath a button.
    func catchesClicks(_ name: String, _ session: Session) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.glassAreas[name] = $0 }
            .onDisappear { session.glassAreas[name] = nil }
    }
}

/// The size of the selection, above its corner while it is being dragged.
private struct SizeBadge: View {
    let session: Session

    var body: some View {
        let frame = session.frame
        let isRoomAbove = frame.minY > 58
        Text("\(Int(frame.width * session.scale)) × \(Int(frame.height * session.scale))")
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .padding(.horizontal, 12)
            .frame(height: 28)
            .crystal(.capsule)
            .fixedSize()
            .offset(x: max(frame.minX, 8), y: isRoomAbove ? frame.minY - 52 : frame.minY + 12)
            .allowsHitTesting(false)
    }
}

private struct Toolbar: View {
    let session: Session
    @State private var isPoured = false

    private static let height: CGFloat = 46
    private static let halfWidth: CGFloat = 330

    var body: some View {
        VStack(spacing: isPoured ? 10 : -30) {
            HStack(spacing: isPoured ? 10 : -34) {
                tools
                textTools
                finish
            }
            if session.tool != nil {
                inks.transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
            }
        }
        .catchesClicks("toolbar", session)
        .scaleEffect(isPoured ? 1 : 0.35)
        .opacity(isPoured ? 1 : 0)
        .position(place)
        .animation(.bouncy(duration: 0.45, extraBounce: 0.08), value: session.tool)
        .animation(.smooth(duration: 0.3), value: session.frame)
        .onAppear { withAnimation(.bouncy(duration: 0.6, extraBounce: 0.16)) { isPoured = true } }
    }

    /// Under the selection, else above it, else inside it.
    private var place: CGPoint {
        let frame = session.frame
        let needed: CGFloat = session.tool == nil ? 46 : 102
        let x = min(max(frame.midX, Toolbar.halfWidth), max(session.size.width - Toolbar.halfWidth, Toolbar.halfWidth))
        if frame.maxY + needed + 40 < session.size.height { return CGPoint(x: x, y: frame.maxY + 26 + needed / 2) }
        if frame.minY - needed - 54 > 0 { return CGPoint(x: x, y: frame.minY - 26 - needed / 2) }
        return CGPoint(x: x, y: frame.maxY - 24 - needed / 2)
    }

    private var tools: some View {
        HStack(spacing: 2) {
            ForEach(Tool.toolbar) { tool in
                IconButton(icon: tool.icon, hint: tool.hint, isOn: session.tool == tool) {
                    session.tool = session.tool == tool ? nil : tool
                }
            }
            IconButton(icon: "arrow.uturn.backward", hint: "Отменить ⌘Z") { session.undo() }
                .disabled(session.annotations.isEmpty)
                .opacity(session.annotations.isEmpty ? 0.35 : 1)
        }
        .padding(.horizontal, 6)
        .frame(height: Toolbar.height)
        .crystal(.capsule)
    }

    private var textTools: some View {
        HStack(spacing: 2) {
            IconButton(icon: "text.viewfinder", hint: "Показать текст. Можно выделять слова прямо на снимке.", action: session.readText)
            IconButton(icon: "translate", hint: "Перевести текст", isOn: session.showsTranslation, action: session.toggleTranslation)
        }
        .padding(.horizontal, 6)
        .frame(height: Toolbar.height)
        .crystal(.capsule)
    }

    private var finish: some View {
        HStack(spacing: isPoured ? 10 : -30) {
            let hasText = !session.imageSelection.isEmpty
            let copied = hasText && session.justCopied
            let icon = hasText ? "text.quote" : "square.on.square"
            Button(action: session.copySelectionOrImage) {
                Label(copied ? "Скопировано" : "Копировать", systemImage: copied ? "checkmark" : icon)
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 16)
                    .frame(height: Toolbar.height)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .help(hasText ? "Скопировать выделенный текст ⌘C. Картинка - Enter" : "Скопировать картинку (Enter)")
            .crystal(.capsule, tint: Color(red: 0.55, green: 0.45, blue: 0.95).opacity(0.85))

            HStack(spacing: 2) {
                IconButton(icon: "arrow.down.to.line", hint: "Сохранить ⌘S", action: session.save)
                IconButton(icon: "xmark", hint: "Закрыть Esc", action: session.close)
            }
            .padding(.horizontal, 6)
            .frame(height: Toolbar.height)
            .crystal(.capsule)
        }
        .fixedSize()
    }

    private var inks: some View {
        HStack(spacing: 9) {
            ForEach(Session.palette, id: \.self) { color in
                let isChosen = session.color == color
                Button { session.color = color } label: {
                    Circle()
                        .fill(Color(nsColor: NSColor(packed: color, space: CGColorSpace(name: CGColorSpace.sRGB)!)))
                        .overlay(Circle().strokeBorder(.white.opacity(isChosen ? 1 : 0.25), lineWidth: isChosen ? 2.5 : 1))
                        .frame(width: 20, height: 20)
                        .scaleEffect(isChosen ? 1.2 : 1)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .animation(.bouncy, value: isChosen)
            }
            Slider(value: Binding(get: { session.thickness }, set: { session.thickness = $0 }), in: 2...14)
                .controlSize(.small)
                .frame(width: 96)
                .help("Толщина")
        }
        .padding(.horizontal, 16)
        .frame(height: Toolbar.height)
        .crystal(.capsule)
    }
}

private struct IconButton: View {
    let icon: String
    let hint: String
    var isOn = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .background(Circle().fill(.white.opacity(isOn ? 0.32 : (isHovered ? 0.14 : 0))))
                .scaleEffect(isHovered ? 1.1 : 1)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(hint)
        .accessibilityLabel(hint)
        .onHover { isHovered = $0 }
        .animation(.bouncy(duration: 0.25), value: isHovered)
    }
}

/// Recognized or translated text with everything one may want to do with it.
private struct TextCard: View {
    let session: Session
    @State private var isOpen = false
    @State private var kazakhProgress: Progress?
    @State private var downloadFailed = false
    private static let width: CGFloat = 350

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if case .working(let message) = session.panel {
                Label(message, systemImage: "sparkles")
                    .symbolEffect(.variableColor.iterative)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            } else {
                header
                if let role = session.picking { languageList(role) } else { content }
            }
        }
        .padding(16)
        .frame(width: TextCard.width, alignment: .leading)
        .crystal(.rect(cornerRadius: 26), tint: .black.opacity(0.55))
        .catchesClicks("card", session)
        .scaleEffect(isOpen ? 1 : 0.3, anchor: isOnRight ? .leading : .trailing)
        .opacity(isOpen ? 1 : 0)
        .position(place)
        .animation(.bouncy(duration: 0.4), value: session.panel)
        .animation(.bouncy(duration: 0.35), value: session.picking)
        .onAppear { withAnimation(.bouncy(duration: 0.55, extraBounce: 0.1)) { isOpen = true } }
    }

    private var isOnRight: Bool { session.frame.maxX + TextCard.width + 40 < session.size.width }

    private var place: CGPoint {
        let half = TextCard.width / 2
        let y = min(max(session.frame.midY, 210), session.size.height - 210)
        if isOnRight { return CGPoint(x: session.frame.maxX + 26 + half, y: y) }
        if session.frame.minX - TextCard.width - 40 > 0 { return CGPoint(x: session.frame.minX - 26 - half, y: y) }
        return CGPoint(x: session.size.width - half - 20, y: y)
    }

    // MARK: Languages

    private var source: Locale.Language? { session.chosenSource?.language ?? session.detected }

    private var header: some View {
        HStack(spacing: 6) {
            languageChip(source.map(ReadableLanguage.name) ?? "Какой язык?", .source)
            if session.isTranslating {
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                languageChip(source.map { ReadableLanguage.name(of: TextTools.pair(from: $0, to: session.chosenTarget?.language).target) } ?? "Русский", .target)
            }
            Spacer(minLength: 0)
            IconButton(icon: "xmark", hint: "Закрыть карточку", action: session.closeText)
        }
    }

    private func languageChip(_ name: String, _ role: LanguageRole) -> some View {
        let fixed = role == .target && source?.languageCode == .kazakh
        return Button { session.picking = session.picking == role ? nil : role } label: {
            HStack(spacing: 5) {
                Text(name).lineLimit(1)
                if !fixed {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(session.picking == role ? 180 : 0))
                }
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(Capsule().fill(.white.opacity(session.picking == role ? 0.3 : 0.13)))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(fixed || kazakhProgress != nil)
        .help(languageHint(for: role))
    }

    private func languageHint(for role: LanguageRole) -> String {
        if role == .source { return "Язык на картинке" }
        if source?.languageCode == .kazakh { return "С казахского доступен перевод на русский" }
        return "На какой язык перевести"
    }

    /// Lives inside the card: a system menu could open behind our full-screen window.
    private func languageList(_ role: LanguageRole) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                if role == .source {
                    languageRow("Определить само", isOn: session.chosenSource == nil) { session.choose(source: nil) }
                }
                ForEach(role == .source ? ReadableLanguage.all : ReadableLanguage.targets) { language in
                    let isOn = role == .source ? session.chosenSource == language : session.chosenTarget == language
                    languageRow(language.name, isOn: isOn) {
                        if role == .source { session.choose(source: language) } else { session.choose(target: language) }
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .frame(height: 230)
    }

    private func languageRow(_ name: String, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Button {
            session.picking = nil
            choose()
        } label: {
            Text(name)
                .font(.system(size: 13, weight: isOn ? .bold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(isOn ? 0.3 : 0.07)))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Text and buttons

    @ViewBuilder private var content: some View {
        switch session.panel {
        case .hidden, .working:
            EmptyView()
        case .shown(let text):
            CardText(text: text, session: session)
                .frame(height: min(CardText.height(of: text, width: TextCard.width - 32), 240))
            HStack(spacing: 8) {
                wideButton(copyTitle, icon: session.justCopied ? "checkmark" : "doc.on.doc", isMain: true, action: session.copyText)
                if session.isTranslating {
                    wideButton("Оригинал", icon: "text.viewfinder", isMain: false, action: session.readText)
                } else {
                    wideButton("Перевести", icon: "translate", isMain: false, action: session.translate)
                }
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.circle").font(.system(size: 13, weight: .medium))
            Text("Если язык определился неверно, выбери его сверху.").font(.system(size: 12)).foregroundStyle(.secondary)
        case .needsDownload(let pair):
            if pair.usesKazakhPack {
                kazakhDownload
            } else {
                Text(TextToolError.needsDownload(pair).localizedDescription).font(.system(size: 13, weight: .medium))
                wideButton("Скачать язык", icon: "arrow.down.circle", isMain: true) { session.download = pair }
            }
        }
    }

    @ViewBuilder private var kazakhDownload: some View {
        if let progress = kazakhProgress {
            ProgressView(progress)
                .progressViewStyle(.linear)
                .task {
                    do {
                        try await KazakhPack.install(progress: progress)
                        guard !Task.isCancelled, kazakhProgress === progress else { return }
                        kazakhProgress = nil
                        session.choose(source: session.chosenSource) // Re-read with the Kazakh alphabet.
                    } catch {
                        guard !Task.isCancelled, kazakhProgress === progress else { return }
                        downloadFailed = true
                        kazakhProgress = nil
                    }
                }
            wideButton("Отменить", icon: "xmark", isMain: false) { kazakhProgress = nil }
        } else {
            Text(downloadFailed
                 ? "Не удалось скачать язык. Проверь интернет и свободное место на Mac."
                 : "Скачай казахский язык один раз. Распознавание и перевод работают на Mac без интернета.")
                .font(.system(size: 13, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            wideButton(downloadFailed ? "Попробовать снова" : "Скачать язык · 217 МБ", icon: "arrow.down.circle", isMain: true) {
                downloadFailed = false
                let progress = Progress(totalUnitCount: KazakhPack.size)
                progress.localizedDescription = "Скачиваю казахский язык…"
                kazakhProgress = progress
            }
        }
    }

    private var copyTitle: String {
        if session.justCopied { return "Скопировано" }
        return session.selectedText.isEmpty ? "Копировать" : "Выделенное"
    }

    private func wideButton(_ title: String, icon: String, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Capsule().fill(isMain ? Color(red: 0.55, green: 0.45, blue: 0.95).opacity(0.85) : .white.opacity(0.14)))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// Knows it belongs to the card, so ⌘C and Esc do what the card promises.
final class CardTextView: NSTextView {
    var onEscape: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape() } else { super.keyDown(with: event) }
    }
}

/// Real selectable text: words by double click, everything by ⌘A.
private struct CardText: NSViewRepresentable {
    let text: String
    let session: Session

    private static let style: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        return [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.white, .paragraphStyle: paragraph]
    }()

    static func height(of text: String, width: CGFloat) -> CGFloat {
        let bounds = NSAttributedString(string: text, attributes: style)
            .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(bounds.height) + 6
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = CardTextView(frame: .zero)
        view.isEditable = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.selectedTextAttributes = [.backgroundColor: NSColor(red: 0.55, green: 0.45, blue: 0.95, alpha: 0.7)]
        view.delegate = context.coordinator
        view.onEscape = session.close
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? CardTextView, view.string != text else { return }
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: CardText.style))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        private let session: Session
        init(session: Session) { self.session = session }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let selected = (view.string as NSString).substring(with: view.selectedRange())
            // SwiftUI may be in the middle of drawing the card right now.
            DispatchQueue.main.async { [session] in session.selectedText = selected }
        }
    }
}