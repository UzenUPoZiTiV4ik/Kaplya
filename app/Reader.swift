import AppKit
import Vision

struct RecognizedLine: Codable, Sendable {
    var text: String
    var box: CGRect // picture pixels, y grows downwards
    var wordBoxes: [CGRect] = []

    var words: [Range<String.Index>] {
        let indices = Array(text.indices) + [text.endIndex]
        return Core.words(in: text).map { indices[Int($0.first)]..<indices[Int($0.limit)] }
    }

    static func isIdeographic(_ character: Character) -> Bool {
        kaplya_ideographic(character.unicodeScalars.first!.value) == 1
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> RecognizedLine {
        RecognizedLine(text: text, box: box.offsetBy(dx: dx, dy: dy),
                       wordBoxes: wordBoxes.map { $0.offsetBy(dx: dx, dy: dy) })
    }
}

/// Reads text in a helper process: the same app started with `--reader`.
/// Apple's text models take over 200 MB and are never given back while a process lives, so the
/// helper lives only as long as a screenshot is open. If Vision hangs, only the helper is lost.
final class Reader: @unchecked Sendable {
    static let shared = Reader()

    private struct Helper {
        let process: Process
        let input: FileHandle
        let output: FileHandle
    }

    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var isSet = false
        var isCancelled: Bool { lock.withLock { isSet } }
        func cancel() { lock.withLock { isSet = true } }
    }

    private let queue = DispatchQueue(label: "local.kaplya.reader", qos: .userInitiated)
    private let lock = NSLock()
    private var helper: Helper?

    var isAwake: Bool { lock.withLock { helper?.process.isRunning ?? false } }

    /// Starting ahead of time hides the start behind the selecting.
    func start() {
        queue.async { [self] in _ = try? running() }
    }

    func stop() {
        // Now, to interrupt a read, and once more after a start that may still be waiting in the queue.
        terminate()
        queue.async { [self] in terminate() }
    }

    func read(_ picture: Picture, in area: CGRect, language: String?, timeout: TimeInterval = 45) async throws -> [RecognizedLine] {
        let cancellation = Cancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    continuation.resume(with: Result {
                        // The frame may have moved on while this read was waiting for its turn.
                        guard !cancellation.isCancelled else { throw CancellationError() }
                        return try ask(picture, area, language, timeout)
                    })
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    private func ask(_ picture: Picture, _ area: CGRect, _ language: String?, _ timeout: TimeInterval) throws -> [RecognizedLine] {
        let helper = try running()
        let watchdog = DispatchWorkItem { kill(helper.process.processIdentifier, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer { watchdog.cancel() }
        do {
            let request = try JSONEncoder().encode(ReaderRequest(width: Int(area.width), height: Int(area.height), language: language))
            try helper.input.writeMessage(request)
            try helper.input.write(contentsOf: picture.pixels(in: area))
            guard let answer = try helper.output.readMessage() else { throw TextToolError.readingFailed }
            return try JSONDecoder().decode([RecognizedLine].self, from: answer).map {
                $0.offsetBy(dx: area.minX, dy: area.minY)
            }
        } catch {
            terminate() // half a message may be left in the pipes
            throw TextToolError.readingFailed
        }
    }

    private func running() throws -> Helper {
        if let current = lock.withLock({ helper }), current.process.isRunning { return current }
        signal(SIGPIPE, SIG_IGN) // a dead helper must be an error, not the end of the app
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.arguments = ["--reader"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let started = Helper(process: process, input: input.fileHandleForWriting, output: output.fileHandleForReading)
        lock.withLock { helper = started }
        return started
    }

    private func terminate() {
        lock.withLock {
            if let process = helper?.process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
            helper = nil
        }
    }
}

struct ReaderRequest: Codable {
    let width: Int
    let height: Int
    let language: String?
}

private extension FileHandle {
    func writeMessage(_ data: Data) throws {
        try write(contentsOf: withUnsafeBytes(of: UInt32(data.count)) { Data($0) })
        try write(contentsOf: data)
    }

    /// Nil when the other side is gone.
    func readMessage() throws -> Data? {
        guard let header = try readExactly(4) else { return nil }
        return try readExactly(Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }))
    }

    func readExactly(_ count: Int) throws -> Data? {
        var data = Data(capacity: count)
        while data.count < count {
            guard let part = try read(upToCount: count - data.count), !part.isEmpty else { return nil }
            data.append(part)
        }
        return data
    }
}

// MARK: Inside the helper

enum ReaderHelper {
    /// Answers requests until the app closes the pipe or stops the helper.
    static func serve() async {
        let input = FileHandle.standardInput, output = FileHandle.standardOutput
        while let message = try? input.readMessage(),
              let request = try? JSONDecoder().decode(ReaderRequest.self, from: message),
              let pixels = try? input.readExactly(request.width * request.height * 4),
              let image = image(pixels, request) {
            // A failed read ends the helper, and the app sees that as an error.
            guard let lines = try? await recognize(image, pixels: pixels, language: request.language),
                  let answer = try? JSONEncoder().encode(lines),
                  (try? output.writeMessage(answer)) != nil else { return }
        }
    }

    private static func image(_ pixels: Data, _ request: ReaderRequest) -> CGImage? {
        let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: request.width, height: request.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: request.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: layout, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // Vision shrinks big pictures and loses small letters, so those are read again piece by piece.
    private static let piece = CGSize(width: 1000, height: 750)
    private static let overlap: CGFloat = 60
    private static let parallelReads = 4

    static func recognize(_ image: CGImage, pixels: Data, language: String?) async throws -> [RecognizedLine] {
        let kazakh = language == ReadableLanguage.kazakh.readerID
        let lines = try await readWithVision(image, language: kazakh ? "ru-RU" : language)
        guard kazakh || language == nil, KazakhPack.isInstalled else { return lines }
        guard kazakh || TextTools.detectLanguage(of: Core.join(lines, flowing: true), cyrillicOnly: true)?.languageCode == .kazakh else { return lines }
        return try await KazakhOCR(image: image, pixels: pixels).refine(lines)
    }

    private static func readWithVision(_ image: CGImage, language: String?) async throws -> [RecognizedLine] {
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if whole.width <= piece.width && whole.height <= piece.height { return try await observe(image, in: whole, language: language) }

        // Big words are taken from the whole picture, because a piece may cut them.
        async let overview = observe(image, in: whole, language: language)
        var fragments: [Fragment] = []
        try await withThrowingTaskGroup(of: [Fragment].self) { group in
            var waiting = cores(of: whole).makeIterator()
            func readNext() {
                guard let core = waiting.next() else { return }
                group.addTask {
                    let area = core.insetBy(dx: -overlap, dy: -overlap).intersection(whole).integral
                    return try await observe(image, in: area, language: language).compactMap { fragment($0, ownedBy: core) }
                }
            }
            for _ in 0..<parallelReads { readNext() }
            while let part = try await group.next() {
                fragments += part
                readNext()
            }
        }
        let seen = try await overview
        let big = seen.filter { $0.box.height > overlap * 0.8 }
        let small = join(fragments).filter { line in !big.contains { $0.box.contains(CGPoint(x: line.box.midX, y: line.box.midY)) } }
        let missed = seen.filter { line in line.box.height <= overlap * 0.8 && !small.contains { $0.box.intersects(line.box) } }
        return (big + small + missed).sorted { ($0.box.midY, $0.box.minX) < ($1.box.midY, $1.box.minX) }
    }

    /// Splits the picture evenly. Every word belongs to the core that holds its middle.
    private static func cores(of whole: CGRect) -> [CGRect] {
        func count(_ length: CGFloat, _ limit: CGFloat) -> Int { length <= limit ? 1 : Int(ceil(length / (limit - overlap * 2))) }
        let columns = count(whole.width, piece.width), rows = count(whole.height, piece.height)
        let width = whole.width / CGFloat(columns), height = whole.height / CGFloat(rows)
        return (0..<rows).flatMap { row in
            (0..<columns).map { CGRect(x: CGFloat($0) * width, y: CGFloat(row) * height, width: width, height: height) }
        }
    }

    private struct Fragment {
        var line: RecognizedLine
        var continuesLeft: Bool
        var continuesRight: Bool
    }

    /// The part of the line whose words have their middle inside `core`.
    private static func fragment(_ line: RecognizedLine, ownedBy core: CGRect) -> Fragment? {
        guard line.box.midY >= core.minY, line.box.midY < core.maxY else { return nil }
        if line.box.minX >= core.minX, line.box.maxX <= core.maxX { return Fragment(line: line, continuesLeft: false, continuesRight: false) }
        let words = line.words
        let boxes = line.wordBoxes
        guard words.count == boxes.count else { return nil }
        let owned = boxes.indices.filter { boxes[$0].midX >= core.minX && boxes[$0].midX < core.maxX }
        guard let first = owned.first, let last = owned.last else { return nil }
        let box = boxes[first...last].reduce(boxes[first]) { $0.union($1) }
        let slice = line.text[words[first].lowerBound..<words[last].upperBound]
        let part = RecognizedLine(text: String(slice), box: box, wordBoxes: Array(boxes[first...last]))
        return Fragment(line: part, continuesLeft: first > 0, continuesRight: last < words.count - 1)
    }

    /// Glues lines that were split between two neighbouring pieces.
    private static func join(_ fragments: [Fragment]) -> [RecognizedLine] {
        var joined: [Fragment] = []
        for next in fragments.sorted(by: { $0.line.box.minX < $1.line.box.minX }) {
            let place = joined.firstIndex { left in
                let height = max(left.line.box.height, next.line.box.height)
                let gap = next.line.box.minX - left.line.box.maxX
                return (left.continuesRight || next.continuesLeft) && abs(left.line.box.midY - next.line.box.midY) < height * 0.5 && gap > -height && gap < height * 1.5
            }
            guard let place else {
                joined.append(next)
                continue
            }
            let isSpaced = !(joined[place].line.text.last.map(RecognizedLine.isIdeographic) ?? false)
            joined[place].line.text += (isSpaced ? " " : "") + next.line.text
            joined[place].line.box = joined[place].line.box.union(next.line.box)
            joined[place].line.wordBoxes += next.line.wordBoxes
            joined[place].continuesRight = next.continuesRight
        }
        return joined.map(\.line)
    }

    private static func observe(_ image: CGImage, in area: CGRect, language: String?) async throws -> [RecognizedLine] {
        guard var crop = image.cropping(to: area) else { return [] }
        // Twice the size makes 13 pixel letters readable.
        if area.width <= piece.width + overlap * 2, area.height <= piece.height + overlap * 2 { crop = doubled(crop) ?? crop }
        // The older VNRecognizeTextRequest misses small light text on macOS 27.
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = language == nil
        request.recognitionLanguages = (language.map { [$0] } ?? ["ru-RU", "en-US"]).map { Locale.Language(identifier: $0) }
        return try await request.perform(on: crop).compactMap { observation in
            guard let best = observation.topCandidates(1).first else { return nil }
            var line = RecognizedLine(text: best.string, box: place(observation.boundingBox.cgRect, in: area))
            // Keep the geometry before the Vision observations leave the helper process.
            line.wordBoxes = line.words.map { word in
                guard let bounds = best.boundingBox(for: word) else { return line.box }
                return place(bounds.boundingBox.cgRect, in: area)
            }
            return line
        }
    }

    /// From Vision's 0...1 with y growing upwards to pixels with y growing downwards.
    private static func place(_ box: CGRect, in area: CGRect) -> CGRect {
        CGRect(x: area.minX + box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height, width: box.width * area.width, height: box.height * area.height)
    }

    private static func doubled(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width * 2, height: image.height * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage()
    }
}