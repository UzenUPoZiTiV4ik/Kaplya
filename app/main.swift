import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import UniformTypeIdentifiers

enum Clipboard {
    static func write(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func write(png: Data) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
    }
}

/// A PNG that opens in its real size on Retina screens.
func encodePNG(_ image: CGImage, scale: CGFloat) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    let density = 72 * scale
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: density, kCGImagePropertyDPIHeight: density] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
}

/// Borderless windows refuse the keyboard unless they say otherwise.
private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class App: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let hotKey = CaptureHotKey()
    private var shortcutPanel: ShortcutPanel?
    private let shoot = NSMenuItem(title: "", action: #selector(capture), keyEquivalent: "")
    private var window: NSWindow?
    private var isCapturing = false
    private var previousApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let index = CommandLine.arguments.firstIndex(of: "--demo"), CommandLine.arguments.count > index + 1 {
            return openDemo(CommandLine.arguments[index + 1])
        }
        // Without windows macOS may think nobody needs us and quit the app silently.
        ProcessInfo.processInfo.disableAutomaticTermination("waits for the shortcut")
        installMenu()
        installHotKey()
        TextTools.warmUp()
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "drop.halffull", accessibilityDescription: "Капля")
        let menu = NSMenu()
        let settings = NSMenuItem(title: "Сочетание клавиш…", action: #selector(editShortcut), keyEquivalent: "")
        settings.target = self
        shoot.target = self
        menu.addItem(shoot)
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    /// macOS sends only the registered shortcut, never the rest of the keyboard.
    private func installHotKey() {
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            let app = Unmanaged<App>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated {
                if let panel = app.shortcutPanel, panel.isKeyWindow { panel.select(app.hotKey.current) }
                else { app.capture() }
            }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), nil)
        _ = applyShortcut(hotKey.current)
    }

    private func applyShortcut(_ shortcut: Shortcut) -> Bool {
        let saved = hotKey.activate(shortcut)
        let label = hotKey.current.label
        shoot.title = hotKey.isActive ? "Сделать снимок   \(label)" : "Сделать снимок   (\(label) недоступно)"
        return saved
    }

    @objc private func editShortcut() {
        Task { [self] in
            let backdrop = shortcutPanel?.isVisible == true ? nil : await smallScreenshot()
            if shortcutPanel?.isVisible != true {
                shortcutPanel = ShortcutPanel(hotKey: hotKey, backdrop: backdrop) { [weak self] in self?.applyShortcut($0) ?? false }
            }
            NSApp.activate()
            shortcutPanel?.makeKeyAndOrderFront(nil)
        }
    }

    /// Colours for the header of the shortcut window. Never asks for access, and nothing is kept or saved.
    private func smallScreenshot() async -> Picture? {
        guard CGPreflightScreenCaptureAccess(), let screen = NSScreen.main else { return nil }
        return (try? await shoot(screen, width: 480)).flatMap { Picture($0) }
    }

    @objc func capture() {
        guard window == nil, !isCapturing else { return }
        guard CGPreflightScreenCaptureAccess() else { return askForAccess() }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        isCapturing = true
        previousApp = NSWorkspace.shared.frontmostApplication
        Task {
            defer { isCapturing = false }
            do {
                let image = try await shoot(screen)
                guard let picture = Picture(image) else { return }
                open(picture, on: screen)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    /// Takes the screen in its full size, unless `width` asks for a smaller picture.
    private func shoot(_ screen: NSScreen, width: CGFloat? = nil) async throws -> CGImage {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let settings = SCScreenshotConfiguration()
        let scale = width.map { $0 / screen.frame.width } ?? screen.backingScaleFactor
        settings.width = Int(screen.frame.width * scale)
        settings.height = Int(screen.frame.height * scale)
        settings.showsCursor = false
        // Asking for a rectangle skips listing every open window, which took most of the time.
        let output = try await SCScreenshotManager.captureScreenshot(rect: CGDisplayBounds(number ?? CGMainDisplayID()), configuration: settings)
        guard let image = output.sdrImage else { throw CocoaError(.featureUnsupported) }
        return image
    }

    private func askForAccess() {
        CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = "Капле нужен доступ к экрану"
        alert.informativeText = "Включи Kaplya в разделе «Запись экрана», потом перезапусти её. Если она уже включена, это разрешение от прошлой сборки: удали её из списка кнопкой «−» и добавь заново."
        alert.addButton(withTitle: "Открыть настройки")
        alert.addButton(withTitle: "Потом")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    private func open(_ picture: Picture, on screen: NSScreen) {
        let overlay = OverlayWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        overlay.level = .screenSaver
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        overlay.animationBehavior = .none
        overlay.setFrame(screen.frame, display: false)
        show(picture, in: overlay, size: screen.frame.size)
        NSApp.activate()
    }

    private func show(_ picture: Picture, in window: NSWindow, size: CGSize) {
        let session = Session(picture: picture, size: size)
        let canvas = Canvas(session: session) { [weak self] in self?.finish($0, scale: session.scale) }
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        self.window = window
        Reader.shared.start()
        canvas.arrive()
    }

    private func finish(_ outcome: Canvas.Outcome, scale: CGFloat) {
        guard let closing = window else { return }
        window = nil
        Reader.shared.stop() // gives the memory of the text models back
        let screen = closing.screen
        closing.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            closing.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                closing.orderOut(nil)
                closing.contentView = nil
                // Hand the freed picture back to the system right away.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { malloc_zone_pressure_relief(nil, 0) }
            }
        })
        if case .save(let image) = outcome { return save(image, scale: scale) }
        previousApp?.activate()
        if case .copied(let image) = outcome {
            Task {
                guard let png = await Task.detached(priority: .userInitiated, operation: { encodePNG(image, scale: scale) }).value else { return }
                Clipboard.write(png: png)
                Toast.show("Скопировано", image: image, scale: scale, on: screen)
            }
        }
    }

    private func save(_ image: CGImage, scale: CGFloat) {
        let panel = NSSavePanel()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        panel.nameFieldStringValue = "Капля \(formatter.string(from: .now)).png"
        panel.allowedContentTypes = [.png]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let png = encodePNG(image, scale: scale) else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: url)
            Toast.show("Сохранено", image: image, scale: scale, on: NSScreen.main)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Opens a picture from disk in a normal window: a way to try everything without screen access.
    func openDemo(_ path: String) {
        guard let source = loadImage(path), let picture = Picture(source) else {
            FileHandle.standardError.write(Data("cannot read \(path)\n".utf8))
            exit(1)
        }
        let size = CGSize(width: CGFloat(picture.width) / 2, height: CGFloat(picture.height) / 2)
        let demo = NSWindow(contentRect: CGRect(origin: CGPoint(x: 80, y: 60), size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        demo.title = "Капля demo"
        show(picture, in: demo, size: size)
        #if TEST_BUILD
        if let canvas = demo.contentView as? Canvas { Autoplay.start(canvas) }
        #endif
    }
}

/// Reads a picture without the system's cache, which would keep every opened file in memory.
func loadImage(_ path: String) -> CGImage? {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    return CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, options).flatMap { CGImageSourceCreateImageAtIndex($0, 0, options) }
}

/// `--read FILE` prints the recognized text and its translation with timings.
func readFromTerminal(_ path: String) async {
    guard let source = loadImage(path), let picture = Picture(source) else { return print("cannot read \(path)") }
    let clock = ContinuousClock()
    do {
        let start = clock.now
        let lines = try await TextTools.recognize(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        print("--- text, \(clock.now - start)\n\(Core.join(lines, flowing: false))")
        guard let source = TextTools.detectLanguage(of: Core.join(lines, flowing: true)) else { throw TextToolError.unknownLanguage }
        let pair = TextTools.pair(from: source, to: nil)
        let translating = clock.now
        let blocks = try await TextTools.translate(lines, pair)
        print("--- \(pair.label), \(clock.now - translating)\n\(blocks.map(\.text).joined(separator: "\n"))")
    } catch {
        print("--- error: \(error.localizedDescription)")
    }
}

if CommandLine.arguments.contains("--reader") {
    await ReaderHelper.serve()
} else if let index = CommandLine.arguments.firstIndex(of: "--read"), CommandLine.arguments.count > index + 1 {
    await readFromTerminal(CommandLine.arguments[index + 1])
} else {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(CommandLine.arguments.contains("--demo") ? .regular : .accessory)
    withExtendedLifetime(delegate) { app.run() }
}