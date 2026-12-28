import AppKit
import ScreenCaptureKit

/// Plays through the main scenario by itself, so the animations can be recorded.
/// Compiled only with TEST_BUILD, never into the real app.
@MainActor
enum Autoplay {
    private static var isFilming = true

    /// Saves frames of this app's own windows only. It must never film the screen: that would
    /// catch whatever the person at the Mac is doing.
    private static func film(into folder: URL) {
        Task {
            let started = Date.now
            while isFilming {
                for window in NSApp.windows where window.isVisible && window.windowNumber > 0 {
                    guard let content = try? await SCShareableContent.currentProcess,
                          let own = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { continue }
                    let settings = SCStreamConfiguration()
                    settings.width = Int(window.frame.width)
                    settings.height = Int(window.frame.height)
                    settings.showsCursor = false
                    let time = Date.now.timeIntervalSince(started)
                    guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: own), configuration: settings) else { continue }
                    let name = String(format: "%05.2f-%d.png", time, Int(window.frame.width))
                    Task.detached { try? encodePNG(image, scale: 1)?.write(to: folder.appendingPathComponent(name)) }
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    private static weak var canvas: Canvas?
    private static weak var session: Session?
    private static var round = 1

    /// Plays the scenario, then checks that a closed screenshot gave its memory back.
    static func start(_ canvas: Canvas) {
        self.canvas = canvas
        guard !isCheckingExits else { return }
        session = canvas.session
        print("memory with a screenshot open: \(footprint()) MB")
        Task {
            if let canvas = self.canvas { await play(canvas) }
            await wait(4)
            print("memory after closing: \(footprint()) MB, canvas leaked: \(self.canvas != nil), picture leaked: \(session != nil), buffers alive: \(PixelBuffer.alive.values.sorted())")
            // Memory must settle, so KAPLYA_ROUNDS plays the whole thing several times.
            let rounds = Int(ProcessInfo.processInfo.environment["KAPLYA_ROUNDS"] ?? "") ?? 1
            guard round < rounds, let app = NSApp.delegate as? App, let path = CommandLine.arguments.last else {
                await checkExits()
                exit(0)
            }
            round += 1
            app.openDemo(path)
        }
    }

    private static var isCheckingExits = false

    /// A click, a tiny frame and a single Esc must all close the screenshot, even with the card open.
    private static func checkExits() async {
        isCheckingExits = true
        let exits: [(String, (Canvas) async -> Void)] = [
            ("a click", { await drag($0, [CGPoint(x: 400, y: 300), CGPoint(x: 400, y: 300)]) }),
            ("a tiny frame", { await drag($0, [CGPoint(x: 400, y: 300), CGPoint(x: 405, y: 304)]) }),
            ("Esc with the card open", { canvas in
                await drag(canvas, [CGPoint(x: 225, y: 125), CGPoint(x: 825, y: 520)])
                await wait(2)
                canvas.session.readText()
                await wait(1)
                guard case .shown = canvas.session.panel else { preconditionFailure("no card to test Esc with") }
                pressEscape(canvas)
            }),
            ("Esc while typing", { canvas in
                await drag(canvas, [CGPoint(x: 225, y: 125), CGPoint(x: 825, y: 520)])
                canvas.session.tool = .text
                await drag(canvas, [CGPoint(x: 480, y: 470), CGPoint(x: 480, y: 470)])
                pressEscape(canvas)
            }),
        ]
        for (name, leave) in exits {
            guard let app = NSApp.delegate as? App, let path = CommandLine.arguments.last else { return }
            app.openDemo(path)
            guard let window = canvas?.window else { preconditionFailure("the demo did not open") }
            await wait(1)
            if let canvas { await leave(canvas) }
            await wait(1)
            precondition(!window.isVisible, "\(name) must close the screenshot")
            print("closes at once: \(name)")
        }
    }

    private static func pressEscape(_ canvas: Canvas) {
        let window = canvas.window!
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                      characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        window.firstResponder?.keyDown(with: escape)
    }

    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        withUnsafeMutablePointer(to: &info) { pointer in
            _ = pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Int(info.phys_footprint / 1_048_576)
    }

    private static func play(_ canvas: Canvas) async {
        let session = canvas.session
        if let folder = ProcessInfo.processInfo.environment["KAPLYA_FRAMES"] { film(into: URL(fileURLWithPath: folder)) }
        do {
            await wait(1.2) // the arrival wave
            for step in 0..<60 {
                let t = Double(step) / 60
                canvas.mouseMoved(with: event(canvas, .mouseMoved, CGPoint(x: 900 - 675 * t, y: 600 - 475 * t + sin(t * 9) * 60)))
                try? await Task.sleep(for: .milliseconds(12))
            }
            await drag(canvas, [CGPoint(x: 225, y: 125), CGPoint(x: 500, y: 300), CGPoint(x: 825, y: 520)])
            await wait(1.2)
            let chosen = session.frame
            await drag(canvas, [CGPoint(x: 1000, y: 650), CGPoint(x: 1000, y: 650)])
            precondition(session.frame == chosen && session.phase == .ready, "a click outside must not change the selection")
            session.tool = .arrow
            await wait(0.5)
            await drag(canvas, [CGPoint(x: 740, y: 440), CGPoint(x: 640, y: 420), CGPoint(x: 545, y: 395)])
            session.tool = .ellipse
            session.color = Session.palette[2]
            await drag(canvas, [CGPoint(x: 270, y: 370), CGPoint(x: 540, y: 410)])
            session.tool = .marker
            session.color = Session.palette[1]
            await drag(canvas, [CGPoint(x: 290, y: 257), CGPoint(x: 480, y: 254), CGPoint(x: 670, y: 258)])
            session.tool = .pen
            session.color = Session.palette[4]
            await drag(canvas, (0...60).map { step in
                let angle = Double(step) / 6
                return CGPoint(x: 700 + cos(angle) * (10 + Double(step)), y: 330 + sin(angle) * (10 + Double(step)) * 0.6)
            })
            session.tool = .text
            await drag(canvas, [CGPoint(x: 480, y: 470), CGPoint(x: 480, y: 470)])
            (canvas.window?.firstResponder as? NSTextView)?.insertText("Привет, кот!", replacementRange: NSRange(location: NSNotFound, length: 0))
            session.tool = .pen
            await drag(canvas, [CGPoint(x: 690, y: 190), CGPoint(x: 780, y: 180)])
            await wait(1.2)
            let whole = CGRect(x: 0, y: 0, width: session.picture.width, height: session.picture.height)
            let clock = ContinuousClock()
            print("painting \(session.picture.width)x\(session.picture.height) with \(session.annotations.count) shapes: \(clock.measure { _ = session.compose(whole) })")
            print("shapes: \(session.annotations.count)")
            while !session.annotations.isEmpty { session.undo() }
            session.tool = nil
            await wait(0.6)
            session.readText()
            guard case .shown = session.panel else { preconditionFailure("the text must be ready before the button is pressed") }
            await wait(3)
            print("read: \(session.panel)")
            session.translate() // straight from the card
            await wait(3)
            precondition(session.showsTranslation, "the card must translate")
            session.closeText()
            precondition(session.showsTranslation && session.panel == .hidden, "closing the card must keep the translation")
            session.tool = .marker
            session.color = Session.palette[0]
            await drag(canvas, [CGPoint(x: 260, y: 215), CGPoint(x: 560, y: 215)])
            session.tool = .arrow
            await drag(canvas, [CGPoint(x: 600, y: 420), CGPoint(x: 330, y: 285)])
            session.tool = nil
            await wait(1)
            session.choose(target: ReadableLanguage.all.first { $0.id == "de" }!)
            await wait(3)
            print("languages: \(ReadableLanguage.all.map(\.name))")
            session.choose(source: ReadableLanguage.all.first { $0.id == "fr" }!)
            await wait(3)
            session.picking = .target
            await wait(1)
            print("panel: \(session.panel)")
            session.copyImage()
        }
    }

    private static func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private static func event(_ canvas: Canvas, _ kind: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: kind, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: canvas.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private static func drag(_ canvas: Canvas, _ path: [CGPoint]) async {
        canvas.mouseDown(with: event(canvas, .leftMouseDown, path[0]))
        for (from, to) in zip(path, path.dropFirst()) {
            for step in 1...6 {
                let t = Double(step) / 6
                canvas.mouseDragged(with: event(canvas, .leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)))
                try? await Task.sleep(for: .milliseconds(path.count > 10 ? 2 : 16))
            }
        }
        canvas.mouseUp(with: event(canvas, .leftMouseUp, path.last!))
        await wait(0.3)
    }
}