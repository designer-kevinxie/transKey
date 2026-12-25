import Foundation
import NaturalLanguage

/// Fast on-device source language detector combining Unicode script heuristics with Apple's NLLanguageRecognizer.
public enum LanguageDetector {
    public static func detect(_ text: String) -> SourceLanguage {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .auto }

        var hasKana = false
        var hanCount = 0
        var latinCount = 0

        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) {
                hasKana = true
            } else if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                hanCount += 1
            } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) {
                latinCount += 1
            }
        }

        // Kana uniquely identifies Japanese
        if hasKana {
            return .japanese
        }
        // Any Chinese characters (including mixed Chinese + English tech jargon like "这个 API 的 latency 太高了")
        if hanCount > 0 {
            return .chineseSimplified
        }
        if latinCount > 0 {
            return .english
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        if let dominant = recognizer.dominantLanguage {
            switch dominant {
            case .simplifiedChinese, .traditionalChinese:
                return .chineseSimplified
            case .japanese:
                return .japanese
            case .english:
                return .english
            default:
                break
            }
        }
        return .auto
    }
}
