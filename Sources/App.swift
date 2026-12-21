import SwiftUI
import AppKit

final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private var closing = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if closing { return .terminateNow }
        closing = true
        Task { @MainActor in
            if let model {
                await model.shutdownWithTimeout(seconds: 2.5)
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationDidFinishLaunching(_ notification: Notification) { NSApplication.shared.activate(ignoringOtherApps: true) }
}

@main
struct TingQiaoApp: App {
    @StateObject private var model = AppModel()
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) var delegate
    var body: some Scene {
        WindowGroup("听桥", id: "main") {
            MainView(model: model).onAppear { delegate.model = model }
        }.windowStyle(.hiddenTitleBar).defaultSize(width: 1120, height: 740)
            .commands {
                CommandGroup(replacing: .newItem) {}
                CommandGroup(after: .appInfo) { Button("翻译设置…") { model.section = "翻译设置" }.keyboardShortcut(",", modifiers: .command) }
                CommandGroup(replacing: .help) {
                    Button("听桥使用引导") { model.beginWalkthrough() }
                    Button("导出故障记录…") { model.exportDiagnostics() }
                }
            }
        MenuBarExtra("听桥", systemImage: model.isRunning ? "waveform.circle.fill" : "waveform.circle") {
            MeetingMenu(model: model)
        }
    }
}

private struct MeetingMenu: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.status)
        Button(model.isRunning ? "结束收音" : "开始翻译") {
            if model.isRunning {
                model.stop()
            } else {
                if mainWindow == nil { showMainWindow() }
                model.start()
            }
        }.disabled(model.languageSelectionLocked && !model.isRunning)
        Button("显示主窗口", action: showMainWindow)
        Divider()
        Button("退出听桥") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
    }

    private var mainWindow: NSWindow? {
        NSApplication.shared.windows.first { $0.title == "听桥" }
    }

    private func showMainWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let mainWindow {
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }
}
