import Combine
import Foundation
import Security

struct TranslationAccess: Codable, Equatable {
    var aiEndpoint: String?
    var ai = ""
    var azure = ""
    var googleCloud = ""
    var deepL = ""
}

protocol TranslationAccessStore {
    func read() throws -> TranslationAccess
    func write(_ value: TranslationAccess) throws
}

private struct TranslationKeychain: TranslationAccessStore {
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Branding.bundleIdentifier,
            kSecAttrAccount as String: "translation-services"
        ]
    }

    func read() throws -> TranslationAccess {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return TranslationAccess() }
        guard status == errSecSuccess, let data = result as? Data,
              let access = try? JSONDecoder().decode(TranslationAccess.self, from: data)
        else { throw SettingsError.keychain }
        return access
    }

    func write(_ value: TranslationAccess) throws {
        if value == TranslationAccess() {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw SettingsError.keychain }
            return
        }
        let data = try JSONEncoder().encode(value)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SettingsError.keychain }
    }
}

enum SettingsError: LocalizedError {
    case keychain, unreadable, invalidAddress

    var errorDescription: String? {
        switch self {
        case .keychain:
            return L.pick("Allow Keychain access, then retry.", "请允许访问钥匙串后重试")
        case .unreadable:
            return L.pick("Unable to load saved settings.", "无法读取已存设置")
        case .invalidAddress:
            return L.pick("Enter a valid AI service address.", "请填写有效的 AI 地址")
        }
    }
}

struct LaunchOverrides {
    private typealias Field = WritableKeyPath<AppConfiguration, String>
    private let entries: [(Field, String)]

    init(environment: [String: String] = [:]) {
        let fields: [(String, Field)] = [
            ("ATST_AI_BASE_URL", \.baseURL),
            ("ATST_API_KEY", \.apiKey),
            ("ATST_TEXT_MODEL", \.textModel),
            ("ATST_SCREENSHOT_MODEL", \.screenshotModel),
            ("ATST_TARGET_LANGUAGE", \.targetLanguage)
        ]
        entries = fields.compactMap { name, field in
            guard let value = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return (field, value)
        }
    }

    var isEmpty: Bool { entries.isEmpty }

    func locks(_ field: KeyPath<AppConfiguration, String>) -> Bool {
        entries.contains { $0.0 == field }
    }

    func applying(to original: AppConfiguration) -> AppConfiguration {
        var result = original
        for (field, value) in entries {
            if field == \.targetLanguage {
                result.selectLanguage(value, reverse: false)
            } else {
                result[keyPath: field] = value
            }
        }
        return result
    }

    func removing(from edited: AppConfiguration, original: AppConfiguration) -> AppConfiguration {
        var result = edited
        for (field, _) in entries { result[keyPath: field] = original[keyPath: field] }
        if locks(\.targetLanguage) { result.secondaryTargetLanguage = original.secondaryTargetLanguage }
        if locks(\.apiKey) || locks(\.baseURL) {
            result.baseURL = original.baseURL
            result.access.ai = original.access.ai
            result.access.aiEndpoint = original.access.aiEndpoint
        }
        return result
    }
}

enum SettingsRoute: Hashable {
    case general, ai, online, glossary, translationPrompts
}

@MainActor
final class SettingsStore: ObservableObject {
    @Published private(set) var configuration: AppConfiguration
    @Published private(set) var lastSavedAt: Date?
    @Published private(set) var loadError: SettingsError?
    @Published var requestedPage: SettingsRoute?
    @Published var pendingTerm: GlossaryEntry?
    @Published var recordingShortcut = false
    let didOpenPanel = PassthroughSubject<Void, Never>()
    let didClosePanel = PassthroughSubject<Void, Never>()
    let overrides: LaunchOverrides

    private let defaults: UserDefaults?
    private let accessStore: (any TranslationAccessStore)?
    private var saved: AppConfiguration
    private static let lastSavedAtKey = "atst.configuration.lastSavedAt"

    init(configuration: AppConfiguration) {
        saved = configuration
        self.configuration = configuration
        overrides = LaunchOverrides()
        defaults = nil
        accessStore = nil
    }

    convenience init() {
        self.init(defaults: .standard, accessStore: TranslationKeychain(), environment: ProcessInfo.processInfo.environment)
    }

    init(defaults: UserDefaults, accessStore: any TranslationAccessStore, environment: [String: String]) {
        self.defaults = defaults
        self.accessStore = accessStore
        overrides = LaunchOverrides(environment: environment)
        saved = .defaultConfig
        configuration = saved
        reload()
    }

    func reload() {
        guard let defaults, let accessStore else { return }
        struct Legacy: Decodable { var apiKey: String? }
        let data = defaults.data(forKey: AppConfiguration.storageKey)
        do {
            var stored = try data.map { try JSONDecoder().decode(AppConfiguration.self, from: $0) } ?? .defaultConfig
            stored.access = try accessStore.read()
            if let data, let legacy = try JSONDecoder().decode(Legacy.self, from: data).apiKey {
                if !legacy.isEmpty {
                    stored.apiKey = legacy
                    try accessStore.write(stored.access)
                }
                defaults.set(try JSONEncoder().encode(stored), forKey: AppConfiguration.storageKey)
            }
            saved = stored
            configuration = overrides.applying(to: stored)
            lastSavedAt = defaults.object(forKey: Self.lastSavedAtKey) as? Date
            loadError = nil
        } catch {
            loadError = error as? SettingsError ?? .unreadable
            configuration.apiEnabled = false
            configuration.aiEnabled = false
        }
    }

    func save(_ updated: AppConfiguration) throws {
        if let loadError { throw loadError }
        var stored = overrides.removing(from: updated, original: saved)
        stored.clampLimits()
        stored.azureRegion = stored.azureRegion.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        stored.baseURL = stored.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stored.baseURL.isEmpty, stored.chatCompletionsURL == nil, stored.baseURL != saved.baseURL {
            throw SettingsError.invalidAddress
        }
        let effective = overrides.applying(to: stored)
        guard saved != stored else { return }
        let data = try JSONEncoder().encode(stored)
        if stored.access != saved.access {
            try accessStore?.write(stored.access)
        }
        defaults?.set(data, forKey: AppConfiguration.storageKey)
        saved = stored
        configuration = effective
        let now = Date()
        defaults?.set(now, forKey: Self.lastSavedAtKey)
        lastSavedAt = now
    }
}
