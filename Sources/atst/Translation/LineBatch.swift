import Foundation

struct LineBatch {
    private let lines: [String]
    private let indices: [Int]

    init(text: String) {
        let split = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        lines = split
        indices = split.indices.filter { !split[$0].trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var payload: [String] { indices.map { lines[$0] } }

    func merge(_ translated: [String]) -> String? {
        guard translated.count == indices.count else { return nil }
        var result = lines
        for (index, value) in zip(indices, translated) {
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            result[index] = value
        }
        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func translated(maxBytes: Int, maxLines: Int, send: ([String]) async throws -> [String]) async throws -> String {
        guard maxBytes > 0, maxLines > 0, !indices.isEmpty else { throw AppError.emptyTranslation }
        var parts: [(index: Int, text: String)] = []
        var results = Array(repeating: "", count: indices.count)
        var bytes = 0

        func flush() async throws {
            try Task.checkCancellation()
            let translations = try await send(parts.map(\.text))
            guard translations.count == parts.count else { throw AppError.emptyTranslation }
            for (part, value) in zip(parts, translations) {
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw AppError.emptyTranslation
                }
                if !results[part.index].isEmpty, part.text.first?.isWhitespace == true,
                   value.first?.isWhitespace == false, results[part.index].last?.isWhitespace == false {
                    results[part.index].append(" ")
                }
                results[part.index] += value
            }
            parts.removeAll(keepingCapacity: true)
            bytes = 0
        }

        for (i, line) in payload.enumerated() {
            var remaining = line[...]
            while !remaining.isEmpty {
                let prefix = remaining.utf8.prefix(maxBytes)
                var end = prefix.endIndex
                while end > remaining.startIndex && end.samePosition(in: line) == nil {
                    end = remaining.utf8.index(before: end)
                }
                guard end > remaining.startIndex else { throw AppError.textTooLong }
                if end != remaining.endIndex,
                   let space = remaining[..<end].lastIndex(where: \.isWhitespace),
                   remaining[..<space].utf8.count > maxBytes / 2 {
                    end = space
                }
                let part = String(remaining[..<end])
                if !parts.isEmpty && (parts.count >= maxLines || bytes + 1 + part.utf8.count > maxBytes) {
                    try await flush()
                }
                bytes += part.utf8.count + (parts.isEmpty ? 0 : 1)
                parts.append((i, part))
                remaining = remaining[end...]
            }
        }
        if !parts.isEmpty { try await flush() }
        guard let result = merge(results) else { throw AppError.emptyTranslation }
        return result
    }
}
