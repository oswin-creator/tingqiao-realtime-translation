## 听桥 Mac 0.2.60 · 安卓 0.3.6

- **小屏与低分辨率自适应**：主窗口最小尺寸从 `1000 × 640` 放宽至 `720 × 500`，默认窗口调整为 `1120 × 740`，首次启动超出屏幕可见区域时自动适配居中；悬浮窗最小尺寸放宽至 `420 × 165`。
- **窄屏与矮屏布局优化**：窗口宽度小于 900 时侧边栏自动折叠为紧凑图标栏（保留悬停提示），较矮窗口自动隐藏副标题并支持右侧操作栏纵向滚动，避免控件截断或无法缩小。
- **安卓随身字幕保持 0.3.6**：无需重复更新手机端。
- **下载**：Apple 芯片 Mac（macOS 14+）使用 DMG，Android 8+ 使用 APK。Mac 安装包沿用固定签名，未经过 Apple 公证。

## TingQiao for Mac 0.2.60 · Android 0.3.6

- **Small-screen & lower-resolution support**: Relaxed the main window minimum size from `1000 × 640` to `720 × 500` (default `1120 × 740`), added automatic fit-to-screen clamping on first launch, and lowered the floating caption window minimum size to `420 × 165`.
- **Responsive compact layout**: Below 900pt width, the sidebar automatically collapses into a compact icon rail with tooltips; on shorter screens, headers tighten and the right control rail scrolls vertically so no controls are clipped.
- **Android captions**: Remains at `0.3.6` (no phone update required).
- **Downloads**: DMG for Apple silicon on macOS 14 or later and APK for Android 8 or later. The Mac package uses the existing signing identity and is not Apple-notarized.
