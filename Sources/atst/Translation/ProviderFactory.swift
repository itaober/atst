import Foundation

enum ProviderFactory {
    static func make(_ id: TranslationProviderID, _ config: AppConfiguration) -> (any TranslationProvider)? {
        let source = config.sourceLanguage
        let target = config.targetLanguage
        switch id {
        case .ai: return OpenAIProvider(configuration: config)
        case .google: return GoogleProvider(sourceLanguage: source, targetLanguage: target)
        case .microsoft: return MicrosoftProvider(sourceLanguage: source, targetLanguage: target)
        case .azure:
            return CloudProvider(
                service: .azure(region: config.azureRegion), sourceLanguage: source, targetLanguage: target, access: config.azureKey
            )
        case .googleCloud:
            return CloudProvider(
                service: .googleCloud, sourceLanguage: source, targetLanguage: target, access: config.googleCloudKey
            )
        case .deepL:
            return CloudProvider(
                service: .deepL(pro: config.deepLPro), sourceLanguage: source, targetLanguage: target, access: config.deepLKey
            )
        case .glossary: return nil
        }
    }
}
