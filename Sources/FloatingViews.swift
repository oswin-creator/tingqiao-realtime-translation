import AppKit
import SwiftUI

struct RecordActions: View {
    @ObservedObject var model: AppModel
    var historyMode: Bool = false
    var body: some View {
        HStack(spacing: 12) {
            if historyMode {
                Button { model.export() } label: { Label("导出全部 TXT", systemImage: "square.and.arrow.up") }
                    .disabled(!model.hasAnyHistoryRecords)
                Button { model.permanentlyClearAllHistory() } label: { Label("永久清空全部", systemImage: "trash") }
                    .disabled(model.jobs.isEmpty || model.isClearing)
            } else {
                Button { model.exportCurrentView() } label: { Label("导出 TXT", systemImage: "square.and.arrow.up") }
                    .disabled(!model.hasAnyMainCaptions)
                Button { model.clearMainDisplay() } label: { Label("清空当前界面", systemImage: "eraser") }
                    .disabled(!model.hasAnyMainCaptions)
                    .help("仅清空主界面、悬浮窗与会议助手的本次上下文，不影响「会议记录」里的历史场次")
                if model.canUndoClearMainDisplay {
                    Button { model.undoClearMainDisplay() } label: { Label("撤销清空", systemImage: "arrow.uturn.backward") }
                        .help("恢复刚刚清空的主界面记录")
                }
            }
        }.font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Palette.muted)
    }
}

final class CaptionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor final class FloatingWindowDelegate: NSObject, NSWindowDelegate {
    let onClose: () -> Void
    init(onClose: @escaping () -> Void) { self.onClose = onClose }
    func windowWillClose(_ notification: Notification) { onClose() }
}

struct CaptionScrollObserver: NSViewRepresentable {
    var followsLatest: Bool
    var captions: [Caption]
    var hasMore: Bool = false
    var onNearTop: (() -> Void)? = nil
    var onFollowChanged: (Bool) -> Void
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        view.configure(follow: followsLatest, captions: captions, hasMore: hasMore, onNearTop: onNearTop, onFollowChanged: onFollowChanged)
    }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.detach() }

    final class Probe: NSView {
        private weak var scroll: NSScrollView?
        private weak var document: NSView?
        private var tokens: [NSObjectProtocol] = []
        private var wheelMonitor: Any?
        private var pending: DispatchWorkItem?
        private var gestureEnd: DispatchWorkItem?
        private var onFollowChanged: ((Bool) -> Void)?
        private var onNearTop: (() -> Void)?
        private var following = true
        private var requestedFollow = true
        private var hasMore = false
        private var manualPause = false
        private var gestureActive = false
        private var lastCaptions: [Caption] = []
        private var viewportSize = NSSize.zero
        private var documentSize = NSSize.zero
        private var corrections = 0
        private var lastLoadMoreAt: TimeInterval = 0
        private var prependAnchorHeight: CGFloat?

        func configure(follow: Bool, captions: [Caption], forceFollow: Bool = false, hasMore: Bool = false, onNearTop: (() -> Void)? = nil, onFollowChanged: @escaping (Bool) -> Void) {
            self.onFollowChanged = onFollowChanged
            self.hasMore = hasMore
            self.onNearTop = onNearTop
            if !follow { manualPause = false }
            if follow != requestedFollow {
                requestedFollow = follow
                following = follow && !manualPause
                if following { corrections = 3; schedule() }
                else { pending?.cancel() }
            }
            if captions != lastCaptions {
                lastCaptions = captions; corrections = 3
                if following { schedule() }
            }
            attach()
            if forceFollow && following { corrections = 3; schedule() }
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attachLater() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); attachLater() }
        private func attachLater() { DispatchQueue.main.async { [weak self] in self?.attach() } }
        private func attach() {
            guard let enclosing = enclosingScrollView else { return }
            if scroll !== enclosing || document !== enclosing.documentView {
                detach(); scroll = enclosing; document = enclosing.documentView
                let center = NotificationCenter.default
                tokens.append(center.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: enclosing, queue: .main) { [weak self] _ in self?.beginGesture() })
                tokens.append(center.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: enclosing, queue: .main) { [weak self] _ in self?.settleGesture() })
                if let document {
                    document.postsFrameChangedNotifications = true
                    tokens.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main) { [weak self] _ in self?.documentChanged() })
                }
                enclosing.contentView.postsBoundsChangedNotifications = true
                tokens.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: enclosing.contentView, queue: .main) { [weak self] _ in self?.checkNearTop() })
                wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, let scroll = self.scroll, event.window === scroll.window,
                          scroll.bounds.contains(scroll.convert(event.locationInWindow, from: nil)) else { return event }
                    self.beginGesture(); self.settleGesture()
                    return event
                }
                corrections = 3; schedule()
            }
            if viewportSize != enclosing.contentView.bounds.size {
                viewportSize = enclosing.contentView.bounds.size
                corrections = 3; schedule()
            }
        }
        func beginGesture() {
            gestureActive = true; manualPause = true; following = false
            pending?.cancel(); gestureEnd?.cancel()
            onFollowChanged?(false)
        }
        func settleGesture() {
            gestureEnd?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.gestureActive = false
                let follow = self.atBottom
                self.manualPause = false; self.following = follow
                self.onFollowChanged?(follow)
            }
            gestureEnd = item
            DispatchQueue.main.asyncAfter(deadline: .now()+0.2, execute: item)
        }
        private var atBottom: Bool {
            guard let scroll, let document else { return false }
            let visible = scroll.documentVisibleRect
            let distance = document.isFlipped ? document.bounds.maxY-visible.maxY : visible.minY-document.bounds.minY
            return distance <= 36
        }
        private func checkNearTop() {
            guard !following, hasMore, let onNearTop, let scroll, let document else { return }
            let visible = scroll.documentVisibleRect
            let distanceFromTop = document.isFlipped ? visible.minY - document.bounds.minY : document.bounds.maxY - visible.maxY
            guard distanceFromTop <= 80 else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastLoadMoreAt >= 0.3 else { return }
            lastLoadMoreAt = now
            prependAnchorHeight = document.bounds.height
            onNearTop()
        }
        private func documentChanged() {
            guard let document, document.frame.size != documentSize else { return }
            let newSize = document.frame.size
            if !following, let oldHeight = prependAnchorHeight, newSize.height > oldHeight + 1, let scroll {
                prependAnchorHeight = nil
                let delta = newSize.height - oldHeight
                let clip = scroll.contentView
                let targetY = document.isFlipped ? clip.bounds.minY + delta : max(document.bounds.minY, clip.bounds.minY)
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: targetY))
                scroll.reflectScrolledClipView(clip)
            }
            documentSize = newSize
            schedule()
        }
        private func schedule() {
            pending?.cancel()
            guard following, !gestureActive, corrections > 0 else { return }
            let item = DispatchWorkItem { [weak self] in self?.followBottom() }
            pending = item
            DispatchQueue.main.asyncAfter(deadline: .now()+0.04, execute: item)
        }
        private func followBottom() {
            guard following, !gestureActive, corrections > 0, let scroll, let document else { return }
            let clip = scroll.contentView
            let y = document.isFlipped ? max(document.bounds.minY, document.bounds.maxY-clip.bounds.height) : document.bounds.minY
            guard y.isFinite, abs(clip.bounds.minY-y) > 1 else { return }
            corrections -= 1
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
        }
        func detach() {
            pending?.cancel(); gestureEnd?.cancel()
            tokens.forEach(NotificationCenter.default.removeObserver); tokens.removeAll()
            if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
            wheelMonitor = nil; scroll = nil; document = nil
        }
        deinit { detach() }
    }
}

struct CaptionScroll<Content: View>: View {
    @Binding var followsLatest: Bool
    let captions: [Caption]
    var hasMore: Bool = false
    var onNearTop: (() -> Void)? = nil
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content.background(CaptionScrollObserver(followsLatest: followsLatest, captions: captions, hasMore: hasMore, onNearTop: onNearTop) { follow in
                if followsLatest != follow { followsLatest = follow }
            })
        }
    }
}

private final class FloatingControlsState: ObservableObject {
    @Published var showingOptions = false
}

struct FloatingCaptions: View {
    @ObservedObject var model: AppModel
    @StateObject private var controls = FloatingControlsState()

    private var opacity: Binding<Double> {
        Binding(get: { 1 - model.settings.floatingOpacity }, set: {
            model.settings.floatingOpacity = $0 >= 0.999 ? 0 : 1 - $0
            model.updateFloatingAppearance()
        })
    }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 380
            let hasRoomForAssistant = geometry.size.height >= 132
            VStack(spacing: 0) {
                toolbar(wide: wide)
                if wide || (geometry.size.width >= 300 && hasRoomForAssistant) {
                    HStack(spacing: 8) {
                        AssistantButtons(model: model, compact: true, iconsOnly: geometry.size.width < 475)
                        Spacer(minLength: 0)
                        if wide {
                            opacityControl(width: 42)
                            fontControls
                        }
                    }.padding(.horizontal, 10).padding(.bottom, 4)
                }
                Rectangle().fill(Palette.line).frame(height: 0.5).opacity(model.settings.floatingOpacity)
                captionContent(hasRoomForHistory: hasRoomForAssistant)
                if hasRoomForAssistant {
                    AssistantReplyRegion(presentation: model.assistantPresentation, compact: true)
                }
            }
        }.background(Palette.canvas.opacity(model.settings.floatingOpacity))
            .environment(\.captionSurfaceOpacity, model.settings.floatingOpacity)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .ignoresSafeArea(.container, edges: .top).preferredColorScheme(.light)
            .onChange(of: model.floatingVisible) {
                if !model.floatingVisible { controls.showingOptions = false }
            }
    }

    private func toolbar(wide: Bool) -> some View {
        HStack(spacing: 6) {
            if wide {
                Label("听桥字幕", systemImage: "waveform").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink).fixedSize()
            }
            recordingButton(compact: !wide)
            Spacer(minLength: 0)
            if wide, !model.floatingFollowsLatest { followButton }
            SessionCountdown(model: model)
            if wide {
                modePicker
                pinButton
            } else {
                Button { controls.showingOptions.toggle() } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 14))
                }.help("字幕选项").accessibilityLabel("字幕选项")
                    .popover(isPresented: $controls.showingOptions, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                modePicker
                                Spacer()
                                pinButton
                                if !model.floatingFollowsLatest { followButton }
                            }
                            HStack {
                                opacityControl(width: 80)
                                Spacer()
                                fontControls
                            }
                            if model.settings.toggleRecordingShortcut.isEnabled {
                                Text("快捷键 \(model.settings.toggleRecordingShortcut.displayText)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Palette.muted)
                            }
                        }.padding(12).frame(width: 216)
                            .foregroundStyle(Palette.muted).font(.system(size: 11)).buttonStyle(.plain)
                    }
            }
        }.buttonStyle(.plain).foregroundStyle(Palette.muted).font(.system(size: 11))
            .padding(.leading, 68).padding(.trailing, 10).frame(height: 34)
    }

    private func recordingButton(compact: Bool) -> some View {
        let active = model.isRunning
        let shortcut = model.settings.toggleRecordingShortcut.displayText
        return Button { model.toggleRecordingSilently() } label: {
            HStack(spacing: 4) {
                Image(systemName: active ? "stop.fill" : "play.fill")
                    .font(.system(size: 9, weight: .semibold))
                if !compact {
                    Text(model.isStarting ? "准备…" : model.isStopping ? "停止…" : active ? "结束收音" : "开始收音")
                        .font(.system(size: 10, weight: .semibold))
                }
                if !shortcut.isEmpty && !compact {
                    Text(shortcut)
                        .font(.system(size: 9, design: .monospaced))
                        .opacity(0.75)
                }
            }
            .foregroundStyle(active ? Color.white : Palette.accent)
            .padding(.horizontal, compact ? 6 : 8).padding(.vertical, 3.5)
            .background((active ? Palette.ink : Palette.accent.opacity(0.11)).opacity(max(0.35, model.settings.floatingOpacity)), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.isStarting || model.isStopping || model.installingAppleLanguage || model.downloadingWhisper)
        .help((active ? "结束收音" : "开始收音") + (shortcut.isEmpty ? "" : "（\(shortcut)）"))
        .accessibilityLabel(active ? "结束收音" : "开始收音")
    }

    @ViewBuilder private func captionContent(hasRoomForHistory: Bool) -> some View {
        let captions = model.floatingCaptions
        if captions.isEmpty {
            Text("等待字幕…").foregroundStyle(Palette.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            if hasRoomForHistory && !model.floatingFollowsLatest && model.hasMoreFloatingCaptions {
                Button("加载更早字幕") { model.loadMoreFloatingCaptions() }
                    .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 3)
            }
            MeetingCaptionList(captions: captions, showOriginal: model.settings.showOriginal,
                               fontSize: model.settings.floatingFontSize, reading: model.spoken.reading,
                               followsLatest: $model.floatingFollowsLatest, floatingOpacity: model.settings.floatingOpacity,
                               captionMode: model.settings.floatingCaptionMode,
                               hasMoreHistory: model.hasMoreFloatingCaptions,
                               onLoadMore: { model.loadMoreFloatingCaptions() }, onDelete: nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, hasRoomForHistory ? 6 : 3)
        }
    }

    private var modePicker: some View {
        Menu {
            Picker("字幕模式", selection: Binding(get: { model.settings.floatingCaptionMode }, set: {
                model.settings.floatingCaptionMode = $0
                model.settings.save()
            })) {
                ForEach(FloatingCaptionMode.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.inline)
        } label: {
            Text(model.settings.floatingCaptionMode.title).font(.system(size: 11, weight: .medium))
        }.menuStyle(.borderlessButton).fixedSize().help("字幕模式").accessibilityLabel("字幕模式")
    }

    private var followButton: some View {
        Button { model.floatingFollowsLatest = true } label: {
            Image(systemName: "arrow.down.to.line")
        }.help("回到最新字幕").accessibilityLabel("回到最新字幕")
    }

    private var pinButton: some View {
        Button {
            model.settings.floatingAlwaysOnTop.toggle()
            model.updateFloatingAppearance()
        } label: {
            Image(systemName: model.settings.floatingAlwaysOnTop ? "pin.fill" : "pin")
                .foregroundStyle(model.settings.floatingAlwaysOnTop ? Palette.accent : Palette.muted)
        }.help(model.settings.floatingAlwaysOnTop ? "取消置顶" : "始终置顶").accessibilityLabel("始终置顶")
    }

    private func opacityControl(width: CGFloat) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "circle.lefthalf.filled")
            Slider(value: opacity, in: 0...1).frame(width: width).controlSize(.mini)
                .help("背景透明度").accessibilityLabel("背景透明度")
        }.font(.system(size: 10)).foregroundStyle(Palette.muted).fixedSize()
    }

    private var fontControls: some View {
        HStack(spacing: 4) {
            Button { changeFont(-2) } label: { Image(systemName: "textformat.size.smaller") }.help("减小字幕字号")
                .disabled(model.settings.floatingFontSize <= 12)
            Text("\(Int(model.settings.floatingFontSize))").monospacedDigit().frame(width: 16)
            Button { changeFont(2) } label: { Image(systemName: "textformat.size.larger") }.help("增大字幕字号")
                .disabled(model.settings.floatingFontSize >= 48)
        }.font(.system(size: 10)).buttonStyle(.plain).foregroundStyle(Palette.muted).fixedSize()
    }

    private func changeFont(_ delta: Double) {
        model.settings.floatingFontSize = min(48, max(12, model.settings.floatingFontSize + delta))
        model.updateFloatingAppearance()
    }
}
