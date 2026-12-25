import Foundation

/// Smart multi-engine translation router with LRU caching, automatic language detection,
/// and graceful fallback across on-device & cloud backends.
public actor TranslationRouter: TranslationServiceProtocol {
    public static let shared = TranslationRouter()

    private let cache: TranslationCache
    private let backends: [TranslationEngineKind: any TranslationBackend]

    public init(
        cache: TranslationCache = TranslationCache(),
        backends: [TranslationEngineKind: any TranslationBackend]? = nil
    ) {
        self.cache = cache
        if let backends {
            self.backends = backends
        } else {
            self.backends = [
                .gemini: GeminiEngine(),
                .appleTranslation: AppleTranslationEngine(),
                .appleIntelligence: AppleIntelligenceEngine(),
                .openAICompatible: OpenAICompatibleEngine(),
                .deepL: DeepLEngine(),
                .googleFast: GoogleTranslateEngine()
            ]
        }
    }

    public func translate(
        text: String,
        target: TargetLanguage,
        tone: TranslationTone,
        configuration: TransKeyConfiguration
    ) async throws -> TranslationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TranslationEngineError.emptyInput
        }

        let detectedSource = LanguageDetector.detect(trimmed)
        let glossaryHash = configuration.glossary.reduce(into: Hasher()) { hasher, item in
            hasher.combine(item.sourceTerm)
            hasher.combine(item.target(for: target))
        }.finalize()

        let cacheKey = TranslationCache.CacheKey(
            text: trimmed,
            target: target,
            tone: tone,
            engine: configuration.preferredEngine,
            glossaryHash: glossaryHash
        )

        if let cached = await cache.get(cacheKey) {
            return cached
        }

        let order = resolveEngineChain(preferred: configuration.preferredEngine, configuration: configuration, tone: tone)
        let request = TranslationRequest(
            text: trimmed,
            sourceLanguage: detectedSource,
            targetLanguage: target,
            tone: tone,
            configuration: configuration
        )

        var lastError: Error = TranslationEngineError.unavailable("没有可用的翻译引擎")
        var primaryFailureReason: String?

        for (index, engineKind) in order.enumerated() {
            try Task.checkCancellation()
            guard let backend = backends[engineKind] else { continue }

            let start = ContinuousClock.now
            do {
                let candidates = try await backend.translate(request)
                guard !candidates.isEmpty else { continue }
                let duration = ContinuousClock.now - start
                let latencyMs = Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)

                let fallbackNotice: String? = (index > 0 && configuration.preferredEngine != .auto)
                    ? "已自动切换至 \(engineKind.shortBadge)（\(primaryFailureReason ?? "主引擎不可用")）"
                    : nil

                let result = TranslationResult(
                    sourceText: trimmed,
                    detectedSource: detectedSource,
                    targetLanguage: target,
                    tone: tone,
                    candidates: candidates,
                    engineUsed: engineKind,
                    latencyMs: max(1, latencyMs),
                    fromCache: false,
                    fallbackNotice: fallbackNotice
                )
                await cache.set(cacheKey, result: result)
                return result
            } catch is CancellationError {
                throw TranslationEngineError.cancelled
            } catch TranslationEngineError.cancelled {
                throw TranslationEngineError.cancelled
            } catch {
                if index == 0 {
                    primaryFailureReason = error.localizedDescription
                }
                lastError = error
            }
        }

        throw lastError
    }

    public func clearCache() async {
        await cache.clear()
    }

    /// Computes ordered engine fallback chain based on user preference and configured credentials.
    private func resolveEngineChain(
        preferred: TranslationEngineKind,
        configuration: TransKeyConfiguration,
        tone: TranslationTone
    ) -> [TranslationEngineKind] {
        switch preferred {
        case .auto:
            var chain: [TranslationEngineKind] = []
            // 1. If user configured native Google Gemini API Key, prioritize it!
            if configuration.isGeminiConfigured {
                chain.append(.gemini)
            }
            // 2. If user explicitly configured an OpenAI-compatible LLM (OpenAI / DeepSeek / Ollama)
            if configuration.isOpenAIConfigured {
                chain.append(.openAICompatible)
            }
            // 3. If DeepL is configured, great accuracy + JA formality
            if configuration.isDeepLConfigured {
                chain.append(.deepL)
            }
            // 4. When user requests a specific tone (formal/casual/concise), try Apple Intelligence on-device LLM before plain NMT
            if tone != .natural && AppleIntelligenceEngine.isAvailableOnThisMac {
                chain.append(.appleIntelligence)
            }
            // 5. Apple on-device offline Translation (instant if language pack is installed)
            chain.append(.appleTranslation)
            // 6. Apple Intelligence on-device LLM (if not already added)
            if tone == .natural && AppleIntelligenceEngine.isAvailableOnThisMac {
                chain.append(.appleIntelligence)
            }
            // 7. Google Translate zero-config fast fallback so TransKey ALWAYS works out of the box!
            chain.append(.googleFast)
            return chain

        case .gemini:
            return [.gemini, .appleTranslation, .googleFast]
        case .appleTranslation:
            return [.appleTranslation, .googleFast]
        case .appleIntelligence:
            return [.appleIntelligence, .appleTranslation, .googleFast]
        case .openAICompatible:
            return [.openAICompatible, .appleTranslation, .googleFast]
        case .deepL:
            return [.deepL, .appleTranslation, .googleFast]
        case .googleFast:
            return [.googleFast, .appleTranslation]
        }
    }
}
