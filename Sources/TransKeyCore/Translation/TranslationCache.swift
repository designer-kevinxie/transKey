import Foundation

/// Thread-safe LRU cache with TTL for near-instant re-translation when toggling EN <-> JA or retyping.
public actor TranslationCache {
    public struct CacheKey: Hashable, Sendable {
        public let text: String
        public let target: TargetLanguage
        public let tone: TranslationTone
        public let engine: TranslationEngineKind
        public let glossaryHash: Int
    }

    private struct Entry {
        let result: TranslationResult
        let timestamp: Date
    }

    private var storage: [CacheKey: Entry] = [:]
    private var accessOrder: [CacheKey] = []
    private let maxEntries: Int
    private let ttlSeconds: TimeInterval

    public init(maxEntries: Int = 256, ttlSeconds: TimeInterval = 1800) {
        self.maxEntries = maxEntries
        self.ttlSeconds = ttlSeconds
    }

    public func get(_ key: CacheKey) -> TranslationResult? {
        guard let entry = storage[key] else { return nil }
        if Date().timeIntervalSince(entry.timestamp) > ttlSeconds {
            storage.removeValue(forKey: key)
            accessOrder.removeAll { $0 == key }
            return nil
        }
        touch(key)
        return TranslationResult(
            sourceText: entry.result.sourceText,
            detectedSource: entry.result.detectedSource,
            targetLanguage: entry.result.targetLanguage,
            tone: entry.result.tone,
            candidates: entry.result.candidates,
            engineUsed: entry.result.engineUsed,
            latencyMs: 0,
            fromCache: true,
            fallbackNotice: entry.result.fallbackNotice
        )
    }

    public func set(_ key: CacheKey, result: TranslationResult) {
        storage[key] = Entry(result: result, timestamp: Date())
        touch(key)
        while accessOrder.count > maxEntries {
            let oldest = accessOrder.removeFirst()
            storage.removeValue(forKey: oldest)
        }
    }

    public func clear() {
        storage.removeAll()
        accessOrder.removeAll()
    }

    private func touch(_ key: CacheKey) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }
}
