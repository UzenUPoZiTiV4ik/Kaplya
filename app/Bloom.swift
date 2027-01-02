import AppKit
import QuartzCore

/// Plays the tiles that Blood laid out. Core Animation moves them, so our own process sleeps meanwhile.
@MainActor
final class Bloom {
    let layer = CALayer()
    private let session: Session
    private var lastTrailCell: CGPoint?
    private var cover: [(layer: CALayer, birth: Double)] = []

    /// Accent colours that liven up grey tiles.
    private static let petals: [UInt32] = [0xA995EEFF, 0xCDC1F1FF, 0xF8D458FF, 0xDFD5FDFF, 0x9BCB83FF]

    static var isCalm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(session: Session) {
        self.session = session
        layer.frame = CGRect(origin: .zero, size: session.size)
    }

    /// A wave of tiles that runs through `area` once and leaves nothing behind.
    func wave(in area: CGRect, from origin: CGPoint, cell: CGFloat, share: Float, spread: Double, seed: UInt32) {
        guard !Bloom.isCalm else { return }
        let now = CACurrentMediaTime()
        let group = CALayer()
        for tile in tiles(area, origin, cell, seed) where tile.weight < share {
            let cellLayer = makeLayer(tile)
            cellLayer.opacity = 0
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0, 0.95, 0.8, 0]
            opacity.keyTimes = [0, 0.22, 0.5, 1]
            let size = CAKeyframeAnimation(keyPath: "transform.scale")
            size.values = [0.1, 1.06, 1, 0.82]
            size.keyTimes = [0, 0.3, 0.55, 1]
            let life = CAAnimationGroup()
            life.animations = [opacity, size]
            life.duration = 0.34 + Double(tile.weight) * 0.3
            life.beginTime = now + Double(tile.birth) * spread
            life.fillMode = .backwards
            life.timingFunction = CAMediaTimingFunction(name: .easeOut)
            cellLayer.add(life, forKey: "life")
            group.addSublayer(cellLayer)
        }
        layer.addSublayer(group)
        DispatchQueue.main.asyncAfter(deadline: .now() + spread + 0.8) { group.removeFromSuperlayer() }
    }

    /// Lights up the grid cell under the pointer; the light fades by itself.
    func trail(to point: CGPoint) {
        guard !Bloom.isCalm else { return }
        let side: CGFloat = 22
        let cell = CGPoint(x: (point.x / side).rounded(.down), y: (point.y / side).rounded(.down))
        guard cell != lastTrailCell else { return }
        lastTrailCell = cell
        let area = CGRect(x: cell.x * side, y: cell.y * side, width: side, height: side)
        guard let tile = tiles(area, point, side, 9).first else { return }
        let cellLayer = makeLayer(tile)
        // Undimmed screen colour, with a petal now and then.
        if Int(cell.x + cell.y * 3) % 4 == 0 {
            let petal = Bloom.petals[Int(abs(cell.x * 7 + cell.y)) % Bloom.petals.count]
            cellLayer.backgroundColor = NSColor(packed: petal, space: CGColorSpace(name: CGColorSpace.sRGB)!).cgColor
        }
        cellLayer.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.75
        fade.toValue = 0
        fade.duration = 0.55
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        cellLayer.add(fade, forKey: "fade")
        layer.addSublayer(cellLayer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { cellLayer.removeFromSuperlayer() }
    }

    /// Grows tiles over the areas and keeps them breathing until `reveal`.
    func hide(_ areas: [CGRect], from origin: CGPoint, cell: CGFloat, share: Float, quick: Bool = false) {
        guard !Bloom.isCalm else { return }
        let now = CACurrentMediaTime()
        for (index, area) in areas.enumerated() {
            for tile in tiles(area, origin, cell, UInt32(index + 11)) where tile.weight < share {
                let cellLayer = makeLayer(tile)
                // Text on a white page gives only grey tiles, so every fifth one is a petal.
                if tile.weight / share > 0.8 {
                    let petal = Bloom.petals[Int(tile.weight * 1000) % Bloom.petals.count]
                    cellLayer.backgroundColor = NSColor(packed: petal, space: CGColorSpace(name: CGColorSpace.sRGB)!).cgColor
                }
                let delay = Double(tile.birth) * (quick ? 0.055 : 0.3)
                let grow = CASpringAnimation(keyPath: "transform.scale")
                grow.fromValue = 0
                grow.toValue = 1
                grow.damping = 13
                grow.stiffness = 210
                grow.duration = grow.settlingDuration
                if quick { grow.speed = 3 }
                grow.beginTime = now + delay
                grow.fillMode = .backwards
                cellLayer.add(grow, forKey: "grow")
                let breathe = CABasicAnimation(keyPath: "opacity")
                breathe.fromValue = 1
                breathe.toValue = 0.62
                breathe.duration = 0.45 + Double(tile.weight) * 0.5
                breathe.beginTime = now + delay + 0.3
                breathe.autoreverses = true
                breathe.repeatCount = .infinity
                cellLayer.add(breathe, forKey: "breathe")
                layer.addSublayer(cellLayer)
                cover.append((cellLayer, Double(tile.birth)))
            }
        }
    }

    /// Lets the tiles go one after another and shows what is under them now.
    func reveal(spread: Double = 0.5) {
        let leaving = cover
        cover = []
        let now = CACurrentMediaTime()
        for (cellLayer, birth) in leaving {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            // The translation can arrive before a tile finishes growing.
            shrink.fromValue = cellLayer.presentation()?.value(forKeyPath: "transform.scale") ?? 1
            shrink.toValue = 0.15
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = 0.5
            let exit = CAAnimationGroup()
            exit.animations = [fade, shrink, turn]
            exit.duration = 0.34
            exit.beginTime = now + birth * spread
            exit.fillMode = .both
            exit.isRemovedOnCompletion = false
            exit.timingFunction = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.8, 0.4)
            cellLayer.removeAnimation(forKey: "breathe")
            cellLayer.add(exit, forKey: "exit")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + spread + 0.45) { leaving.forEach { $0.layer.removeFromSuperlayer() } }
    }

    private func tiles(_ area: CGRect, _ origin: CGPoint, _ cell: CGFloat, _ seed: UInt32) -> [Tile] {
        let scale = session.scale
        return session.picture.tiles(in: session.pixels(area), cell: Int(cell * scale), origin: CGPoint(x: origin.x * scale, y: origin.y * scale), seed: seed)
    }

    private func makeLayer(_ tile: Tile) -> CALayer {
        let scale = session.scale
        let cellLayer = CALayer()
        cellLayer.frame = CGRect(x: CGFloat(tile.x) / scale, y: CGFloat(tile.y) / scale, width: CGFloat(tile.width) / scale, height: CGFloat(tile.height) / scale)
        cellLayer.backgroundColor = NSColor(packed: tile.color, space: session.picture.colorSpace).cgColor
        return cellLayer
    }
}
