import Foundation

struct TranslationOutput: Equatable, Codable {
    /// The concatenated translation; for multi-meaning results this is `items` joined by newline,
    /// so a single "Copy" still produces sensible text. UI should render `items` when length > 1.
    var result: String
    /// One or more meanings. Always non-empty for a successful parse.
    var items: [String]
    var phonetic: String?
    var description: String?
    /// True when the model signaled `<atst-translatable>false</atst-translatable>`
    /// — input has no meaningful translation (proper noun / brand / code
    /// identifier / already-target-language). Callers skip caching those
    /// entries. Default `false` of this Swift field means "translatable"
    /// (no flag = normal translation).
    var untranslatable: Bool = false

    static let empty = TranslationOutput(result: "", items: [], phonetic: nil, description: nil, untranslatable: false)

    var hasPhonetic: Bool { !(phonetic ?? "").isEmpty }
    var hasDescription: Bool { !(description ?? "").isEmpty }
}

enum TranslationOutputParser {
    static func parse(_ raw: String) -> TranslationOutput {
        (try? parse(raw, preview: true)) ?? .empty
    }

    static func parseFinal(_ raw: String) throws -> TranslationOutput {
        try parse(raw, preview: false)
    }

    static func parseScreenshot(_ raw: String) throws -> TranslationOutput {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines) == "<atst-no-text/>" {
            throw AppError.noScreenshotText
        }
        return try parseFinal(raw)
    }

    // Only atst tags are markup. Source code, HTML fragments and ampersands
    // in the translated content must stay literal. A reply counts as complete
    // once every tag is closed; the optional tags may sit anywhere around the
    // items, because models do not always keep them after the result.
    private static func parse(_ raw: String, preview: Bool) throws -> TranslationOutput {
        var rest = raw.drop(while: \.isWhitespace)

        func reject(_ reason: String) -> AppError {
            if !preview { AppLogger.note("AI reply rejected: \(reason)") }
            return .aiReplyMalformed
        }

        func consume(_ tag: String) -> Bool {
            guard rest.hasPrefix(tag) else { return false }
            rest = rest.dropFirst(tag.count).drop(while: \.isWhitespace)
            return true
        }

        func read(until closing: String, showPartial: Bool = false) throws -> String {
            let content: Substring
            if let end = rest.range(of: closing) {
                content = rest[..<end.lowerBound]
                rest = rest[end.upperBound...].drop(while: \.isWhitespace)
            } else if preview {
                var partial = rest
                if let cut = partial.lastIndex(of: "<"), closing.hasPrefix(partial[cut...]) {
                    partial = partial[..<cut]
                }
                content = showPartial ? partial : ""
                rest = ""
            } else {
                throw reject("unclosed tag")
            }
            guard !content.contains("<atst-"), !content.contains("</atst-") else {
                throw reject("nested tag")
            }
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        enum Position { case before, inside, after }
        let optional = ["atst-phonetic", "atst-desc", "atst-translatable"]
        var position = Position.before
        var items: [String] = []
        var extras: [String: String] = [:]

        scan: while !rest.isEmpty {
            if position == .before, consume("<atst-result>") {
                position = .inside
            } else if position == .inside, consume("<atst-item>") {
                let item = try read(until: "</atst-item>", showPartial: true)
                if !item.isEmpty { items.append(item) }
            } else if position == .inside, consume("</atst-result>") {
                position = .after
            } else if let tag = optional.first(where: { consume("<\($0)>") }) {
                guard extras[tag] == nil else {
                    if preview { break scan }
                    throw reject("repeated optional tag")
                }
                extras[tag] = try read(until: "</\(tag)>")
            } else {
                if preview { break scan }
                throw reject(position == .before ? "text before the result" : "unexpected text")
            }
        }

        var result = TranslationOutput(result: items.joined(separator: "\n"), items: items, phonetic: nil, description: nil)
        if !preview {
            guard position == .after else { throw reject("unclosed result") }
            guard !items.isEmpty else { throw reject("no translation") }
        }
        for (tag, value) in extras where !value.isEmpty || (tag == "atst-translatable" && !preview) {
            switch tag {
            case "atst-phonetic": result.phonetic = value
            case "atst-desc": result.description = value
            default:
                guard ["true", "false"].contains(value.lowercased()) else {
                    if preview { continue }
                    throw reject("invalid translatable flag")
                }
                result.untranslatable = value.lowercased() == "false"
            }
        }
        return result
    }
}
