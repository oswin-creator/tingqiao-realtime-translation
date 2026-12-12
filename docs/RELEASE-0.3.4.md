## 听桥 Mac 0.3.4 · 安卓 0.3.7

- **阿里云 Qwen3.8 LiveTranslate 约 30 秒纯展示软切分**：
  - 仅在本地展示侧追踪当前实时字幕卡的持续时长；当同一轮连续发言满 **30 秒** 后，在紧接着出现的下一个句末标点（`。！？!?；;`）处将已稳定部分定稿收口，并另起一张新的字幕卡继续承接后续增量原文与译文；
  - **完全不改动云端 WebSocket / API 流逻辑**：不额外发送任何协议帧，也不触发重连或强制截断；若句末标点尚未出现则自然顺延，避免劈开半句话；
  - 新增 30 秒软切分自动化单测与零额外 API 帧断言。
- **安卓随身字幕 0.3.7**：
  - 本版本安卓端无代码变更，继续附带 `TingQiao-Captions-Android-0.3.7.apk`（含应用内检查更新与会议助手预设按键）。
- **下载**：Apple 芯片 Mac（macOS 14+）使用 DMG，Android 8+ 使用 APK。安装包沿用固定签名，Mac 包未经过 Apple 公证。

## TingQiao for Mac 0.3.4 · Android 0.3.7

- **Display-only ~30-second soft splitting for Alibaba Cloud Qwen3.8 LiveTranslate**:
  - Tracks caption-card elapsed duration purely on the local display side; once a live turn reaches **30 seconds**, the next sentence-ending punctuation (`。！？!?；;`) finalizes the stable portion and starts a fresh caption card for subsequent streaming text;
  - **Zero API / WebSocket stream changes**: sends no extra frames and never forces reconnects or mid-sentence cuts;
  - Added automated unit tests including a real 30-second timed split check and zero-extra-frame verification.
- **Android Companion 0.3.7**:
  - Unchanged in this release; `TingQiao-Captions-Android-0.3.7.apk` remains attached for convenience and in-app updater compatibility.
- **Downloads**: DMG for Apple silicon on macOS 14 or later and APK for Android 8 or later. Packages use the existing signing identities; the Mac package is not Apple-notarized.
