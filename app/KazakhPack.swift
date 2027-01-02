import CryptoKit
import Foundation

/// Only fixed model URLs go online, and only after a click on the download button.
enum KazakhPack {
    static let directory = URL.applicationSupportDirectory.appending(path: "Kaplya/kk-ru")
    static let ocr = Asset(
        name: "kaz.traineddata", size: 7_528_853,
        url: "https://raw.githubusercontent.com/tesseract-ocr/tessdata_best/62367fe704461011109aafb29855b0ebb74b6f3d/kaz.traineddata",
        sha256: "34cbd9204b1ff3cc813d50b29e3c0ae3752bcc201f261a4a393ceca3895aea9d"
    )
    static let translation = Asset(
        name: "kazRush-kk-ru.Q8_0.gguf", size: 209_848_736,
        url: "https://huggingface.co/mradermacher/kazRush-kk-ru-GGUF/resolve/f64c82487e543e72c26aae4817ada4c833223196/kazRush-kk-ru.Q8_0.gguf",
        sha256: "7733807ff89d6062558abcbcf7b124491d33a5c27cf952ffd7351368f1e33289"
    )

    struct Asset {
        let name: String
        let size: Int64
        let url: String
        let sha256: String
        var file: URL { directory.appending(path: name) }

        var installed: Bool {
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            return attributes?[.size] as? Int64 == size
        }

        func verify(_ path: URL) throws {
            let bytes = try Data(contentsOf: path, options: .mappedIfSafe)
            guard bytes.count == size,
                  SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == sha256 else {
                throw URLError(.cannotDecodeContentData)
            }
        }
    }

    static var isInstalled: Bool { ocr.installed && translation.installed }

    static var size: Int64 { ocr.size + translation.size }

    static func install(progress: Progress) async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        for asset in [ocr, translation] {
            try Task.checkCancellation()
            if asset.installed, (try? asset.verify(asset.file)) != nil {
                progress.completedUnitCount += asset.size
                continue
            }
            let delegate = DownloadProgress(parent: progress, size: asset.size)
            let (temporary, response) = try await session.download(from: URL(string: asset.url)!, delegate: delegate)
            defer { try? manager.removeItem(at: temporary) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            try asset.verify(temporary)
            try Task.checkCancellation()
            if manager.fileExists(atPath: asset.file.path) {
                _ = try manager.replaceItemAt(asset.file, withItemAt: temporary)
            } else {
                try manager.moveItem(at: temporary, to: asset.file)
            }
        }
    }

    // Async downloads expose progress on the task, not via didWriteData.
    private final class DownloadProgress: NSObject, URLSessionTaskDelegate {
        let parent: Progress
        let size: Int64

        init(parent: Progress, size: Int64) {
            self.parent = parent
            self.size = size
        }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            parent.addChild(task.progress, withPendingUnitCount: size)
        }
    }
}
