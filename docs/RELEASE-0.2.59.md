## 听桥 Mac 0.2.59 · 安卓 0.3.6

- **在线语音识别与实时翻译**：新增阿里云百炼在线语音识别（Qwen3-ASR-Flash / Fun-ASR）与实时翻译（Qwen3-LiveTranslate），并在翻译设置中为各在线识别与在线翻译服务提供一键跳转服务商网页入口。
- **两段式整句优化与翻译**：支持长句合并复核与可选的两段式翻译（独立预翻译接口 + 主接口精翻），支持草稿预翻译与限流自动回退，同时优化断句停顿与短句切分。
- **会议助手「自由提问」**：在主窗口、悬浮窗和手机端新增「自由提问」，可自选最近 1–180 分钟会议内容并输入自定义问题；所有 API 密钥输入框新增显示/隐藏切换。
- **长会议流畅度与模型精简**：主窗口、悬浮窗、Wi-Fi 与蓝牙手机端默认显示最近 200 条字幕并支持上滑增量加载；修复流式字幕高频刷新卡顿；移除 Whisper Medium KomixV2（旧配置自动迁移至 Whisper Turbo）。
- **安卓随身字幕 0.3.6**：支持流式实时译文即时同步、上滑加载历史字幕，并同步「自由提问」入口。
- **下载**：Apple 芯片 Mac（macOS 14+）使用 DMG，Android 8+ 使用 APK。Mac 安装包沿用固定签名，未经过 Apple 公证。

## TingQiao for Mac 0.2.59 · Android 0.3.6

- **Online ASR & Live Translation**: Added Alibaba Cloud Bailian online speech recognition (Qwen3-ASR-Flash / Fun-ASR) and real-time speech translation (Qwen3-LiveTranslate), plus direct provider website links in Translation Settings.
- **Two-stage refinement & translation**: Added full-sentence refinement for local and cloud ASR, optional two-stage translation with a dedicated pre-translator and automatic fallback on rate limits, plus smoother sentence segmentation.
- **Custom-window meeting assistant**: Added a "Custom question" action alongside "Answer for me" and "Explain recent" across Mac, floating window, and phone web views (1–180 minute window with custom prompt), plus revealable API key fields.
- **Long-session performance & model cleanup**: Default 200-caption window with scroll-up pagination across Mac, floating window, Wi-Fi, and BLE; fixed streaming draft UI stalls; removed Whisper Medium KomixV2 (existing configs migrate automatically to Whisper Turbo).
- **Android captions 0.3.6**: Instant streaming translation sync, scroll-up history pagination, and custom-window assistant queries.
- **Downloads**: DMG for Apple silicon on macOS 14 or later and APK for Android 8 or later. The Mac package uses the existing signing identity and is not Apple-notarized.
