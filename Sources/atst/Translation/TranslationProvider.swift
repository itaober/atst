import Foundation

enum TranslationInput {
    static let maxBytes = 256_000
}

/// Stable identifier for a translation provider. Doubles as a cache key
/// segment and a settings-persistence key.
enum TranslationProviderID: String, Codable, CaseIterable, Hashable {
    /// OpenAI-compatible Chat Completions endpoint (user-configured).
    case ai
    /// Built-in Google Translate adapter (unofficial public endpoint).
    case google
    /// Built-in Microsoft Translator adapter (unofficial edge endpoint).
    case microsoft
    case azure
    case googleCloud
    case deepL
    case glossary
}

/// Single emission of a `TranslationProvider.translate(...)` stream.
///
/// - `output` is a snapshot of what's known so far. For non-streaming
///   providers there is exactly one emission with `isFinal == true`. For
///   streaming (AI) providers each delta carries the cumulative parsed
///   output; only the last emission has `isFinal == true`.
/// - `raw` carries the underlying text accumulated so far (mostly useful for
///   AI parsing). Empty for non-streaming providers.
struct TranslationProviderEmission: Equatable {
    var output: TranslationOutput
    var raw: String
    var isFinal: Bool
}

protocol TranslationProvider: Sendable {
    /// Stable identifier — drives cache keys and UI badges.
    var id: TranslationProviderID { get }
    /// Human-readable name shown in the tooltip header (e.g. "Google",
    /// "gpt-4o", "Microsoft").
    var displayName: String { get }
    /// Optional model identifier (only AI sets this — APIs leave it nil).
    var modelHint: String? { get }

    /// Translate `text`. Implementations should:
    ///   - emit at least one final emission on success;
    ///   - propagate errors via stream termination (`throw`);
    ///   - respect Task cancellation.
    /// The target language is bound at provider construction time —
    /// each impl normalises it internally (BCP-47 for HTTP APIs, freeform
    /// prompt text for AI).
    func translate(text: String) -> AsyncThrowingStream<TranslationProviderEmission, Error>
}
