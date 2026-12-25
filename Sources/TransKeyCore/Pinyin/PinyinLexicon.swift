import Foundation

/// A candidate word or phrase stored in the lexicon.
public struct LexiconWord: Equatable, Sendable {
    public let text: String
    public let weight: Int
    public let pinyin: String

    public init(text: String, weight: Int, pinyin: String) {
        self.text = text
        self.weight = weight
        self.pinyin = pinyin
    }
}

private final class PinyinLexiconBundleToken {}

/// High-performance in-memory Pinyin lexicon supporting:
/// - Exact syllable sequence lookups (`ming tian` -> `明天`)
/// - Jianpin (initial abbreviation) lookups (`m t` -> `明天`, `n h` -> `你好`)
/// - Prefix lookups for partial tail syllables (`ming ti` -> `明天`)
/// - User frequency learning persisted to disk
public final class PinyinLexicon: @unchecked Sendable {
    public static let shared: PinyinLexicon = {
        let lexicon = PinyinLexicon()
        lexicon.loadBundledDictionary()
        lexicon.loadUserFrequencies()
        return lexicon
    }()

    /// Exact full pinyin ("ming tian") -> sorted words
    private var exactMap: [String: [LexiconWord]] = [:]
    /// Initial sequence ("m t") -> sorted phrases (length >= 2)
    private var jianpinMap: [String: [LexiconWord]] = [:]
    /// Single-syllable prefix ("ti" -> words starting with "ti" like "tian", "ting")
    private var singlePrefixMap: [String: [LexiconWord]] = [:]

    /// Learned user boost weights: "\(pinyin)\t\(text)" -> extra weight
    private var userBoosts: [String: Int] = [:]
    private let lock = NSLock()
    private let userDictURL: URL?

    public init(userDictURL: URL? = nil) {
        if let userDictURL {
            self.userDictURL = userDictURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            self.userDictURL = appSupport?
                .appendingPathComponent("TransKey", isDirectory: true)
                .appendingPathComponent("user_freq.json")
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
            // Minimal emergency fallback so engine never crashes even if resource missing
            loadFromTSV("ni hao\t你好\t120000\nwo\t我\t99000\nni\t你\t95000\nhao\t好\t84000\n")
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
                let initials = syllables.map { s -> String in
                    if s.hasPrefix("zh") { return "zh" }
                    if s.hasPrefix("ch") { return "ch" }
                    if s.hasPrefix("sh") { return "sh" }
                    return String(s.prefix(1))
                }.joined(separator: " ")
                newJianpin[initials, default: []].append(word)

                // Also index strict 1-letter initials so `zg` matches `zhong guo`!
                let oneLetter = syllables.map { String($0.prefix(1)) }.joined(separator: " ")
                if oneLetter != initials {
                    newJianpin[oneLetter, default: []].append(word)
                }
            } else if syllables.count == 1 && weight >= 12000 {
                // Index top characters by their prefixes so typing `zh` or `tia` shows instant suggestions
                var prefix = ""
                for ch in pinyin.dropLast() {
                    prefix.append(ch)
                    newSinglePrefix[prefix, default: []].append(word)
                }
            }
        }

        // Sort all buckets by descending weight
        for key in newExact.keys {
            newExact[key]?.sort { $0.weight > $1.weight }
        }
        for key in newJianpin.keys {
            newJianpin[key]?.sort { $0.weight > $1.weight }
            if let arr = newJianpin[key], arr.count > 12 {
                newJianpin[key] = Array(arr.prefix(12))
            }
        }
        for key in newSinglePrefix.keys {
            newSinglePrefix[key]?.sort { $0.weight > $1.weight }
            if let arr = newSinglePrefix[key], arr.count > 12 {
                newSinglePrefix[key] = Array(arr.prefix(12))
            }
        }

        lock.lock()
        exactMap = newExact
        jianpinMap = newJianpin
        singlePrefixMap = newSinglePrefix
        lock.unlock()
    }

    public func exactMatches(for syllables: [String], fuzzy: Bool = false) -> [LexiconWord] {
        guard !syllables.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }

        let key = syllables.joined(separator: " ")
        var results = applyBoosts(exactMap[key] ?? [])

        if fuzzy && syllables.count <= 2 {
            // Expand single or two-syllable fuzzy queries
            if syllables.count == 1 {
                for variant in PinyinTable.fuzzyVariants(of: syllables[0]) where variant != syllables[0] {
                    if let extra = exactMap[variant] {
                        results.append(contentsOf: applyBoosts(extra).map {
                            LexiconWord(text: $0.text, weight: $0.weight - 4000, pinyin: $0.pinyin)
                        })
                    }
                }
            } else if syllables.count == 2 {
                let v0 = PinyinTable.fuzzyVariants(of: syllables[0])
                let v1 = PinyinTable.fuzzyVariants(of: syllables[1])
                for a in v0 {
                    for b in v1 where !(a == syllables[0] && b == syllables[1]) {
                        let fk = "\(a) \(b)"
                        if let extra = exactMap[fk] {
                            results.append(contentsOf: applyBoosts(extra).map {
                                LexiconWord(text: $0.text, weight: $0.weight - 5000, pinyin: $0.pinyin)
                            })
                        }
                    }
                }
            }
            results.sort { $0.weight > $1.weight }
        }

        return deduplicate(results)
    }

    public func jianpinMatches(for initials: [String]) -> [LexiconWord] {
        guard initials.count >= 2 else { return [] }
        lock.lock()
        defer { lock.unlock() }

        let key = initials.joined(separator: " ")
        let words = applyBoosts(jianpinMap[key] ?? [])
        return deduplicate(words)
    }

    public func singlePrefixMatches(for prefix: String) -> [LexiconWord] {
        guard !prefix.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }

        let words = applyBoosts(singlePrefixMap[prefix] ?? [])
        return deduplicate(words)
    }

    /// Boosts a user-selected word so it ranks higher in future typing sessions.
    public func recordSelection(pinyin: String, text: String) {
        guard !pinyin.isEmpty, !text.isEmpty else { return }
        let boostKey = "\(pinyin)\t\(text)"
        lock.lock()
        userBoosts[boostKey, default: 0] += 15000
        // Also ensure it exists in exactMap if user composed a brand-new phrase
        if !(exactMap[pinyin]?.contains(where: { $0.text == text }) ?? false) {
            exactMap[pinyin, default: []].insert(LexiconWord(text: text, weight: 80000, pinyin: pinyin), at: 0)
        }
        let snapshot = userBoosts
        lock.unlock()

        saveUserFrequencies(snapshot)
    }

    private func applyBoosts(_ words: [LexiconWord]) -> [LexiconWord] {
        guard !userBoosts.isEmpty else { return words }
        return words.map { w in
            let boost = userBoosts["\(w.pinyin)\t\(w.text)"] ?? 0
            return boost > 0 ? LexiconWord(text: w.text, weight: w.weight + boost, pinyin: w.pinyin) : w
        }.sorted { $0.weight > $1.weight }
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

    private func loadUserFrequencies() {
        guard let url = userDictURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else {
            return
        }
        lock.lock()
        userBoosts = decoded
        lock.unlock()
    }

    private func saveUserFrequencies(_ snapshot: [String: Int]) {
        guard let url = userDictURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
