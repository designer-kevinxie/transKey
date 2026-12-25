import Foundation

/// Result of segmenting a raw ASCII pinyin string into Mandarin syllables.
public struct PinyinSegmentation: Equatable, Sendable {
    /// Segmented tokens (each is either a full valid syllable or a trailing prefix/initial).
    public let syllables: [String]
    /// Number of characters consumed from the input.
    public let consumedLength: Int
    /// Whether the final token is an incomplete prefix rather than a full syllable.
    public let hasIncompleteTail: Bool
    /// True when the input contains character sequences that cannot be validly segmented as Mandarin Pinyin
    /// (e.g. English words like `github`, `react`, `swift`, `xcode`, `docker`).
    public let hasUnparseableRemainder: Bool

    public init(
        syllables: [String],
        consumedLength: Int,
        hasIncompleteTail: Bool,
        hasUnparseableRemainder: Bool = false
    ) {
        self.syllables = syllables
        self.consumedLength = consumedLength
        self.hasIncompleteTail = hasIncompleteTail
        self.hasUnparseableRemainder = hasUnparseableRemainder
    }

    public var displayFormatted: String {
        syllables.joined(separator: "'")
    }
}

/// Dynamic-programming Pinyin syllable segmenter.
/// Handles apostrophe boundaries (`xi'an`), full syllables, ambiguous splits (`fangan` -> `fang'an` vs `fan'gan`),
/// and jianpin initials (`nh` -> `n'h`, `mt` -> `m't`).
public struct PinyinSegmenter: Sendable {
    public init() {}

    /// Returns the top-K plausible syllable segmentations for a raw pinyin input string.
    public func segment(_ rawInput: String, maxPaths: Int = 4) -> [PinyinSegmentation] {
        let cleaned = rawInput.lowercased().trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return [] }

        // If the user explicitly typed apostrophes, respect those chunk boundaries!
        if cleaned.contains("'") {
            let chunks = cleaned.split(separator: "'", omittingEmptySubsequences: true).map(String.init)
            var combined: [String] = []
            var incomplete = false
            var unparseable = false
            for (idx, chunk) in chunks.enumerated() {
                let segs = segmentChunk(chunk, maxPaths: 1)
                if let best = segs.first {
                    combined.append(contentsOf: best.syllables)
                    if best.hasUnparseableRemainder { unparseable = true }
                    if idx == chunks.count - 1 {
                        incomplete = best.hasIncompleteTail
                    }
                } else {
                    combined.append(chunk)
                    incomplete = true
                    unparseable = true
                }
            }
            return [
                PinyinSegmentation(
                    syllables: combined,
                    consumedLength: cleaned.count,
                    hasIncompleteTail: incomplete,
                    hasUnparseableRemainder: unparseable
                )
            ]
        }

        return segmentChunk(cleaned, maxPaths: maxPaths)
    }

    private struct Path: Equatable {
        var syllables: [String]
        var score: Int
        var hasIncompleteTail: Bool
        var hasUnparseableRemainder: Bool = false
    }

    private func segmentChunk(_ input: String, maxPaths: Int) -> [PinyinSegmentation] {
        let chars = Array(input)
        let n = chars.count
        guard n > 0 else { return [] }

        // dp[i] holds top paths covering chars[0..<i]
        var dp: [[Path]] = Array(repeating: [], count: n + 1)
        dp[0] = [Path(syllables: [], score: 0, hasIncompleteTail: false)]

        for i in 0..<n {
            guard !dp[i].isEmpty else { continue }
            let maxLen = min(6, n - i) // longest pinyin syllable is 6 chars (zhuang/chuang/shuang)

            for len in 1...maxLen {
                let sub = String(chars[i..<(i + len)])
                let isEnd = (i + len == n)

                let isFull = PinyinTable.validSyllables.contains(sub)
                let isInitial = PinyinTable.initials.contains(sub)
                let isTrailingPrefix = isEnd && PinyinTable.validPrefixes.contains(sub)

                guard isFull || isInitial || isTrailingPrefix else { continue }

                // Score heuristics:
                // Every character covered by a full syllable earns +100 (length-invariant across full covers),
                // while each syllable break costs -55 and longer cohesive syllables earn a small quadratic bonus.
                // This guarantees `tian` (393) decisively beats `ti + an` (314) and `hao` (272) beats `ha + o` (205)!
                let stepScore: Int
                let incomplete: Bool
                if isFull {
                    stepScore = len * 100 - 55 + len * len * 3
                    incomplete = false
                } else if isInitial {
                    // Allow jianpin (e.g. `nh`, `mt`, `zgh`) when no full syllable covers it
                    stepScore = len * 45 - 35
                    incomplete = isEnd
                } else {
                    // Trailing incomplete prefix (user still typing, e.g. `mingtia` -> `ming + tia`)
                    stepScore = len * 60 - 40
                    incomplete = true
                }

                for prev in dp[i] {
                    // Don't continue after a non-initial incomplete prefix
                    if prev.hasIncompleteTail && !PinyinTable.initials.contains(prev.syllables.last ?? "") {
                        continue
                    }
                    let nextPath = Path(
                        syllables: prev.syllables + [sub],
                        score: prev.score + stepScore,
                        hasIncompleteTail: incomplete
                    )
                    dp[i + len].append(nextPath)
                }
            }

            // Prune dp[i+1] lazily? Better to prune each index when we reach it:
            if i + 1 <= n && dp[i + 1].count > maxPaths * 3 {
                dp[i + 1].sort { $0.score > $1.score }
                dp[i + 1] = Array(dp[i + 1].prefix(maxPaths * 2))
            }
        }

        // Deduplicate & sort final paths
        var finalPaths = dp[n]
        if finalPaths.isEmpty {
            // Input contains non-Pinyin clusters (e.g. `github`, `react`, `swift`, `xcode`):
            // flag `hasUnparseableRemainder = true` so PinyinEngine surfaces the raw English word cleanly!
            for k in stride(from: n - 1, through: 1, by: -1) {
                if !dp[k].isEmpty {
                    let remainder = String(chars[k..<n])
                    finalPaths = dp[k].map { p in
                        Path(
                            syllables: p.syllables + [remainder],
                            score: p.score - 50,
                            hasIncompleteTail: true,
                            hasUnparseableRemainder: true
                        )
                    }
                    break
                }
            }
            if finalPaths.isEmpty {
                finalPaths = [
                    Path(
                        syllables: [input],
                        score: -100,
                        hasIncompleteTail: true,
                        hasUnparseableRemainder: true
                    )
                ]
            }
        }

        finalPaths.sort { $0.score > $1.score }
        var seen = Set<[String]>()
        var results: [PinyinSegmentation] = []
        for p in finalPaths {
            if seen.insert(p.syllables).inserted {
                results.append(
                    PinyinSegmentation(
                        syllables: p.syllables,
                        consumedLength: n,
                        hasIncompleteTail: p.hasIncompleteTail,
                        hasUnparseableRemainder: p.hasUnparseableRemainder
                    )
                )
                if results.count >= maxPaths { break }
            }
        }
        return results
    }
}
