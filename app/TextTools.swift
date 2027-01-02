import AppKit
import NaturalLanguage
import Translation
import Vision

/// A sentence or paragraph with its translation and its place on the picture.
struct TranslatedBlock {
    let text: String
    let box: CGRect
    let lineHeight: CGFloat
}

/// The same Blood plan drives the animation, translation and final placement.
struct TranslationPlan {
    let pair: LanguagePair
    let regions: [kaplya_TranslationRegion]
    let bytes: [UInt8]

    // Only the system translator needs individual Swift strings as input.
    var requests: [String] {
        var texts: [String] = []
        for region in regions where Int(region.request) == texts.count {
            texts.append(source(region))
        }
        return texts
    }

    func source(_ region: kaplya_TranslationRegion) -> String {
        let start = Int(region.line.start)
        let end = start + Int(region.line.length)
        return String(decoding: bytes[start..<end], as: UTF8.self)
    }
}

extension kaplya_TranslationRegion {
    var box: CGRect {
        CGRect(x: CGFloat(line.x), y: CGFloat(line.y), width: CGFloat(line.width), height: CGFloat(line.height))
    }
}

/// A language Kaplya can read from pictures.
struct ReadableLanguage: Identifiable, Hashable {
    let id: String // "en", "zh-Hans"
    let readerID: String // A Vision locale, or "kk" for the Kazakh reader.
    var language: Locale.Language { Locale.Language(identifier: id) }
    var name: String { ReadableLanguage.name(of: language) }

    static let kazakh = ReadableLanguage(id: "kk", readerID: "kk")
    static let targets: [ReadableLanguage] = all.filter { $0 != .kazakh }

    static let all: [ReadableLanguage] = {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? ["en-US", "ru-RU"]
        var seen: Set<String> = ["ars", "no", "nn", kazakh.id] // near duplicates of Arabic and Norwegian
        let languages = supported.compactMap { visionID -> ReadableLanguage? in
            let id = visionID.hasPrefix("zh") ? visionID : String(visionID.prefix { $0 != "-" })
            return seen.insert(id).inserted ? ReadableLanguage(id: id, readerID: visionID) : nil
        }
        let favourites = ["ru", "en", "kk", "uk", "de", "fr", "es", "it", "zh-Hans", "ja", "ko"]
        func rank(_ language: ReadableLanguage) -> Int { favourites.firstIndex(of: language.id) ?? favourites.count }
        return (languages + [kazakh]).sorted { (rank($0), $0.name) < (rank($1), $1.name) }
    }()

    static func name(of language: Locale.Language) -> String {
        let identifier = language.minimalIdentifier
        return (Locale(identifier: "ru").localizedString(forIdentifier: identifier) ?? identifier).localizedCapitalized
    }
}

struct LanguagePair: Equatable {
    let source: Locale.Language
    let target: Locale.Language
    var usesKazakhPack: Bool { source.languageCode == .kazakh && target.languageCode == .russian }
    var label: String { "\(source.languageCode?.identifier.uppercased() ?? "?") → \(target.languageCode?.identifier.uppercased() ?? "?")" }
}

enum TextToolError: LocalizedError {
    case unknownLanguage
    case readingFailed
    case translationFailed
    case unsupported(LanguagePair)
    case needsDownload(LanguagePair)

    var errorDescription: String? {
        switch self {
        case .unknownLanguage: "Не понял, какой это язык"
        case .readingFailed: "Не получилось прочитать, попробуй ещё раз"
        case .translationFailed: "Не получилось перевести. Попробуй выделить меньше текста."
        case .unsupported(let pair): "macOS не умеет переводить \(pair.label)"
        case .needsDownload(let pair): "Для \(pair.label) нужно один раз скачать язык"
        }
    }
}

enum TextTools {
    /// Reads text on this Mac. Nothing is sent anywhere.
    static func recognize(_ picture: Picture, in area: CGRect, language: ReadableLanguage? = nil) async throws -> [RecognizedLine] {
        let area = picture.clip(area)
        guard !area.isEmpty else { return [] }
        return try await Reader.shared.read(picture, in: area, language: language?.readerID)
    }

    /// macOS prepares its text models on the first use after every update of the system or of Kaplya,
    /// which can take half a minute. Doing it right after the launch means nobody has to wait for it.
    static func warmUp() {
        let key = "textModelReadyFor"
        let attributes = Bundle.main.executablePath.flatMap { try? FileManager.default.attributesOfItem(atPath: $0) }
        let built = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let version = "\(ProcessInfo.processInfo.operatingSystemVersionString) \(built)"
        guard UserDefaults.standard.string(forKey: key) != version else { return }
        Task.detached(priority: .utility) {
            // Big enough to be read both whole and in pieces.
            let size = CGSize(width: 1600, height: 1000)
            guard let buffer = PixelBuffer(width: Int(size.width), height: Int(size.height), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return }
            buffer.context.setFillColor(.white)
            buffer.context.fill(CGRect(origin: .zero, size: size))
            buffer.drawFlipped(from: CGRect(origin: .zero, size: size)) {
                for (row, height) in [60.0, 36, 24, 16].enumerated() {
                    NSAttributedString(string: "Hello мир", attributes: [.font: NSFont.systemFont(ofSize: height)]).draw(at: CGPoint(x: 40, y: 60 + row * 200))
                }
            }
            guard let image = buffer.finish(), let picture = Picture(image) else { return }
            let reader = Reader()
            defer { reader.stop() }
            guard (try? await reader.read(picture, in: CGRect(origin: .zero, size: size), language: nil, timeout: 180)) != nil else { return }
            UserDefaults.standard.set(version, forKey: key)
        }
    }

    static func detectLanguage(of text: String, cyrillicOnly: Bool = false) -> Locale.Language? {
        var input = text
        let hint = input.withUTF8 { kaplya_kk_hint($0.baseAddress, $0.count) }
        if hint == 0 && cyrillicOnly { return nil }
        if hint == 2 { return ReadableLanguage.kazakh.language }
        return NLLanguageRecognizer.dominantLanguage(for: text).map { Locale.Language(identifier: $0.rawValue) }
    }

    /// Unless chosen by hand, Russian becomes English and everything else becomes Russian.
    static func pair(from source: Locale.Language, to chosen: Locale.Language?) -> LanguagePair {
        if source.languageCode != .kazakh, let chosen, chosen.minimalIdentifier != source.minimalIdentifier {
            return LanguagePair(source: source, target: chosen)
        }
        return LanguagePair(source: source, target: Locale.Language(identifier: source.languageCode == .russian ? "en" : "ru"))
    }

    static func translate(_ lines: [RecognizedLine], _ pair: LanguagePair) async throws -> [TranslatedBlock] {
        try await translate(Core.translationPlan(lines, pair: pair))
    }

    static func translate(_ plan: TranslationPlan) async throws -> [TranslatedBlock] {
        let pair = plan.pair
        let translated: [String]
        #if TEST_BUILD
        // Only for trying the animations on a Mac without language packs, see tests/record.sh.
        try await Task.sleep(for: .milliseconds(500))
        translated = plan.requests.map { _ in "\(pair.label): пробный текст" }
        #else
        if !plan.regions.contains(where: { $0.request == 0 }) {
            translated = []
        } else if pair.usesKazakhPack {
            guard KazakhPack.isInstalled else { throw TextToolError.needsDownload(pair) }
            translated = try KazakhTranslator.translate(plan)
        } else {
            translated = try await translateWithApple(plan.requests, pair)
        }
        #endif
        return plan.regions.map { region in
            let text = region.request == UInt32.max ? plan.source(region) : translated[Int(region.request)]
            return TranslatedBlock(text: text, box: region.box, lineHeight: CGFloat(region.line_height))
        }
    }

    private static func translateWithApple(_ texts: [String], _ pair: LanguagePair) async throws -> [String] {
        let session = try await openSession(pair)
        let requests = texts.enumerated().map {
            TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
        }
        var translated: [Int: String] = [:]
        for response in try await session.translations(from: requests) {
            if let index = response.clientIdentifier.flatMap(Int.init) { translated[index] = response.targetText }
        }
        return try texts.indices.map { index in
            guard let text = translated[index] else { throw TextToolError.translationFailed }
            return text
        }
    }

    private static func openSession(_ pair: LanguagePair) async throws -> TranslationSession {
        if #available(macOS 26.4, *) {
            // The fast model first: a screenshot needs speed more than literary polish.
            let fast = await LanguageAvailability(preferredStrategy: .lowLatency).status(from: pair.source, to: pair.target)
            if fast == .installed {
                return TranslationSession(installedSource: pair.source, target: pair.target, preferredStrategy: .lowLatency)
            }
        }
        switch await LanguageAvailability().status(from: pair.source, to: pair.target) {
        case .installed: return TranslationSession(installedSource: pair.source, target: pair.target)
        case .supported: throw TextToolError.needsDownload(pair)
        default: throw TextToolError.unsupported(pair)
        }
    }
}