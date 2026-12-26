import AppKit
import NaturalLanguage
import Translation
import Vision

struct RecognizedLine: Sendable {
    let text: String
    let box: CGRect // picture pixels, y grows downwards
}

/// A sentence or paragraph with its translation and its place on the picture.
struct TranslatedBlock {
    let text: String
    let box: CGRect
    let lineHeight: CGFloat
}

/// A language that macOS can read from pictures.
struct ReadableLanguage: Identifiable, Hashable {
    let id: String // "en", "zh-Hans"
    let visionID: String // "en-US", "zh-Hans"
    var language: Locale.Language { Locale.Language(identifier: id) }
    var name: String { ReadableLanguage.name(of: language) }

    static let all: [ReadableLanguage] = {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? ["en-US", "ru-RU"]
        var seen: Set<String> = ["ars", "no", "nn"] // near duplicates of Arabic and Norwegian
        let languages = supported.compactMap { visionID -> ReadableLanguage? in
            let id = visionID.hasPrefix("zh") ? visionID : String(visionID.prefix { $0 != "-" })
            return seen.insert(id).inserted ? ReadableLanguage(id: id, visionID: visionID) : nil
        }
        let favourites = ["ru", "en", "uk", "de", "fr", "es", "it", "zh-Hans", "ja", "ko"]
        func rank(_ language: ReadableLanguage) -> Int { favourites.firstIndex(of: language.id) ?? favourites.count }
        return languages.sorted { (rank($0), $0.name) < (rank($1), $1.name) }
    }()

    static func name(of language: Locale.Language) -> String {
        let identifier = language.minimalIdentifier
        return (Locale(identifier: "ru").localizedString(forIdentifier: identifier) ?? identifier).localizedCapitalized
    }
}

struct LanguagePair: Equatable {
    let source: Locale.Language
    let target: Locale.Language
    var label: String { "\(source.languageCode?.identifier.uppercased() ?? "?") → \(target.languageCode?.identifier.uppercased() ?? "?")" }
}

enum TextToolError: LocalizedError {
    case unknownLanguage
    case unsupported(LanguagePair)
    case needsDownload(LanguagePair)

    var errorDescription: String? {
        switch self {
        case .unknownLanguage: "Не понял, какой это язык"
        case .unsupported(let pair): "macOS не умеет переводить \(pair.label)"
        case .needsDownload(let pair): "Для \(pair.label) нужно один раз скачать язык"
        }
    }
}

enum TextTools {
    /// Reads text on this Mac. Nothing is sent anywhere.
    static func recognize(_ picture: Picture, in area: CGRect, language: ReadableLanguage? = nil) async throws -> [RecognizedLine] {
        let area = picture.clip(area)
        guard let crop = picture.image.cropping(to: area) else { return [] }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = language == nil
            request.recognitionLanguages = language.map { [$0.visionID] } ?? ["ru-RU", "en-US"]
            try VNImageRequestHandler(cgImage: crop).perform([request])
            return (request.results ?? []).compactMap { observation in
                guard let best = observation.topCandidates(1).first else { return nil }
                let box = observation.boundingBox
                return RecognizedLine(text: best.string, box: CGRect(
                    x: area.minX + box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height,
                    width: box.width * area.width, height: box.height * area.height))
            }
        }.value
    }

    /// macOS prepares its text model on the very first use, which can take half a minute.
    /// Doing it once per macOS version, at low priority, means nobody has to wait for it, and
    /// later launches don't load the model until there is something to read.
    static func warmUp() {
        let key = "textModelReadyFor"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        guard UserDefaults.standard.string(forKey: key) != system else { return }
        Task.detached(priority: .utility) {
            guard let buffer = PixelBuffer(width: 240, height: 80, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return }
            let context = buffer.context
            context.setFillColor(.white)
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 80))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            NSAttributedString(string: "Hello мир", attributes: [.font: NSFont.systemFont(ofSize: 36)]).draw(at: CGPoint(x: 20, y: 20))
            NSGraphicsContext.current = nil
            guard let image = buffer.finish(), let picture = Picture(image) else { return }
            guard (try? await recognize(picture, in: CGRect(x: 0, y: 0, width: 240, height: 80))) != nil else { return }
            UserDefaults.standard.set(system, forKey: key)
        }
    }

    static func detectLanguage(of text: String) -> Locale.Language? {
        NLLanguageRecognizer.dominantLanguage(for: text).map { Locale.Language(identifier: $0.rawValue) }
    }

    /// Unless chosen by hand, Russian becomes English and everything else becomes Russian.
    static func pair(from source: Locale.Language, to chosen: Locale.Language?) -> LanguagePair {
        if let chosen, chosen.minimalIdentifier != source.minimalIdentifier { return LanguagePair(source: source, target: chosen) }
        return LanguagePair(source: source, target: Locale.Language(identifier: source.languageCode == .russian ? "en" : "ru"))
    }

    static func translate(_ lines: [RecognizedLine], _ pair: LanguagePair) async throws -> [TranslatedBlock] {
        let groups = Core.group(lines)
        #if TEST_BUILD
        // Only for trying the animations on a Mac without language packs, see tests/record.sh.
        try await Task.sleep(for: .milliseconds(500))
        return groups.map { group in
            let box = group.dropFirst().reduce(group[0].box) { $0.union($1.box) }
            return TranslatedBlock(text: "\(pair.label): " + String(repeating: "пробный текст ", count: group.count * 2), box: box, lineHeight: group[0].box.height)
        }
        #else
        let session = try await openSession(pair)
        let requests = groups.enumerated().map {
            TranslationSession.Request(sourceText: Core.join($0.element, flowing: true), clientIdentifier: String($0.offset))
        }
        var translated: [Int: String] = [:]
        for response in try await session.translations(from: requests) {
            if let index = response.clientIdentifier.flatMap({ Int($0) }) { translated[index] = response.targetText }
        }
        return groups.enumerated().compactMap { index, group in
            guard let text = translated[index] else { return nil }
            let box = group.dropFirst().reduce(group[0].box) { $0.union($1.box) }
            let lineHeight = group.map(\.box.height).reduce(0, +) / CGFloat(group.count)
            return TranslatedBlock(text: text, box: box, lineHeight: lineHeight)
        }
        #endif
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
