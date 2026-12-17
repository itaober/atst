import CryptoKit
import Foundation

@MainActor
final class TranslationCache: ObservableObject {
    static let shared = TranslationCache()

    enum Source: String, Codable, Equatable {
        case ai
        case api
    }

    struct CacheInfo: Equatable {
        let cachedAt: Date
        let source: Source
    }

    struct Entry: Codable, Equatable {
        let key: String
        let source: Source
        let createdAt: Date
        var lastUsedAt: Date
        let output: TranslationOutput
    }

    @Published private(set) var aiCount = 0
    @Published private(set) var apiCount = 0
    @Published private(set) var totalBytes = 0

    private static let keyVersion = "v3|"
    private let storageQueue = DispatchQueue(label: "atst.cache", qos: .utility)
    private let storageURL: URL
    private var saveDebounceTask: Task<Void, Never>?
    private var entries: [String: Entry] = [:]
    private var enabled = true
    private var maxEntries = 2000
    private var ttl: TimeInterval = 90 * 24 * 3600

    convenience init() {
        let dir = FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent(Branding.bundleIdentifier, isDirectory: true)
        self.init(directory: dir)
    }

    init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        storageURL = directory.appendingPathComponent("translations.json")
        loadFromDisk()
    }

    func configure(enabled: Bool, ttlDays: Int, maxEntries: Int) {
        self.enabled = enabled
        self.ttl = TimeInterval(max(1, ttlDays)) * 24 * 3600
        self.maxEntries = max(1, maxEntries)
        let count = entries.count
        let now = Date()
        entries = entries.filter { now.timeIntervalSince($0.value.createdAt) <= ttl }
        evictIfNeeded()
        if count != entries.count {
            updateCounts()
            scheduleSave()
        }
    }

    static func makeAIKey(text: String, configuration: AppConfiguration) -> String {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = OpenAIProvider(configuration: configuration).buildPromptRequest(for: source)
        return makeKey([
            "ai",
            configuration.chatCompletionsURL?.absoluteString ?? "",
            configuration.textModel.trimmingCharacters(in: .whitespacesAndNewlines),
            configuration.targetLanguage,
            request.systemContent,
            request.userContent
        ])
    }

    static func makeProviderKey(
        providerID: TranslationProviderID, text: String, sourceLanguage: String? = nil, targetLanguage: String
    ) -> String {
        let fields = [providerID.rawValue, targetLanguage, text.trimmingCharacters(in: .whitespacesAndNewlines)]
        return makeKey(fields + (sourceLanguage.map { [$0] } ?? []))
    }

    private static func makeKey(_ fields: [String]) -> String {
        let payload = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return keyVersion + Data(SHA256.hash(data: Data(payload.utf8))).base64EncodedString()
    }

    func get(key: String) -> Entry? {
        guard enabled, var entry = entries[key] else { return nil }
        if Date().timeIntervalSince(entry.createdAt) > ttl {
            entries.removeValue(forKey: key)
            updateCounts()
            scheduleSave()
            return nil
        }
        entry.lastUsedAt = Date()
        entries[key] = entry
        scheduleSave()
        return entry
    }

    func put(key: String, source: Source, output: TranslationOutput) {
        guard enabled, !output.items.isEmpty, !output.untranslatable else { return }
        let now = Date()
        entries[key] = Entry(key: key, source: source, createdAt: now, lastUsedAt: now, output: output)
        evictIfNeeded()
        updateCounts()
        scheduleSave()
    }

    func clear() {
        saveDebounceTask?.cancel()
        entries.removeAll()
        updateCounts()
        totalBytes = 0
        let url = storageURL
        // A pending write must finish before the on-disk cache is cleared.
        storageQueue.sync { try? FileManager.default.removeItem(at: url) }
    }

    private func evictIfNeeded() {
        guard entries.count > maxEntries else { return }
        let excess = entries.count - maxEntries
        let sortedByLRU = entries.values.sorted { $0.lastUsedAt < $1.lastUsedAt }
        for victim in sortedByLRU.prefix(excess) {
            entries.removeValue(forKey: victim.key)
        }
    }

    private func updateCounts() {
        let ai = entries.values.lazy.filter { $0.source == .ai }.count
        if aiCount != ai { aiCount = ai }
        let api = entries.count - ai
        if apiCount != api { apiCount = api }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        guard let decoded = try? JSONDecoder().decode([Entry].self, from: data) else {
            AppLogger.log("cache load failed")
            return
        }
        for entry in decoded where entry.key.hasPrefix(Self.keyVersion) && !entry.output.items.isEmpty {
            if let existing = entries[entry.key], existing.createdAt > entry.createdAt { continue }
            entries[entry.key] = entry
        }
        if entries.isEmpty {
            clear()
            return
        }
        totalBytes = data.count
        updateCounts()
        if entries.count < decoded.count { scheduleSave() }
    }

    private func scheduleSave() {
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            let snapshot = Array(entries.values)
            let url = storageURL
            let size: Int? = await withCheckedContinuation { continuation in
                self.storageQueue.async {
                    do {
                        let data = try JSONEncoder().encode(snapshot)
                        try data.write(to: url, options: .atomic)
                        continuation.resume(returning: data.count)
                    } catch {
                        continuation.resume(returning: nil)
                    }
                }
            }
            if !Task.isCancelled, let size { totalBytes = size }
        }
    }
}
