## 听桥 Mac 0.4.1 · 安卓 0.3.9

- **Soniox Real-Time Translation 译文停滞自愈与后台补翻**：
  - 持续收到已定稿的外语原文（≥ 12 字）但 **8 秒内零译文更新** 时，自动发送 `{"type":"finalize"}` 催促云端吐出译文；
  - 若 **再过 6 秒** 仍无译文返回，自动按句末标点将堆积的未译内容拆分为清晰字幕卡片，并以全新配置（不复用坏流）无缝重连新流；
  - 对因停滞落下的无译文外语卡片，自动在后台异步补翻并同步更新至悬浮窗、手机端和耳机播报，避免漏翻（本次未改动 Qwen 策略）。
- **全局静默收音快捷键 + 自定义设置**：
  - 新增全局快捷键（默认 **`⌥⌘R`**），无需辅助功能或输入监控权限，触发时在后台静默开启/结束收音，不弹出主界面也不弹时长确认窗；
  - 可在「翻译设置 → 字幕显示 → 收音快捷键」中自定义或清除。
- **全端快捷收音开关与动态快捷键提示**：
  - **Mac 字幕悬浮窗、Wi-Fi 手机网页与安卓 0.3.9（Wi-Fi + 蓝牙）** 同步新增「开始收音 / 结束收音」按钮（等效后台静默开关，共享桌面时无需切回主界面）；
  - 旁侧以小字同步展示当前收音快捷键，并随自定义自动更新。
- **安卓 0.3.9（versionCode 15）自动更新可靠性修复 + 双端 GitHub 直达入口**：
  - 修复 GitHub Release 跨域名重定向、Asset 下载请求头、超时重试、`singleTask` 授权返回续装及部分机型 `ClipData` / `ACTION_INSTALL_PACKAGE` 兼容问题；失败时弹窗提供重试与直达 GitHub 下载按钮；
  - Mac 端与安卓端均在「检查更新」旁新增一键跳转 GitHub 项目页入口，自动更新受阻时可随时前往自行下载。
- **下载**：Apple 芯片 Mac（macOS 14+）使用 DMG，Android 8+ 使用 APK。安装包沿用固定签名，Mac 包未经过 Apple 公证。

## TingQiao for Mac 0.4.1 · Android 0.3.9

- **Soniox Translation Stall Auto-Heal & Background Backfill**:
  - Sends a `{"type":"finalize"}` nudge after **8 seconds** of finalized foreign-language text with zero translation progress;
  - If translation remains stalled for another **6 seconds**, splits accumulated untranslated text cleanly at sentence boundaries, reconnects a fresh stream with full configuration, and asynchronously backfills translations for the flushed cards in the background so nothing is lost.
- **Global Silent Recording Hotkey (`⌥⌘R` by Default)**:
  - Registers a Carbon global hotkey (no Accessibility or Input Monitoring permission required) that toggles recording silently in the background without bringing the main window forward;
  - Customizable in **Translation Settings → Caption Display**.
- **Cross-Platform Recording Controls & Live Shortcut Hint**:
  - Added silent **Start / Stop Recording** buttons and live synced shortcut hints across the **Mac floating window, Wi-Fi web page, and Android 0.3.9 (Wi-Fi & Bluetooth)** so users can control capture during screen sharing.
- **Android 0.3.9 (versionCode 15) Auto-Updater Fixes & Direct GitHub Links**:
  - Fixed cross-host GitHub Release redirects, download headers, retries, `singleTask` install-permission resume, and ROM installer fallbacks (`ClipData` / `ACTION_INSTALL_PACKAGE`), with retry and GitHub fallback links on failure;
  - Added direct GitHub project links next to **Check for Updates** on both Mac and Android.
- **Downloads**: DMG for Apple silicon on macOS 14 or later and APK for Android 8 or later. Packages use the existing signing identities; the Mac package is not Apple-notarized.
