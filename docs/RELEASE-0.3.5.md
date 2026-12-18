## 听桥 Mac 0.3.5 · 安卓 0.3.7

- **修复应用内自动更新下载后卡死、无法自动关闭且无法手动退出的问题**：
  - **DMG 挂载/卸载与签名校验增加硬超时与防阻塞参数**：`hdiutil attach` 启用 `-noverify -noautoopen` 并重定向标准输入；`hdiutil detach` 失败或超时后自动回退 `-force` 强制卸载；`hdiutil` 与 `codesign --verify` 均加 30 秒超时保护，超时立即中止并终止残留子进程，不再无限卡死。
  - **退出与重启增加绝对兜底**：拉起 `TingQiaoUpdater` 后立即启动后台硬超时兜底（2.5 秒必退出），不再受 `shutdown()` 偶发阻塞拖累；`Cmd+Q` / 菜单退出中的 `shutdown()` 同样增加 2.5 秒超时上限，彻底避免「软件关不掉」。
  - **校验阶段可取消与手动安装兜底**：校验阶段不再锁死取消按钮；若自动准备失败或超时，保留已下载的 DMG 并在更新弹窗提供一键「在访达中打开」，方便直接手动安装。
  - 补充更新器子进程超时与强制终止单测（`AppUpdateTests` 30/30 通过）。
- **安卓随身字幕 0.3.7**：
  - 本版本安卓端无代码变更，继续附带 `TingQiao-Captions-Android-0.3.7.apk`。
- **下载**：Apple 芯片 Mac（macOS 14+）使用 DMG，Android 8+ 使用 APK。安装包沿用固定签名，Mac 包未经过 Apple 公证。

## TingQiao for Mac 0.3.5 · Android 0.3.7

- **Fixed in-app auto-update freezing after download and preventing quit/relaunch**:
  - **Bounded timeouts & non-blocking DMG handling**: Added `-noverify -noautoopen` and null stdin to `hdiutil attach`, automatic `-force` fallback on `hdiutil detach`, and 30-second hard timeouts (with termination/SIGKILL fallback) for `hdiutil` and `codesign --verify`.
  - **Guaranteed exit watchdog**: Added a background 2.5-second hard exit watchdog after launching `TingQiaoUpdater` and a 2.5-second bounded timeout around `shutdown()` in both auto-update and `applicationShouldTerminate`, so the app never hangs on quit.
  - **Cancellable verification & manual fallback**: Verification can now be cancelled cleanly; if auto-preparation fails or times out, the downloaded DMG is preserved with a one-click "Reveal in Finder" button.
  - Added regression unit tests in `AppUpdateTests` (30/30 passing).
- **Android Companion 0.3.7**:
  - Unchanged in this release; `TingQiao-Captions-Android-0.3.7.apk` remains attached for convenience and in-app updater compatibility.
- **Downloads**: DMG for Apple silicon on macOS 14 or later and APK for Android 8 or later. Packages use the existing signing identities; the Mac package is not Apple-notarized.
