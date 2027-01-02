import AppKit
import IOSurface

typealias Shape = kaplya_Shape
typealias Tile = kaplya_Tile
typealias TextLine = kaplya_TextLine

/// Pixels that can be drawn into and then shown without copying them: `CGContext.makeImage` would
/// double the memory, and a full Retina screen is about 30 MB.
final class PixelBuffer {
    let context: CGContext
    let bytes: UnsafeMutablePointer<UInt8>
    let byteCount: Int
    /// Memory shared with the graphics chip. A layer shows it as it is, while for an ordinary image
    /// macOS makes two more full copies and keeps them in a cache.
    let surface: IOSurface?
    #if TEST_BUILD
    nonisolated(unsafe) static var alive: [ObjectIdentifier: String] = [:]
    #endif

    init?(width: Int, height: Int, colorSpace: CGColorSpace, isShared: Bool = false) {
        guard width > 0, height > 0 else { return nil }
        var stride = width * 4
        if isShared {
            guard let shared = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]) else { return nil }
            if let space = colorSpace.copyPropertyList() { IOSurfaceSetValue(shared, kIOSurfaceColorSpace, space) }
            shared.lock(options: [], seed: nil)
            surface = shared
            stride = shared.bytesPerRow
            byteCount = stride * height
            bytes = shared.baseAddress.assumingMemoryBound(to: UInt8.self)
        } else {
            surface = nil
            byteCount = stride * height
            bytes = .allocate(capacity: byteCount)
            bytes.initialize(repeating: 0, count: byteCount)
        }
        let layout = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride, space: colorSpace, bitmapInfo: layout) else {
            if surface == nil { bytes.deallocate() }
            return nil
        }
        self.context = context
        #if TEST_BUILD
        PixelBuffer.alive[ObjectIdentifier(self)] = "\(width)x\(height)"
        #endif
    }

    deinit {
        #if TEST_BUILD
        PixelBuffer.alive[ObjectIdentifier(self)] = nil
        #endif
        if surface == nil { bytes.deallocate() }
    }

    /// Runs AppKit drawing in picture coordinates, when the buffer holds the part `area`.
    func drawFlipped(from area: CGRect, _ draw: () -> Void) {
        context.saveGState()
        context.translateBy(x: -area.minX, y: area.maxY)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    /// Hands shared memory over to the graphics chip. Nothing may be drawn after this.
    func finishShared() { surface?.unlock(options: [], seed: nil) }

    /// The image keeps this buffer alive. Nothing may be drawn after this.
    func finish() -> CGImage? {
        guard let provider = CGDataProvider(dataInfo: Unmanaged.passRetained(self).toOpaque(), data: bytes, size: byteCount, releaseData: { info, _, _ in
            Unmanaged<PixelBuffer>.fromOpaque(info!).release()
        }) else { return nil }
        return CGImage(width: context.width, height: context.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: context.bytesPerRow,
                       space: context.colorSpace!, bitmapInfo: context.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// The frozen screen: raw pixels for Blood and the same pixels as an image for the screen.
/// Nothing in it changes after `init`, so any thread may read it.
final class Picture: @unchecked Sendable {
    let width: Int
    let height: Int
    let stride: Int
    let colorSpace: CGColorSpace
    /// What a layer should show.
    var surface: IOSurface? { buffer.surface }
    private let buffer: PixelBuffer
    private var bytes: UnsafePointer<UInt8> { UnsafePointer(buffer.bytes) }
    private var byteCount: Int { buffer.byteCount }

    /// The same picture with something drawn on it, in picture pixels with y growing downwards.
    func copy(drawing draw: () -> Void) -> Picture? {
        guard let copy = PixelBuffer(width: width, height: height, colorSpace: colorSpace, isShared: true) else { return nil }
        copy.bytes.update(from: bytes, count: byteCount)
        copy.drawFlipped(from: CGRect(x: 0, y: 0, width: width, height: height), draw)
        return Picture(copy)
    }

    convenience init?(_ source: CGImage) {
        let space = source.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let buffer = PixelBuffer(width: source.width, height: source.height, colorSpace: space, isShared: true) else { return nil }
        buffer.context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        self.init(buffer)
    }

    private init(_ buffer: PixelBuffer) {
        buffer.finishShared()
        self.buffer = buffer
        width = buffer.context.width
        height = buffer.context.height
        stride = buffer.context.bytesPerRow
        colorSpace = buffer.context.colorSpace!
    }

    /// The rows of one part, tightly packed.
    func pixels(in area: CGRect) -> Data {
        let rowBytes = Int(area.width) * 4
        var data = Data(capacity: rowBytes * Int(area.height))
        for row in Int(area.minY)..<Int(area.maxY) { data.append(bytes + row * stride + Int(area.minX) * 4, count: rowBytes) }
        return data
    }

    /// Whole pixels inside the picture.
    func clip(_ area: CGRect) -> CGRect {
        area.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Asks Blood to paint a part of the picture with its annotations.
    func paint(_ area: CGRect, shapes: [Shape], points: [Float]) -> PixelBuffer? {
        guard !area.isEmpty, let output = PixelBuffer(width: Int(area.width), height: Int(area.height), colorSpace: colorSpace) else { return nil }
        let painted = kaplya_paint(
            bytes, byteCount, UInt32(width), UInt32(height), UInt32(stride),
            shapes, shapes.count, points, points.count,
            UInt32(area.minX), UInt32(area.minY), UInt32(area.width), UInt32(area.height),
            output.bytes, output.byteCount)
        return painted == 1 ? output : nil
    }

    func tiles(in area: CGRect, cell: Int, origin: CGPoint, seed: UInt32) -> [Tile] {
        let area = clip(area)
        guard !area.isEmpty else { return [] }
        let capacity = (Int(area.width) / cell + 2) * (Int(area.height) / cell + 2)
        var tiles = [Tile](repeating: Tile(), count: capacity)
        let count = kaplya_tiles(
            bytes, byteCount, UInt32(width), UInt32(height), UInt32(stride),
            UInt32(area.minX), UInt32(area.minY), UInt32(area.width), UInt32(area.height),
            UInt32(cell), Float(origin.x), Float(origin.y), seed, &tiles, capacity)
        return Array(tiles.prefix(Int(count)))
    }

    func edgeColor(of area: CGRect) -> NSColor {
        let area = clip(area)
        guard !area.isEmpty else { return .white }
        return NSColor(packed: kaplya_edge_color(
            bytes, byteCount, UInt32(width), UInt32(height), UInt32(stride),
            UInt32(area.minX), UInt32(area.minY), UInt32(area.width), UInt32(area.height)), space: colorSpace)
    }
}

extension NSColor {
    convenience init(packed: UInt32, space: CGColorSpace) {
        let parts = [24, 16, 8, 0].map { CGFloat(packed >> UInt32($0) & 255) / 255 }
        self.init(cgColor: CGColor(colorSpace: space, components: parts)!)!
    }
}

enum Core {
    /// The petals around a selection, relative to its top left corner, in points.
    static func frameTiles(around size: CGSize, cell: CGFloat) -> [Tile] {
        let capacity = (Int((size.width + size.height) / cell) * 2 + 8) * 3
        var tiles = [Tile](repeating: Tile(), count: capacity)
        let count = kaplya_frame_tiles(Float(size.width), Float(size.height), Float(cell), &tiles, capacity)
        return Array(tiles.prefix(Int(count)))
    }

    static func area(of shape: Shape, points: [Float]) -> CGRect {
        var edges = [Float](repeating: 0, count: 4)
        guard kaplya_shape_area([shape], 1, 0, points, points.count, &edges, 4) == 1 else { return .zero }
        return CGRect(x: CGFloat(edges[0]), y: CGFloat(edges[1]), width: CGFloat(edges[2] - edges[0]), height: CGFloat(edges[3] - edges[1]))
    }

    static func grab(_ frame: CGRect, at point: CGPoint) -> UInt32 {
        var frame = kaplya_Frame(frame)
        return kaplya_grab_at(&frame, Float(point.x), Float(point.y), 9)
    }

    static func drag(_ frame: CGRect, grab: UInt32, by delta: CGSize, screen: CGSize) -> CGRect {
        var frame = kaplya_Frame(frame)
        kaplya_drag_frame(&frame, grab, Float(delta.width), Float(delta.height), Float(screen.width), Float(screen.height))
        return CGRect(x: CGFloat(frame.x), y: CGFloat(frame.y), width: CGFloat(frame.width), height: CGFloat(frame.height))
    }

    /// Joins recognized lines. `flowing` glues wrapped lines back into sentences.
    static func join(_ lines: [RecognizedLine], flowing: Bool) -> String {
        let (records, bytes) = pack(lines)
        return join(records, bytes: bytes, flowing: flowing)
    }

    static func join(_ records: [TextLine], bytes: [UInt8], flowing: Bool) -> String {
        guard !records.isEmpty else { return "" }
        let length = records.reduce(0) { $0 + Int($1.length) + 2 }
        var output = [UInt8](repeating: 0, count: length)
        let written = kaplya_join_lines(records, records.count, bytes, bytes.count, flowing ? 1 : 0, &output, output.count)
        return String(decoding: output.prefix(Int(written)), as: UTF8.self)
    }

    /// Keep Swift's grapheme boundaries even for emoji and combining accents.
    static func words(in text: String) -> [kaplya_TextWord] {
        let scalars: [UInt32] = text.map { $0.isWhitespace ? 32 : $0.unicodeScalars.first!.value }
        var words = [kaplya_TextWord](repeating: kaplya_TextWord(), count: scalars.count)
        let written = kaplya_text_words(scalars, scalars.count, &words, words.count)
        return Array(words.prefix(Int(written)))
    }

    static func translationPlan(_ lines: [RecognizedLine], pair: LanguagePair) throws -> TranslationPlan {
        let (records, bytes) = pack(lines)
        var regions = [kaplya_TranslationRegion](repeating: .init(), count: records.count)
        var joined = [UInt8](repeating: 0, count: bytes.count + records.count * 2)
        let count = kaplya_translation_plan(records, records.count, bytes, bytes.count, pair.usesKazakhPack ? 1 : 0,
                                            &regions, regions.count, &joined, joined.count)
        guard count > 0 || lines.isEmpty else { throw TextToolError.translationFailed }
        regions.removeLast(regions.count - Int(count))
        return TranslationPlan(pair: pair, regions: regions, bytes: joined)
    }

    static func pack(_ lines: [RecognizedLine], scale: CGFloat = 1) -> ([TextLine], [UInt8]) {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(lines.reduce(0) { $0 + $1.text.utf8.count })
        let records = lines.map { line -> TextLine in
            let start = bytes.count
            bytes.append(contentsOf: line.text.utf8)
            return TextLine(x: Float(line.box.minX / scale), y: Float(line.box.minY / scale),
                            width: Float(line.box.width / scale), height: Float(line.box.height / scale),
                            start: UInt32(start), length: UInt32(bytes.count - start))
        }
        return (records, bytes)
    }
}

private extension kaplya_Frame {
    init(_ rect: CGRect) {
        self.init(x: Float(rect.minX), y: Float(rect.minY), width: Float(rect.width), height: Float(rect.height))
    }
}