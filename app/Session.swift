import AppKit
import Observation

enum Tool: UInt32, CaseIterable, Identifiable {
    case pen = 1, marker, line, arrow, rectangle, ellipse, text
    var id: UInt32 { rawValue }

    static let toolbar: [Tool] = [.pen, .marker, .arrow, .rectangle, .ellipse, .text]

    var icon: String {
        switch self {
        case .pen: "scribble.variable"
        case .marker: "highlighter"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "character.cursor.ibeam"
        }
    }

    var hint: String {
        switch self {
        case .pen: "Кисть"
        case .marker: "Маркер"
        case .line: "Линия"
        case .arrow: "Стрелка"
        case .rectangle: "Рамка"
        case .ellipse: "Овал"
        case .text: "Надпись"
        }
    }
}

struct Annotation {
    var shape: Shape
    var points: [Float] = []
    var text: String?
}

enum LanguageRole { case source, target }

enum TextPanel: Equatable {
    case hidden
    case working(String)
    case shown(String)
    case failed(String)
    case needsDownload(LanguagePair)
}

/// Everything one screenshot knows about itself. It is thrown away with its window.
@MainActor @Observable
final class Session {
    enum Phase { case aiming, selecting, ready }

    static let palette: [UInt32] = [0xFF3B5CFF, 0xFFC933FF, 0x4A8B4DFF, 0x3BA7FFFF, 0xA995EEFF, 0xFFFFFFFF, 0x16161AFF]

    let picture: Picture
    let scale: CGFloat // picture pixels in one point
    let size: CGSize // points
    /// Everything decorative is a gradient between these two, so each screenshot has its own colours.
    @ObservationIgnored private(set) lazy var accents = picture.findAccents()
    var accent: NSColor { NSColor(packed: accents[0], space: CGColorSpace(name: CGColorSpace.sRGB)!) }

    var phase = Phase.aiming
    var frame = CGRect.zero // points, y grows downwards
    var tool: Tool? {
        didSet { if tool != nil { clearImageSelection() } }
    }
    var color = Session.palette[0]
    var thickness: CGFloat = 4
    var panel = TextPanel.hidden
    var showsTranslation = false
    var annotations: [Annotation] = []
    var undone: [Annotation] = []
    var download: LanguagePair?

    // Text on the picture. The chosen languages are nil while macOS decides.
    var isTranslating = false // which of the two jobs the card is about
    var chosenSource: ReadableLanguage?
    var chosenTarget: ReadableLanguage?
    var detected: Locale.Language?
    var picking: LanguageRole? // the open language list
    var selectedText = ""
    var justCopied = false
    /// What was read from the current selection, so translating doesn't read it again.
    @ObservationIgnored var lines: [RecognizedLine]? {
        didSet {
            originalText = lines.map { ImageText($0, scale: scale) }
            lastTranslation = nil
        }
    }
    // Only the text and boxes for this selection. No model, extra picture or cross-screenshot cache.
    @ObservationIgnored var lastTranslation: (pair: LanguagePair, blocks: [TranslatedBlock])?
    @ObservationIgnored private var originalText: ImageText?
    @ObservationIgnored private var translatedText: ImageText?
    /// The words one can select right now: always the ones that are visible on the picture.
    var imageText: ImageText? { translatedText ?? originalText }
    var imageSelection = "" {
        didSet { if oldValue != imageSelection { justCopied = false } }
    }
    @ObservationIgnored private var copyCount = 0

    /// The picture with translated words in place of the original ones. Drawings go on top of it,
    /// and it is made once, because fitting the text is too slow to repeat on every mouse move.
    @ObservationIgnored private var translated: Picture?
    /// Where the glass is, so clicks everywhere else reach the picture.
    @ObservationIgnored var glassAreas: [String: CGRect] = [:]

    // Wired up by the canvas.
    @ObservationIgnored var clearImageSelection: () -> Void = {}
    @ObservationIgnored var copyImage: () -> Void = {}
    @ObservationIgnored var save: () -> Void = {}
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored var readText: () -> Void = {}
    @ObservationIgnored var translate: () -> Void = {}
    @ObservationIgnored var toggleTranslation: () -> Void = {}
    @ObservationIgnored var closeText: () -> Void = {}
    @ObservationIgnored var repaint: () -> Void = {}

    init(picture: Picture, size: CGSize) {
        self.picture = picture
        self.size = size
        scale = CGFloat(picture.width) / size.width
    }

    func pixels(_ rect: CGRect) -> CGRect {
        rect.applying(CGAffineTransform(scaleX: scale, y: scale))
    }

    func copySelectionOrImage() {
        if imageSelection.isEmpty { copyImage() }
        else { copyText() }
    }

    /// The selection on the screenshot and the text card are mutually exclusive.
    func copyText() {
        if !imageSelection.isEmpty {
            Clipboard.write(imageSelection)
        } else if case .shown(let text) = panel {
            Clipboard.write(selectedText.isEmpty ? text : selectedText)
        } else {
            return
        }
        copyCount += 1
        let current = copyCount
        justCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if copyCount == current { justCopied = false }
        }
    }

    /// A different source language has to be read again: the letters may have been misread.
    func choose(source: ReadableLanguage?) {
        chosenSource = source
        lines = nil
        if isTranslating { translate() } else { readText() }
    }

    func choose(target: ReadableLanguage) {
        chosenTarget = target
        translate()
    }

    func showTranslation(_ blocks: [TranslatedBlock]) {
        var lines: [RecognizedLine] = []
        translated = picture.copy { lines = blocks.flatMap(draw) }
        showsTranslation = translated != nil
        translatedText = showsTranslation ? ImageText(lines, scale: scale) : nil
    }

    func hideTranslation() {
        translated = nil
        translatedText = nil
        showsTranslation = false
    }

    func undo() {
        guard let last = annotations.popLast() else { return }
        undone.append(last)
        repaint()
    }

    func redo() {
        guard let next = undone.popLast() else { return }
        annotations.append(next)
        repaint()
    }

    /// The one place that builds the final look, so the preview and the copied picture always match.
    func compose(_ area: CGRect, extra: Annotation? = nil) -> CGImage? {
        let all = annotations + (extra.map { [$0] } ?? [])
        var shapes: [Shape] = []
        var points: [Float] = []
        for annotation in all where annotation.text == nil {
            var shape = annotation.shape
            shape.first_point = UInt32(points.count / 2)
            shape.point_count = UInt32(annotation.points.count / 2)
            shapes.append(shape)
            points += annotation.points
        }
        let area = picture.clip(area)
        guard let buffer = (translated ?? picture).paint(area, shapes: shapes, points: points) else { return nil }
        buffer.drawFlipped(from: area) {
            for annotation in all {
                guard let text = annotation.text else { continue }
                let shape = annotation.shape
                NSAttributedString(string: text, attributes: Session.textStyle(color: shape.color, size: CGFloat(shape.width)))
                    .draw(at: CGPoint(x: CGFloat(shape.x0), y: CGFloat(shape.y0)))
            }
        }
        return buffer.finish()
    }

    static func textStyle(color: UInt32, size: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: .semibold),
         .foregroundColor: NSColor(packed: color, space: CGColorSpace(name: CGColorSpace.sRGB)!)]
    }

    /// Replaces the original words on the picture with their translation and tells where the new
    /// lines are, so they can be selected like the original ones.
    private func draw(_ block: TranslatedBlock) -> [RecognizedLine] {
        let padding = block.lineHeight * 0.18
        let plate = block.box.insetBy(dx: -padding, dy: -padding)
        let background = picture.edgeColor(of: plate)
        let light = background.usingColorSpace(.sRGB).map { 0.299 * $0.redComponent + 0.587 * $0.greenComponent + 0.114 * $0.blueComponent } ?? 1
        background.setFill()
        NSBezierPath(roundedRect: plate, xRadius: padding, yRadius: padding).fill()

        // The same layout draws the letters and measures them, so the selection can't miss.
        let storage = NSTextStorage(string: block.text, attributes: [.foregroundColor: light > 0.55 ? NSColor.black : NSColor.white])
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: plate.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)

        var fontSize = block.lineHeight * 0.82
        var height: CGFloat = 0
        while true {
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize, weight: .medium), range: NSRange(location: 0, length: storage.length))
            layout.ensureLayout(for: container)
            height = layout.usedRect(for: container).height
            if height <= plate.height || fontSize < 9 { break }
            fontSize *= 0.93
        }
        let origin = CGPoint(x: block.box.minX, y: plate.midY - height / 2)
        layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: container), at: origin)
        return lines(of: block.text, in: layout, container).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }

    /// The lines as they were wrapped, each with the places of its words.
    private func lines(of text: String, in layout: NSLayoutManager, _ container: NSTextContainer) -> [RecognizedLine] {
        var lines: [RecognizedLine] = []
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, glyphs, _ in
            guard let wrapped = Range(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), in: text) else { return }
            let visible = text[wrapped].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !visible.isEmpty, let place = text.range(of: visible, range: wrapped) else { return }
            let start = NSRange(place, in: text).location

            func box(_ range: Range<String.Index>) -> CGRect {
                var characters = NSRange(range, in: visible)
                characters.location += start
                return layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: characters, actualCharacterRange: nil), in: container)
            }
            var line = RecognizedLine(text: visible, box: box(visible.startIndex..<visible.endIndex))
            line.wordBoxes = line.words.map(box)
            lines.append(line)
        }
        return lines
    }
}