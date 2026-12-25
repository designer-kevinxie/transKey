import AppKit
import SwiftUI
import TransKeyCore
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case playground = "实时体验"
    case engines = "翻译引擎"
    case input = "输入与快捷键"
    case memory = "输入记忆"
    case glossary = "术语词库"
    case history = "翻译历史"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .playground: return "sparkles.rectangle.stack"
        case .engines: return "cpu"
        case .input: return "keyboard"
        case .memory: return "brain.head.profile"
        case .glossary: return "book.closed"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

struct SettingsView: View {
    @Bindable var store: SettingsStore
    @State private var selectedTab: SettingsTab

    init(store: SettingsStore, initialTab: SettingsTab = .playground) {
        self.store = store
        self._selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 185, max: 210)
        } detail: {
            Group {
                switch selectedTab {
                case .playground:
                    PlaygroundTabView(store: store)
                case .engines:
                    EnginesTabView(store: store)
                case .input:
                    InputSettingsTabView(store: store)
                case .memory:
                    InputMemoryTabView(store: store)
                case .glossary:
                    GlossaryTabView(store: store)
                case .history:
                    HistoryTabView(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - 1. Live Playground Tab

private struct PlaygroundTabView: View {
    @Bindable var store: SettingsStore
    @State private var sampleText: String = "明天下午三点我们开会确认一下新功能的上线时间。"
    @State private var targetLanguage: TargetLanguage = .english
    @State private var tone: TranslationTone = .natural
    @State private var isTranslating = false
    @State private var result: TranslationResult?
    @State private var errorMessage: String?
    @State private var copiedId: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Hero header
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.accentColor.gradient)
                            .frame(width: 44, height: 44)
                        Text("译")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("TransKey 译键")
                            .font(.title2.bold())
                        Text("原生 macOS 实时翻译输入法 · 支持中→英、中→日、英→日与语气切换")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                // Quick test box
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("实时翻译测试台")
                            .font(.headline)
                        Spacer()
                        Picker("目标语言", selection: $targetLanguage) {
                            ForEach(TargetLanguage.allCases) { lang in
                                Text("\(lang.flag) \(lang.displayName)").tag(lang)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)

                        Picker("语气", selection: $tone) {
                            ForEach(TranslationTone.allCases) { t in
                                Text(t.shortLabel).tag(t)
                            }
                        }
                        .frame(width: 110)
                    }

                    TextEditor(text: $sampleText)
                        .font(.system(size: 14))
                        .frame(height: 76)
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        )

                    HStack {
                        Button("示例：会议") {
                            sampleText = "明天下午三点我们开会确认一下新功能的上线时间。"
                            runTest()
                        }
                        .buttonStyle(.link)
                        Button("示例：旅行日语") {
                            sampleText = "请问去新宿站怎么走？我想买一张新干线车票。"
                            targetLanguage = .japanese
                            runTest()
                        }
                        .buttonStyle(.link)
                        Button("示例：英译日") {
                            sampleText = "Could we push the PRD review to Thursday afternoon?"
                            targetLanguage = .japanese
                            runTest()
                        }
                        .buttonStyle(.link)

                        Spacer()

                        Button {
                            runTest()
                        } label: {
                            HStack(spacing: 6) {
                                if isTranslating {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "sparkles")
                                }
                                Text("立即翻译")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isTranslating || sampleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(14)
                .background(Color.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // Results card
                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(errorMessage).font(.subheadline)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if let result {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("翻译结果")
                                .font(.headline)
                            Spacer()
                            Text("\(result.engineUsed.displayName) · \(result.fromCache ? "缓存命中" : "\(result.latencyMs)ms")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        ForEach(result.candidates) { item in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.text)
                                        .font(.system(size: 15, weight: .medium))
                                        .textSelection(.enabled)
                                    if let reading = item.reading, !reading.isEmpty {
                                        Text(reading)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                    if let nuance = item.nuanceNote, !nuance.isEmpty {
                                        Label(nuance, systemImage: "checkmark.bubble")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                                Spacer()
                                if let style = item.styleLabel {
                                    Text(style)
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Color.accentColor.opacity(0.12))
                                        .foregroundStyle(Color.accentColor)
                                        .clipShape(Capsule())
                                }
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(item.text, forType: .string)
                                    copiedId = item.id
                                } label: {
                                    Image(systemName: copiedId == item.id ? "checkmark" : "doc.on.doc")
                                }
                                .buttonStyle(.borderless)
                                .help("复制译文")
                            }
                            .padding(10)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(14)
                    .background(Color.primary.opacity(0.035))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                // Quick activation guide
                VStack(alignment: .leading, spacing: 8) {
                    Text("如何在系统中启用 TransKey 输入法")
                        .font(.headline)
                    Text("1. 打开「系统设置」→「键盘」→「文字输入」→ 点击「编辑...」")
                        .font(.subheadline)
                    Text("2. 点击左下角「+」，在「中文（简体）」下选择「TransKey 译键」（译英文 / 译日文）")
                        .font(.subheadline)
                    Text("3. 在任意应用（微信、Slack、VS Code、Safari）切换至 TransKey，输入拼音后直接按 Return 即可上屏译文，按 Tab 秒切英/日！")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(22)
        }
        .onAppear {
            targetLanguage = store.defaultTargetLanguage
            tone = store.defaultTone
        }
    }

    private func runTest() {
        let text = sampleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isTranslating = true
        errorMessage = nil
        let cfg = store.snapshot
        let lang = targetLanguage
        let selectedTone = tone

        Task {
            do {
                let res = try await TranslationRouter.shared.translate(
                    text: text,
                    target: lang,
                    tone: selectedTone,
                    configuration: cfg
                )
                await MainActor.run {
                    self.result = res
                    self.isTranslating = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isTranslating = false
                }
            }
        }
    }
}

// MARK: - 2. Engines Tab

private struct EnginesTabView: View {
    @Bindable var store: SettingsStore
    @State private var cacheCleared = false
    @State private var isTestingGemini = false
    @State private var geminiTestMessage: String?
    @State private var geminiTestSucceeded: Bool?
    @State private var isTestingOpenAI = false
    @State private var openAITestMessage: String?
    @State private var openAITestSucceeded: Bool?
    @State private var isTestingDeepL = false
    @State private var deepLTestMessage: String?
    @State private var deepLTestSucceeded: Bool?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("翻译引擎配置")
                    .font(.title2.bold())

                VStack(alignment: .leading, spacing: 8) {
                    Picker("首选翻译引擎", selection: $store.preferredEngine) {
                        ForEach(TranslationEngineKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .pickerStyle(.menu)

                    Text(store.preferredEngine.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 12) {
                        Label(
                            AppleIntelligenceEngine.isAvailableOnThisMac
                                ? "Apple Intelligence 端侧模型：可用"
                                : "Apple Intelligence 端侧模型：未启用/不支持",
                            systemImage: AppleIntelligenceEngine.isAvailableOnThisMac
                                ? "checkmark.seal.fill"
                                : "info.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(AppleIntelligenceEngine.isAvailableOnThisMac ? .green : .secondary)

                        Spacer()

                        Button(cacheCleared ? "已清空缓存" : "清空翻译缓存") {
                            Task {
                                await TranslationRouter.shared.clearCache()
                                await MainActor.run { cacheCleared = true }
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .background(Color.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // Google Gemini Native (AI Studio)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Google Gemini（AI Studio 原生 · 推荐）", systemImage: "sparkles")
                            .font(.headline)
                        Spacer()
                        if store.snapshot.isGeminiConfigured {
                            Label("已存 macOS 钥匙串", systemImage: "lock.shield.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                        }
                    }

                    Text("直连最新 Gemini Interactions API（v1），默认开启 store=false 不留存输入记录；支持 3 条风格候选与日语读音。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("API Key").font(.subheadline).frame(width: 96, alignment: .trailing)
                            HStack(spacing: 6) {
                                SecureField("粘贴你的 Google AI Studio API Key（AIza...）", text: $store.geminiAPIKey)
                                    .textFieldStyle(.roundedBorder)
                                Button("粘贴") {
                                    if let pasted = NSPasteboard.general.string(forType: .string)?
                                        .trimmingCharacters(in: .whitespacesAndNewlines),
                                       !pasted.isEmpty {
                                        store.geminiAPIKey = pasted
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("从剪贴板一键粘贴 API Key（也支持 ⌘V）")
                            }
                        }
                        GridRow {
                            Text("模型选择").font(.subheadline).frame(width: 96, alignment: .trailing)
                            HStack(spacing: 6) {
                                TextField("gemini-3.5-flash-lite", text: $store.geminiModel)
                                    .textFieldStyle(.roundedBorder)
                                Menu("快速切换") {
                                    ForEach(GeminiModelOption.options) { opt in
                                        Button(opt.label) {
                                            store.geminiModel = opt.id
                                        }
                                    }
                                }
                                .frame(width: 92)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            testGeminiConnection()
                        } label: {
                            HStack(spacing: 5) {
                                if isTestingGemini {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "bolt.horizontal.circle")
                                }
                                Text("测试连接")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isTestingGemini || !store.snapshot.isGeminiConfigured)

                        if store.preferredEngine != .gemini && store.snapshot.isGeminiConfigured {
                            Button("设为首选引擎") {
                                store.preferredEngine = .gemini
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Spacer()

                        Link("获取 AI Studio API Key ↗", destination: URL(string: "https://aistudio.google.com/apikey")!)
                            .font(.caption)
                    }

                    if let geminiTestMessage {
                        let ok = geminiTestSucceeded == true
                        HStack(spacing: 6) {
                            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(ok ? Color.green : Color.orange)
                            Text(geminiTestMessage)
                                .font(.caption)
                                .foregroundStyle(ok ? Color.primary : Color.orange)
                                .textSelection(.enabled)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(14)
                .background(Color.accentColor.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.2), lineWidth: 0.75)
                )

                // Apple Offline Translation Language Pack Manager
                AppleLanguagePackManagerView()

                // OpenAI / DeepSeek / Gemini / Groq / Ollama
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("OpenAI 兼容大模型 (支持多候选 + 语气 + 日语读音)")
                            .font(.headline)
                        Spacer()
                    }

                    // Quick provider presets
                    HStack(spacing: 6) {
                        Text("快速预设:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(OpenAIProviderPreset.presets) { preset in
                            Button(preset.name) {
                                store.applyPreset(preset)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("API Base URL").font(.subheadline).frame(width: 96, alignment: .trailing)
                            TextField("https://api.openai.com/v1", text: $store.openAIBaseURL)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("模型名称").font(.subheadline).frame(width: 96, alignment: .trailing)
                            TextField("gpt-4.1-mini", text: $store.openAIModel)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("API Key").font(.subheadline).frame(width: 96, alignment: .trailing)
                            HStack(spacing: 6) {
                                SecureField("保存在 macOS 钥匙串中（本机 Ollama 可留空）", text: $store.openAIAPIKey)
                                    .textFieldStyle(.roundedBorder)
                                Button("粘贴") {
                                    if let pasted = NSPasteboard.general.string(forType: .string)?
                                        .trimmingCharacters(in: .whitespacesAndNewlines),
                                       !pasted.isEmpty {
                                        store.openAIAPIKey = pasted
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            testOpenAIConnection()
                        } label: {
                            HStack(spacing: 5) {
                                if isTestingOpenAI {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "bolt.horizontal.circle")
                                }
                                Text("测试连接")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isTestingOpenAI || !store.snapshot.isOpenAIConfigured)

                        if store.preferredEngine != .openAICompatible && store.snapshot.isOpenAIConfigured {
                            Button("设为首选引擎") {
                                store.preferredEngine = .openAICompatible
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer()
                    }

                    if let openAITestMessage {
                        let ok = openAITestSucceeded == true
                        HStack(spacing: 6) {
                            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(ok ? Color.green : Color.orange)
                            Text(openAITestMessage)
                                .font(.caption)
                                .foregroundStyle(ok ? Color.primary : Color.orange)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(14)
                .background(Color.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // DeepL
                VStack(alignment: .leading, spacing: 10) {
                    Text("DeepL API (支持日语敬语/口语映射)")
                        .font(.headline)

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("DeepL Key").font(.subheadline).frame(width: 96, alignment: .trailing)
                            HStack(spacing: 6) {
                                SecureField("保存在 macOS 钥匙串中（Free Key 以 :fx 结尾）", text: $store.deepLAPIKey)
                                    .textFieldStyle(.roundedBorder)
                                Button("粘贴") {
                                    if let pasted = NSPasteboard.general.string(forType: .string)?
                                        .trimmingCharacters(in: .whitespacesAndNewlines),
                                       !pasted.isEmpty {
                                        store.deepLAPIKey = pasted
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        GridRow {
                            Text("").frame(width: 96)
                            Toggle("使用 DeepL Pro 接口 (api.deepl.com)", isOn: $store.deepLUseProEndpoint)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            testDeepLConnection()
                        } label: {
                            HStack(spacing: 5) {
                                if isTestingDeepL {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "bolt.horizontal.circle")
                                }
                                Text("测试连接")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isTestingDeepL || !store.snapshot.isDeepLConfigured)

                        if store.preferredEngine != .deepL && store.snapshot.isDeepLConfigured {
                            Button("设为首选引擎") {
                                store.preferredEngine = .deepL
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer()
                    }

                    if let deepLTestMessage {
                        let ok = deepLTestSucceeded == true
                        HStack(spacing: 6) {
                            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(ok ? Color.green : Color.orange)
                            Text(deepLTestMessage)
                                .font(.caption)
                                .foregroundStyle(ok ? Color.primary : Color.orange)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(14)
                .background(Color.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(22)
        }
    }

    private func testGeminiConnection() {
        isTestingGemini = true
        geminiTestMessage = nil
        geminiTestSucceeded = nil
        let cfg = store.snapshot
        let start = ContinuousClock.now

        Task {
            do {
                let engine = GeminiEngine()
                let req = TranslationRequest(
                    text: "明天下午三点开会",
                    sourceLanguage: .chineseSimplified,
                    targetLanguage: .japanese,
                    tone: .natural,
                    configuration: cfg
                )
                let candidates = try await engine.translate(req)
                let elapsed = ContinuousClock.now - start
                let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
                let preview = candidates.first?.text ?? ""
                await MainActor.run {
                    isTestingGemini = false
                    geminiTestSucceeded = true
                    geminiTestMessage = "连接成功（\(max(1, ms))ms · \(candidates.count) 条候选）：\(preview)"
                }
            } catch {
                await MainActor.run {
                    isTestingGemini = false
                    geminiTestSucceeded = false
                    geminiTestMessage = error.localizedDescription
                }
            }
        }
    }

    private func testOpenAIConnection() {
        isTestingOpenAI = true
        openAITestMessage = nil
        openAITestSucceeded = nil
        let cfg = store.snapshot
        let start = ContinuousClock.now

        Task {
            do {
                let engine = OpenAICompatibleEngine()
                let req = TranslationRequest(
                    text: "明天下午三点开会",
                    sourceLanguage: .chineseSimplified,
                    targetLanguage: .english,
                    tone: .natural,
                    configuration: cfg
                )
                let candidates = try await engine.translate(req)
                let elapsed = ContinuousClock.now - start
                let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
                let preview = candidates.first?.text ?? ""
                await MainActor.run {
                    isTestingOpenAI = false
                    openAITestSucceeded = true
                    openAITestMessage = "连接成功（\(max(1, ms))ms · \(candidates.count) 条候选）：\(preview)"
                }
            } catch {
                await MainActor.run {
                    isTestingOpenAI = false
                    openAITestSucceeded = false
                    openAITestMessage = error.localizedDescription
                }
            }
        }
    }

    private func testDeepLConnection() {
        isTestingDeepL = true
        deepLTestMessage = nil
        deepLTestSucceeded = nil
        let cfg = store.snapshot
        let start = ContinuousClock.now

        Task {
            do {
                let engine = DeepLEngine()
                let req = TranslationRequest(
                    text: "明天下午三点开会",
                    sourceLanguage: .chineseSimplified,
                    targetLanguage: .japanese,
                    tone: .formal,
                    configuration: cfg
                )
                let candidates = try await engine.translate(req)
                let elapsed = ContinuousClock.now - start
                let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
                let preview = candidates.first?.text ?? ""
                await MainActor.run {
                    isTestingDeepL = false
                    deepLTestSucceeded = true
                    deepLTestMessage = "连接成功（\(max(1, ms))ms）：\(preview)"
                }
            } catch {
                await MainActor.run {
                    isTestingDeepL = false
                    deepLTestSucceeded = false
                    deepLTestMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - 3. Input & Shortcuts Tab

private struct InputSettingsTabView: View {
    @Bindable var store: SettingsStore

    private let shortcuts: [(String, String)] = [
        ("Return", "直接上屏当前选中的译文"),
        ("Shift + Return", "上屏原始输入内容（不翻译）"),
        ("Tab", "在 🇺🇸 英语 ↔ 🇯🇵 日语 之间瞬间切换并重译"),
        ("Shift + Tab", "循环切换语气（自然 → 敬语 → 口语 → 简洁）"),
        ("Space / 1-7", "选定当前拼音候选词（与系统拼音一致）"),
        ("- / = 或 [ / ]", "拼音候选词翻页（← / → 左右选词）"),
        ("⌘1 / ⌘2 / ⌘3", "直接上屏第 1 / 2 / 3 条译文候选"),
        ("↑ / ↓", "上下切换多条译文候选"),
        ("⌘R", "翻译出错或超时时立即重试"),
        ("轻按 Shift 或 ⌥Space", "在「中文拼音」与「直接输入翻译 (EN→JA)」间切换"),
        ("Esc", "清空当前输入并隐藏悬浮窗")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("输入体验与快捷键")
                    .font(.title2.bold())

                Form {
                    Picker("默认目标语言", selection: $store.defaultTargetLanguage) {
                        ForEach(TargetLanguage.allCases) { lang in
                            Text("\(lang.flag) \(lang.displayName)").tag(lang)
                        }
                    }

                    Picker("默认翻译语气", selection: $store.defaultTone) {
                        ForEach(TranslationTone.allCases) { tone in
                            Text(tone.displayName).tag(tone)
                        }
                    }

                    Toggle("输入时自动实时预览译文", isOn: $store.autoLiveTranslate)

                    if store.autoLiveTranslate {
                        HStack {
                            Text("实时翻译防抖延迟")
                            Spacer()
                            Slider(
                                value: Binding(
                                    get: { Double(store.liveTranslateDebounceMs) },
                                    set: { store.liveTranslateDebounceMs = Int($0) }
                                ),
                                in: 120...600,
                                step: 20
                            )
                            .frame(width: 180)
                            Text("\(store.liveTranslateDebounceMs) ms")
                                .font(.caption.monospacedDigit())
                                .frame(width: 52, alignment: .trailing)
                        }
                    }

                    Toggle("开启中文输入偏好记忆（高频词、自造词与上下文自动靠前）", isOn: $store.inputMemoryEnabled)
                    Toggle("按应用自动记忆目标语言与输入模式（如 Slack→EN、LINE→JA）", isOn: $store.perAppMemoryEnabled)
                    Toggle("日语译文下方显示读音（假名 / 罗马音）", isOn: $store.showJapaneseReading)
                    Toggle("日语译文附带中文语气校验提示（0 额外延迟，确认敬语/口语）", isOn: $store.showJapaneseNuanceHint)
                    Toggle("启用模糊拼音（zh/z, ch/c, sh/s, in/ing 等）", isOn: $store.fuzzyPinyinEnabled)
                    Toggle("中文拼音模式自动转换中文标点", isOn: $store.smartPunctuationEnabled)
                }
                .formStyle(.grouped)

                if store.perAppMemoryEnabled && !store.appProfiles.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("已记住的应用偏好（\(store.appProfiles.count) 个应用）")
                                .font(.headline)
                            Spacer()
                            Button("清空应用记忆", role: .destructive) {
                                store.clearAppProfiles()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        ForEach(Array(store.appProfiles.values).sorted(by: { $0.updatedAt > $1.updatedAt })) { profile in
                            HStack(spacing: 8) {
                                Text(profile.appName)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(profile.typingMode.shortLabel) · \(profile.targetLanguage.flag) \(profile.targetLanguage.shortBadge) · \(profile.tone.shortLabel)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button(role: .destructive) {
                                    store.removeProfile(forBundleID: profile.bundleIdentifier)
                                } label: {
                                    Image(systemName: "xmark.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(14)
                    .background(Color.primary.opacity(0.035))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("快捷键速查表")
                        .font(.headline)
                    ForEach(shortcuts, id: \.0) { key, desc in
                        HStack {
                            Text(key)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .frame(width: 155, alignment: .leading)
                            Text(desc)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                }
                .padding(14)
                .background(Color.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(22)
        }
    }
}

// MARK: - 4. Input Memory (Personal Chinese Dictionary) Tab

private struct InputMemoryTabView: View {
    @Bindable var store: SettingsStore
    @State private var entries: [UserMemoryEntry] = []
    @State private var bigramCount: Int = 0
    @State private var searchText: String = ""
    @State private var newPinyin: String = ""
    @State private var newWord: String = ""
    @State private var showClearConfirm: Bool = false
    @State private var backupStatusMessage: String?

    private let segmenter = PinyinSegmenter()

    private var filteredEntries: [UserMemoryEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter {
            $0.text.contains(q) ||
            $0.pinyin.replacingOccurrences(of: " ", with: "").contains(q) ||
            $0.pinyin.contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("中文输入记忆（个人偏好词库）")
                        .font(.title2.bold())
                    Text("自动记住你高频输入的词、人名/专有名词自造词与前后词搭配，常用词会越打越靠前；全部数据仅存储在本地。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("启用记忆", isOn: $store.inputMemoryEnabled)
                    .toggleStyle(.switch)
            }

            // Stats + quick actions
            HStack(spacing: 12) {
                Label("已记住 \(entries.count) 个词条", systemImage: "text.word.spacing")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Label("\(bigramCount) 条上下文搭配", systemImage: "arrow.triangle.branch")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                TextField("搜索词语或拼音...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                Button("导出备份") {
                    exportBackup()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("导出个人输入记忆、术语词库与应用偏好为 JSON 文件（不含 API Key）")
                Button("导入恢复") {
                    importBackup()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("清空记忆", role: .destructive) {
                    showClearConfirm = true
                }
                .controlSize(.small)
                .disabled(entries.isEmpty && bigramCount == 0)
            }

            if let backupStatusMessage {
                Text(backupStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Manual custom word + pin bar
            HStack(spacing: 8) {
                TextField("拼音（如 yijian 或 yi jian）", text: $newPinyin)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                TextField("中文词（如 译键）", text: $newWord)
                    .textFieldStyle(.roundedBorder)
                Button("添加并置顶") {
                    addManualEntry()
                }
                .buttonStyle(.borderedProminent)
                .disabled(newPinyin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if filteredEntries.isEmpty {
                ContentUnavailableView(
                    entries.isEmpty ? "还没有记录的中文偏好" : "没有匹配的记忆词条",
                    systemImage: "brain.head.profile",
                    description: Text(entries.isEmpty
                        ? "使用 TransKey 正常输入中文后，你常选的字词与组合词会自动出现在这里，下次输入自动排在最前面。"
                        : "换个关键词试试，或直接在上方手动添加常用词。")
                )
            } else {
                List {
                    ForEach(filteredEntries) { item in
                        HStack(spacing: 10) {
                            Text(item.text)
                                .font(.system(size: 14, weight: .semibold))
                                .frame(minWidth: 72, alignment: .leading)

                            Text(item.pinyin.replacingOccurrences(of: " ", with: "'"))
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.secondary)

                            Spacer()

                            Text("\(item.count) 次")
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(Capsule())

                            Text(item.lastUsedAt, style: .relative)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .trailing)

                            Button {
                                PinyinLexicon.shared.setPinned(id: item.id, isPinned: !item.isPinned)
                                reload()
                            } label: {
                                Image(systemName: item.isPinned ? "star.fill" : "star")
                                    .foregroundStyle(item.isPinned ? Color.orange : Color.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(item.isPinned ? "取消置顶" : "置顶该词（始终排第一）")

                            Button(role: .destructive) {
                                PinyinLexicon.shared.removeMemoryEntry(id: item.id)
                                reload()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("删除此记忆（移除误选词）")
                        }
                        .padding(.vertical, 3)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(22)
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .transKeyUserMemoryDidChange)) { _ in
            reload()
        }
        .confirmationDialog("确定要清空所有已学习的中文输入记忆吗？", isPresented: $showClearConfirm) {
            Button("清空全部记忆", role: .destructive) {
                PinyinLexicon.shared.clearAllMemory()
                reload()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func reload() {
        entries = PinyinLexicon.shared.allMemoryEntries()
        bigramCount = PinyinLexicon.shared.bigramCount()
    }

    private func addManualEntry() {
        let rawPy = newPinyin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let word = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPy.isEmpty, !word.isEmpty else { return }

        // Automatically segment continuous pinyin ("yijian" -> "yi jian") if user didn't add spaces
        let normalizedPy: String
        if rawPy.contains(" ") || rawPy.contains("'") {
            normalizedPy = PinyinLexicon.normalizePinyin(rawPy)
        } else if let seg = segmenter.segment(rawPy, maxPaths: 1).first, !seg.syllables.isEmpty {
            normalizedPy = seg.syllables.joined(separator: " ")
        } else {
            normalizedPy = rawPy
        }

        PinyinLexicon.shared.addCustomWord(pinyin: normalizedPy, text: word, isPinned: true)
        newPinyin = ""
        newWord = ""
        reload()
    }

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "TransKey-Backup.json"
        panel.title = "导出 TransKey 个人记忆与术语备份"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try TransKeyBackupStore.exportJSON(
                lexicon: PinyinLexicon.shared,
                glossary: store.glossary,
                appProfiles: store.appProfiles
            )
            try data.write(to: url, options: .atomic)
            backupStatusMessage = "已导出备份至 \(url.lastPathComponent)（含输入记忆、术语库与应用偏好，不含 API Key）"
        } catch {
            backupStatusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.title = "导入 TransKey 个人记忆与术语备份"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let archive = try TransKeyBackupStore.decodeJSON(data)
            let summary = TransKeyBackupStore.importArchive(
                archive,
                into: PinyinLexicon.shared,
                settings: store
            )
            reload()
            backupStatusMessage = "导入成功：合并 \(summary.importedMemoryEntries) 条输入记忆、\(summary.importedGlossaryEntries) 条术语、\(summary.importedAppProfiles) 个应用偏好"
        } catch {
            backupStatusMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 5. Glossary Tab

private struct GlossaryTabView: View {
    @Bindable var store: SettingsStore
    @State private var newSource = ""
    @State private var newEnglish = ""
    @State private var newJapanese = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("专业术语锁定词库")
                    .font(.title2.bold())
                Text("添加固定术语映射，确保产品名、技术词、团队黑话在所有翻译引擎中保持一致。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            // Add row
            HStack(spacing: 8) {
                TextField("源词（如：需求评审）", text: $newSource)
                    .textFieldStyle(.roundedBorder)
                TextField("英语译文（PRD review）", text: $newEnglish)
                    .textFieldStyle(.roundedBorder)
                TextField("日语译文（仕様レビュー）", text: $newJapanese)
                    .textFieldStyle(.roundedBorder)
                Button("添加") {
                    let src = newSource.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !src.isEmpty else { return }
                    store.glossary.insert(
                        GlossaryEntry(
                            sourceTerm: src,
                            englishTarget: newEnglish.trimmingCharacters(in: .whitespacesAndNewlines),
                            japaneseTarget: newJapanese.trimmingCharacters(in: .whitespacesAndNewlines)
                        ),
                        at: 0
                    )
                    newSource = ""
                    newEnglish = ""
                    newJapanese = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            List {
                ForEach(store.glossary) { entry in
                    HStack {
                        Text(entry.sourceTerm)
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 140, alignment: .leading)
                        Text("EN: \(entry.englishTarget.isEmpty ? "—" : entry.englishTarget)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("JA: \(entry.japaneseTarget.isEmpty ? "—" : entry.japaneseTarget)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(role: .destructive) {
                            store.glossary.removeAll { $0.id == entry.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(22)
    }
}

// MARK: - 5. History Tab

private struct HistoryTabView: View {
    @Bindable var store: SettingsStore
    @State private var searchText = ""

    private var filtered: [HistoryRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.history }
        return store.history.filter {
            $0.sourceText.localizedCaseInsensitiveContains(q) ||
            $0.translatedText.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近翻译记录")
                    .font(.title2.bold())
                Spacer()
                TextField("搜索历史...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                Button("清空", role: .destructive) {
                    store.clearHistory()
                }
                .disabled(store.history.isEmpty)
            }

            if filtered.isEmpty {
                ContentUnavailableView(
                    "暂无翻译记录",
                    systemImage: "clock",
                    description: Text("使用 TransKey 上屏译文后，最近的翻译记录会保存在这里方便回看与复制。")
                )
            } else {
                List(filtered) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Text(item.targetLanguage.flag)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.translatedText)
                                .font(.subheadline.weight(.medium))
                                .textSelection(.enabled)
                            if let reading = item.reading, !reading.isEmpty {
                                Text(reading)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text("原文：\(item.sourceText)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(item.engineUsed.shortBadge)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(item.translatedText, forType: .string)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .help("复制译文")
                        }
                    }
                    .padding(.vertical, 4)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(22)
    }
}
