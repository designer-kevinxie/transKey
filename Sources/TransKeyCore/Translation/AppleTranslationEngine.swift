import Foundation
#if canImport(Translation)
import Translation
#endif

/// Native macOS 26+ on-device Apple Translation backend using `TranslationSession(installedSource:target:)`.
/// Runs 100% locally with zero network dependency once system language packs are installed.
public struct AppleTranslationEngine: TranslationBackend {
    public let kind: TranslationEngineKind = .appleTranslation

    public init() {}

    public func translate(_ request: TranslationRequest) async throws -> [TranslationCandidate] {
        #if canImport(Translation)
        if #available(macOS 26.0, *) {
            let sourceLang = localeLanguage(for: request.sourceLanguage)
            let targetLang = localeLanguage(for: request.targetLanguage)

            let availability = LanguageAvailability()
            let status = await availability.status(from: sourceLang, to: targetLang)
            switch status {
            case .installed:
                break
            case .supported:
                throw TranslationEngineError.languagePackNotInstalled(
                    source: request.sourceLanguage.rawValue,
                    target: request.targetLanguage.bcp47Code
                )
            case .unsupported:
                throw TranslationEngineError.unavailable("Apple 本地翻译暂不支持该语言对")
            @unknown default:
                throw TranslationEngineError.unavailable("Apple 本地翻译状态未知")
            }

            let prepared = GlossaryProcessor.protectTerms(
                in: request.text,
                glossary: request.configuration.glossary,
                target: request.targetLanguage
            )

            let session = TranslationSession(installedSource: sourceLang, target: targetLang)
            let response = try await session.translate(prepared.processedText)
            let finalText = GlossaryProcessor.restoreTerms(
                in: response.targetText,
                replacements: prepared.replacements
            ).trimmingCharacters(in: .whitespacesAndNewlines)

            guard !finalText.isEmpty else {
                throw TranslationEngineError.invalidResponse("Apple 翻译返回为空")
            }

            let reading: String? = (request.targetLanguage == .japanese && request.configuration.showJapaneseReading)
                ? JapaneseReadingHelper.romaji(for: finalText)
                : nil

            return [
                TranslationCandidate(
                    text: finalText,
                    reading: reading,
                    styleLabel: "Apple 本地"
                )
            ]
        } else {
            throw TranslationEngineError.unavailable("Apple 本地翻译后台调用需要 macOS 26 或更新版本")
        }
        #else
        throw TranslationEngineError.unavailable("当前系统 SDK 不支持 Translation 框架")
        #endif
    }

    /// Checks whether the Apple on-device language pair is already downloaded on this Mac.
    public static func pairStatus(from source: SourceLanguage, to target: TargetLanguage) async -> String {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            let availability = LanguageAvailability()
            let status = await availability.status(
                from: localeLanguageStatic(for: source),
                to: localeLanguageStatic(for: target)
            )
            switch status {
            case .installed: return "installed"
            case .supported: return "supported"
            case .unsupported: return "unsupported"
            @unknown default: return "unknown"
            }
        }
        #endif
        return "unsupported"
    }

    private func localeLanguage(for source: SourceLanguage) -> Locale.Language {
        Self.localeLanguageStatic(for: source)
    }

    private func localeLanguage(for target: TargetLanguage) -> Locale.Language {
        Self.localeLanguageStatic(for: target)
    }

    private static func localeLanguageStatic(for source: SourceLanguage) -> Locale.Language {
        switch source {
        case .chineseSimplified, .auto:
            return Locale.Language(identifier: "zh-Hans")
        case .english:
            return Locale.Language(identifier: "en-US")
        case .japanese:
            return Locale.Language(identifier: "ja-JP")
        }
    }

    private static func localeLanguageStatic(for target: TargetLanguage) -> Locale.Language {
        switch target {
        case .english:
            return Locale.Language(identifier: "en-US")
        case .japanese:
            return Locale.Language(identifier: "ja-JP")
        }
    }
}

/// Converts Japanese text to Latin Romaji reading hint using CoreFoundation's built-in ICU transliterator.
public enum JapaneseReadingHelper {
    public static func romaji(for japaneseText: String) -> String? {
        let trimmed = japaneseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let mutable = NSMutableString(string: trimmed) as CFMutableString
        // Convert Katakana/Hiragana/Kanji to Latin where possible
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        let latin = (mutable as String)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Return nil if transformation didn't change anything
        return (latin.isEmpty || latin == trimmed) ? nil : latin
    }
}
