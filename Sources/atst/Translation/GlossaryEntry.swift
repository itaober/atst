import Foundation

struct GlossaryEntry: Codable, Equatable, Identifiable {
    struct ID: Hashable {
        let source: String
        let language: String
    }

    let source: String
    let translation: String
    let targetLanguage: String

    var id: ID { ID(source: source, language: LanguageCode.bcp47(from: targetLanguage) ?? targetLanguage) }

    static let capacity = 500

    static func normalized(_ entries: [Self]) -> [Self] {
        var seen = Set<ID>()
        var result = [Self]()
        for entry in entries {
            let source = entry.source.trimmingCharacters(in: .whitespacesAndNewlines)
            let translation = entry.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard canSave(source), !translation.isEmpty, translation.count <= 240,
                  translation.utf8.count <= 1_024, !translation.contains(where: \.isNewline),
                  LanguageCode.bcp47(from: entry.targetLanguage) != nil else { continue }
            let term = Self(source: source, translation: translation, targetLanguage: entry.targetLanguage)
            if seen.insert(term.id).inserted { result.append(term) }
            if result.count == capacity { break }
        }
        return result
    }

    static func canSave(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 80 && text.utf8.count <= 512 && !text.contains(where: \.isNewline)
    }

    func matches(_ text: String, target: String) -> Bool {
        id == ID(source: text, language: LanguageCode.bcp47(from: target) ?? target)
    }
}

extension AppConfiguration {
    mutating func saveTerm(_ term: GlossaryEntry, replacing edited: GlossaryEntry.ID? = nil) {
        glossary.removeAll { $0.id == term.id || $0.id == edited }
        glossary.insert(term, at: 0)
    }
}
