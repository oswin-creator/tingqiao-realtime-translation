## 听桥 Mac 0.3.3 · 安卓 0.3.7

- **语音播报双栏重构与微软 Azure 语音**：
  - 将「语音播报」统一为与「语音识别」一致的「本地离线播报 / 云端在线播报」双栏结构；
  - 新增 **微软 Azure 语音** 云端 TTS（支持常用与自定义地域、按译文语言筛选神经音色、密钥存入统一钥匙串 `azure-speech-api`、门户与定价直达链接）；
  - **MeloTTS** 整合为单一模型卡片一键下载/补全/移除中英韩完整套件；移除 `Qwen3-TTS 1.7B`（旧配置自动迁移至 `0.6B`）。
- **Soniox 实时翻译播报与 30 字软切分**：
  - Soniox 模式现支持直接开启本机/Azure 耳机播报，遇到已确认句末标点即逐句增量朗读；
  - 单张字幕卡已确认字数超过 30 字时，在紧接着的最新句末标点处自动提交并另起新卡。
- **会议助手新增「预设按键」（全端同步）**：
  - 在「会议助手」设置中可配置自定义预设按钮名称、提示词及参考范围（最近 1–100 句或最近 1–180 分钟）；
  - 主界面右栏升级为整齐 2×2 布局，悬浮窗、Wi-Fi 手机网页与安卓 App 同步呈现该预设按键。
- **交互与稳定性修复**：
  - 悬浮窗拉大或缩小拖动期间均显示清晰实时边界轮廓；
  - 修复点击「开始翻译」后主界面字幕跳回顶部的问题；
  - 修复阿里云 Qwen3.8 LiveTranslate 收音中途切换「画面辅助」或播报模式时重复发送 `session.update` 导致的报错，改为静默无缝重连；
  - 非阿里云模式下点击「画面辅助」开关即弹出简洁气泡提示原因。
- **安卓随身字幕 0.3.7**：
  - 新增应用内 **「检查更新」**，自动检测 GitHub 最新正式版、流式下载、严格校验 `SHA256SUMS.txt` 并引导调起系统安装器；
  - 同步会议助手「预设按键」。
- **下载**：Apple 芯片 Mac（macOS 14+）使用 DMG，Android 8+ 使用 APK。安装包沿用固定签名，Mac 包未经过 Apple 公证。

## TingQiao for Mac 0.3.3 · Android 0.3.7

- **Two-tab Speech Playback & Microsoft Azure Speech TTS**:
  - Unified Speech Playback into a clean "Local Offline" / "Cloud Online" switcher matching Speech Recognition;
  - Added **Microsoft Azure Speech** cloud neural TTS with region presets/custom region, language-filtered neural voices, Keychain secret storage, and direct portal/pricing links;
  - Consolidated **MeloTTS** (ZH/EN + KO) into a single one-click install/remove card and removed `Qwen3-TTS 1.7B` (auto-migrating legacy configs to `0.6B`).
- **Soniox incremental TTS & 30-char soft splitting**:
  - Enabled local/Azure headphone playback for Soniox with per-sentence incremental queueing on finalized punctuation;
  - Automatically splits long Soniox cards at the next sentence boundary once finalized text exceeds 30 characters.
- **Meeting Assistant Preset Button (cross-platform)**:
  - Configurable preset button title, prompt, and context scope (last 1–100 sentences or last 1–180 minutes) in Assistant Settings;
  - Clean 2×2 grid in Mac main rail, synced across floating window, Wi-Fi web page, and Android companion.
- **UI & reliability fixes**:
  - Live resize border outline when enlarging or shrinking the floating caption window;
  - Fixed main caption list jumping to top when starting translation;
  - Fixed Aliyun Qwen3.8 LiveTranslate mid-session vision/audio toggle by seamlessly reconnecting instead of sending duplicate `session.update`;
  - Instant click popover explaining when Vision Assist is unavailable on non-Aliyun providers.
- **Android Companion 0.3.7**:
  - Added in-app GitHub **Check for Updates** with progress dialog, strict `SHA256SUMS.txt` verification, and system installer handoff;
  - Added the Meeting Assistant preset button.
- **Downloads**: DMG for Apple silicon on macOS 14 or later and APK for Android 8 or later. Packages use the existing signing identities; the Mac package is not Apple-notarized.
