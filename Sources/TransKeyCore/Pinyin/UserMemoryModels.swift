import Foundation

/// A single learned Chinese word/phrase preference stored in the user's local memory.
public struct UserMemoryEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(pinyin)\t\(text)" }
    /// Space-separated lowercase pinyin syllables (e.g. "yi jian").
    public let pinyin: String
    /// Chinese Hanzi text (e.g. "译键").
    public let text: String
    /// Number of times the user selected or committed this entry.
    public var count: Int
    /// Most recent timestamp when this entry was used.
    public var lastUsedAt: Date
    /// If pinned by the user, always ranks at the very top for its pinyin.
    public var isPinned: Bool

    public init(
        pinyin: String,
        text: String,
        count: Int = 1,
        lastUsedAt: Date = Date(),
        isPinned: Bool = false
    ) {
        self.pinyin = pinyin
        self.text = text
        self.count = count
        self.lastUsedAt = lastUsedAt
        self.isPinned = isPinned
    }

    /// Computes an adaptive frecency (frequency + exponential recency decay) boost weight.
    /// - Fresh selections immediately jump near/to #1.
    /// - Repeatedly used words permanently outrank generic base dictionary defaults.
    /// - Rare one-off typos naturally decay over ~3 weeks.
    public func frecencyBoost(now: Date = Date()) -> Int {
        if isPinned {
            return 1_200_000 + count * 1_000
        }
        let ageSeconds = max(0, now.timeIntervalSince(lastUsedAt))
        let ageDays = ageSeconds / 86_400.0
        // Smooth exponential decay with ~21-day half-life
        let recencyFactor = exp(-ageDays / 30.0)

        // Immediate promotion on first selection + strong compounding on repeated usage
        let frequencyScore = Double(min(count, 200)) * 55_000.0 + log(Double(count) + 1.0) * 65_000.0
        let recencyScore = 95_000.0 * recencyFactor
        return Int(frequencyScore + recencyScore)
    }
}

/// A learned bigram transition (`previousText` -> `nextPinyin` -> `nextText`)
/// enabling context-aware candidate promotion (e.g. after "明天" -> "kai hui" boosts "开会").
public struct UserBigramEntry: Codable, Equatable, Sendable {
    public let previousText: String
    public let nextPinyin: String
    public let nextText: String
    public var count: Int
    public var lastUsedAt: Date

    public init(
        previousText: String,
        nextPinyin: String,
        nextText: String,
        count: Int = 1,
        lastUsedAt: Date = Date()
    ) {
        self.previousText = previousText
        self.nextPinyin = nextPinyin
        self.nextText = nextText
        self.count = count
        self.lastUsedAt = lastUsedAt
    }

    public func contextBoost(now: Date = Date()) -> Int {
        let ageDays = max(0, now.timeIntervalSince(lastUsedAt)) / 86_400.0
        let decay = exp(-ageDays / 30.0)
        return Int((Double(min(count, 50)) * 40_000.0 + 75_000.0) * decay)
    }
}

/// On-disk JSON envelope for `user_memory.json`.
public struct UserMemorySnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 2

    public var version: Int
    public var entries: [UserMemoryEntry]
    public var bigrams: [UserBigramEntry]

    public init(
        version: Int = UserMemorySnapshot.currentVersion,
        entries: [UserMemoryEntry] = [],
        bigrams: [UserBigramEntry] = []
    ) {
        self.version = version
        self.entries = entries
        self.bigrams = bigrams
    }
}
