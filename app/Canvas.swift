import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Lets clicks through wherever there is no glass.
private final class GlassHost: NSHostingView<GlassOverlay> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        return rootView.session.glassAreas.values.contains { $0.insetBy(dx: -4, dy: -4).contains(local) } ? super.hitTest(point) : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The frozen screen: selecting, drawing and the keyboard.
@MainActor
final class Canvas: NSView, NSTextFieldDelegate {
    let session: Session
    private let finish: (Outcome) -> Void

    enum Outcome {
        case cancelled
        case copied(CGImage)
        case save(CGImage)
    }

    private let dim = CAShapeLayer()
    private let effects = CALayer()
    private let trail: Trail
    private let petalFrame: PetalFrame
    private var arrival: Dissolve?
    private var cover: Dissolve?
    private let committed = CALayer()
    private let live = CALayer()
    private let highlight = CAShapeLayer()
    private var textDrag: (anchor: ImageText.Hit, clicks: Int)?

    private var dragStart = CGPoint.zero
    private var frameAtStart = CGRect.zero
    private var grab: UInt32 = 0
    private var mayReselect = false
    private var draft: Annotation?
    private var textField: NSTextField?
    private var textTask: Task<Void, Never>?
    private var reading: (area: CGRect, language: ReadableLanguage?, task: Task<[RecognizedLine], Error>)?
    private var hasLeft = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(session: Session, finish: @escaping (Outcome) -> Void) {
        self.session = session
        self.finish = finish
        trail = Trail(session: session)
        petalFrame = PetalFrame(accents: session.accents)
        super.init(frame: CGRect(origin: .zero, size: session.size))
        wantsLayer = true
        layer!.contents = session.picture.surface
        layer!.contentsGravity = .resize

        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.black.withAlphaComponent(0.3).cgColor
        dim.isHidden = true
        highlight.fillColor = NSColor.selectedTextBackgroundColor.withAlphaComponent(0.52).cgColor
        highlight.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.5).cgColor
        highlight.lineWidth = 0.6
        for part in [committed, live, highlight, dim, effects, petalFrame.layer] {
            part.frame = bounds
            part.actions = ["contents": NSNull(), "path": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
            layer!.addSublayer(part)
        }
        layer!.insertSublayer(trail.layer, above: effects)

        let glass = GlassHost(rootView: GlassOverlay(session: session))
        glass.frame = bounds
        glass.sizingOptions = []
        addSubview(glass)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))

        session.clearImageSelection = { [weak self] in self?.clearImageSelection() }
        session.copyImage = { [weak self] in self?.export { .copied($0) } }
        session.save = { [weak self] in self?.export { .save($0) } }
        session.close = { [weak self] in self?.leave(.cancelled) }
        session.readText = { [weak self] in self?.startReading() }
        session.translate = { [weak self] in self?.startTranslation() }
        session.toggleTranslation = { [weak self] in
            // The second press brings the original back. Never capture `session` in its own
            // closures: it would keep itself and the whole picture in memory forever.
            guard let self else { return }
            if self.session.showsTranslation { forgetText() } else { startTranslation() }
        }
        session.closeText = { [weak self] in self?.closeCard() }
        session.repaint = { [weak self] in self?.repaint() }
        updateFrame()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The screen falls apart into its own pixels and comes back from top to bottom. It stays as
    /// bright as it was, and nobody has to wait for the end.
    func arrive() {
        guard !Dither.isCalm else { return }
        let grid = session.grid(over: bounds, dot: 6)
        let wave = Dissolve(grid, band: Double(grid.rows) * 0.3, hill: Double(grid.rows) * 0.1, grown: 1, seed: .random(in: 1...900))
        effects.addSublayer(wave.layer)
        arrival = wave
        wave.melt(in: 0.4) { [weak self] in self?.endArrival() }
    }

    private func endArrival() {
        arrival?.layer.removeFromSuperlayer()
        arrival = nil
    }

    /// Only a frame needs darkness around it.
    private func showDim() {
        guard dim.isHidden else { return }
        dim.isHidden = false
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        dim.add(fade, forKey: "appear")
    }

    // MARK: Mouse

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
    }

    private func updateCursor(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        if session.glassAreas.values.contains(where: { $0.contains(point) }) {
            if NSCursor.current == .crosshair { NSCursor.arrow.set() }
            return
        }
        guard session.phase == .ready, session.tool == nil else { return NSCursor.crosshair.set() }
        if textRow(at: point, flags: flags) != nil { NSCursor.iBeam.set() }
        else { NSCursor.arrow.set() }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if session.phase == .ready { updateCursor(at: point, flags: event.modifierFlags) }
        else if session.phase == .aiming, !Dither.isCalm { trail.follow(point) }
    }

    override func mouseDown(with event: NSEvent) {
        commitText()
        clearImageSelection()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        dragStart = point
        frameAtStart = session.frame
        guard session.phase == .ready else { return beginSelection() }
        if let tool = session.tool {
            guard session.frame.contains(point) else { return }
            if tool == .text { beginText(at: point) } else { beginDraft(tool, at: point) }
            return
        }
        if let row = textRow(at: point, flags: event.modifierFlags), let text = session.imageText,
           let anchor = text.hit(row: row, x: point.x, clicks: event.clickCount) {
            if session.panel != .hidden { closeCard() }
            textDrag = (anchor, event.clickCount)
            if event.clickCount >= 2 { showSelection(text.select(from: anchor, to: anchor)) }
            return
        }
        grab = Core.grab(session.frame, at: point)
        // A click outside changes nothing. Only a real drag starts a new frame.
        mayReselect = grab == 0
        if grab == 9, event.clickCount == 2 { session.copyImage() }
    }

    private func beginSelection() {
        endArrival()
        trail.hide()
        showDim()
        forgetSelectionText()
        session.annotations = []
        session.undone = []
        session.phase = .selecting
        session.frame = CGRect(origin: dragStart, size: .zero)
        repaint()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let textDrag {
            guard let text = session.imageText, let row = text.row(at: point, dragging: true),
                  let end = text.hit(row: row, x: point.x, clicks: textDrag.clicks) else { return }
            showSelection(text.select(from: textDrag.anchor, to: end))
            return
        }
        if mayReselect, abs(point.x - dragStart.x) > 8, abs(point.y - dragStart.y) > 8 {
            mayReselect = false
            beginSelection()
        }
        if session.phase == .selecting {
            session.frame = CGRect(x: min(point.x, dragStart.x), y: min(point.y, dragStart.y), width: abs(point.x - dragStart.x), height: abs(point.y - dragStart.y))
                .intersection(bounds)
            updateFrame()
        } else if draft != nil {
            extendDraft(to: point, isConstrained: event.modifierFlags.contains(.shift))
        } else if session.phase == .ready, session.tool == nil, grab != 0 {
            let delta = CGSize(width: point.x - dragStart.x, height: point.y - dragStart.y)
            guard delta != .zero else { return }
            if session.panel != .hidden || session.lines != nil { forgetSelectionText() }
            session.frame = Core.drag(frameAtStart, grab: grab, by: delta, screen: session.size)
            updateFrame()
        }
    }

    override func mouseUp(with event: NSEvent) {
        // A double click copies and leaves on its second press. Its release must not start another
        // read: the reader has already been stopped, and nobody would stop the new one.
        guard !hasLeft else { return }
        mayReselect = false
        if textDrag != nil {
            textDrag = nil
            return
        }
        if session.phase == .selecting {
            // A click or a tiny frame means the person changed their mind.
            guard session.frame.width >= 10, session.frame.height >= 10 else { return leave(.cancelled) }
            session.phase = .ready
            updateFrame()
            repaint()
            readAhead()
        } else if let finished = draft {
            draft = nil
            session.annotations.append(finished)
            session.undone = []
            repaint()
            live.contents = nil
        } else if grab != 0 {
            grab = 0
            repaint()
            readAhead()
        }
    }

    private func updateFrame() {
        let path = CGMutablePath()
        path.addRect(bounds)
        if session.phase != .aiming { path.addRect(session.frame) }
        dim.path = path
        if session.phase == .aiming { petalFrame.hide() } else { petalFrame.follow(session.frame) }
    }

    // MARK: Select recognized or translated text on the picture

    private func textRow(at point: CGPoint, flags: NSEvent.ModifierFlags) -> Int? {
        // Leave the actual frame edge to resizing. Option always grabs the frame.
        guard !flags.contains(.option), session.frame.insetBy(dx: 3, dy: 3).contains(point),
              let text = session.imageText else { return nil }
        switch session.panel {
        case .hidden, .shown: return text.row(at: point)
        default: return nil
        }
    }

    private func showSelection(_ selection: ImageText.Selection?) {
        session.imageSelection = selection?.text ?? ""
        guard let selection else {
            highlight.path = nil
            return
        }
        let path = CGMutablePath()
        for box in selection.boxes {
            let rect = box.insetBy(dx: -0.5, dy: -1).intersection(session.frame)
            if !rect.isEmpty { path.addRoundedRect(in: rect, cornerWidth: 2, cornerHeight: 2) }
        }
        highlight.path = path
    }

    private func clearImageSelection() {
        textDrag = nil
        if !session.imageSelection.isEmpty { showSelection(nil) }
    }

    private func selectAllText() {
        guard session.phase == .ready, session.tool == nil, session.panel == .hidden,
              let text = session.imageText else { return }
        showSelection(text.all())
    }

    // MARK: Drawing

    private func beginDraft(_ tool: Tool, at point: CGPoint) {
        let scale = session.scale
        var width = session.thickness * scale
        var color = session.color
        if tool == .marker {
            width *= 4
            color = color & 0xFFFFFF00 | 0x66
        }
        let x = Float(point.x * scale), y = Float(point.y * scale)
        draft = Annotation(shape: Shape(kind: tool.rawValue, color: color, width: Float(width), x0: x, y0: y, x1: x, y1: y, first_point: 0, point_count: 0))
        if tool == .pen || tool == .marker { draft!.points = [x, y] }
    }

    private func extendDraft(to point: CGPoint, isConstrained: Bool) {
        guard var current = draft else { return }
        var x = Float(point.x * session.scale), y = Float(point.y * session.scale)
        if !current.points.isEmpty {
            let lastX = current.points[current.points.count - 2], lastY = current.points[current.points.count - 1]
            guard hypotf(x - lastX, y - lastY) >= 3 else { return }
            current.points += [x, y]
        } else if isConstrained {
            // Shift: straight lines, squares and circles.
            let dx = x - current.shape.x0, dy = y - current.shape.y0
            if current.shape.kind == Tool.arrow.rawValue {
                if abs(dx) > abs(dy) { y = current.shape.y0 } else { x = current.shape.x0 }
            } else {
                let side = max(abs(dx), abs(dy))
                x = current.shape.x0 + (dx < 0 ? -side : side)
                y = current.shape.y0 + (dy < 0 ? -side : side)
            }
        }
        current.shape.x1 = x
        current.shape.y1 = y
        draft = current
        paintDraft(current)
    }

    /// Only repaints the pixels around the unfinished shape.
    private func paintDraft(_ annotation: Annotation) {
        var shape = annotation.shape
        shape.point_count = UInt32(annotation.points.count / 2)
        let selection = session.picture.clip(session.pixels(session.frame))
        let area = Core.area(of: shape, points: annotation.points).intersection(selection)
        guard !area.isEmpty else { return live.contents = nil }
        withoutAnimation {
            live.contents = session.compose(area, extra: annotation)
            live.frame = area.applying(CGAffineTransform(scaleX: 1 / session.scale, y: 1 / session.scale))
        }
    }

    private func repaint() {
        let isUntouched = session.annotations.isEmpty && !session.showsTranslation
        let area = session.picture.clip(session.pixels(session.frame))
        withoutAnimation {
            committed.contents = isUntouched || area.isEmpty ? nil : session.compose(area)
            committed.frame = area.applying(CGAffineTransform(scaleX: 1 / session.scale, y: 1 / session.scale))
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    // MARK: Typed text

    private func beginText(at point: CGPoint) {
        let size = 12 + session.thickness * 3
        let field = NSTextField(frame: CGRect(x: point.x - 2, y: point.y - size * 0.6, width: max(session.frame.maxX - point.x, 80), height: size * 1.4))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: size, weight: .semibold)
        field.textColor = NSColor(packed: session.color, space: CGColorSpace(name: CGColorSpace.sRGB)!)
        field.delegate = self
        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(cancelOperation(_:)) {
            session.close()
            return true
        }
        guard selector == #selector(insertNewline(_:)) else { return false }
        commitText()
        window?.makeFirstResponder(self)
        return true
    }

    private func commitText() {
        guard let field = textField else { return }
        textField = nil
        let text = field.stringValue
        let origin = field.frame.origin
        let size = field.font!.pointSize
        field.removeFromSuperview()
        guard !text.isEmpty else { return }
        let scale = session.scale
        let shape = Shape(kind: Tool.text.rawValue, color: session.color, width: Float(size * scale), x0: Float((origin.x + 2) * scale), y0: Float(origin.y * scale), x1: 0, y1: 0, first_point: 0, point_count: 0)
        session.annotations.append(Annotation(shape: shape, text: text))
        session.undone = []
        repaint()
    }

    // MARK: Recognizing and translating

    private func forgetText() {
        clearImageSelection()
        textTask?.cancel()
        textTask = nil
        uncover(in: 0.2)
        session.panel = .hidden
        session.justCopied = false
        session.selectedText = ""
        session.picking = nil
        // The keyboard may still belong to the text on the card.
        window?.makeFirstResponder(self)
        guard session.showsTranslation else { return }
        session.hideTranslation()
        repaint()
    }

    /// Only puts the card away. A finished translation stays on the picture, ready to be drawn on.
    private func closeCard() {
        guard session.showsTranslation else { return forgetText() }
        session.panel = .hidden
        session.selectedText = ""
        session.picking = nil
        window?.makeFirstResponder(self)
    }

    /// The selection changed: whatever was read belongs to the old one.
    private func forgetSelectionText() {
        forgetText()
        session.lines = nil
        session.chosenSource = nil
        session.detected = nil
    }

    private func readLines(in area: CGRect) async throws -> [RecognizedLine] {
        if let known = session.lines { return known }
        let language = session.chosenSource
        let task: Task<[RecognizedLine], Error>
        if let current = reading, current.area == area, current.language == language {
            task = current.task
        } else {
            reading?.task.cancel()
            task = Task { [session] in try await TextTools.recognize(session.picture, in: session.pixels(area), language: language) }
            reading = (area, language, task)
        }
        let lines: [RecognizedLine]
        do {
            lines = try await task.value
        } catch {
            reading = nil // the next try starts afresh
            throw error
        }
        try Task.checkCancellation()
        // The frame may have moved on while we were reading.
        guard session.frame == area, session.chosenSource == language else { throw CancellationError() }
        reading = nil // Only share in-flight work. A new language pack can change the next read.
        if session.lines == nil { session.lines = lines }
        session.detected = TextTools.detectLanguage(of: Core.join(lines, flowing: true))
        if let window, window.isKeyWindow {
            updateCursor(at: convert(window.mouseLocationOutsideOfEventStream, from: nil), flags: NSEvent.modifierFlags)
        }
        return lines
    }

    /// Reads the text as soon as the frame is set, so the card can open without waiting.
    private func readAhead() {
        let area = session.frame
        guard !hasLeft, session.lines == nil else { return }
        Task { [weak self] in _ = try? await self?.readLines(in: area) }
    }

    private func startReading() {
        forgetText()
        session.isTranslating = false
        let area = session.frame
        if let ready = session.lines, !ready.isEmpty { return showText(ready) }
        session.panel = .working("Читаю…")
        textTask = Task { [weak self, session] in
            do {
                guard let lines = try await self?.readLines(in: area), let self, !Task.isCancelled else { return }
                guard !lines.isEmpty else { return session.panel = .failed("Тут нет текста") }
                showText(lines)
            } catch {
                self?.fail(error)
            }
        }
    }

    private func showText(_ lines: [RecognizedLine]) {
        session.panel = .shown(Core.join(lines, flowing: false))
    }

    private func startTranslation() {
        forgetText()
        session.isTranslating = true
        let area = session.frame
        session.panel = .working("Перевожу…")
        textTask = Task { [weak self, session] in
            do {
                guard let lines = try await self?.readLines(in: area), let self, !Task.isCancelled else { return }
                guard !lines.isEmpty else { return session.panel = .failed("Тут нет текста") }
                guard let source = session.chosenSource?.language ?? session.detected else { throw TextToolError.unknownLanguage }
                let pair = TextTools.pair(from: source, to: session.chosenTarget?.language)
                let blocks: [TranslatedBlock]
                if let cached = session.lastTranslation, cached.pair == pair {
                    blocks = cached.blocks
                } else {
                    let plan = try Core.translationPlan(lines, pair: pair)
                    let inverse = CGAffineTransform(scaleX: 1 / session.scale, y: 1 / session.scale)
                    let covers = plan.regions.map {
                        $0.box.applying(inverse).insetBy(dx: -9, dy: -9).intersection(area) // the crumbling edge must not uncover letters
                    }
                    cover(covers, in: area)
                    blocks = try await TextTools.translate(plan)
                    await cover?.close()
                    try Task.checkCancellation()
                    session.lastTranslation = (pair, blocks)
                }
                session.showTranslation(blocks)
                repaint()
                uncover(in: 0.35)
                session.panel = .shown(blocks.map(\.text).joined(separator: "\n"))
            } catch {
                self?.fail(error)
            }
        }
    }

    /// Hides the words under running colours of the screen while the translation is on its way.
    private func cover(_ places: [CGRect], in area: CGRect) {
        guard !Dither.isCalm, !places.isEmpty else { return }
        let grid = session.grid(over: area, paint: .bright)
        let length = Double(grid.rows)
        let wave = Dissolve(grid, band: min(length * 0.35, 30), hill: min(length * 0.12, 9), places: places)
        effects.addSublayer(wave.layer)
        cover = wave
        wave.isFlowing = true
        wave.grow(in: 0.18)
    }

    private func uncover(in duration: Double) {
        guard let wave = cover else { return }
        cover = nil
        // The wave keeps itself alive until its last dot is gone.
        wave.melt(in: duration) { wave.layer.removeFromSuperlayer() }
    }

    private func fail(_ error: Error) {
        guard !(error is CancellationError), !Task.isCancelled else { return }
        uncover(in: 0.25)
        if case TextToolError.needsDownload(let pair) = error {
            // The system's download window has to appear above ours.
            if !pair.usesKazakhPack { window?.level = .normal }
            session.panel = .needsDownload(pair)
        } else {
            session.panel = .failed(error.localizedDescription)
        }
    }

    // MARK: Leaving

    private func export(_ outcome: (CGImage) -> Outcome) {
        commitText()
        guard session.phase == .ready, let image = session.compose(session.pixels(session.frame)) else { return }
        leave(outcome(image))
    }

    private func leave(_ outcome: Outcome) {
        guard !hasLeft else { return }
        hasLeft = true
        textTask?.cancel()
        reading?.task.cancel()
        finish(outcome)
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let text = window?.firstResponder as? NSTextView { return edit(text, with: event) || super.performKeyEquivalent(with: event) }
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        return handleKey(event) || super.performKeyEquivalent(with: event)
    }

    /// An app without a menu bar has to deliver the usual editing shortcuts itself.
    private func edit(_ text: NSTextView, with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }
        switch event.keyCode {
        case 0: text.selectAll(nil) // ⌘A
        case 7: text.cut(nil) // ⌘X
        case 8: if text is CardTextView { session.copyText() } else { text.copy(nil) } // ⌘C
        case 9: text.paste(nil) // ⌘V
        default: return false
        }
        return true
    }

    /// Key codes instead of letters, so shortcuts work in the Russian layout too.
    private func handleKey(_ event: NSEvent) -> Bool {
        let isCommand = event.modifierFlags.contains(.command)
        switch (event.keyCode, isCommand) {
        case (53, _): session.close() // Esc always leaves at once
        case (0, true): selectAllText()
        case (8, true):
            // Never replace the clipboard with a screenshot while the text panel is loading.
            if session.panel == .hidden { session.copySelectionOrImage() }
            else { session.copyText() }
        case (36, _), (76, _): session.copyImage() // Return, Enter
        case (1, true): session.save() // ⌘S
        case (6, true): if event.modifierFlags.contains(.shift) { session.redo() } else { session.undo() } // ⌘Z
        default: return false
        }
        return true
    }
}