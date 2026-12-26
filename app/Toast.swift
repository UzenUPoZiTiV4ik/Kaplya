import AppKit
import SwiftUI

/// A miniature of what was just copied: it gathers from tiles of its own colours, then comes into focus.
private final class MiniatureView: NSView {
    private let picture = CALayer()
    private let bloom: Bloom?
    private let size: CGSize

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { size }

    init(image: CGImage, size: CGSize) {
        self.size = size
        bloom = Picture(image).map { Bloom(session: Session(picture: $0, size: size)) }
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer!.cornerRadius = 12
        layer!.masksToBounds = true
        picture.frame = bounds
        picture.contents = image
        layer!.addSublayer(picture)
        if let bloom { layer!.addSublayer(bloom.layer) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func play() {
        guard let bloom, !Bloom.isCalm else { return }
        bloom.hide([bounds], from: CGPoint(x: bounds.midX, y: bounds.midY), cell: 11, share: 1)
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 0
        appear.duration = 0.6 // hidden until the tiles have closed
        picture.add(appear, forKey: "appear")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { bloom.reveal(spread: 0.4) }
    }
}

private struct Miniature: NSViewRepresentable {
    let image: CGImage
    let size: CGSize

    func makeNSView(context: Context) -> MiniatureView {
        let view = MiniatureView(image: image, size: size)
        view.play()
        return view
    }

    func updateNSView(_ view: MiniatureView, context: Context) {}
}

private struct ToastCard: View {
    let message: String
    let image: CGImage
    let size: CGSize
    @State private var isOpen = false
    @State private var isLeaving = false

    var body: some View {
        VStack(spacing: 9) {
            Miniature(image: image, size: size).fixedSize()
            Text(message).font(.system(size: 12, weight: .semibold, design: .rounded)).padding(.bottom, 2)
        }
        .padding(10)
        .frame(minWidth: 120)
        .crystal(.rect(cornerRadius: 22))
        .scaleEffect(isOpen && !isLeaving ? 1 : 0.7, anchor: .bottom)
        .opacity(isOpen && !isLeaving ? 1 : 0)
        .offset(y: isOpen && !isLeaving ? 0 : 24)
        .padding(.bottom, 30) // room to fly in and out without being cut off
        .frame(width: Toast.windowSize.width, height: Toast.windowSize.height, alignment: .bottom)
        .onAppear { withAnimation(.bouncy(duration: 0.45, extraBounce: 0.1)) { isOpen = true } }
        .task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.smooth(duration: 0.35)) { isLeaving = true }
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

        let panel = NSPanel(contentRect: CGRect(x: area.midX - windowSize.width / 2, y: area.minY, width: windowSize.width, height: windowSize.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: ToastCard(message: message, image: image, size: size))
        panel.orderFrontRegardless()
        window = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard window === panel else { return }
            panel.orderOut(nil)
            window = nil
        }
    }
}