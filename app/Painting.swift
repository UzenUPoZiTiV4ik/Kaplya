import AppKit
import SwiftUI

/// Fresh glass is made of the screen under it: its dots cover the glass and run off it downwards.
struct Veil: NSViewRepresentable {
    let session: Session
    let area: CGRect // points on the screen
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: CGRect(origin: .zero, size: area.size))
        view.wantsLayer = true
        guard !Dither.isCalm, let layer = view.layer else { return view }
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        let grid = session.grid(over: area)
        let veil = Dissolve(grid, band: Double(grid.rows) * 0.7, hill: Double(grid.rows) * 0.25, grown: 1)
        veil.layer.frame.origin = .zero
        layer.isGeometryFlipped = true
        layer.addSublayer(veil.layer)
        context.coordinator.veil = veil
        veil.melt(in: 0.2) { [weak coordinator = context.coordinator] in
            coordinator?.veil?.layer.removeFromSuperlayer()
            coordinator?.veil = nil
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator { var veil: Dissolve? }
}

/// Big letters made of dots. They twinkle while there is something to wait for and then turn solid.
struct PaintedTitle: Equatable {
    enum Fill: Equatable { case waiting, part(Double), done }
    var text: String
    var fill: Fill
}

/// A strip of pixel art in the colours of the screen, with letters or without. Its lower edge
/// scatters over the glass below.
struct Painting: NSViewRepresentable {
    let title: PaintedTitle?
    let size: CGSize
    var fontSize: CGFloat = 34
    /// Asked only once, when the strip appears.
    let source: @MainActor () -> DotGrid?

    @MainActor static func strip(of picture: Picture, accents: [UInt32], size: CGSize) -> DotGrid {
        picture.grid(over: CGRect(origin: .zero, size: size), scale: 1, dot: Dither.dot, accents: accents, paint: .deep)
    }

    func makeNSView(context: Context) -> PaintingView {
        let view = PaintingView(source(), size: size, fontSize: fontSize)
        view.show(title)
        return view
    }

    func updateNSView(_ view: PaintingView, context: Context) { view.show(title) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PaintingView, context: Context) -> CGSize? { size }
}

final class PaintingView: NSView {
    private let picture: Dissolve?
    private let coverage: Double
    private let letters = CALayer.dots()
    private let fontSize: CGFloat
    private let columns: Int
    private let rows: Int
    private var mask: [UInt8]
    private var title: PaintedTitle?
    private var fill = Glide(0)
    private var lastTick: UInt32 = 0
    private let ticker = Ticker()

    /// Letters need finer dots than the painting to stay readable.
    private static let letterDot: CGFloat = 1.5
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(_ grid: DotGrid?, size: CGSize, fontSize: CGFloat) {
        self.fontSize = fontSize
        columns = Int(size.width / PaintingView.letterDot)
        rows = Int(size.height / PaintingView.letterDot)
        mask = [UInt8](repeating: 0, count: columns * rows)
        let length = Double(grid?.rows ?? 1), band = length * 0.5, hill = length * 0.13
        // Stops where the lowest dots just reach the lower side, so it never looks cut off.
        coverage = length / (length + hill * 2 + band)
        picture = grid.map { Dissolve($0, band: band, hill: hill, seed: 2) }
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer!.masksToBounds = true
        letters.frame = CGRect(x: 0, y: 0, width: CGFloat(columns) * PaintingView.letterDot, height: CGFloat(rows) * PaintingView.letterDot)
        if let picture { layer!.addSublayer(picture.layer) }
        layer!.addSublayer(letters)
        picture?.grow(to: coverage, in: Dither.isCalm ? 0 : 0.35)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ next: PaintedTitle?) {
        guard next != title else { return }
        guard let next else {
            title = nil
            letters.contents = nil
            picture?.isFlowing = false
            setAccessibilityElement(false)
            return
        }
        if next.text != title?.text { drawMask(next.text) }
        var startsOver = true
        if case .part = next.fill { startsOver = false }
        if startsOver, next.text != title?.text { fill = Glide(0) }
        title = next
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(next.text)

        picture?.isFlowing = next.fill == .waiting && !Dither.isCalm
        switch next.fill {
        case .waiting: fill = Glide(0)
        case .part(let part): fill.move(to: part, in: Dither.isCalm ? 0 : 0.3)
        case .done: fill.move(to: 1, in: Dither.isCalm ? 0 : 0.45)
        }
        drawLetters(at: CACurrentMediaTime())
        animate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return animate() }
        ticker.stop()
        picture?.isFlowing = false
    }

    private func animate() {
        guard !Dither.isCalm, title != nil else { return }
        ticker.start { [weak self] now in
            guard let self, let title else { return false }
            let isMoving = fill.isMoving(at: now)
            // Twinkling looks right at a third of the frames and costs a third of the work.
            if isMoving || tick(at: now) != lastTick { drawLetters(at: now) }
            return isMoving || title.fill != .done
        }
    }

    private func tick(at now: CFTimeInterval) -> UInt32 { UInt32(now.truncatingRemainder(dividingBy: 3600) * 20) }

    private func drawLetters(at now: CFTimeInterval) {
        lastTick = tick(at: now)
        var dots = [UInt32](repeating: 0, count: columns * rows)
        guard kaplya_ink(mask, mask.count, UInt32(columns), UInt32(rows), Float(fill.value(at: now)), lastTick, &dots, dots.count) == 1 else { return }
        letters.contents = CGImage.dots(dots, columns: columns, rows: rows, colorSpace: PaintingView.colorSpace)
    }

    /// Draws the text so small that each pixel is one dot.
    private func drawMask(_ text: String) {
        mask = [UInt8](repeating: 0, count: columns * rows)
        mask.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            var string = letterString(text, size: fontSize / PaintingView.letterDot)
            let room = CGFloat(columns) * 0.78
            if string.size().width > room { string = letterString(text, size: fontSize / PaintingView.letterDot * room / string.size().width) }
            let size = string.size()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            // A little above the middle: the lower edge is where the painting falls apart.
            string.draw(at: CGPoint(x: (CGFloat(columns) - size.width) / 2, y: (CGFloat(rows) * 1.1 - size.height) / 2))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func letterString(_ text: String, size: CGFloat) -> NSAttributedString {
        let plain = NSFont.systemFont(ofSize: size, weight: .black)
        let serif = plain.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
        return NSAttributedString(string: text, attributes: [.font: serif ?? plain, .foregroundColor: NSColor.white])
    }
}