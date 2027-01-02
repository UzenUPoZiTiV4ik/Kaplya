import AppKit
import QuartzCore

/// The edge of the selection: a hairline for precision, square grips in the corners and petals in
/// the colours of the screen that crumble off into the dark.
@MainActor
final class PetalFrame {
    let layer = CALayer()
    private let accents: [UInt32]
    private let petals = (0..<PetalFrame.groups).map { _ in CALayer.dots() }
    private let hairline = CAShapeLayer()
    private let grips = CAShapeLayer()

    private static let cell: CGFloat = 6
    private static let depth = 3
    private static let groups = 3
    private static let gripSide: CGFloat = 8
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(accents: [UInt32]) {
        self.accents = accents
        hairline.fillColor = nil
        hairline.strokeColor = NSColor.white.withAlphaComponent(0.75).cgColor
        hairline.lineWidth = 1
        grips.fillColor = NSColor.white.cgColor
        grips.shadowOpacity = 0.4
        grips.shadowRadius = 3
        grips.shadowOffset = .zero
        for (index, group) in petals.enumerated() {
            if !Dither.isCalm { group.add(PetalFrame.shimmer(pace: Double(index)), forKey: "shimmer") }
            layer.addSublayer(group)
        }
        for part in [hairline, grips] {
            part.actions = ["path": NSNull()]
            layer.addSublayer(part)
        }
    }

    func follow(_ frame: CGRect) {
        layer.isHidden = false
        hairline.path = CGPath(rect: frame.insetBy(dx: -0.5, dy: -0.5), transform: nil)
        let corners = CGMutablePath()
        let side = PetalFrame.gripSide
        for corner in [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                       CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY)] {
            corners.addRect(CGRect(x: corner.x - side / 2, y: corner.y - side / 2, width: side, height: side))
        }
        grips.path = corners
        drawPetals(around: frame)
    }

    func hide() { layer.isHidden = true }

    private func drawPetals(around frame: CGRect) {
        let depth = PetalFrame.depth
        let columns = Int(frame.width / PetalFrame.cell), rows = Int(frame.height / PetalFrame.cell)
        guard columns > 0, rows > 0 else { return petals.forEach { $0.contents = nil } }
        // Whole cells fit the frame exactly, so they stretch by a fraction of a point.
        let cell = CGSize(width: frame.width / CGFloat(columns), height: frame.height / CGFloat(rows))
        let area = frame.insetBy(dx: -cell.width * CGFloat(depth), dy: -cell.height * CGFloat(depth))
        let width = columns + depth * 2, height = rows + depth * 2
        var dots = [UInt32](repeating: 0, count: width * height)
        for (index, group) in petals.enumerated() {
            guard kaplya_petals(UInt32(columns), UInt32(rows), UInt32(depth), UInt32(index), UInt32(petals.count),
                                accents, accents.count, &dots, dots.count) == 1 else { continue }
            group.frame = area
            group.contents = CGImage.dots(dots, columns: width, rows: height, colorSpace: PetalFrame.colorSpace)
        }
    }

    /// Core Animation runs it, so our own process sleeps meanwhile. The petals never get see-through.
    private static func shimmer(pace: Double) -> CAAnimation {
        let shimmer = CABasicAnimation(keyPath: "opacity")
        shimmer.fromValue = 1
        shimmer.toValue = 0.65
        shimmer.duration = 0.8 + pace * 0.35
        shimmer.autoreverses = true
        shimmer.repeatCount = .infinity
        // A slow shimmer looks the same at 20 frames, and the glass above redraws far less often.
        shimmer.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 24, preferred: 20)
        shimmer.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return shimmer
    }
}
