## 听桥 Mac 0.2.61 · 安卓 0.3.6

- **右侧功能栏布局修复**：将右侧会议助手按钮调整为两行等宽对齐布局（「帮我回答 + 解释刚才」并排，「自由提问」通栏置于下方），并锁定右侧栏宽度，解决卡片撑宽与右边缘裁切问题。
- **自动更新自动关闭并重启**：修复下载更新完成后因更新弹窗未关闭导致 macOS 拦截退出的问题；交接给更新器后自动关闭弹窗、完成清理退出并重新打开新版本。
- **安卓随身字幕保持 0.3.6**：无需重复更新手机端。
- **下载**：Apple 芯片 Mac（macOS 14+）使用 DMG，Android 8+ 使用 APK。Mac 安装包沿用固定签名，未经过 Apple 公证。

## TingQiao for Mac 0.2.61 · Android 0.3.6

- **Right rail layout fix**: Arranged the meeting assistant buttons in a clean two-row full-width layout and constrained the right rail width so cards never overflow or clip on the right edge.
- **Reliable auto-update restart**: Fixed an issue where an open update sheet prevented macOS from terminating the app after downloading an update; the app now dismisses sheets, shuts down cleanly, and hands off to the updater to relaunch automatically.
- **Android captions**: Remains at `0.3.6` (no phone update required).
- **Downloads**: DMG for Apple silicon on macOS 14 or later and APK for Android 8 or later. The Mac package uses the existing signing identity and is not Apple-notarized.
