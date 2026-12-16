import Foundation

enum ProviderFactory {
    static func make(_ id: TranslationProviderID, _ config: AppConfiguration) -> (any TranslationProvider)? {
        let target = config.targetLanguage
        switch id {
        case .ai: return OpenAIProvider(configuration: config)
        case .google: return GoogleProvider(targetLanguage: target)
        case .microsoft: return MicrosoftProvider(targetLanguage: target)
        case .azure:
            return CloudProvider(service: .azure(region: config.azureRegion), targetLanguage: target, access: config.azureKey)
        case .googleCloud:
            return CloudProvider(service: .googleCloud, targetLanguage: target, access: config.googleCloudKey)
        case .deepL:
            return CloudProvider(service: .deepL(pro: config.deepLPro), targetLanguage: target, access: config.deepLKey)
        case .glossary: return nil
        }
    }
}
