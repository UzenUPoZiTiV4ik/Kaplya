import CoreGraphics
import Foundation

/// The helper already owns the BGRA data, so Blood can sample it without copying a CGImage.
/// Independent readers can process long selections concurrently, without sharing mutable state.
struct KazakhOCR: Sendable {
    let pixels: Data
    let width: UInt32
    let height: UInt32
    let stride: UInt32

    init(image: CGImage, pixels: Data) {
        self.pixels = pixels
        width = UInt32(image.width)
        height = UInt32(image.height)
        stride = UInt32(image.bytesPerRow)
    }

    func refine(_ lines: [RecognizedLine]) async throws -> [RecognizedLine] {
        guard !lines.isEmpty else { return [] }
        guard lines.count >= 6 else { return try read(lines) }
        let middle = lines.count / 2
        async let first = read(Array(lines[..<middle]))
        async let second = read(Array(lines[middle...]))
        return try await first + second
    }

    private func read(_ lines: [RecognizedLine]) throws -> [RecognizedLine] {
        let (rows, text) = Core.pack(lines)
        var ends = [UInt32](repeating: 0, count: rows.count)
        let capacity = max(4096, text.count * 4)
        var output = [UInt8](repeating: 0, count: capacity)
        let success = pixels.withUnsafeBytes { bytes in
            kaplya_kk_read(KazakhPack.directory.path, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                           width, height, stride, rows, rows.count, text, text.count, &ends, rows.count, &output, capacity)
        }
        guard success == 1 else { throw TextToolError.readingFailed }

        var corrected = lines
        var start = 0
        for (index, offset) in ends.enumerated() {
            let end = Int(offset)
            guard end > start else { continue }
            let value = String(decoding: output[start..<end], as: UTF8.self)
            start = end
            if value == lines[index].text { continue }
            corrected[index].text = value
            if Core.words(in: value).count != lines[index].wordBoxes.count { corrected[index].wordBoxes = [] }
        }
        return corrected
    }
}
