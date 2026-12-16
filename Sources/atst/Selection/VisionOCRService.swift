import Foundation
import AppKit
import Vision

enum VisionOCRService {
    /// Default recognition languages (BCP-47), tuned for the typical atst
    /// user: simplified Chinese, English, Japanese. Users can extend the
    /// list from settings. Order matters — Vision prefers earlier entries
    /// when text is ambiguous.
    static let defaultLanguages: [String] = ["zh-Hans", "en-US", "ja-JP"]

    /// Every language Vision can recognise (curated to the ones atst users
    /// are likely to need; the full list is much longer on newer macOS but
    /// they're rare in practice). Order = display priority in the settings
    /// add-language menu.
    static let supportedLanguages: [OCRLanguage] = [
        .init(code: "zh-Hans", english: "Chinese (Simplified)", chinese: "中文（简）"),
        .init(code: "zh-Hant", english: "Chinese (Traditional)", chinese: "中文（繁）"),
        .init(code: "en-US",   english: "English", chinese: "英文"),
        .init(code: "ja-JP",   english: "Japanese", chinese: "日文"),
        .init(code: "ko-KR",   english: "Korean", chinese: "韩文"),
        .init(code: "fr-FR",   english: "French", chinese: "法文"),
        .init(code: "de-DE",   english: "German", chinese: "德文"),
        .init(code: "es-ES",   english: "Spanish", chinese: "西班牙文"),
        .init(code: "it-IT",   english: "Italian", chinese: "意大利文"),
        .init(code: "pt-BR",   english: "Portuguese", chinese: "葡萄牙文"),
        .init(code: "ru-RU",   english: "Russian", chinese: "俄文"),
        .init(code: "uk-UA",   english: "Ukrainian", chinese: "乌克兰文")
    ]

    struct OCRLanguage: Identifiable, Equatable {
        let code: String
        let english: String
        let chinese: String
        var id: String { code }
        var displayName: String { L.pick(english, chinese) }
    }

    struct Recognition: Equatable {
        let text: String
        let lines: String

        var hasText: Bool {
            text.rangeOfCharacter(from: .alphanumerics) != nil
        }
    }

    struct Line {
        let text: String
        let box: CGRect
    }

    static func recognize(imageData: Data, languages: [String]) async throws -> Recognition {
        try Task.checkCancellation()
        let activeLanguages = languages.isEmpty ? defaultLanguages : languages
        let request = VNRecognizeTextRequest()
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try runRequest(request, imageData: imageData, languages: activeLanguages)
        }
        return try await withTaskCancellationHandler {
            let result = try await worker.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            worker.cancel()
            request.cancel()
        }
    }

    /// Prewarm by running OCR against a tiny blank image so Vision loads
    /// its model into memory before the user fires the real hotkey. Saves
    /// ~150-250ms on the very first invocation. Idempotent.
    static func prewarm() {
        Task.detached(priority: .utility) {
            guard let data = makeBlankImageData() else { return }
            _ = try? Self.runRequest(VNRecognizeTextRequest(), imageData: data, languages: defaultLanguages)
            AppLogger.log("vision ocr prewarmed")
        }
    }

    // MARK: - Internals

    private static func runRequest(_ request: VNRecognizeTextRequest, imageData: Data, languages: [String]) throws -> Recognition {
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages

        let handler = VNImageRequestHandler(data: imageData, options: [:])
        try handler.perform([request])
        let lines = (request.results ?? []).compactMap { observation -> Line? in
            guard let text = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            return Line(text: text, box: observation.boundingBox)
        }
        return assemble(lines)
    }

    static func assemble(_ observations: [Line]) -> Recognition {
        let lines = observations.sorted { left, right in
            if left.box.maxY == right.box.maxY { return left.box.minX < right.box.minX }
            return left.box.maxY > right.box.maxY
        }
        var result = ""
        var previous: Line?
        for line in lines {
            defer { previous = line }
            guard let prev = previous else {
                result = line.text
                continue
            }
            let lineHeight = max(prev.box.height, line.box.height)
            let gap = prev.box.minY - line.box.maxY
            let indentShift = abs(prev.box.minX - line.box.minX)
            let startsBlock = line.text.range(of: #"^\s*([•·\-\*–—]|\d+[.、)])\s"#, options: .regularExpression) != nil
            if gap > lineHeight * 0.8 || indentShift > 0.05 || startsBlock {
                result += "\n\n" + line.text
            } else if isShortLabel(prev.text) && (isShortLabel(line.text) || prev.box.width < line.box.width * 0.8) {
                result += "\n" + line.text
            } else {
                result += joiner(between: prev.text, and: line.text) + line.text
            }
        }
        return Recognition(text: result, lines: lines.map(\.text).joined(separator: "\n"))
    }

    private static func isShortLabel(_ text: String) -> Bool {
        if text.unicodeScalars.contains(where: isCJK) { return text.count <= 8 }
        return text.count <= 20 && text.split(whereSeparator: \.isWhitespace).count <= 3
    }

    /// CJK text has no inter-word spaces, so wrapped CJK lines join
    /// directly; everything else gets a single space.
    private static func joiner(between prev: String, and next: String) -> String {
        guard let last = prev.unicodeScalars.last, let first = next.unicodeScalars.first else { return " " }
        return isCJK(last) || isCJK(first) ? "" : " "
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF,   // Hiragana + Katakana
             0x3400...0x4DBF,   // CJK Extension A
             0x4E00...0x9FFF,   // CJK Unified Ideographs
             0xAC00...0xD7AF,   // Hangul syllables
             0xF900...0xFAFF,   // CJK Compatibility Ideographs
             0x3000...0x303F,   // CJK punctuation
             0xFF00...0xFFEF:   // Fullwidth forms
            return true
        default:
            return false
        }
    }

    /// 16×16 transparent PNG — small enough that Vision returns instantly
    /// but still triggers the model load + JIT path we want pre-warmed.
    private static func makeBlankImageData() -> Data? {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.clear.set()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
