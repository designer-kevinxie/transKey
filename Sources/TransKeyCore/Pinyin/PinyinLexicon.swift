import Foundation

/// A candidate word or phrase stored in the lexicon.
public struct LexiconWord: Equatable, Sendable {
    public let text: String
    public let weight: Int
    public let pinyin: String
    public let isFromUserMemory: Bool

    public init(text: String, weight: Int, pinyin: String, isFromUserMemory: Bool = false) {
        self.text = text
        self.weight = weight
        self.pinyin = pinyin
        self.isFromUserMemory = isFromUserMemory
    }
}

private final class PinyinLexiconBundleToken {}

/// Notification posted on the main queue whenever user memory entries change so Settings UI stays live.
public extension Notification.Name {
    static let transKeyUserMemoryDidChange = Notification.Name("com.transkey.userMemoryDidChange")
}

/// High-performance in-memory Pinyin lexicon supporting:
/// - Exact syllable sequence lookups (`ming tian` -> `明天`)
/// - Jianpin (initial abbreviation) lookups (`m t` -> `明天`, `n h` -> `你好`)
/// - Prefix lookups for partial tail syllables (`ming ti` -> `明天`)
/// - Persistent adaptive User Memory (Frecency + Compound Phrase Learning + Bigram Context Prediction + Pinning)
public final class PinyinLexicon: @unchecked Sendable {
    public static let shared: PinyinLexicon = {
        let lexicon = PinyinLexicon()
        lexicon.loadBundledDictionary()
        lexicon.loadUserMemory()
        return lexicon
    }()

    /// Base dictionary maps (immutable after loadBundledDictionary/loadFromTSV)
    private var exactMap: [String: [LexiconWord]] = [:]
    private var jianpinMap: [String: [LexiconWord]] = [:]
    private var singlePrefixMap: [String: [LexiconWord]] = [:]

    /// Dynamic user memory overlay (kept separate from base dict so deleting/clearing memory is 100% clean)
    private var userEntries: [String: UserMemoryEntry] = [:]               // "\(pinyin)\t\(text)" -> entry
    private var userExactIndex: [String: [String]] = [:]                   // pinyin -> [entryKey]
    private var userJianpinIndex: [String: [String]] = [:]                 // jianpin -> [entryKey]
    private var userBigrams: [String: UserBigramEntry] = [:]               // "\(prev)\t\(nextPy)\t\(nextText)" -> entry
    private var userBigramIndex: [String: [String]] = [:]                  // "\(prev)\t\(nextPy)" -> [bigramKey]

    private let lock = NSLock()
    private let saveQueue = DispatchQueue(label: "com.transkey.userMemory.io", qos: .utility)
    private let memoryFileURL: URL?
    private let legacyFreqURL: URL?

    private let maxStoredEntries = 5000
    private let maxStoredBigrams = 5000

    public var memoryFilePath: String? {
        memoryFileURL?.path
    }

    public init(userDictURL: URL? = nil, persistToDisk: Bool = true) {
        if !persistToDisk {
            self.memoryFileURL = nil
            self.legacyFreqURL = nil
        } else if let userDictURL {
            self.memoryFileURL = userDictURL
            self.legacyFreqURL = nil
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            let dir = appSupport?.appendingPathComponent("TransKey", isDirectory: true)
            self.memoryFileURL = dir?.appendingPathComponent("user_memory.json")
            self.legacyFreqURL = dir?.appendingPathComponent("user_freq.json")
        }
    }

    public func loadBundledDictionary() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle(for: PinyinLexiconBundleToken.self)
        #endif

        guard let url = bundle.url(forResource: "pinyin_lexicon", withExtension: "tsv"),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            loadFromTSV("ni hao\t你好\t195000\nwo\t我\t198000\nni\t你\t190000\nhao\t好\t172000\n")
            return
        }
        loadFromTSV(content)
    }

    public func loadFromTSV(_ content: String) {
        var newExact: [String: [LexiconWord]] = [:]
        var newJianpin: [String: [LexiconWord]] = [:]
        var newSinglePrefix: [String: [LexiconWord]] = [:]

        content.enumerateLines { line, _ in
            guard !line.isEmpty else { return }
            let parts = line.split(separator: "\t")
            guard parts.count >= 3, let weight = Int(parts[2]) else { return }
            let pinyin = String(parts[0])
            let text = String(parts[1])
            let word = LexiconWord(text: text, weight: weight, pinyin: pinyin)

            newExact[pinyin, default: []].append(word)

            let syllables = pinyin.split(separator: " ")
            if syllables.count >= 2 && syllables.count <= 6 {
                for jpKey in Self.jianpinKeys(for: syllables.map(String.init)) {
                    newJianpin[jpKey, default: []].append(word)
                }
            } else if syllables.count == 1 && weight >= 12000 {
                var prefix = ""
                for ch in pinyin.dropLast() {
                    prefix.append(ch)
                    newSinglePrefix[prefix, default: []].append(word)
                }
            }
        }

        for key in newExact.keys {
            newExact[key]?.sort { $0.weight > $1.weight }
        }
        for key in newJianpin.keys {
            newJianpin[key]?.sort { $0.weight > $1.weight }
            if let arr = newJianpin[key], arr.count > 14 {
                newJianpin[key] = Array(arr.prefix(14))
            }
        }
        for key in newSinglePrefix.keys {
            newSinglePrefix[key]?.sort { $0.weight > $1.weight }
            if let arr = newSinglePrefix[key], arr.count > 14 {
                newSinglePrefix[key] = Array(arr.prefix(14))
            }
        }

        lock.lock()
        exactMap = newExact
        jianpinMap = newJianpin
        singlePrefixMap = newSinglePrefix
        lock.unlock()
    }

    // MARK: - Queries (with Frecency & Bigram Context Memory)

    public func exactMatches(
        for syllables: [String],
        fuzzy: Bool = false,
        previousContext: String? = nil,
        useMemory: Bool = true,
        now: Date = Date()
    ) -> [LexiconWord] {
        guard !syllables.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }

        let key = syllables.joined(separator: " ")
        var combined = mergedExactLocked(forKey: key, previousContext: previousContext, useMemory: useMemory, now: now)

        if fuzzy && syllables.count <= 2 {
            if syllables.count == 1 {
                for variant in PinyinTable.fuzzyVariants(of: syllables[0]) where variant != syllables[0] {
                    let extra = mergedExactLocked(forKey: variant, previousContext: previousContext, useMemory: useMemory, now: now)
                    combined.append(contentsOf: extra.map {
                        LexiconWord(text: $0.text, weight: $0.weight - 4000, pinyin: $0.pinyin, isFromUserMemory: $0.isFromUserMemory)
                    })
                }
            } else if syllables.count == 2 {
                let v0 = PinyinTable.fuzzyVariants(of: syllables[0])
                let v1 = PinyinTable.fuzzyVariants(of: syllables[1])
                for a in v0 {
                    for b in v1 where !(a == syllables[0] && b == syllables[1]) {
                        let fk = "\(a) \(b)"
                        let extra = mergedExactLocked(forKey: fk, previousContext: previousContext, useMemory: useMemory, now: now)
                        combined.append(contentsOf: extra.map {
                            LexiconWord(text: $0.text, weight: $0.weight - 5000, pinyin: $0.pinyin, isFromUserMemory: $0.isFromUserMemory)
                        })
                    }
                }
            }
            combined.sort { $0.weight > $1.weight }
        }

        return deduplicate(combined)
    }

    public func jianpinMatches(
        for initials: [String],
        previousContext: String? = nil,
        useMemory: Bool = true,
        now: Date = Date()
    ) -> [LexiconWord] {
        guard initials.count >= 2 else { return [] }
        lock.lock()
        defer { lock.unlock() }

        let key = initials.joined(separator: " ")
        var pool = jianpinMap[key] ?? []

        if useMemory, let memKeys = userJianpinIndex[key] {
            var existingTexts = Set(pool.map(\.text))
            for memKey in memKeys {
                if let entry = userEntries[memKey], existingTexts.insert(entry.text).inserted {
                    pool.append(LexiconWord(text: entry.text, weight: 95_000, pinyin: entry.pinyin, isFromUserMemory: true))
                }
            }
        }

        let ranked = applyMemoryBoostsLocked(pool, previousContext: previousContext, useMemory: useMemory, now: now)
        return deduplicate(ranked)
    }

    public func singlePrefixMatches(
        for prefix: String,
        previousContext: String? = nil,
        useMemory: Bool = true,
        now: Date = Date()
    ) -> [LexiconWord] {
        guard !prefix.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }

        let pool = singlePrefixMap[prefix] ?? []
        let ranked = applyMemoryBoostsLocked(pool, previousContext: previousContext, useMemory: useMemory, now: now)
        return deduplicate(ranked)
    }

    // MARK: - Learning & Memory Management

    /// Records a user selection (word, single char, or composed phrase) and optional bigram context.
    public func recordSelection(
        pinyin: String,
        text: String,
        previousContext: String? = nil,
        now: Date = Date()
    ) {
        let normPinyin = Self.normalizePinyin(pinyin)
        let normText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normPinyin.isEmpty, !normText.isEmpty, Self.isPureHanzi(normText) else { return }

        let key = "\(normPinyin)\t\(normText)"
        lock.lock()
        if var existing = userEntries[key] {
            existing.count += 1
            existing.lastUsedAt = now
            userEntries[key] = existing
        } else {
            let entry = UserMemoryEntry(pinyin: normPinyin, text: normText, count: 1, lastUsedAt: now, isPinned: false)
            userEntries[key] = entry
            indexUserEntryLocked(entry, key: key)
        }

        // Record bigram transitions against the trailing 1–2 characters of previousContext
        if let prev = previousContext, !prev.isEmpty {
            for prevSlice in Self.contextAnchors(from: prev) {
                let bgKey = "\(prevSlice)\t\(normPinyin)\t\(normText)"
                if var bg = userBigrams[bgKey] {
                    bg.count += 1
                    bg.lastUsedAt = now
                    userBigrams[bgKey] = bg
                } else {
                    let bg = UserBigramEntry(
                        previousText: prevSlice,
                        nextPinyin: normPinyin,
                        nextText: normText,
                        count: 1,
                        lastUsedAt: now
                    )
                    userBigrams[bgKey] = bg
                    let idxKey = "\(prevSlice)\t\(normPinyin)"
                    var list = userBigramIndex[idxKey] ?? []
                    if !list.contains(bgKey) {
                        list.append(bgKey)
                        userBigramIndex[idxKey] = list
                    }
                }
            }
        }

        pruneIfNeededLocked(now: now)
        let snapshot = makeSnapshotLocked()
        lock.unlock()

        persistSnapshotAsync(snapshot)
        notifyMemoryChanged()
    }

    /// Manually adds or pins a custom Chinese word/phrase from Settings.
    public func addCustomWord(pinyin: String, text: String, isPinned: Bool = true, now: Date = Date()) {
        let normPinyin = Self.normalizePinyin(pinyin)
        let normText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normPinyin.isEmpty, !normText.isEmpty else { return }

        let key = "\(normPinyin)\t\(normText)"
        lock.lock()
        if var existing = userEntries[key] {
            existing.count = max(existing.count + 1, 3)
            existing.lastUsedAt = now
            existing.isPinned = isPinned
            userEntries[key] = existing
        } else {
            let entry = UserMemoryEntry(pinyin: normPinyin, text: normText, count: 3, lastUsedAt: now, isPinned: isPinned)
            userEntries[key] = entry
            indexUserEntryLocked(entry, key: key)
        }
        let snapshot = makeSnapshotLocked()
        lock.unlock()

        persistSnapshotAsync(snapshot)
        notifyMemoryChanged()
    }

    public func setPinned(id: String, isPinned: Bool) {
        lock.lock()
        guard var entry = userEntries[id] else {
            lock.unlock()
            return
        }
        entry.isPinned = isPinned
        userEntries[id] = entry
        let snapshot = makeSnapshotLocked()
        lock.unlock()

        persistSnapshotAsync(snapshot)
        notifyMemoryChanged()
    }

    public func removeMemoryEntry(id: String) {
        lock.lock()
        guard userEntries.removeValue(forKey: id) != nil else {
            lock.unlock()
            return
        }
        rebuildUserIndexesLocked()
        let snapshot = makeSnapshotLocked()
        lock.unlock()

        persistSnapshotAsync(snapshot)
        notifyMemoryChanged()
    }

    public func clearAllMemory() {
        lock.lock()
        userEntries.removeAll()
        userExactIndex.removeAll()
        userJianpinIndex.removeAll()
        userBigrams.removeAll()
        userBigramIndex.removeAll()
        let snapshot = makeSnapshotLocked()
        lock.unlock()

        persistSnapshotAsync(snapshot)
        notifyMemoryChanged()
    }

    /// Returns all learned user entries sorted by pinned status, then frecency score.
    public func allMemoryEntries(now: Date = Date()) -> [UserMemoryEntry] {
        lock.lock()
        let list = Array(userEntries.values)
        lock.unlock()

        return list.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
            let sa = a.frecencyBoost(now: now)
            let sb = b.frecencyBoost(now: now)
            if sa != sb { return sa > sb }
            return a.lastUsedAt > b.lastUsedAt
        }
    }

    public func bigramCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return userBigrams.count
    }

    /// Exports an immutable snapshot of all learned entries & bigrams for JSON backup.
    public func exportMemorySnapshot() -> UserMemorySnapshot {
        lock.lock()
        defer { lock.unlock() }
        return makeSnapshotLocked()
    }

    /// Merges a restored backup snapshot into current user memory (keeping max counts & pinned flags).
    @discardableResult
    public func mergeMemorySnapshot(_ incoming: UserMemorySnapshot) -> Int {
        lock.lock()
        var mergedCount = 0
        for item in incoming.entries {
            let normPy = Self.normalizePinyin(item.pinyin)
            let normTxt = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normPy.isEmpty, !normTxt.isEmpty else { continue }
            let key = "\(normPy)\t\(normTxt)"
            if var existing = userEntries[key] {
                existing.count = max(existing.count, item.count)
                existing.lastUsedAt = max(existing.lastUsedAt, item.lastUsedAt)
                existing.isPinned = existing.isPinned || item.isPinned
                userEntries[key] = existing
            } else {
                userEntries[key] = UserMemoryEntry(
                    pinyin: normPy,
                    text: normTxt,
                    count: max(1, item.count),
                    lastUsedAt: item.lastUsedAt,
                    isPinned: item.isPinned
                )
            }
            mergedCount += 1
        }
        for bg in incoming.bigrams {
            let bgKey = "\(bg.previousText)\t\(bg.nextPinyin)\t\(bg.nextText)"
            if var existing = userBigrams[bgKey] {
                existing.count = max(existing.count, bg.count)
                existing.lastUsedAt = max(existing.lastUsedAt, bg.lastUsedAt)
                userBigrams[bgKey] = existing
            } else {
                userBigrams[bgKey] = bg
            }
        }
        rebuildUserIndexesLocked()
        let snapshot = makeSnapshotLocked()
        lock.unlock()

        persistSnapshotAsync(snapshot)
        notifyMemoryChanged()
        return mergedCount
    }

    /// Loads persisted memory from disk (synchronously on init/test reload).
    public func loadUserMemory() {
        guard let url = memoryFileURL else { return }

        if let data = try? Data(contentsOf: url),
           let snapshot = try? JSONDecoder().decode(UserMemorySnapshot.self, from: data) {
            lock.lock()
            userEntries.removeAll()
            userBigrams.removeAll()
            for entry in snapshot.entries {
                userEntries[entry.id] = entry
            }
            for bg in snapshot.bigrams {
                let bgKey = "\(bg.previousText)\t\(bg.nextPinyin)\t\(bg.nextText)"
                userBigrams[bgKey] = bg
            }
            rebuildUserIndexesLocked()
            lock.unlock()
            return
        }

        // Seamless migration from legacy v1 `user_freq.json` if it exists
        if let legacyURL = legacyFreqURL,
           let data = try? Data(contentsOf: legacyURL),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data),
           !decoded.isEmpty {
            lock.lock()
            for (legacyKey, boost) in decoded {
                let parts = legacyKey.split(separator: "\t")
                guard parts.count == 2 else { continue }
                let py = Self.normalizePinyin(String(parts[0]))
                let txt = String(parts[1])
                let count = max(1, boost / 15_000)
                let entry = UserMemoryEntry(pinyin: py, text: txt, count: count, lastUsedAt: Date(), isPinned: false)
                userEntries[entry.id] = entry
            }
            rebuildUserIndexesLocked()
            let snapshot = makeSnapshotLocked()
            lock.unlock()
            persistSnapshotSync(snapshot)
        }
    }

    /// Flushes any pending save synchronously (useful in unit tests and app termination).
    public func flushToDisk() {
        lock.lock()
        let snapshot = makeSnapshotLocked()
        lock.unlock()
        persistSnapshotSync(snapshot)
    }

    // MARK: - Internal Ranking & Indexing Helpers

    private func mergedExactLocked(
        forKey key: String,
        previousContext: String?,
        useMemory: Bool,
        now: Date
    ) -> [LexiconWord] {
        var pool = exactMap[key] ?? []

        if useMemory, let memKeys = userExactIndex[key] {
            var existingTexts = Set(pool.map(\.text))
            for memKey in memKeys {
                if let entry = userEntries[memKey], existingTexts.insert(entry.text).inserted {
                    // Base weight for user-learned custom phrases not in base dictionary
                    let baseWeight = entry.text.count >= 2 ? 120_000 : 80_000
                    pool.append(LexiconWord(text: entry.text, weight: baseWeight, pinyin: entry.pinyin, isFromUserMemory: true))
                }
            }
        }

        return applyMemoryBoostsLocked(pool, previousContext: previousContext, useMemory: useMemory, now: now)
    }

    private func applyMemoryBoostsLocked(
        _ words: [LexiconWord],
        previousContext: String?,
        useMemory: Bool,
        now: Date
    ) -> [LexiconWord] {
        guard useMemory, (!userEntries.isEmpty || !userBigrams.isEmpty) else {
            return words
        }

        let anchors = previousContext.map { Self.contextAnchors(from: $0) } ?? []

        return words.map { w in
            var totalBoost = 0
            var learned = w.isFromUserMemory
            let key = "\(w.pinyin)\t\(w.text)"
            if let entry = userEntries[key] {
                totalBoost += entry.frecencyBoost(now: now)
                learned = true
            }

            // Apply bigram context boost if previous word/chars match a learned transition
            if !anchors.isEmpty {
                var bestBigramBoost = 0
                for anchor in anchors {
                    let bgKey = "\(anchor)\t\(w.pinyin)\t\(w.text)"
                    if let bg = userBigrams[bgKey] {
                        bestBigramBoost = max(bestBigramBoost, bg.contextBoost(now: now))
                    }
                }
                if bestBigramBoost > 0 {
                    totalBoost += bestBigramBoost
                    learned = true
                }
            }

            if totalBoost > 0 {
                return LexiconWord(text: w.text, weight: w.weight + totalBoost, pinyin: w.pinyin, isFromUserMemory: learned)
            }
            return w
        }.sorted { $0.weight > $1.weight }
    }

    private func indexUserEntryLocked(_ entry: UserMemoryEntry, key: String) {
        var list = userExactIndex[entry.pinyin] ?? []
        if !list.contains(key) {
            list.append(key)
            userExactIndex[entry.pinyin] = list
        }

        let syllables = entry.pinyin.split(separator: " ").map(String.init)
        if syllables.count >= 2 && syllables.count <= 6 {
            for jpKey in Self.jianpinKeys(for: syllables) {
                var jpList = userJianpinIndex[jpKey] ?? []
                if !jpList.contains(key) {
                    jpList.append(key)
                    userJianpinIndex[jpKey] = jpList
                }
            }
        }
    }

    private func rebuildUserIndexesLocked() {
        userExactIndex.removeAll()
        userJianpinIndex.removeAll()
        userBigramIndex.removeAll()

        for (key, entry) in userEntries {
            indexUserEntryLocked(entry, key: key)
        }
        for (bgKey, bg) in userBigrams {
            let idxKey = "\(bg.previousText)\t\(bg.nextPinyin)"
            var list = userBigramIndex[idxKey] ?? []
            if !list.contains(bgKey) {
                list.append(bgKey)
                userBigramIndex[idxKey] = list
            }
        }
    }

    private func pruneIfNeededLocked(now: Date) {
        if userEntries.count > maxStoredEntries {
            let unpinned = userEntries.values
                .filter { !$0.isPinned }
                .sorted { $0.frecencyBoost(now: now) < $1.frecencyBoost(now: now) }
            let removeCount = userEntries.count - maxStoredEntries
            for entry in unpinned.prefix(removeCount) {
                userEntries.removeValue(forKey: entry.id)
            }
            rebuildUserIndexesLocked()
        }

        if userBigrams.count > maxStoredBigrams {
            let sorted = userBigrams.sorted { $0.value.contextBoost(now: now) < $1.value.contextBoost(now: now) }
            let removeCount = userBigrams.count - maxStoredBigrams
            for (k, _) in sorted.prefix(removeCount) {
                userBigrams.removeValue(forKey: k)
            }
            rebuildUserIndexesLocked()
        }
    }

    private func makeSnapshotLocked() -> UserMemorySnapshot {
        UserMemorySnapshot(
            entries: Array(userEntries.values),
            bigrams: Array(userBigrams.values)
        )
    }

    private func persistSnapshotAsync(_ snapshot: UserMemorySnapshot) {
        guard memoryFileURL != nil else { return }
        saveQueue.async { [weak self] in
            self?.persistSnapshotSync(snapshot)
        }
    }

    private func persistSnapshotSync(_ snapshot: UserMemorySnapshot) {
        guard let url = memoryFileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func notifyMemoryChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .transKeyUserMemoryDidChange, object: nil)
        }
    }

    private func deduplicate(_ words: [LexiconWord]) -> [LexiconWord] {
        var seen = Set<String>()
        var out: [LexiconWord] = []
        for w in words {
            if seen.insert(w.text).inserted {
                out.append(w)
            }
        }
        return out
    }

    private static func jianpinKeys(for syllables: [String]) -> [String] {
        let fullInitials = syllables.map { s -> String in
            if s.hasPrefix("zh") { return "zh" }
            if s.hasPrefix("ch") { return "ch" }
            if s.hasPrefix("sh") { return "sh" }
            return String(s.prefix(1))
        }.joined(separator: " ")

        let oneLetter = syllables.map { String($0.prefix(1)) }.joined(separator: " ")
        return fullInitials == oneLetter ? [fullInitials] : [fullInitials, oneLetter]
    }

    /// Extracts trailing 2-char and 1-char pure-Hanzi context anchors from composed text for bigram lookup.
    private static func contextAnchors(from text: String) -> [String] {
        let hanziSuffix = String(text.reversed().prefix(while: { ch in
            ch.unicodeScalars.first.map { (0x4E00...0x9FA5).contains($0.value) } ?? false
        }).reversed())
        guard !hanziSuffix.isEmpty else { return [] }
        var anchors: [String] = []
        if hanziSuffix.count >= 2 {
            anchors.append(String(hanziSuffix.suffix(2)))
        }
        anchors.append(String(hanziSuffix.suffix(1)))
        return anchors
    }

    public static func normalizePinyin(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "'", with: " ")
            .replacingOccurrences(of: "ü", with: "v")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .joined(separator: " ")
    }

    public static func isPureHanzi(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        return s.unicodeScalars.allSatisfy { (0x4E00...0x9FA5).contains($0.value) }
    }
}
