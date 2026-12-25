import AppKit
import SwiftUI
import TransKeyCore

/// Native NSVisualEffectView wrapper for crisp macOS frosted glass translucency.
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

/// Floating Candidate & Live Translation HUD rendered right under the text caret.
struct CandidateHUDView: View {
    var hud: HUDViewModel
    var onSelectPinyin: (Int) -> Void
    var onSelectTranslation: (Int) -> Void
    var onToggleLanguage: () -> Void
    var onCycleTone: () -> Void
    var onToggleTypingMode: () -> Void
    var onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
                .padding(.horizontal, 12)
                .padding(.top, 9)
                .padding(.bottom, 7)

            Divider().opacity(0.45)

            sourceCompositionRow
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            if !hud.pinyinPageCandidates.isEmpty {
                pinyinCandidateStrip
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }

            Divider().opacity(0.45)

            translationSection
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

            Divider().opacity(0.35)

            footerLegend
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .frame(minWidth: 380, maxWidth: 480)
        .background(VisualEffectBackdrop(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 6) {
            // Typing mode pill (Pinyin / Direct)
            Button(action: onToggleTypingMode) {
                Text(hud.typingMode.shortLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("切换拼音 / 直接输入模式 (⌥Space 或轻按 Shift)")

            // Target language pill (EN <-> JA)
            Button(action: onToggleLanguage) {
                HStack(spacing: 4) {
                    Text(hud.targetLanguage.flag)
                        .font(.system(size: 11))
                    Text(hud.targetLanguage.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("⇥")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Color.accentColor.opacity(0.16))
                .foregroundStyle(Color.accentColor)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("按 Tab 快速切换 英语 ↔ 日语")

            // Tone pill
            Button(action: onCycleTone) {
                HStack(spacing: 3) {
                    Text(hud.tone.shortLabel)
                        .font(.system(size: 11, weight: .medium))
                    Text("⇧⇥")
                        .font(.system(size: 9.5, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("按 Shift+Tab 切换翻译语气（自然 / 敬语 / 口语 / 简洁）")

            Spacer(minLength: 8)

            // Engine & latency status
            engineStatusBadge

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("打开 TransKey 偏好设置")
        }
    }

    @ViewBuilder
    private var engineStatusBadge: some View {
        switch hud.translationState {
        case .translating:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                Text("翻译中")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        case .ready(let res):
            HStack(spacing: 4) {
                Text(res.engineUsed.shortBadge)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                if res.fromCache {
                    Text("⚡缓存")
                        .font(.system(size: 10))
                        .foregroundStyle(.green)
                } else {
                    Text("\(res.latencyMs)ms")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
        case .error:
            Text("重试")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.orange)
        case .idle:
            EmptyView()
        }
    }

    // MARK: - Source Composition Row

    private var sourceCompositionRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !hud.composedText.isEmpty {
                Text(hud.composedText)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
            }
            if !hud.formattedPinyin.isEmpty {
                Text(hud.formattedPinyin)
                    .font(.system(size: 13.5, weight: .regular, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                    .underline(true, color: Color.accentColor.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .lineLimit(2)
    }

    // MARK: - Pinyin Candidate Strip

    private var pinyinCandidateStrip: some View {
        HStack(spacing: 4) {
            ForEach(Array(hud.pinyinPageCandidates.enumerated()), id: \.element.id) { idx, item in
                let isSelected = idx == hud.selectedPinyinIndex
                Button {
                    onSelectPinyin(idx)
                } label: {
                    HStack(spacing: 3) {
                        Text("\(idx + 1)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                        Text(item.text)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.05))
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            if hud.pinyinTotalPages > 1 {
                Text("\(hud.pinyinPage + 1)/\(hud.pinyinTotalPages)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.trailing, 2)
            }
        }
    }

    // MARK: - Live Translation Candidates

    @ViewBuilder
    private var translationSection: some View {
        switch hud.translationState {
        case .idle:
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text("按 Return 立即翻译为\(hud.targetLanguage.chineseName)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 2)

        case .translating:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(hud.isPendingCommit
                     ? "正在翻译并上屏..."
                     : "正在翻译为\(hud.targetLanguage.chineseName)...")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 4)

        case .error(let message):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
            }
            .padding(.vertical, 2)

        case .ready(let result):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(result.candidates.enumerated()), id: \.element.id) { idx, candidate in
                    let isSelected = idx == hud.selectedTranslationIndex
                    Button {
                        onSelectTranslation(idx)
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            // Shortcut badge
                            Text(result.candidates.count > 1 ? "⌘\(idx + 1)" : "⏎")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                .frame(width: 24, alignment: .leading)
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 2.5) {
                                Text(candidate.text)
                                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)

                                if let reading = candidate.reading, !reading.isEmpty {
                                    Text(reading)
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }

                            Spacer(minLength: 6)

                            if let style = candidate.styleLabel, !style.isEmpty {
                                Text(style)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule()
                                            .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                                    )
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.11) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.28) : Color.clear, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }

                if let notice = result.fallbackNotice {
                    Text(notice)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .padding(.leading, 8)
                }
            }
        }
    }

    // MARK: - Footer Keycap Legend

    private var footerLegend: some View {
        HStack(spacing: 10) {
            keyHint("⏎", "译文")
            keyHint("⇧⏎", "原文")
            keyHint("⇥", "英/日")
            keyHint("⇧⇥", "语气")
            if case .ready(let res) = hud.translationState, res.candidates.count > 1 {
                keyHint("↑↓", "选译")
            }
            Spacer()
            keyHint("Esc", "取消")
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            Text(key)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
            Text(label)
        }
    }
}
