import AppKit
import SwiftUI
import TransKeyCore

/// Native NSVisualEffectView wrapper with solid elevated tint for WCAG AAA readability
/// in both macOS Light Mode and Dark Mode.
struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

/// Compact, high-contrast macOS system-style IME HUD.
/// Features:
/// - High-contrast native palette (zero blue-on-grey)
/// - 1-7 horizontal Pinyin candidate strip with pagination
/// - Anti-flicker live translation strip (dims previous translation smoothly while updating)
/// - Japanese Hiragana reading + concise Chinese nuance/back-translation verification hint
/// - Inline retry (`⌘R`) & Settings shortcut on error
struct CandidateHUDView: View {
    var hud: HUDViewModel
    var onSelectPinyin: (Int) -> Void
    var onPrevPinyinPage: () -> Void
    var onNextPinyinPage: () -> Void
    var onSelectTranslation: (Int) -> Void
    var onCycleTranslation: (Int) -> Void
    var onRetryTranslation: () -> Void
    var onToggleLanguage: () -> Void
    var onCycleTone: () -> Void
    var onToggleTypingMode: () -> Void
    var onOpenSettings: (SettingsTab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topCompositionBar
                .padding(.horizontal, 11)
                .padding(.top, 8)
                .padding(.bottom, 6)

            if !hud.pinyinPageCandidates.isEmpty {
                Divider().opacity(0.35)
                pinyinCandidateBar
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }

            Divider().opacity(0.35)

            translationRow
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
        }
        .frame(minWidth: 380, maxWidth: 500, alignment: .leading)
        .background(
            ZStack {
                VisualEffectBackdrop(material: .popover)
                Color(nsColor: .windowBackgroundColor).opacity(0.88)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.75)
        )
    }

    // MARK: - Row 1: Composition + Compact Mode Controls

    private var topCompositionBar: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if !hud.composedText.isEmpty {
                    Text(hud.composedText)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                if !hud.formattedPinyin.isEmpty {
                    Text(hud.formattedPinyin)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .underline(true, color: Color.primary.opacity(0.35))
                }
                if hud.isInlineEnglishActive && hud.formattedPinyin.isEmpty {
                    Text("EN")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                }
            }
            .lineLimit(1)
            .truncationMode(.head)

            Spacer(minLength: 8)

            Button(action: onToggleTypingMode) {
                Text(hud.typingMode.shortLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("轻按 Shift 或 ⌥Space 切换 拼音 / 直输")

            Button(action: onToggleLanguage) {
                HStack(spacing: 3) {
                    Text(hud.targetLanguage.flag)
                        .font(.system(size: 11))
                    Text(hud.targetLanguage.shortBadge)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("⇥")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("按 Tab 切换 英语 ↔ 日语")

            Button(action: onCycleTone) {
                Text(hud.tone.shortLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("按 Shift+Tab 切换语气（自然 / 敬语 / 口语 / 简洁）")

            Button {
                onOpenSettings(.playground)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("打开 TransKey 偏好设置")
        }
    }

    // MARK: - Row 2: System-Style Horizontal Pinyin Candidates (1-7)

    private var pinyinCandidateBar: some View {
        HStack(spacing: 3) {
            ForEach(Array(hud.pinyinPageCandidates.enumerated()), id: \.element.id) { idx, item in
                let isSelected = idx == hud.selectedPinyinIndex
                Button {
                    onSelectPinyin(idx)
                } label: {
                    HStack(spacing: 3) {
                        Text("\(idx + 1)")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                        Text(item.text)
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            if hud.pinyinTotalPages > 1 {
                HStack(spacing: 2) {
                    Button(action: onPrevPinyinPage) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(hud.pinyinPage > 0 ? Color.primary : Color.secondary.opacity(0.4))
                            .frame(width: 16, height: 18)
                    }
                    .buttonStyle(.plain)
                    .disabled(hud.pinyinPage == 0)

                    Text("\(hud.pinyinPage + 1)/\(hud.pinyinTotalPages)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Button(action: onNextPinyinPage) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(hud.pinyinPage + 1 < hud.pinyinTotalPages ? Color.primary : Color.secondary.opacity(0.4))
                            .frame(width: 16, height: 18)
                    }
                    .buttonStyle(.plain)
                    .disabled(hud.pinyinPage + 1 >= hud.pinyinTotalPages)
                }
            }
        }
    }

    // MARK: - Row 3: Anti-Flicker Live Translation Strip

    @ViewBuilder
    private var translationRow: some View {
        switch hud.translationState {
        case .idle:
            HStack(spacing: 6) {
                Text("⏎ 上屏\(hud.targetLanguage.chineseName)译文 · ⇧⏎ 上屏原文")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }

        case .translating:
            if let previous = hud.lastCompletedResult {
                // Anti-flicker: keep previous translation smoothly visible (dimmed) with a subtle inline spinner
                translationContentView(for: previous, isUpdating: true)
            } else {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(hud.isPendingCommit ? "正在翻译并上屏..." : "正在翻译为\(hud.targetLanguage.chineseName)...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }

        case .error(let message):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.orange)
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button("重试 ⌘R", action: onRetryTranslation)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("引擎设置") {
                    onOpenSettings(.engines)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

        case .ready(let result):
            translationContentView(for: result, isUpdating: false)
        }
    }

    @ViewBuilder
    private func translationContentView(for result: TranslationResult, isUpdating: Bool) -> some View {
        let activeIdx = min(hud.selectedTranslationIndex, max(0, result.candidates.count - 1))
        if let candidate = result.candidates.indices.contains(activeIdx) ? result.candidates[activeIdx] : result.candidates.first {
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    onSelectTranslation(activeIdx)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2.5) {
                            Text(candidate.text)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.primary)
                                .opacity(isUpdating ? 0.55 : 1.0)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)

                            if let reading = candidate.reading, !reading.isEmpty {
                                Text(reading)
                                    .font(.system(size: 11.5, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .opacity(isUpdating ? 0.55 : 1.0)
                                    .lineLimit(2)
                            }

                            if let nuance = candidate.nuanceNote, !nuance.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.bubble")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                    Text(nuance)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .opacity(isUpdating ? 0.55 : 1.0)
                            }
                        }

                        Spacer(minLength: 8)

                        if isUpdating {
                            ProgressView()
                                .controlSize(.mini)
                        } else if result.candidates.count > 1 {
                            HStack(spacing: 2) {
                                Button {
                                    onCycleTranslation(-1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 16, height: 16)
                                }
                                .buttonStyle(.plain)

                                Text("\(activeIdx + 1)/\(result.candidates.count)")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)

                                Button {
                                    onCycleTranslation(1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 16, height: 16)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .help("按 ↑ / ↓ 切换其他译法（或 ⌘1/⌘2/⌘3 直接上屏）")
                        }
                    }
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    Text(hud.isPendingCommit ? "正在上屏译文..." : "⏎ 上屏译文 · ⇧⏎ 原文")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    if let style = candidate.styleLabel, !style.isEmpty {
                        Text("· \(style)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if isUpdating {
                        Text("更新中...")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(result.fromCache
                             ? "\(result.engineUsed.shortBadge) · ⚡缓存"
                             : "\(result.engineUsed.shortBadge) · \(result.latencyMs)ms")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
