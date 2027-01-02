import SwiftUI
import Translation

/// Colours shared by all the glass: dark glass without a shade of its own and white pills for the
/// main action. What is switched on has the tint, and that comes from the screenshot.
enum Look {
    static let glass = Color(white: 0.06).opacity(0.52)
    static let card = Color(white: 0.06).opacity(0.68)
    static let paper = Color(white: 0.97)
    static let ink = Color(white: 0.09)
}

extension View {
    /// Our own glass: the system glass blurs what is behind, a dark tint and a thin light rim go on top.
    func crystal(_ shape: some InsettableShape, tint: Color = Look.glass) -> some View {
        background {
            Color.clear.glassEffect(.regular, in: shape)
            shape.fill(tint)
        }
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

/// The main action is a white pill, everything else is a quiet one.
struct PillStyle: ButtonStyle {
    var isMain = false
    var height: CGFloat = 36
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, isMain: isMain, height: height).opacity(isEnabled ? 1 : 0.4)
    }

    private struct Pill: View {
        let configuration: Configuration
        let isMain: Bool
        let height: CGFloat
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(isMain ? Look.ink : .white)
                .padding(.horizontal, 16)
                .frame(height: height)
                .background(Capsule().fill(fill))
                .contentShape(.capsule)
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .onHover { isHovered = $0 }
                .animation(.smooth(duration: 0.2), value: isHovered)
                .animation(.smooth(duration: 0.15), value: configuration.isPressed)
        }

        private var fill: Color {
            if isMain { return isHovered ? .white : Look.paper }
            return .white.opacity(isHovered ? 0.22 : 0.13)
        }
    }
}

/// Old letters leave one after another and the new ones roll in behind them.
struct RollingText: View {
    let text: String

    var body: some View {
        // The hidden copy holds the final width, so the button resizes once.
        Text(text).hidden().overlay {
            ZStack { Text(text).fixedSize().id(text).transition(RollingLetters()) }
        }
        .accessibilityElement()
        .accessibilityLabel(text)
        .animation(Dither.isCalm ? nil : .linear(duration: 0.28), value: text)
    }
}

private struct RollingLetters: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.textRenderer(LetterRenderer(shown: phase.isIdentity ? 1 : 0, isLeaving: phase == .didDisappear))
    }
}

private struct LetterRenderer: TextRenderer {
    var shown: Double
    let isLeaving: Bool

    var animatableData: Double {
        get { shown }
        set { shown = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let letters = layout.flatMap { $0 }.flatMap { $0 }
        let overlap = 0.5 // how much of the time neighbouring letters move together
        for (index, letter) in letters.enumerated() {
            let turn = Double(index) / Double(letters.count)
            let passed = (isLeaving ? 1 - shown : shown) * (1 + overlap)
            let progress = min(max((passed - turn) / overlap, 0), 1)
            let visible = isLeaving ? 1 - progress : progress
            var copy = context
            copy.opacity = visible
            copy.translateBy(x: 0, y: (1 - visible) * (isLeaving ? -5 : 6))
            if visible < 1 { copy.addFilter(.blur(radius: (1 - visible) * 2.5)) }
            copy.draw(letter)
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
        .tint(Color(nsColor: session.accent))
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
        let isRoomAbove = frame.minY > 66
        Text(verbatim: "\(Int(frame.width * session.scale)) × \(Int(frame.height * session.scale))")
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .padding(.horizontal, 12)
            .frame(height: 28)
            .crystal(.capsule)
            .fixedSize()
            .offset(x: max(frame.minX, 8), y: isRoomAbove ? frame.minY - 56 : frame.minY + 12)
            .allowsHitTesting(false)
    }
}

/// One bar: leave on the left, tools in the middle, the main action on the right.
private struct Toolbar: View {
    let session: Session

    private static let height: CGFloat = 50
    private static let inksHeight: CGFloat = 44
    private static let gap: CGFloat = 8
    private static let halfWidth: CGFloat = 325

    var body: some View {
        VStack(spacing: Toolbar.gap) {
            bar
            if session.tool != nil {
                inks.transition(.opacity.combined(with: .offset(y: -10)))
            }
        }
        .catchesClicks("toolbar", session)
        .position(place)
        .animation(.smooth(duration: 0.18), value: session.tool)
        .animation(.smooth(duration: 0.15), value: session.frame)
    }

    /// Under the selection, else above it, else inside it.
    private var place: CGPoint {
        let frame = session.frame
        let needed = Toolbar.height + (session.tool == nil ? 0 : Toolbar.gap + Toolbar.inksHeight)
        let x = min(max(frame.midX, Toolbar.halfWidth), max(session.size.width - Toolbar.halfWidth, Toolbar.halfWidth))
        if frame.maxY + needed + 40 < session.size.height { return CGPoint(x: x, y: frame.maxY + 28 + needed / 2) }
        if frame.minY - needed - 54 > 0 { return CGPoint(x: x, y: frame.minY - 28 - needed / 2) }
        return CGPoint(x: x, y: frame.maxY - 24 - needed / 2)
    }

    private var bar: some View {
        HStack(spacing: 2) {
            IconButton(icon: "xmark", hint: "Закрыть Esc", action: session.close)
            separator
            ForEach(Tool.toolbar) { tool in
                IconButton(icon: tool.icon, hint: tool.hint, isOn: session.tool == tool) {
                    session.tool = session.tool == tool ? nil : tool
                }
            }
            IconButton(icon: "arrow.uturn.backward", hint: "Отменить ⌘Z") { session.undo() }
                .disabled(session.annotations.isEmpty)
                .opacity(session.annotations.isEmpty ? 0.35 : 1)
            separator
            IconButton(icon: "text.viewfinder", hint: "Показать текст. Можно выделять слова прямо на снимке.", action: session.readText)
            IconButton(icon: "translate", hint: "Перевести текст", isOn: session.showsTranslation, action: session.toggleTranslation)
            separator
            IconButton(icon: "arrow.down.to.line", hint: "Сохранить ⌘S", action: session.save)
            copyButton.padding(.leading, 4)
        }
        .padding(.horizontal, 7)
        .frame(height: Toolbar.height)
        .crystal(.capsule)
        .overlay {
            GeometryReader { geometry in
                Veil(session: session, area: geometry.frame(in: .global), cornerRadius: Toolbar.height / 2)
            }
            .allowsHitTesting(false)
        }
        .fixedSize()
    }

    private var separator: some View {
        Capsule().fill(.white.opacity(0.16)).frame(width: 1, height: 20).padding(.horizontal, 5)
    }

    private var copyButton: some View {
        let hasText = !session.imageSelection.isEmpty
        let copied = hasText && session.justCopied
        return Button(action: session.copySelectionOrImage) {
            HStack(spacing: 7) {
                Image(systemName: copied ? "checkmark" : (hasText ? "text.quote" : "square.on.square")).contentTransition(.symbolEffect(.replace))
                RollingText(text: copied ? "Скопировано" : "Копировать")
            }
        }
        .buttonStyle(PillStyle(isMain: true))
        .help(hasText ? "Скопировать выделенный текст ⌘C. Картинка - Enter" : "Скопировать картинку (Enter)")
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
                .animation(.smooth(duration: 0.2), value: isChosen)
            }
            Slider(value: Binding(get: { session.thickness }, set: { session.thickness = $0 }), in: 2...14)
                .controlSize(.small)
                .frame(width: 96)
                .help("Толщина")
        }
        .padding(.horizontal, 16)
        .frame(height: Toolbar.inksHeight)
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
                .foregroundStyle(isOn ? Look.ink : .white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(.white.opacity(isHovered ? 0.14 : 0)))
                .background(Circle().fill(.tint).opacity(isOn ? 1 : 0))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(hint)
        .accessibilityLabel(hint)
        .onHover { isHovered = $0 }
        .animation(.smooth(duration: 0.12), value: isHovered)
        .animation(.smooth(duration: 0.12), value: isOn)
    }
}

/// Recognized or translated text with everything one may want to do with it. Plain text gets a plain
/// card. A translation adds a painted header on top, and the rest of the card stays where it was.
private struct TextCard: View {
    let session: Session
    @State private var isOpen = false
    @State private var lastText: String?
    @State private var kazakhProgress: Progress?
    @State private var downloadedPart = 0.0
    @State private var downloadFailed = false
    private static let width: CGFloat = 350
    private static let header = CGSize(width: width, height: 96)
    private static let tallest: CGFloat = 490
    /// The old text leaves before the new one comes, or two languages would lie on top of each other.
    private static let textSwap = AnyTransition.asymmetric(
        insertion: .opacity.animation(.smooth(duration: 0.16).delay(0.07)),
        removal: .opacity.animation(.linear(duration: 0.07)))

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 14) {
                languages
                if let role = session.picking { languageList(role) } else { content }
            }
            .padding(.top, title == nil ? 12 : 2)
            .padding([.horizontal, .bottom], 16)
            .geometryGroup() // What appears inside slides down together with the rest, not ahead of it.
        }
        .frame(width: TextCard.width, alignment: .leading)
        .overlay(alignment: .topTrailing) { closeButton }
        .clipShape(.rect(cornerRadius: 24))
        .crystal(.rect(cornerRadius: 24), tint: Look.card)
        .catchesClicks("card", session)
        .opacity(isOpen ? 1 : 0)
        .offset(y: isOpen ? 0 : 8)
        // The top stays in place while the card grows and shrinks, or it would jump both ways.
        .padding(.leading, corner.x)
        .padding(.top, corner.y)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.smooth(duration: 0.25), value: session.panel)
        .animation(.smooth(duration: 0.25), value: session.isTranslating)
        .animation(.smooth(duration: 0.2), value: session.picking)
        .onChange(of: session.panel, initial: true) {
            if case .shown(let text) = session.panel { lastText = text }
        }
        .onAppear { withAnimation(.smooth(duration: 0.13)) { isOpen = true } }
    }

    /// Slides open from the top, so the letters never lie over the text below.
    private var header: some View {
        ZStack(alignment: .top) {
            if let title {
                Painting(title: title, size: TextCard.header) { [session] in
                    Painting.strip(of: session.picture, accents: session.accents, size: TextCard.header)
                }
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .frame(width: TextCard.width, height: title == nil ? 0 : TextCard.header.height, alignment: .top)
        .clipped()
    }

    private var isWorking: Bool {
        if case .working = session.panel { return true }
        return false
    }

    /// Only a translation has a painted header: first it says what Kaplya is busy with, then the languages.
    private var title: PaintedTitle? {
        guard session.isTranslating else { return nil }
        switch session.panel {
        case .hidden, .failed:
            return nil
        case .working(let message):
            return PaintedTitle(text: message, fill: .waiting)
        case .needsDownload where kazakhProgress != nil:
            return PaintedTitle(text: "\(Int(downloadedPart * 100)) %", fill: .part(downloadedPart))
        case .needsDownload(let pair):
            return PaintedTitle(text: pair.label, fill: .done)
        case .shown:
            return source.map { PaintedTitle(text: TextTools.pair(from: $0, to: session.chosenTarget?.language).label, fill: .done) }
        }
    }

    private var closeButton: some View {
        Button(action: session.closeText) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(.black.opacity(0.35)))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help("Закрыть карточку")
        .accessibilityLabel("Закрыть карточку")
        .padding(14)
    }

    private var corner: CGPoint {
        let y = max(min(session.frame.minY, session.size.height - TextCard.tallest - 12), 12)
        if session.frame.maxX + TextCard.width + 40 < session.size.width { return CGPoint(x: session.frame.maxX + 28, y: y) }
        if session.frame.minX - TextCard.width - 40 > 0 { return CGPoint(x: session.frame.minX - 28 - TextCard.width, y: y) }
        return CGPoint(x: session.size.width - TextCard.width - 20, y: y)
    }

    // MARK: Languages

    private var source: Locale.Language? { session.chosenSource?.language ?? session.detected }

    private var languages: some View {
        HStack(spacing: 6) {
            languageChip(source.map(ReadableLanguage.name) ?? "Какой язык?", .source)
            if session.isTranslating {
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                languageChip(source.map { ReadableLanguage.name(of: TextTools.pair(from: $0, to: session.chosenTarget?.language).target) } ?? "Русский", .target)
            }
            Spacer(minLength: 0)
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
            .font(.system(size: 13, weight: .semibold))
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

    /// The text on the card. While it is being translated the original stays, so the card keeps its size.
    private var visibleText: String? {
        switch session.panel {
        case .shown(let text):
            return text
        case .working where session.isTranslating:
            let original = lastText ?? session.lines.map { Core.join($0, flowing: false) }
            return original?.isEmpty == true ? nil : original
        default:
            return nil
        }
    }

    /// Ready and waiting text share one branch: with two, SwiftUI would draw the text twice in between.
    @ViewBuilder private var content: some View {
        if let visibleText {
            textWithButtons(visibleText).transition(TextCard.textSwap)
        } else {
            message.transition(TextCard.textSwap)
        }
    }

    @ViewBuilder private var message: some View {
        switch session.panel {
        case .hidden, .shown:
            EmptyView()
        case .working(let message):
            if !session.isTranslating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(message).font(.system(size: 13, weight: .medium))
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

    @ViewBuilder private func textWithButtons(_ text: String) -> some View {
        ZStack(alignment: .topLeading) {
            CardText(text: text, session: session).id(text).transition(TextCard.textSwap)
        }
        .frame(height: min(CardText.height(of: text, width: TextCard.width - 32), 240), alignment: .top)
        .clipped()
        .opacity(isWorking ? 0.35 : 1)
        HStack(spacing: 8) {
            wideButton(session.isTranslating ? "Оригинал" : "Перевести", icon: session.isTranslating ? "text.viewfinder" : "translate",
                       action: session.isTranslating ? session.readText : session.translate)
            wideButton(copyTitle, icon: session.justCopied ? "checkmark" : "square.on.square", isMain: true, action: session.copyText)
        }
        .disabled(isWorking)
    }

    @ViewBuilder private var kazakhDownload: some View {
        if let progress = kazakhProgress {
            Text("Скачиваю казахский язык…")
                .font(.system(size: 13, weight: .medium))
                .task { await install(progress) }
                .task { await follow(progress) }
            wideButton("Отменить", icon: "xmark") { kazakhProgress = nil }
        } else {
            Text(downloadFailed
                 ? "Не удалось скачать язык. Проверь интернет и свободное место на Mac."
                 : "Скачай казахский язык один раз. Распознавание и перевод работают на Mac без интернета.")
                .font(.system(size: 13, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            wideButton(downloadFailed ? "Попробовать снова" : "Скачать язык · 217 МБ", icon: "arrow.down.circle", isMain: true) {
                downloadFailed = false
                downloadedPart = 0
                kazakhProgress = Progress(totalUnitCount: KazakhPack.size)
            }
        }
    }

    private func install(_ progress: Progress) async {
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

    /// The painted number is the progress bar.
    private func follow(_ progress: Progress) async {
        while !Task.isCancelled {
            downloadedPart = progress.fractionCompleted
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    private var copyTitle: String {
        if session.justCopied { return "Скопировано" }
        return session.selectedText.isEmpty ? "Копировать" : "Выделенное"
    }

    private func wideButton(_ title: String, icon: String, isMain: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).contentTransition(.symbolEffect(.replace))
                RollingText(text: title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PillStyle(isMain: isMain, height: 38))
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
        view.selectedTextAttributes = [.backgroundColor: session.accent.withAlphaComponent(0.45)]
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