import AppKit
import QuartzCore

/// The edge of the selection: a hairline for precision, square grips in the corners and petals
/// that crumble off into the dark. Each colour is one shape, so following the mouse stays cheap.
@MainActor
final class PetalFrame {
    let layer = CALayer()
    private let hairline = CAShapeLayer()
    private let grips = CAShapeLayer()
    private var petals: [UInt32: CAShapeLayer] = [:]

    private static let cell: CGFloat = 6
    private static let gripSide: CGFloat = 8

    init() {
        hairline.fillColor = nil
        hairline.strokeColor = NSColor.white.withAlphaComponent(0.75).cgColor
        hairline.lineWidth = 1
        grips.fillColor = NSColor.white.cgColor
        grips.shadowOpacity = 0.4
        grips.shadowRadius = 3
        grips.shadowOffset = .zero
        for part in [hairline, grips] {
            part.actions = ["path": NSNull()]
            part.zPosition = 1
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

        var paths: [UInt32: CGMutablePath] = [:]
        for tile in Core.frameTiles(around: frame.size, cell: PetalFrame.cell) {
            let path = paths[tile.color] ?? CGMutablePath()
            path.addRect(CGRect(x: frame.minX + CGFloat(tile.x), y: frame.minY + CGFloat(tile.y), width: CGFloat(tile.width), height: CGFloat(tile.height)))
            paths[tile.color] = path
        }
        for color in Set(petals.keys).union(paths.keys) { petalLayer(color).path = paths[color] }
    }

    func hide() { layer.isHidden = true }

    private func petalLayer(_ color: UInt32) -> CAShapeLayer {
        if let known = petals[color] { return known }
        let shape = CAShapeLayer()
        shape.fillColor = NSColor(packed: color, space: CGColorSpace(name: CGColorSpace.sRGB)!).cgColor
        shape.actions = ["path": NSNull()]
        if !Bloom.isCalm {
            // Every colour breathes at its own pace, so the edge shimmers.
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 0.95
            breathe.toValue = 0.35
            breathe.duration = 0.9 + Double(petals.count) * 0.27
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            // A slow shimmer looks the same at 20 frames, and the glass above redraws far less often.
            breathe.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 24, preferred: 20)
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            shape.add(breathe, forKey: "breathe")
        }
        layer.addSublayer(shape)
        petals[color] = shape
        return shape
    }
}
