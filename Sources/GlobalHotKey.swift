import AppKit
import Carbon
import SwiftUI

@MainActor
final class GlobalHotKeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onTrigger: () -> Void
    private var registeredSpec: HotKeySpec?

    init(onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
    }

    func register(_ spec: HotKeySpec) {
        guard spec != registeredSpec || hotKeyRef == nil else { return }
        unregister()
        registeredSpec = spec
        guard spec.isEnabled else { return }
        installHandlerIfNeeded()
        let hotKeyID = EventHotKeyID(signature: OSType(0x5451484B), id: 1) // 'TQHK'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(spec.keyCode, spec.carbonModifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
        }
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        registeredSpec = nil
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        var ref: EventHandlerRef?
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { manager.onTrigger() }
            return noErr
        }, 1, &spec, pointer, &ref)
        if status == noErr {
            handlerRef = ref
        }
    }

    deinit {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
        if let handler = handlerRef { RemoveEventHandler(handler) }
    }
}

private final class ShortcutRecorderState: ObservableObject {
    @Published var recording = false
    private var monitor: Any?

    func start(onCapture: @escaping (HotKeySpec) -> Void) {
        stop()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Escape cancels recording
                self.stop()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isEmpty else { return nil }
            let carbon = HotKeySpec.carbonModifiers(from: flags)
            guard carbon != 0 else { return nil }
            let spec = HotKeySpec(keyCode: UInt32(event.keyCode), carbonModifiers: carbon)
            guard !spec.keyLabel.isEmpty else { return nil }
            self.stop()
            onCapture(spec)
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}

extension HotKeySpec {
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= Self.cmdBit }
        if flags.contains(.option) { mask |= Self.optionBit }
        if flags.contains(.control) { mask |= Self.controlBit }
        if flags.contains(.shift) { mask |= Self.shiftBit }
        return mask
    }
}

struct ShortcutRecorderControl: View {
    let current: HotKeySpec
    let onChange: (HotKeySpec) -> Void
    @StateObject private var recorder = ShortcutRecorderState()

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if recorder.recording {
                    recorder.stop()
                } else {
                    recorder.start(onCapture: onChange)
                }
            } label: {
                Text(recorder.recording ? "请按下组合键（Esc 取消）" : (current.isEnabled ? current.displayText : "已关闭"))
                    .font(.system(size: 12, weight: .semibold, design: recorder.recording ? .default : .monospaced))
                    .foregroundStyle(recorder.recording ? Palette.accent : Palette.ink)
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background(recorder.recording ? Palette.accent.opacity(0.10) : Palette.canvas, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(recorder.recording ? Palette.accent : Palette.line, lineWidth: 1))
            }.buttonStyle(.plain)

            if current != .defaultToggle {
                Button("恢复默认") {
                    recorder.stop()
                    onChange(.defaultToggle)
                }.font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Palette.accent)
            }
            if current.isEnabled {
                Button("禁用") {
                    recorder.stop()
                    onChange(.disabled)
                }.font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Palette.muted)
            }
        }
        .onDisappear { recorder.stop() }
    }
}
