import AppKit

/// Draws the app icon: a drop of glass whose edge crumbles into pixels.
/// Usage: icon OUTPUT.iconset
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw() {
    let plate = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(colors: [color(0x2A2350), color(0x100E1C)])!.draw(in: plate, angle: -70)

    let drop = NSBezierPath()
    drop.move(to: CGPoint(x: 512, y: 822))
    drop.curve(to: CGPoint(x: 716, y: 420), controlPoint1: CGPoint(x: 560, y: 690), controlPoint2: CGPoint(x: 716, y: 570))
    drop.curve(to: CGPoint(x: 512, y: 216), controlPoint1: CGPoint(x: 716, y: 307), controlPoint2: CGPoint(x: 625, y: 216))
    drop.curve(to: CGPoint(x: 308, y: 420), controlPoint1: CGPoint(x: 399, y: 216), controlPoint2: CGPoint(x: 308, y: 307))
    drop.curve(to: CGPoint(x: 512, y: 822), controlPoint1: CGPoint(x: 308, y: 570), controlPoint2: CGPoint(x: 464, y: 690))
    drop.close()

    // The right side is made of tiles, the left side is smooth.
    let cell: CGFloat = 51
    let palette: [UInt32] = [0xA995EE, 0xDFD5FD, 0x8C74E6, 0xF8D458, 0xCDC1F1, 0xA995EE, 0x9BCB83]
    for column in 0..<9 {
        for row in 0..<13 {
            let place = CGRect(x: 512 + CGFloat(column) * cell, y: 205 + CGFloat(row) * cell, width: cell, height: cell)
            let noise = (column * 73 + row * 151 + column * row * 37) % 100
            let isInside = drop.contains(CGPoint(x: place.midX, y: place.midY))
            let isNear = drop.contains(CGPoint(x: place.midX - cell * 1.7, y: place.midY))
            guard isInside || (isNear && noise < 45) else { continue }
            color(palette[noise % palette.count], isInside ? 1 : 0.85).setFill()
            place.fill()
        }
    }
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: CGRect(x: 0, y: 0, width: 512, height: 1024)).addClip()
    NSGradient(colors: [color(0xE9E2FF), color(0xA995EE), color(0x6F55D6)])!.draw(in: drop, angle: -75)
    NSGraphicsContext.restoreGraphicsState()

    let shine = NSBezierPath()
    shine.move(to: CGPoint(x: 372, y: 440))
    shine.curve(to: CGPoint(x: 440, y: 306), controlPoint1: CGPoint(x: 366, y: 380), controlPoint2: CGPoint(x: 392, y: 330))
    shine.lineWidth = 30
    shine.lineCapStyle = .round
    color(0xFFFFFF, 0.75).setStroke()
    shine.stroke()
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let side = points * scale
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)
    draw()
    NSGraphicsContext.current = nil
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}
