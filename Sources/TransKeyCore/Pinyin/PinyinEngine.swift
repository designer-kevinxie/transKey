import Foundation

/// A ranked Chinese Pinyin candidate shown in the Pinyin candidate bar.
public struct PinyinCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    /// The Chinese Hanzi text for this candidate.
    public let text: String
    /// How many syllables from the start of the segmented pinyin this candidate consumes.
    public let consumedSyllableCount: Int
    /// The normalized space-separated pinyin corresponding to this candidate.
    public let matchedPinyin: String
    /// Whether this candidate covers the entire current pinyin buffer.
    public let isFullMatch: Bool
    /// True when this candidate is raw ASCII/English fallback (e.g. `github`, `swift`, `react`).
    public let isRawLatin: Bool

    public init(
        text: String,
        consumedSyllableCount: Int,
        matchedPinyin: String,
        isFullMatch: Bool,
        isRawLatin: Bool = false
    ) {
        self.id = "\(text)_\(consumedSyllableCount)"
        self.text = text
        self.consumedSyllableCount = consumedSyllableCount
        self.matchedPinyin = matchedPinyin
        self.isFullMatch = isFullMatch
        self.isRawLatin = isRawLatin
    }
}

/// Complete output of evaluating the current raw pinyin buffer.
public struct PinyinQueryResult: Equatable, Sendable {
    public let rawInput: String
    public let syllables: [String]
    public let formattedPinyin: String
    public let candidates: [PinyinCandidate]
    public let hasIncompleteTail: Bool
    public let hasUnparseableRemainder: Bool

    public init(
        rawInput: String,
        syllables: [String],
        formattedPinyin: String,
        candidates: [PinyinCandidate],
        hasIncompleteTail: Bool = false,
        hasUnparseableRemainder: Bool = false
    ) {
        self.rawInput = rawInput
        self.syllables = syllables
        self.formattedPinyin = formattedPinyin
        self.candidates = candidates
        self.hasIncompleteTail = hasIncompleteTail
        self.hasUnparseableRemainder = hasUnparseableRemainder
    }

    public static let empty = PinyinQueryResult(rawInput: "", syllables: [], formattedPinyin: "", candidates: [])
}

/// Full-sentence Viterbi + Prefix + Jianpin Pinyin Input Engine with Adaptive User Memory.
public final class PinyinEngine: Sendable {
    private let segmenter = PinyinSegmenter()
    public let lexicon: PinyinLexicon

    public init(lexicon: PinyinLexicon = .shared) {
        self.lexicon = lexicon
    }

    public func query(
        _ rawInput: String,
        fuzzy: Bool = false,
        contextText: String? = nil,
        useMemory: Bool = true,
        limit: Int = 28
    ) -> PinyinQueryResult {
        let cleaned = rawInput.lowercased()
        guard !cleaned.isEmpty else { return .empty }

        let segmentations = segmenter.segment(cleaned, maxPaths: 3)
        guard let primary = segmentations.first, !primary.syllables.isEmpty else {
            return PinyinQueryResult(
                rawInput: cleaned,
                syllables: [cleaned],
                formattedPinyin: cleaned,
                candidates: [
                    PinyinCandidate(
                        text: cleaned,
                        consumedSyllableCount: 1,
                        matchedPinyin: cleaned,
                        isFullMatch: true,
                        isRawLatin: true
                    )
                ],
                hasIncompleteTail: true,
                hasUnparseableRemainder: true
            )
        }

        let syllables = primary.syllables
        var candidates: [PinyinCandidate] = []
        var seenTexts = Set<String>()

        func appendCandidate(_ candidate: PinyinCandidate) {
            if seenTexts.insert(candidate.text).inserted {
                candidates.append(candidate)
            }
        }

        // 0. Smart English word detection: when input contains non-Pinyin letter clusters
        // (e.g. `github`, `react`, `swift`, `xcode`, `docker`, `iphone`), put the raw English word at #1!
        let looksLikeEnglish = primary.hasUnparseableRemainder
            || (cleaned.count >= 4 && !cleaned.contains("'") && isLikelyNonPinyinEnglish(syllables: syllables))
        if looksLikeEnglish {
            appendCandidate(
                PinyinCandidate(
                    text: cleaned.replacingOccurrences(of: "'", with: ""),
                    consumedSyllableCount: syllables.count,
                    matchedPinyin: cleaned,
                    isFullMatch: true,
                    isRawLatin: true
                )
            )
        }

        // 1. Exact full-sequence matches across top segmentations (user-learned & pinned words rank at the very top!)
        for seg in segmentations {
            let exact = lexicon.exactMatches(
                for: seg.syllables,
                fuzzy: fuzzy,
                previousContext: contextText,
                useMemory: useMemory
            )
            for w in exact.prefix(7) {
                appendCandidate(
                    PinyinCandidate(
                        text: w.text,
                        consumedSyllableCount: seg.syllables.count,
                        matchedPinyin: w.pinyin,
                        isFullMatch: true
                    )
                )
            }
        }

        // 2. Jianpin (initial-only abbreviation) matches (e.g. `nh` -> `你好`, `mt` -> `明天`, `yj` -> `译键`)
        // Must outrank single-char prefix Viterbi stitching whenever the user typed pure initials!
        let isPureJianpin = syllables.count >= 2 && syllables.allSatisfy {
            $0.count <= 2 && PinyinTable.initials.contains($0) && !PinyinTable.validSyllables.contains($0)
        }
        if isPureJianpin {
            let jp = lexicon.jianpinMatches(
                for: syllables,
                previousContext: contextText,
                useMemory: useMemory
            )
            for w in jp.prefix(8) {
                appendCandidate(
                    PinyinCandidate(
                        text: w.text,
                        consumedSyllableCount: syllables.count,
                        matchedPinyin: w.pinyin,
                        isFullMatch: true
                    )
                )
            }
        }

        // 3. Viterbi full-sentence decoding for multi-syllable input (incorporating learned phrases & bigrams!)
        if syllables.count >= 2 {
            for seg in segmentations.prefix(2) {
                if let sentence = viterbiDecode(
                    seg.syllables,
                    fuzzy: fuzzy,
                    contextText: contextText,
                    useMemory: useMemory
                ) {
                    appendCandidate(
                        PinyinCandidate(
                            text: sentence.text,
                            consumedSyllableCount: seg.syllables.count,
                            matchedPinyin: sentence.pinyin,
                            isFullMatch: true
                        )
                    )
                }
            }
        }

        // Also check jianpin when all tokens are valid initials (including rare edge cases)
        if !isPureJianpin && syllables.count >= 2 && syllables.allSatisfy({ $0.count <= 2 && PinyinTable.initials.contains($0) }) {
            let jp = lexicon.jianpinMatches(
                for: syllables,
                previousContext: contextText,
                useMemory: useMemory
            )
            for w in jp.prefix(8) {
                appendCandidate(
                    PinyinCandidate(
                        text: w.text,
                        consumedSyllableCount: syllables.count,
                        matchedPinyin: w.pinyin,
                        isFullMatch: true
                    )
                )
            }
        }

        // 4. Longest-to-shortest prefix phrase matches so the user can pick part of a long buffer
        if syllables.count > 1 {
            for length in stride(from: min(syllables.count - 1, 5), through: 2, by: -1) {
                let prefixSyllables = Array(syllables.prefix(length))
                let matches = lexicon.exactMatches(
                    for: prefixSyllables,
                    fuzzy: fuzzy,
                    previousContext: contextText,
                    useMemory: useMemory
                )
                for w in matches.prefix(4) {
                    appendCandidate(
                        PinyinCandidate(
                            text: w.text,
                            consumedSyllableCount: length,
                            matchedPinyin: w.pinyin,
                            isFullMatch: false
                        )
                    )
                }
            }
        }

        // 5. First-syllable exact character matches (or prefix matches if incomplete)
        let first = syllables[0]
        let firstExact = lexicon.exactMatches(
            for: [first],
            fuzzy: fuzzy,
            previousContext: contextText,
            useMemory: useMemory
        )
        for w in firstExact.prefix(limit) {
            appendCandidate(
                PinyinCandidate(
                    text: w.text,
                    consumedSyllableCount: 1,
                    matchedPinyin: w.pinyin,
                    isFullMatch: syllables.count == 1
                )
            )
        }

        if firstExact.isEmpty || (syllables.count == 1 && firstExact.count < 5) {
            let prefixMatches = lexicon.singlePrefixMatches(
                for: first,
                previousContext: contextText,
                useMemory: useMemory
            )
            for w in prefixMatches.prefix(10) {
                appendCandidate(
                    PinyinCandidate(
                        text: w.text,
                        consumedSyllableCount: 1,
                        matchedPinyin: w.pinyin,
                        isFullMatch: syllables.count == 1
                    )
                )
            }
        }

        return PinyinQueryResult(
            rawInput: cleaned,
            syllables: syllables,
            formattedPinyin: looksLikeEnglish ? cleaned : primary.displayFormatted,
            candidates: Array(candidates.prefix(limit)),
            hasIncompleteTail: primary.hasIncompleteTail,
            hasUnparseableRemainder: primary.hasUnparseableRemainder
        )
    }

    /// Detects inputs that only segmented via a chain of bare consonant initials + odd fragments
    /// (e.g. `slack` -> `s'l'a'c'k`, `figma` -> `f'i'g'm'a`, `swift` -> `s'w'i'f't`).
    private func isLikelyNonPinyinEnglish(syllables: [String]) -> Bool {
        guard syllables.count >= 3 else { return false }
        let bareInitialCount = syllables.filter { !PinyinTable.validSyllables.contains($0) }.count
        // If most tokens are not valid full syllables and not a known jianpin phrase, treat as English!
        if bareInitialCount >= 2 && Double(bareInitialCount) / Double(syllables.count) >= 0.5 {
            if lexicon.jianpinMatches(for: syllables).isEmpty {
                return true
            }
        }
        return false
    }

    public func recordSelection(_ candidate: PinyinCandidate, previousContext: String? = nil) {
        lexicon.recordSelection(
            pinyin: candidate.matchedPinyin,
            text: candidate.text,
            previousContext: previousContext
        )
    }

    public func recordPhrase(pinyin: String, text: String, previousContext: String? = nil) {
        lexicon.recordSelection(
            pinyin: pinyin,
            text: text,
            previousContext: previousContext
        )
    }

    /// Computes remaining raw pinyin after committing the first `consumedSyllableCount` syllables.
    public func remainingRawInput(afterConsuming count: Int, from query: PinyinQueryResult) -> String {
        guard count < query.syllables.count else { return "" }
        return query.syllables.dropFirst(count).joined()
    }

    // MARK: - Viterbi Full-Sentence Decoder

    private struct ViterbiNode {
        let score: Double
        let text: String
        let pinyinParts: [String]
    }

    private func viterbiDecode(
        _ syllables: [String],
        fuzzy: Bool,
        contextText: String?,
        useMemory: Bool
    ) -> (text: String, pinyin: String)? {
        let n = syllables.count
        guard n >= 2 else { return nil }

        var dp: [ViterbiNode?] = Array(repeating: nil, count: n + 1)
        dp[0] = ViterbiNode(score: 0.0, text: "", pinyinParts: [])

        for i in 0..<n {
            guard let prev = dp[i] else { continue }
            let maxSpan = min(6, n - i)
            let localContext: String? = prev.text.isEmpty ? contextText : prev.text

            for span in 1...maxSpan {
                let slice = Array(syllables[i..<(i + span)])
                let bestWord: LexiconWord?

                if let exact = lexicon.exactMatches(
                    for: slice,
                    fuzzy: fuzzy,
                    previousContext: localContext,
                    useMemory: useMemory
                ).first {
                    bestWord = exact
                } else if span == 1,
                          let prefix = lexicon.singlePrefixMatches(
                            for: slice[0],
                            previousContext: localContext,
                            useMemory: useMemory
                          ).first {
                    bestWord = LexiconWord(text: prefix.text, weight: max(100, prefix.weight / 4), pinyin: prefix.pinyin)
                } else {
                    bestWord = nil
                }

                guard let word = bestWord else { continue }

                // Length-normalized log-frequency score + multi-character phrase cohesion bonus!
                // Multiplying by `span` ensures a real 2-char phrase (`下午`, `天气`) decisively
                // beats two unrelated high-frequency single characters (`下+无`, `天+起`).
                let baseScore = Double(span) * log(Double(max(word.weight, 1)))
                let phraseBonus = span > 1 ? Double(span - 1) * 2.5 : 0.0
                let boundaryPenalty = -1.5
                let candidateScore = prev.score + baseScore + phraseBonus + boundaryPenalty

                if dp[i + span] == nil || candidateScore > dp[i + span]!.score {
                    dp[i + span] = ViterbiNode(
                        score: candidateScore,
                        text: prev.text + word.text,
                        pinyinParts: prev.pinyinParts + [word.pinyin]
                    )
                }
            }
        }

        guard let final = dp[n], !final.text.isEmpty else { return nil }
        return (final.text, final.pinyinParts.joined(separator: " "))
    }
}
