import AppKit

// This test executable links Canvas without main.swift. Never touch the real clipboard.
enum Clipboard {
    static var text = ""
    static func write(_ value: String) { text = value }
}

@main
struct ImageTextTests {
    static func testKazakh() async throws {
        precondition(ReadableLanguage.all.filter { $0.id == "kk" } == [.kazakh])
        precondition(!ReadableLanguage.targets.contains(.kazakh))
        for greeting in ["Сәлем, әлем!", "Сэлем, элем!", "Салем, элем!"] {
            precondition(TextTools.detectLanguage(of: greeting)?.languageCode == .kazakh)
        }
        let english = Locale.Language(identifier: "en")
        let russian = Locale.Language(identifier: "ru")
        precondition(TextTools.pair(from: russian, to: nil).target == english)
        precondition(TextTools.pair(from: english, to: nil).target == russian)
        let pair = TextTools.pair(from: ReadableLanguage.kazakh.language, to: english)
        precondition(pair.usesKazakhPack)

        let line = RecognizedLine(text: "Сәлем, әлем!", box: CGRect(x: 10, y: 10, width: 250, height: 30))
        let label = RecognizedLine(text: "ID 123", box: line.box.offsetBy(dx: 0, dy: 60))
        let untouched = try await TextTools.translate([label], pair)
        precondition(untouched.first?.text == label.text)
        if KazakhPack.isInstalled {
            let repeatLine = line.offsetBy(dx: 0, dy: 120)
            let blocks = try await TextTools.translate([line, label, repeatLine], pair)
            precondition(blocks.map(\.text) == ["Привет, мир!", label.text, "Привет, мир!"])
            precondition(blocks.map(\.box) == [line.box, label.box, repeatLine.box])

            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await TextTools.translate([line], pair)
            }
            do {
                _ = try await task.value
                preconditionFailure("A cancelled translation must not return a result")
            } catch is CancellationError {}
        } else {
            do {
                _ = try await TextTools.translate([line], pair)
                preconditionFailure("Missing Kazakh pack must require an explicit download")
            } catch TextToolError.needsDownload(let requested) {
                precondition(requested == pair)
            }
        }
        print("OK: Kazakh detection, source picker, translation route and pack state")
    }

    /// The second press of a double click copies and closes. Its release must not wake the reader
    /// again: it would stay in memory until the next screenshot.
    @MainActor static func testDoubleClick(_ picture: Picture) async throws {
        let session = Session(picture: picture, size: CGSize(width: 800, height: 500))
        var copies = 0
        let canvas = Canvas(session: session) { if case .copied = $0 { copies += 1 } }
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = canvas
        session.frame = CGRect(x: 50, y: 50, width: 600, height: 315)
        session.phase = .ready
        func event(_ kind: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: kind, location: canvas.convert(CGPoint(x: 300, y: 200), to: nil), modifierFlags: [],
                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 2, pressure: 1)!
        }
        canvas.mouseDown(with: event(.leftMouseDown))
        canvas.mouseUp(with: event(.leftMouseUp))
        try await Task.sleep(for: .milliseconds(300))
        precondition(copies == 1 && !Reader.shared.isAwake, "a closed screenshot must not start reading")
        print("OK: double click copies once and leaves no reader behind")
    }

    @MainActor static func main() async throws {
        // The app starts itself as the reader. Here that would run the tests again.
        if CommandLine.arguments.contains("--reader") { return try await Task.sleep(for: .seconds(2)) }
        _ = NSApplication.shared
        try await testKazakh()
        let mixed = RecognizedLine(text: "Swift世界 👋🏾 café", box: CGRect(x: 0, y: 0, width: 180, height: 20))
        precondition(mixed.words.map { String(mixed.text[$0]) } == ["Swift", "世", "界", "👋🏾", "café"])
        let map = ImageText([mixed], scale: 1)
        let entireLine = map.hit(row: 0, x: 90, clicks: 3)!
        precondition(map.select(from: entireLine, to: entireLine)?.text == mixed.text)

        let area = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let buffer = PixelBuffer(width: 1600, height: 1000, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        buffer.context.setFillColor(.white)
        buffer.context.fill(area)
        let picture = Picture(buffer.finish()!)!
        try await testDoubleClick(picture)
        let session = Session(picture: picture, size: CGSize(width: 800, height: 500))
        var imageCopies = 0
        let canvas = Canvas(session: session) { if case .copied = $0 { imageCopies += 1 } }
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = canvas
        session.frame = CGRect(x: 50, y: 50, width: 600, height: 315)
        session.phase = .ready
        if KazakhPack.isInstalled {
            session.lines = [RecognizedLine(text: "Сәлем, әлем!", box: CGRect(x: 200, y: 200, width: 250, height: 30))]
            session.detected = ReadableLanguage.kazakh.language
            for _ in 0..<2 {
                session.translate()
                for _ in 0..<200 {
                    if case .working = session.panel { try await Task.sleep(for: .milliseconds(10)) }
                    else { break }
                }
                precondition(session.showsTranslation && session.panel == .shown("Привет, мир!"))
                session.readText()
                precondition(!session.showsTranslation && session.panel == .shown("Сәлем, әлем!"))
                precondition(session.lastTranslation != nil && Clipboard.text.isEmpty)
            }
            session.closeText()
            session.lines = nil
            session.detected = nil
            precondition(session.lastTranslation == nil)
        }
        let first = RecognizedLine(text: "Привет мир", box: CGRect(x: 0, y: 0, width: 320, height: 40), wordBoxes: [
            CGRect(x: 0, y: 0, width: 200, height: 40), CGRect(x: 240, y: 0, width: 80, height: 40)
        ])
        let second = RecognizedLine(text: "Капля", box: CGRect(x: 0, y: 60, width: 130, height: 40))
        session.lines = [first, second].map { $0.offsetBy(dx: 200, dy: 200) }
        let frame = session.frame

        func gesture(_ from: CGPoint, to: CGPoint? = nil, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
            func event(_ kind: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with: kind, location: canvas.convert(point, to: nil), modifierFlags: flags,
                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                   eventNumber: 0, clickCount: clicks, pressure: 1)!
            }
            canvas.mouseDown(with: event(.leftMouseDown, from))
            if let to { canvas.mouseDragged(with: event(.leftMouseDragged, to)) }
            canvas.mouseUp(with: event(.leftMouseUp, to ?? from))
        }
        func press(_ code: UInt16) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                                         isARepeat: false, keyCode: code)!
            canvas.keyDown(with: event)
        }

        Clipboard.text = "before"
        session.readText()
        precondition(Clipboard.text == "before" && !session.justCopied)
        press(8)
        precondition(Clipboard.text == "Привет мир\nКапля")
        session.closeText()
        session.readText()
        precondition(!session.justCopied)
        session.closeText()

        let word = CGPoint(x: 242, y: 110)
        gesture(word, clicks: 2)
        press(8)
        precondition(Clipboard.text == "мир" && imageCopies == 0 && session.panel == .hidden)
        gesture(word, clicks: 3)
        precondition(session.imageSelection == "Привет мир")
        gesture(CGPoint(x: 220, y: 110), to: CGPoint(x: 175, y: 140))
        precondition(session.imageSelection == "мир\nКапля")
        gesture(CGPoint(x: 165, y: 140), to: CGPoint(x: 220, y: 110))
        session.copySelectionOrImage()
        precondition(Clipboard.text == "мир\nКапля" && session.frame == frame)
        press(0)
        press(8)
        precondition(Clipboard.text == "Привет мир\nКапля")

        // A translation is selected by its own words, and stays on the picture meanwhile.
        session.showTranslation([TranslatedBlock(text: "Hello wonderful world", box: CGRect(x: 200, y: 200, width: 320, height: 100), lineHeight: 50)])
        session.clearImageSelection()
        gesture(CGPoint(x: 110, y: 112), clicks: 2)
        precondition(session.imageSelection == "Hello", "\(session.imageSelection)")
        gesture(CGPoint(x: 102, y: 112), to: CGPoint(x: 250, y: 138))
        press(8)
        precondition(Clipboard.text.hasPrefix("Hello") && Clipboard.text.hasSuffix("world"), Clipboard.text)
        press(0)
        press(8)
        precondition(Clipboard.text.split(whereSeparator: \.isWhitespace) == ["Hello", "wonderful", "world"])
        precondition(session.showsTranslation && session.frame == frame && imageCopies == 0)
        session.clearImageSelection()
        session.hideTranslation()
        gesture(word, clicks: 2)
        precondition(session.imageSelection == "мир")

        session.tool = .arrow
        precondition(session.imageSelection.isEmpty)
        gesture(word, to: CGPoint(x: 310, y: 150))
        precondition(session.annotations.count == 1)
        session.tool = nil
        gesture(word, clicks: 2)
        gesture(CGPoint(x: 350, y: 210))
        precondition(session.imageSelection.isEmpty)
        press(8)
        precondition(imageCopies == 1)
        gesture(word, to: CGPoint(x: 252, y: 110), flags: .option)
        precondition(session.frame.minX == frame.minX + 10 && session.imageText == nil)
        print("OK: Retina, word, line, forward/backward drag, copy, select all, translated words, drawing, image copy, Option-drag")
    }
}
