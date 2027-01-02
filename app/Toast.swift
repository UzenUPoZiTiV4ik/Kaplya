import AppKit
import SwiftUI

/// A miniature of what was just copied. At first it is only dots, then the picture shows through them.
private final class MiniatureView: NSView {
    private var veil: Dissolve?
    private let size: CGSize

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { size }

    /// `picture` is already as small as the miniature, so the big one can leave memory at once.
    init(picture: Picture, size: CGSize) {
        self.size = size
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer!.cornerRadius = 12
        layer!.cornerCurve = .continuous
        layer!.masksToBounds = true
        let miniature = CALayer()
        miniature.frame = bounds
        miniature.contents = picture.surface
        layer!.addSublayer(miniature)

        guard !Dither.isCalm else { return }
        let grid = picture.grid(over: bounds, scale: CGFloat(picture.width) / size.width, dot: Dither.dot, accents: picture.findAccents())
        let veil = Dissolve(grid, band: Double(grid.rows) * 0.6, hill: Double(grid.rows) * 0.18, grown: 1)
        layer!.addSublayer(veil.layer)
        self.veil = veil
    }

    required init?(coder: NSCoder) { fatalError() }

    func play() {
        veil?.melt(in: 0.45, delay: 0.08) { [weak self] in
            self?.veil?.layer.removeFromSuperlayer()
            self?.veil = nil
        }
    }
}

private struct Miniature: NSViewRepresentable {
    let picture: Picture
    let size: CGSize

    func makeNSView(context: Context) -> MiniatureView {
        let view = MiniatureView(picture: picture, size: size)
        view.play()
        return view
    }

    func updateNSView(_ view: MiniatureView, context: Context) {}
}

private struct ToastCard: View {
    let message: String
    let pixels: String
    let picture: Picture
    let size: CGSize
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 9) {
            Miniature(picture: picture, size: size).fixedSize()
            HStack(spacing: 5) {
                Text(message).fontWeight(.semibold)
                Text(verbatim: pixels).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
            }
            .font(.system(size: 12))
            .padding(.bottom, 2)
        }
        .padding(10)
        .frame(minWidth: 120)
        .crystal(.rect(cornerRadius: 22))
        .opacity(isShown ? 1 : 0)
        .offset(y: isShown ? 0 : 14)
        .padding(.bottom, 30) // room to come and go without being cut off
        .frame(width: Toast.windowSize.width, height: Toast.windowSize.height, alignment: .bottom)
        .environment(\.colorScheme, .dark)
        .onAppear { withAnimation(.smooth(duration: 0.15)) { isShown = true } }
        .task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.smooth(duration: 0.2)) { isShown = false }
        }
    }
}

/// Shows the card in its own small window that never catches clicks.
@MainActor
enum Toast {
    static let windowSize = CGSize(width: 260, height: 240)
    private static var window: NSWindow?

    static func show(_ message: String, image: CGImage, scale: CGFloat, on screen: NSScreen?) {
        window?.orderOut(nil)
        guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        // Fits into 170 × 110 points and never grows beyond its real size.
        let full = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let factor = min(1, 170 / full.width, 110 / full.height)
        let size = CGSize(width: max(full.width * factor, 1), height: max(full.height * factor, 1))
        guard let picture = Picture(image, size: CGSize(width: size.width * scale, height: size.height * scale)) else { return }

        let panel = NSPanel(contentRect: CGRect(x: area.midX - windowSize.width / 2, y: area.minY, width: windowSize.width, height: windowSize.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: ToastCard(message: message, pixels: "\(image.width) × \(image.height)", picture: picture, size: size))
        panel.orderFrontRegardless()
        window = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.3) {
            guard window === panel else { return }
            panel.orderOut(nil)
            window = nil
        }
    }
}