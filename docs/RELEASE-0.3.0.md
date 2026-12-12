## 听桥 Mac 0.3.0 · 安卓 0.3.6

- **480p 画面辅助翻译（阿里云 Qwen3.8 LiveTranslate）**：新增全内存 480p 画面捕获与轻量局部变化比对（绝不写盘），提供「精确变化 / PPT 换页（推荐）/ 大幅切换」三档灵敏度与「定时检测 / 键鼠触发 / 动态智能（推荐）」三种触发方式；主界面底栏新增「画面辅助」开关与轻量设置弹窗，非阿里云模型自动停抓置灰并提示原因，断线重连后自动补发最新画面。
- **新增 Soniox Real-Time Translation**：支持官方 `stt-rt-v6` 单向实时翻译、Header Bearer 鉴权、自动携带所选专业领域术语、`enable_reconnect` 断线续传与简繁转换。
- **阿里云 Qwen3.8 LiveTranslate 稳定性升级**：新增独立限时心跳（连续 2 次超时重连）、带换气容忍的有声无回音兜底、发送失败立即重连与递增连接编号防打架、阶梯退避以及 15 秒未确认音频回滚匀速补传，并修复 `sendPing` 二次回调偶发闪退。
- **「语音识别」层级与界面质感全面升级**：将「本地 / 单独识别」与「云端一体化实时翻译」清晰并列分段展示，让离线本地识别一眼可见；全界面统一更通透的浅灰蓝底色、细描边与柔散阴影，并加入克制利落的 0.15–0.22s 悬停/按压微交互。
- **新版按场次折叠「会议记录」与性能修复**：
  - 悬浮窗字幕切换为 `NSTableView`、字幕列表改为 O(200) 倒序切片，彻底消除长会议/大历史下的主线程卡死；
  - 「会议记录」按每次起止场次默认折叠展示精确起止时间与时长，点击按需加载明细，支持单场独立导出（`听桥翻译-yyyy-MM-dd_HH-mm-ss.txt`）与真实永久删除；
  - 主界面「清空当前界面」仅清空本次上下文并支持一键撤销，不再误删会议记录；
  - 所有 API 密钥合并打包为单条钥匙串记录，大幅减少更新后的钥匙串授权次数。
- **安卓随身字幕保持 0.3.6**：无需重复更新手机端。
- **下载**：Apple 芯片 Mac（macOS 14+）使用 DMG，Android 8+ 使用 APK。Mac 安装包沿用固定签名，未经过 Apple 公证。

## TingQiao for Mac 0.3.0 · Android 0.3.6

- **480p Vision-Assisted Translation (Alibaba Cloud Qwen3.8 LiveTranslate)**: Added strictly in-memory 480p screen capture and lightweight visual diffing (zero disk writes) with 3 sensitivity tiers (Precise / Slide Change / Major Change) and 3 trigger modes (Scheduled / Input-Triggered / Smart). Accessible right from the main control bar with automatic disable & tooltip on other providers, and automatic latest-frame replay after reconnect.
- **Soniox Real-Time Translation**: Added `stt-rt-v6` real-time one-way translation with Bearer header auth, automatic terminology context injection, native stream reconnect, and Traditional Chinese conversion.
- **Qwen3.8 LiveTranslate reliability**: Added independent ping/pong heartbeat with 2-miss tolerance, pause-tolerant speech-stall detection, immediate reconnect on send failure with monotonic connection IDs, exponential backoff, 15s unacked audio replay at paced catch-up speed, and a fix for a `sendPing` double-resume crash.
- **Clearer Speech Recognition hierarchy & refined UI**: Split "Local / Standalone Recognition" and "Cloud All-in-One Live Translation" into a clear two-tab switcher; refreshed the interface with lighter translucent surfaces, hairline borders, unified spacing, and subtle 0.15–0.22s hover/press micro-interactions.
- **Session-grouped Meeting History & performance**:
  - Migrated floating captions to `NSTableView` and O(200) reverse slicing, eliminating UI hangs on large histories;
  - Grouped Meeting History into collapsed session cards with exact start/end timestamps, duration badges, on-demand expansion, per-session TXT export (`听桥翻译-yyyy-MM-dd_HH-mm-ss.txt`), and permanent deletion;
  - Separated main-screen context clearing (with one-click undo) from permanent history deletion;
  - Consolidated all API keys into a single Keychain item to minimize post-update Keychain prompts.
- **Android captions**: Remains at `0.3.6` (no phone update required).
- **Downloads**: DMG for Apple silicon on macOS 14 or later and APK for Android 8 or later. The Mac package uses the existing signing identity and is not Apple-notarized.
