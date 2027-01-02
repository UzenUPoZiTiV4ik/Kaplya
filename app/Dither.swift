import AppKit
import QuartzCore

/// Dots and timing shared by every animation.
@MainActor
enum Dither {
    /// The side of the smallest dot in points.
    nonisolated static let dot: CGFloat = 3
    static var isCalm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// What the dots look like. The numbers are the same in `dither.blood`.
enum Paint: UInt32 {
    /// Pixels of the screen itself.
    case screen
    /// A gradient in the most noticeable colours of the screen.
    case bright
    /// The same gradient, dark enough for white letters.
    case deep
}

/// A piece of a picture cut into dots.
struct DotGrid {
    let picture: Picture
    let area: CGRect // picture pixels
    let frame: CGRect // points
    let columns: Int
    let rows: Int
    /// The most noticeable colours of the screen.
    let accents: [UInt32]
    var paint = Paint.screen
    var count: Int { columns * rows }
}

extension Session {
    func grid(over area: CGRect, dot: CGFloat = Dither.dot, paint: Paint = .screen) -> DotGrid {
        picture.grid(over: area, scale: scale, dot: dot, accents: accents, paint: paint)
    }
}

extension Picture {
    /// Whole dots that cover `area`, which is measured in points. `scale` is pixels in one point.
    func grid(over area: CGRect, scale: CGFloat, dot: CGFloat, accents: [UInt32], paint: Paint = .screen) -> DotGrid {
        let columns = Int(ceil(area.width / dot)), rows = Int(ceil(area.height / dot))
        let frame = CGRect(x: area.minX, y: area.minY, width: CGFloat(columns) * dot, height: CGFloat(rows) * dot)
        let pixels = frame.applying(CGAffineTransform(scaleX: scale, y: scale))
        return DotGrid(picture: self, area: pixels, frame: frame, columns: columns, rows: rows, accents: accents, paint: paint)
    }

    /// The two most noticeable colours of this screen.
    func findAccents() -> [UInt32] {
        var accents = [UInt32](repeating: 0, count: 2)
        let isFound = withPixels { bytes, count in
            kaplya_accents(bytes, count, UInt32(width), UInt32(height), UInt32(stride), &accents, accents.count) == 1
        }
        return isFound ? accents : [0xFFFFFFFF, 0x808080FF]
    }
}

extension CGImage {
    static func dots(_ dots: [UInt32], columns: Int, rows: Int, colorSpace: CGColorSpace) -> CGImage? {
        let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(data: dots.withUnsafeBytes { Data($0) } as CFData) else { return nil }
        return CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: colorSpace,
                       bitmapInfo: layout, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

extension CALayer {
    /// Shows a tiny image enlarged, with hard edges between the dots.
    static func dots() -> CALayer {
        let layer = CALayer()
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        return layer
    }
}

/// Calls back before every screen refresh until told to stop, so a still screen costs nothing.
@MainActor
final class Ticker: NSObject {
    private var link: CADisplayLink?
    private var onTick: (CFTimeInterval) -> Bool = { _ in false }

    /// `onTick` returns false when there is nothing left to animate. Never capture the owner strongly in it.
    func start(_ onTick: @escaping (CFTimeInterval) -> Bool) {
        self.onTick = onTick
        guard link == nil else { return }
        // Without a screen nothing would ever call back, so jump to the end right away.
        guard let screen = NSScreen.main else {
            _ = onTick(CACurrentMediaTime() + 3600)
            return
        }
        let link = screen.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate() // the link holds on to its target until now
        link = nil
        onTick = { _ in false }
    }

    @objc private func tick(_ link: CADisplayLink) {
        if !onTick(CACurrentMediaTime()) { stop() }
    }
}

/// A value on its way from one number to another. It sets off at once and slows down at the end.
struct Glide {
    private(set) var target: Double
    private var origin: Double
    private var start: CFTimeInterval = 0
    private var duration: Double = 0

    init(_ value: Double) {
        origin = value
        target = value
    }

    func value(at now: CFTimeInterval) -> Double {
        guard duration > 0 else { return target }
        let t = min(max((now - start) / duration, 0), 1)
        return origin + (target - origin) * (1 - pow(1 - t, 1.4))
    }

    func isMoving(at now: CFTimeInterval) -> Bool { now < start + duration }
    func remaining(at now: CFTimeInterval) -> Double { max(start + duration - now, 0) }

    mutating func move(to target: Double, in duration: Double, delay: Double = 0) {
        let now = CACurrentMediaTime()
        origin = value(at: now)
        self.target = target
        self.duration = duration
        start = now + delay
    }
}

/// One wave of dots over one place. Blood picks the dots and their colours, the layer only shows them.
@MainActor
final class Dissolve {
    let layer = CALayer.dots()
    private let grid: DotGrid
    private var wave: kaplya_Wave
    private var grown: Glide
    private var melted = Glide(0)
    private var lastDraw: CFTimeInterval = 0
    private var colors: [UInt32] // what the dots that were already visible look like
    private var dots: [UInt32]
    private let ticker = Ticker()
    private var onEnd: () -> Void = {}

    /// Painted colours run like water while this is on.
    var isFlowing = false {
        didSet { if isFlowing, !oldValue { play() } }
    }

    /// `places` are measured in points, like the frame of the grid. Without them the wave covers everything.
    init(_ grid: DotGrid, band: Double, hill: Double, grown: Double = 0, seed: UInt32 = 5, places: [CGRect]? = nil) {
        self.grid = grid
        self.grown = Glide(grown)
        wave = kaplya_Wave(grow: 0, melt: 0, band: Float(band), hill: Float(hill), seed: seed, paint: grid.paint.rawValue, flow: 0)
        colors = [UInt32](repeating: 0, count: grid.count)
        dots = colors
        layer.frame = grid.frame
        if let places {
            let toCells = CGAffineTransform(scaleX: CGFloat(grid.columns) / grid.frame.width, y: CGFloat(grid.rows) / grid.frame.height)
                .translatedBy(x: -grid.frame.minX, y: -grid.frame.minY)
            let cells = places.map { kaplya_Frame($0.applying(toCells)) }
            _ = kaplya_keep_places(cells, cells.count, UInt32(grid.columns), UInt32(grid.rows), &colors, colors.count)
        }
        draw(at: CACurrentMediaTime())
    }

    /// Lets the dots arrive.
    func grow(to target: Double = 1, in duration: Double, then onEnd: @escaping () -> Void = {}) {
        grown.move(to: target, in: duration)
        run(then: onEnd)
    }

    /// Lets the dots go and shows what is under them now.
    func melt(in duration: Double, delay: Double = 0, then onEnd: @escaping () -> Void = {}) {
        melted.move(to: 1, in: duration, delay: delay)
        run(then: onEnd)
    }

    /// Hurries up, so nobody sees the picture change under half-closed dots.
    func close() async {
        let left = min(grown.remaining(at: CACurrentMediaTime()), 0.08)
        guard left > 0 else { return }
        grow(in: left)
        try? await Task.sleep(for: .seconds(left))
    }

    private func run(then onEnd: @escaping () -> Void) {
        self.onEnd = onEnd
        play()
    }

    private func play() {
        ticker.start { [weak self] now in
            guard let self else { return false }
            let isMoving = grown.isMoving(at: now) || melted.isMoving(at: now)
            // The water looks right at half of the frames and costs half of the work.
            if isMoving || !isFlowing || now - lastDraw > 1.0 / 32 { draw(at: now) }
            if isMoving { return true }
            let finish = self.onEnd
            self.onEnd = {}
            finish()
            return isFlowing && melted.target < 1
        }
    }

    private func draw(at now: CFTimeInterval) {
        wave.grow = Float(grown.value(at: now))
        wave.melt = Float(melted.value(at: now))
        if isFlowing { wave.flow += Float(min(now - lastDraw, 0.05)) * 2.2 }
        lastDraw = now
        let picture = grid.picture
        var view = kaplya_Frame(grid.area)
        let isDrawn = picture.withPixels { bytes, count in
            kaplya_scatter(bytes, count, UInt32(picture.width), UInt32(picture.height), UInt32(picture.stride), &view, UInt32(grid.columns), UInt32(grid.rows),
                           grid.accents, grid.accents.count, &wave, &colors, colors.count, &dots, dots.count) == 1
        }
        guard isDrawn else { return }
        layer.contents = CGImage.dots(dots, columns: grid.columns, rows: grid.rows, colorSpace: picture.colorSpace)
    }
}

/// Squares in the colours of the screen light up under the pointer and fade by themselves. The
/// whole trail is one tiny image, no matter how many squares are alight.
@MainActor
final class Trail {
    let layer = CALayer.dots()
    private let grid: DotGrid
    private var heat: [Float]
    private var dots: [UInt32]
    private var last: CGPoint?
    private var lastTick: CFTimeInterval = 0
    private let ticker = Ticker()

    private static let side: CGFloat = 22
    private static let lifetime = 0.5

    init(session: Session) {
        grid = session.grid(over: CGRect(origin: .zero, size: session.size), dot: Trail.side)
        heat = [Float](repeating: 0, count: grid.count)
        dots = [UInt32](repeating: 0, count: grid.count)
        layer.frame = grid.frame
    }

    func follow(_ point: CGPoint) {
        let to = CGPoint(x: point.x / Trail.side, y: point.y / Trail.side)
        let from = last ?? to
        last = to
        _ = kaplya_warm_trail(UInt32(grid.columns), UInt32(grid.rows), Float(from.x), Float(from.y), Float(to.x), Float(to.y), &heat, heat.count)
        lastTick = max(lastTick, CACurrentMediaTime() - 1.0 / 60) // after a pause the clock starts afresh
        ticker.start { [weak self] now in self?.cool(at: now) ?? false }
    }

    func hide() {
        ticker.stop()
        last = nil
        layer.isHidden = true
    }

    private func cool(at now: CFTimeInterval) -> Bool {
        let cooling = Float((now - lastTick) / Trail.lifetime)
        lastTick = now
        let picture = grid.picture
        var view = kaplya_Frame(grid.area)
        let isAlive = picture.withPixels { bytes, count in
            kaplya_trail(bytes, count, UInt32(picture.width), UInt32(picture.height), UInt32(picture.stride), &view, UInt32(grid.columns), UInt32(grid.rows),
                         grid.accents, grid.accents.count, cooling, &heat, heat.count, &dots, dots.count) == 1
        }
        layer.contents = isAlive ? CGImage.dots(dots, columns: grid.columns, rows: grid.rows, colorSpace: picture.colorSpace) : nil
        return isAlive
    }
}