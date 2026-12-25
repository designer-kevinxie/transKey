import SwiftUI
import TransKeyCore
#if canImport(Translation)
import Translation
#endif

/// Native macOS Apple Translation offline language-pack status & one-click downloader.
struct AppleLanguagePackManagerView: View {
    struct LanguagePair: Identifiable {
        let id: String
        let title: String
        let source: SourceLanguage
        let target: TargetLanguage
        let sourceIdentifier: String
        let targetIdentifier: String
    }

    private let pairs: [LanguagePair] = [
        LanguagePair(id: "zh-en", title: "简体中文 → 英语 (EN)", source: .chineseSimplified, target: .english, sourceIdentifier: "zh-Hans", targetIdentifier: "en-US"),
        LanguagePair(id: "zh-ja", title: "简体中文 → 日语 (JA)", source: .chineseSimplified, target: .japanese, sourceIdentifier: "zh-Hans", targetIdentifier: "ja-JP"),
        LanguagePair(id: "en-ja", title: "英语 → 日语 (EN → JA)", source: .english, target: .japanese, sourceIdentifier: "en-US", targetIdentifier: "ja-JP")
    ]

    @State private var statuses: [String: String] = [:]
    @State private var isChecking = false
    @State private var activeDownloadPair: LanguagePair?
    @State private var downloadFeedback: String?

    #if canImport(Translation)
    @State private var translationConfig: TranslationSession.Configuration?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple 原生离线语言包")
                        .font(.headline)
                    Text("下载后即可在无网络环境下零延迟离线翻译，完全保护隐私。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await refreshStatuses() }
                } label: {
                    Label("刷新状态", systemImage: "arrow.clockwise")
                }
                .disabled(isChecking)
            }

            ForEach(pairs) { pair in
                HStack {
                    Text(pair.title)
                        .font(.subheadline)
                    Spacer()
                    statusBadge(for: pair)
                }
                .padding(.vertical, 4)
            }

            if let feedback = downloadFeedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task {
            await refreshStatuses()
        }
        .modifier(AppleTranslationTaskModifier(
            configuration: activeConfigBinding,
            onCompleted: { message in
                downloadFeedback = message
                Task { await refreshStatuses() }
            }
        ))
    }

    #if canImport(Translation)
    private var activeConfigBinding: Binding<TranslationSession.Configuration?> {
        $translationConfig
    }
    #else
    private var activeConfigBinding: Binding<Bool> {
        .constant(false)
    }
    #endif

    @ViewBuilder
    private func statusBadge(for pair: LanguagePair) -> some View {
        let state = statuses[pair.id] ?? "checking"
        switch state {
        case "installed":
            Label("已安装离线包", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case "supported":
            Button("下载语言包") {
                triggerDownload(for: pair)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        case "unsupported":
            Text("当前系统不支持")
                .font(.caption)
                .foregroundStyle(.secondary)
        default:
            ProgressView()
                .controlSize(.mini)
        }
    }

    private func triggerDownload(for pair: LanguagePair) {
        #if canImport(Translation)
        activeDownloadPair = pair
        downloadFeedback = "正在请求 macOS 下载 \(pair.title) 语言包..."
        translationConfig = TranslationSession.Configuration(
            source: Locale.Language(identifier: pair.sourceIdentifier),
            target: Locale.Language(identifier: pair.targetIdentifier)
        )
        #endif
    }

    private func refreshStatuses() async {
        isChecking = true
        defer { isChecking = false }
        for pair in pairs {
            let status = await AppleTranslationEngine.pairStatus(from: pair.source, to: pair.target)
            statuses[pair.id] = status
        }
    }
}

#if canImport(Translation)
private struct AppleTranslationTaskModifier: ViewModifier {
    @Binding var configuration: TranslationSession.Configuration?
    var onCompleted: @MainActor @Sendable (String) -> Void

    func body(content: Content) -> some View {
        let complete = onCompleted
        let clearConfig: @MainActor @Sendable () -> Void = {
            configuration = nil
        }
        content.translationTask(configuration) { @Sendable session in
            do {
                try await session.prepareTranslation()
                await complete("语言包已就绪！现在可以使用 Apple 离线翻译。")
                await clearConfig()
            } catch {
                await complete("下载未完成：\(error.localizedDescription)")
                await clearConfig()
            }
        }
    }
}
#else
private struct AppleTranslationTaskModifier: ViewModifier {
    @Binding var configuration: Bool
    var onCompleted: (String) -> Void
    func body(content: Content) -> some View { content }
}
#endif
