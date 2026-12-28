import AppKit

/// Adapter between Vision/Core Text and the selection engine in core/image_text.blood.
/// Cache measurements only for rows that the user touches.
final class ImageText {
    typealias Hit = kaplya_TextHit

    struct Selection {
        let text: String
        let boxes: [CGRect]
    }

    private struct Layout {
        let words: [kaplya_TextWord]
        let carets: [kaplya_TextCaret]
    }

    private let lines: [RecognizedLine]
    private let scale: CGFloat
    private let rows: [TextLine]
    private let bytes: [UInt8]
    private var layouts: [Int: Layout] = [:]

    init(_ lines: [RecognizedLine], scale: CGFloat) {
        self.lines = lines
        self.scale = scale
        (rows, bytes) = Core.pack(lines, scale: scale)
    }

    func row(at point: CGPoint, dragging: Bool = false) -> Int? {
        let number = kaplya_text_row(rows, rows.count, Float(point.x), Float(point.y), dragging ? 1 : 0)
        return number == 0 ? nil : Int(number - 1)
    }

    func hit(row index: Int, x: CGFloat, clicks: Int) -> Hit? {
        guard rows.indices.contains(index) else { return nil }
        if layouts[index] == nil { layouts[index] = measure(index) }
        guard let layout = layouts[index] else { return nil }
        var hit = Hit()
        let success = kaplya_text_hit(UInt32(index), Float(x), UInt32(clamping: clicks),
                                      layout.words, layout.words.count, layout.carets, layout.carets.count, &hit)
        return success == 1 ? hit : nil
    }

    func select(from anchor: Hit, to end: Hit) -> Selection? {
        var start = anchor
        var focus = end
        var selected = [TextLine](repeating: TextLine(), count: rows.count)
        let count = kaplya_text_selection(rows, rows.count, &start, &focus, &selected, selected.count)
        guard count > 0 else { return nil }
        selected.removeLast(selected.count - Int(count))
        return selection(selected)
    }

    func all() -> Selection? { selection(rows) }

    private func selection(_ parts: [TextLine]) -> Selection? {
        let text = Core.join(parts, bytes: bytes, flowing: false).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let boxes = parts.map { CGRect(x: CGFloat($0.x), y: CGFloat($0.y), width: CGFloat($0.width), height: CGFloat($0.height)) }
        return Selection(text: text, boxes: boxes)
    }

    private func measure(_ index: Int) -> Layout? {
        let source = lines[index]
        var words = Core.words(in: source.text)
        if words.count == source.wordBoxes.count {
            for i in words.indices {
                words[i].x = Float(source.wordBoxes[i].minX / scale)
                words[i].width = Float(source.wordBoxes[i].width / scale)
            }
        }

        // Core Text uses UTF-16 indices. Blood slices the original UTF-8 bytes.
        let text = source.text
        let styled = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 16)])
        let layout = CTLineCreateWithAttributedString(styled)
        let indices = Array(text.indices) + [text.endIndex]
        var carets = indices.map { position in
            let x = CTLineGetOffsetForStringIndex(layout, position.utf16Offset(in: text), nil)
            let byte = text.utf8.distance(from: text.startIndex, to: position)
            return kaplya_TextCaret(offset: UInt32(byte), advance: Float(x), x: 0)
        }
        var row = rows[index]
        guard kaplya_text_layout(&row, words, words.count, &carets, carets.count) == 1 else { return nil }
        return Layout(words: words, carets: carets)
    }
}
