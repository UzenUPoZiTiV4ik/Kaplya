import AppKit

// No screenshot permission, network access or real clipboard needed.
enum Clipboard {
    static func write(_ value: String) {}
}

@main
struct KazakhBench {
    static let sentences = [
        "Сәлем, әлем!", "Бүгін ауа райы қандай?", "Сіздің өтінішіңіз қабылданды.",
        "Мен қазақша сөйлеймін.", "Қайырлы таң! Сізге қалай көмектесе аламын?", "Қалайсың?",
        "Мен сені жақсы көремін.", "Рақмет!", "Қайырлы күн!",
        "Өтінемін, есікті жабыңыз.", "Иттерді кім шығарды?", "Астана - Қазақстанның астанасы."
    ]

    static func sample() -> CGImage {
        let buffer = PixelBuffer(width: 940, height: 660, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        let area = CGRect(x: 0, y: 0, width: 940, height: 660)
        buffer.context.setFillColor(.black)
        buffer.context.fill(area)
        buffer.drawFlipped(from: area) {
            for (row, sentence) in sentences.enumerated() {
                let text = NSAttributedString(string: sentence, attributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.white])
                text.draw(at: CGPoint(x: 20, y: row * 52 + 15))
            }
        }
        return buffer.finish()!
    }

    static func main() async throws {
        guard KazakhPack.isInstalled else {
            print("Сначала скачай казахский язык в Капле.")
            exit(1)
        }
        let clock = ContinuousClock()
        let runs = Int(CommandLine.arguments.dropFirst().first ?? "") ?? 5
        guard runs > 0 else { exit(1) }
        let image = sample()
        let pixels = image.dataProvider!.data! as Data
        let pair = TextTools.pair(from: ReadableLanguage.kazakh.language, to: nil)
        var samples = [String: [Double]]()

        func record(_ key: String, _ start: ContinuousClock.Instant) {
            let time = start.duration(to: clock.now).components
            samples[key, default: []].append(Double(time.seconds) * 1000 + Double(time.attoseconds) / 1e15)
        }

        for round in 0...runs {
            let start = clock.now
            let lines = try await ReaderHelper.recognize(image, pixels: pixels, language: nil)
            record("read12", start)
            if round == 0 { print(lines.map(\.text)) }
            precondition(lines.map(\.text) == sentences)
            for count in [1, 3, 12] {
                let translating = clock.now
                let blocks = try await TextTools.translate(Array(lines.prefix(count)), pair)
                record("translate\(count)", translating)
                if round == 0 && count == 12 { print(blocks.map(\.text)) }
                precondition(blocks.count == count && blocks.first?.text == "Привет, мир!")
            }
            let repeated = (0..<12).map { lines[0].offsetBy(dx: 0, dy: CGFloat($0 * 52)) }
            let repeating = clock.now
            let blocks = try await TextTools.translate(repeated, pair)
            record("repeat12", repeating)
            precondition(blocks.count == 12 && blocks.allSatisfy { $0.text == "Привет, мир!" })
        }
        for key in samples.keys.sorted() {
            let times = samples[key]!.dropFirst().sorted()
            print(key, "median ms:", Int(times[times.count / 2].rounded()))
        }
    }
}
