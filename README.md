# TransKey 译键 — 原生 macOS 实时翻译输入法

**TransKey（译键）** 是一款使用 Swift 6、InputMethodKit 与 SwiftUI 构建的原生 macOS 输入法。在任意应用（Slack、微信、VS Code、Safari、Mail、Terminal 等）中直接打字，实时预览并一键上屏地道**英语（English）**或**日语（日本語）**译文。

---

## 核心特性

- **开箱即用的内置整句拼音引擎**：无需反复切换系统输入法，直接输入连续拼音（如 `mingtianxiawusandiankaihui` → `明天下午三点开会`），支持 Viterbi 整句解码、简拼（`nh` → `你好`、`mt` → `明天`）、模糊音、`v→ü` 以及本地自学习词频。
- **边打字边翻译，一键上屏**：
  - **`Return`**：直接上屏当前选中的译文
  - **`Shift + Return`**：上屏原始文本（保留中文逃生通道）
  - **`Tab`**：在 **🇺🇸 英语 ↔ 🇯🇵 日语** 之间零延迟切换并瞬间重译
  - **`Shift + Tab`**：循环切换翻译语气（**自然 → 正式/敬语 → 口语 → 简洁**）
  - **`⌘1` / `⌘2` / `⌘3`** 或 **`↑` / `↓`**：选择多条 AI 译文候选
  - **轻按 `Shift` 或 `⌥Space`**：在「中文拼音」与「直接输入翻译（如 EN → JA）」间秒切
- **6 大可插拔翻译引擎 + 智能自动降级 + LRU 内存缓存**：
  1. **Google Gemini（AI Studio 原生 Interactions API）**：直连最新 `POST /v1/interactions`（默认 `gemini-3.5-flash-lite`，可选 `gemini-helium` / `gemini-4-neon`），强制开启 `store=false` 保护输入隐私，输出 3 条风格候选与日语读音，API Key 加密存 macOS Keychain。
  2. **Apple 原生离线翻译 (`Translation.framework`)**：macOS 26+ 后台离线翻译，零延迟、完全本地隐私；偏好设置内置一键检查与下载系统语言包。
  3. **Apple Intelligence 端侧大模型 (`FoundationModels`)**：支持在 Apple Silicon Mac 上 100% 离线进行语气控制与多候选翻译。
  4. **OpenAI 兼容大模型**：一键预设 **OpenAI / DeepSeek / Groq / 本机 Ollama**，输出 2–3 条风格候选及日语读音，API Key 安全存储在 macOS Keychain。
  5. **DeepL API (Free / Pro)**：自动将 TransKey 语气映射到 DeepL 日语敬语/口语参数。
  6. **Google 极速翻译（免配置兜底）**：无需任何 API Key 即可开箱即用，并自动提取日语罗马音读音。
- **日语读音提示**：日语译文下方自动展示平假名 / 罗马音读音，发出前一眼确认无误。
- **专业术语锁定词库 & 历史记录**：锁定产品名、团队黑话、技术术语（如 `需求评审 → PRD review / 仕様レビュー`），所有引擎通用。
- **原生毛玻璃悬浮窗 (Non-Activating HUD)**：精准跟随光标定位，多显示器与全屏应用自动避让边缘，绝不抢占当前窗口焦点。

---

## 快速安装与使用

### 1. 运行单元测试
```bash
swift test
```

### 2. 编译并安装到系统输入法目录
```bash
chmod +x scripts/install.sh scripts/uninstall.sh
./scripts/install.sh
```

脚本会自动通过 `xcodegen` 生成工程、编译 Release 版 `TransKey.app`、安装到 `~/Library/Input Methods/TransKey.app` 并完成 ad-hoc 签名与系统注册。

### 3. 在 macOS 中启用
1. 打开 **系统设置 → 键盘 → 文字输入 → 编辑...**
2. 点击左下角 **「+」**，在 **中文（简体）** 下找到 **TransKey 译键**（含「译英文」与「译日文」两种模式）并添加。
3. 使用 `Control + Space` 或地球键 🌐 切换至 TransKey，即可开始输入翻译！
4. 随时可以从顶部输入法菜单打开 **「偏好设置与实时体验...」**，或通过命令行直接启动体验窗口：
   ```bash
   open "$HOME/Library/Input Methods/TransKey.app" --args --settings
   ```

---

## 项目架构

```text
Sources/
├── TransKeyCore/                 # 独立可测试的 Swift 6 核心库 (SwiftPM + Framework)
│   ├── Models/                   # 数据模型、Keychain 密钥管理、SettingsStore
│   ├── Pinyin/                   # 拼音音节切分器 (DP)、7100+ 词库、Viterbi 整句引擎
│   ├── Translation/              # Apple 本地/Apple AI/OpenAI/DeepL/Google 引擎 + LRU 缓存 + 路由
│   └── Session/                  # 与 UI 解耦的输入法状态机 (TransKeySessionEngine)
└── TransKeyApp/                  # 原生 macOS InputMethodKit 应用壳
    ├── TransKeyInputController   # IMKInputController 桥接、轻按 Shift、光标定位、输入法菜单
    └── UI/                       # 毛玻璃 HUD 悬浮窗、偏好设置、实时体验台、Apple 语言包管理器
Tests/
└── TransKeyCoreTests/            # 拼音引擎、翻译引擎解析/缓存/降级、完整按键状态机单元测试
```
