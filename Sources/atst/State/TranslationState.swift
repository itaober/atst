import Foundation

struct ImageConsent: Equatable {
    let id = UUID()
    let destination: String?
    let model: String
    let ocrEnabled: Bool
}

enum TranslationState: Equatable {
    case idle
    case input
    case glossary(GlossaryEntry)
    case imageConfirmation(ImageConsent)
    case text(TextSegments)
    case screenshotLoading(message: String, model: String, source: String)
    case screenshotStreaming(raw: String, output: TranslationOutput, model: String, source: String)
    case screenshotSuccess(output: TranslationOutput, source: String, model: String)
    case failure(DisplayError)
}

/// Languages picked in the header for one translation. nil follows detection
/// and the settings.
struct LanguageChoice: Equatable {
    var source: String?
    var target: String?
}

struct TextSegments: Equatable {
    var source: String
    var api: [ProviderSegment]
    var ai: ProviderSegment?
    var ocrLines: String? = nil
    var bothDisabled: Bool { api.isEmpty && ai == nil }
    var sourceLanguage: String? = nil
    var targetLanguage: String = ""
    var choice = LanguageChoice()

    var hasAnyContent: Bool {
        if let ai = ai, ai.state.hasContent { return true }
        return api.contains { $0.state.hasContent }
    }

    var hasAnyTerminalSuccess: Bool {
        if let ai = ai, case .success = ai.state { return true }
        return api.contains { if case .success = $0.state { return true } else { return false } }
    }

    var allSegments: [ProviderSegment] {
        if let ai = ai { return api + [ai] }
        return api
    }
}

struct ProviderSegment: Equatable, Identifiable {
    let id: TranslationProviderID
    let displayName: String
    let modelHint: String?
    var state: SegmentState
    var consecutiveFailures: Int = 0
}

enum SegmentState: Equatable {
    case loading
    case streaming(raw: String, output: TranslationOutput)
    case success(output: TranslationOutput, latencyMs: Int?, fromCache: Bool, cacheInfo: TranslationCache.CacheInfo?)
    case failure(DisplayError)

    var hasContent: Bool {
        switch self {
        case .streaming(_, let output): return !output.items.isEmpty
        case .success(let output, _, _, _): return !output.items.isEmpty
        case .loading, .failure: return false
        }
    }

    var output: TranslationOutput {
        switch self {
        case .streaming(_, let output): return output
        case .success(let output, _, _, _): return output
        case .loading, .failure: return .empty
        }
    }
}

extension TranslationState {
    var hasUnfinishedWork: Bool {
        switch self {
        case .input, .glossary, .imageConfirmation, .screenshotLoading, .screenshotStreaming:
            return true
        case .text(let segments):
            return segments.allSegments.contains {
                switch $0.state {
                case .loading, .streaming: return true
                case .success, .failure: return false
                }
            }
        case .idle, .screenshotSuccess, .failure:
            return false
        }
    }

    var canPin: Bool {
        switch self {
        case .text(let segments):
            return segments.hasAnyContent
        case .screenshotStreaming(_, let output, _, _):
            return !output.result.isEmpty
        case .screenshotSuccess:
            return true
        case .idle, .input, .glossary, .imageConfirmation, .screenshotLoading, .failure:
            return false
        }
    }

    var takesTyping: Bool {
        switch self {
        case .input, .glossary: return true
        default: return false
        }
    }

    var sourceText: String {
        switch self {
        case .text(let segments): return segments.source
        case .glossary(let term): return term.source
        case .screenshotLoading(_, _, let source),
             .screenshotStreaming(_, _, _, let source),
             .screenshotSuccess(_, let source, _):
            return source
        case .idle, .input, .imageConfirmation, .failure: return ""
        }
    }

    var currentOutput: TranslationOutput {
        switch self {
        case .text(let segments):
            if let ai = segments.ai {
                let output = ai.state.output
                if !output.items.isEmpty { return output }
            }
            for segment in segments.api {
                let output = segment.state.output
                if !output.items.isEmpty { return output }
            }
            return .empty
        case .screenshotStreaming(_, let output, _, _),
             .screenshotSuccess(let output, _, _):
            return output
        case .idle, .input, .glossary, .imageConfirmation, .screenshotLoading, .failure:
            return .empty
        }
    }
}

struct DisplayError: Equatable {
    var title: String
    var message: String?
    var canRetake = false
    var isFixedInSettings = false
    var permission: Permission?

    init(_ error: Error) {
        let fallback = L.pick("Something went wrong", "出错了")
        if let localizedError = error as? AppError {
            switch localizedError {
            case .screenshotFailed, .noScreenshotText, .visionModelUnsupported: canRetake = true
            case .accessibilityPermissionRequired: permission = .accessibility
            case .screenRecordingPermissionRequired: permission = .screenRecording
            default: break
            }
            title = localizedError.errorDescription ?? fallback
            message = localizedError.recoverySuggestion
            isFixedInSettings = localizedError.isFixedInSettings
        } else {
            title = fallback
            message = L.pick("Try again.", "请重试。")
        }
    }
}

struct ResultExpansion: Equatable {
    var source = ""
    var showsDescription = false
    var showsRecognisedLines = false
}
