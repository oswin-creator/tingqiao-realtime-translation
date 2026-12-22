import SwiftUI
import AppKit
import ApplicationServices
import CoreImage.CIFilterBuiltins

enum Palette {
    static let canvas = Color(red: 0.955, green: 0.963, blue: 0.977)
    static let sidebar = Color(red: 0.922, green: 0.936, blue: 0.957)
    static let ink = Color(red: 0.14, green: 0.18, blue: 0.25)
    static let muted = Color(red: 0.36, green: 0.41, blue: 0.50)
    static let accent = Color(red: 0.32, green: 0.35, blue: 0.66)
    static let line = Color(red: 0.42, green: 0.49, blue: 0.60).opacity(0.19)
    static let mint = Color(red: 0.21, green: 0.64, blue: 0.52)
}

private final class ButtonHoverState: ObservableObject {
    @Published var hovered = false
}

struct InteractiveButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 10
    var lift = false
    var fill = Color.clear

    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, cornerRadius: cornerRadius, lift: lift, fill: fill)
    }

    private struct Surface: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        let lift: Bool
        let fill: Color
        @StateObject private var state = ButtonHoverState()
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let highlighted = enabled && state.hovered
            let pressed = enabled && configuration.isPressed
            configuration.label
                .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius))
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Palette.accent.opacity(highlighted ? 0.23 : 0), lineWidth: 0.75)
                        .allowsHitTesting(false)
                }
                .opacity(enabled ? 1 : 0.48)
                .offset(y: highlighted && lift && !pressed && !reduceMotion ? -1 : 0)
                .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: pressed)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: highlighted)
                .onHover { state.hovered = $0 }
        }
    }
}

struct SoftCard<Content: View>: View {
    var padding: CGFloat = 22
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line, lineWidth: 0.75).allowsHitTesting(false))
            .shadow(color: Palette.ink.opacity(0.045), radius: 16, y: 5)
    }
}

struct SmallLabel: View {
    var title: String
    var body: some View { Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted) }
}

private final class RevealableKeyState: ObservableObject {
    @Published var revealed = false
}

struct RevealableKeyField: View {
    let placeholder: String
    @Binding var text: String
    @StateObject private var state = RevealableKeyState()

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if state.revealed {
                    TextField(placeholder, text: $text)
                } else {
                    SecureField(placeholder, text: $text)
                }
            }.textFieldStyle(.roundedBorder)
            Button { state.revealed.toggle() } label: {
                Image(systemName: state.revealed ? "eye.slash" : "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 24, height: 24)
            }.buttonStyle(InteractiveButtonStyle(cornerRadius: 9))
                .help(state.revealed ? "隐藏 API Key" : "显示 API Key")
                .accessibilityLabel(state.revealed ? "隐藏 API Key" : "显示 API Key")
        }
    }
}

struct WorkspaceLayout {
    var size = CGSize(width: 1120, height: 740)
    var compactSidebar: Bool { size.width < 900 }
    var compactHeight: Bool { size.height < 600 }
    var narrowControlBar: Bool { size.width - sidebarWidth < 790 }
    var density: CGFloat { min(1, max(0, (size.height - 520) / 280)) }
    var width: CGFloat { min(1, max(0, (size.width - 760) / 420)) }
    var padding: CGFloat { 12 + 12 * density }
    var gap: CGFloat { 8 + 8 * density }
    var sidebarWidth: CGFloat { compactSidebar ? 64 : (164 + 36 * width) }
    var railWidth: CGFloat { 208 + 34 * width }
}

private struct WorkspaceLayoutKey: EnvironmentKey {
    static let defaultValue = WorkspaceLayout()
}

extension EnvironmentValues {
    var workspaceLayout: WorkspaceLayout {
        get { self[WorkspaceLayoutKey.self] }
        set { self[WorkspaceLayoutKey.self] = newValue }
    }
}

struct MainView: View {
    let model: AppModel
    var body: some View {
        DeferredWindowLayout(background: NSColor(Palette.canvas), clampToScreen: true) {
            WorkspaceView(model: model)
        }.frame(minWidth: 720, maxWidth: .infinity, minHeight: 500, maxHeight: .infinity)
            .preferredColorScheme(.light)
    }
}

private struct WorkspaceView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        GeometryReader { geometry in
            let layout = WorkspaceLayout(size: geometry.size)
            HStack(spacing: 0) {
            Sidebar(model: model)
            VStack(spacing: 0) {
                header(layout)
                Group {
                    switch model.section {
                    case "手机字幕": PhoneSettingsView(model: model)
                    case "语音播报": SpokenSettingsView(model: model, playback: model.spoken, downloads: model.spoken.downloads)
                    case "翻译设置": TranslationSettingsView(model: model)
                    case "问答大模型设置": AssistantSettingsView(model: model)
                    case "会议记录": HistoryView(model: model)
                    default: MeetingView(model: model)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottomLeading) {
                        if let step = model.walkthroughStep {
                            WalkthroughCard(model: model, step: step).padding(20)
                        }
                    }
                footer(layout)
            }.background(Palette.canvas)
            }.environment(\.workspaceLayout, layout)
        }
        .foregroundStyle(Palette.ink)
        .font(.system(size: 13))
        .tint(Palette.accent)
        .frame(minWidth: 720, minHeight: 500)
        .preferredColorScheme(.light)
        .sheet(isPresented: Binding(get: { model.showingStartSessionPrompt }, set: { presented in
            if !presented { model.cancelStartSession() }
        })) {
            StartSessionView(model: model)
        }
        .onAppear { model.loadSecrets(); model.offerWalkthrough() }
    }
    private func header(_ layout: WorkspaceLayout) -> some View {
        HStack(spacing: 12) {
            Text(model.section == "问答大模型设置" ? "会议助手" : model.section)
                .font(.system(size: 19 + 4 * layout.density, weight: .semibold)).lineLimit(1)
            Spacer()
            Button { model.beginWalkthrough() } label: {
                Label("使用引导", systemImage: "questionmark.circle")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }.buttonStyle(.plain)
            if model.isRunning {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = Int(context.date.timeIntervalSince(model.startedAt ?? context.date))
                    Label(String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60), systemImage: "clock").monospacedDigit().foregroundStyle(Palette.muted)
                }.font(.system(size: 11))
            }
            HStack(spacing: 6) {
                Circle().fill(model.isRunning ? Palette.mint : Palette.muted.opacity(0.38)).frame(width: 6, height: 6)
                Text(model.isRunning ? "收音进行中" : "准备就绪")
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(model.isRunning ? Palette.ink : Palette.muted)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(model.isRunning ? Palette.mint.opacity(0.10) : Palette.line.opacity(0.55), in: Capsule())
            .animation(.easeOut(duration: 0.18), value: model.isRunning)
        }.padding(.horizontal, layout.padding + 4).padding(.vertical, 10 + 6 * layout.density)
            .background(.ultraThinMaterial)
    }
    private func footer(_ layout: WorkspaceLayout) -> some View {
        HStack(spacing: 8) {
            Circle().fill(model.isReconnecting ? .orange : model.isRunning ? Palette.mint : Palette.muted.opacity(0.5)).frame(width: 6, height: 6)
                .animation(.easeOut(duration: 0.18), value: model.isRunning)
            Text(model.status).font(.system(size: 11)).lineLimit(1)
            Spacer()
            if model.pendingCount > 0 { Text("\(model.pendingCount) 段待处理").font(.system(size: 11)).foregroundStyle(Palette.accent) }
            Button { model.exportDiagnostics() } label: {
                Image(systemName: "stethoscope").font(.system(size: 11))
            }.buttonStyle(.plain).help("导出故障记录").accessibilityLabel("导出故障记录")
            AppUpdateButton(model: model, updates: model.appUpdates)
            Link(destination: URL(string: "https://github.com/oswin-creator/tingqiao-realtime-translation")!) {
                Label("GitHub", systemImage: "arrow.up.right.square")
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
            }.help("打开听桥 GitHub 项目页手动下载或查看更新")
            Text("听桥 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.system(size: 11)).foregroundStyle(Palette.muted)
        }.foregroundStyle(Palette.muted).padding(.horizontal, layout.padding + 4).padding(.vertical, 7 + 4 * layout.density)
            .background(.ultraThinMaterial)
    }
}

struct MeetingDomainGrid: View {
    var domains: [String]
    @Binding var selection: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
            ForEach(domains, id: \.self) { domain in
                Toggle(MeetingDomain(rawValue: domain)?.title ?? domain, isOn: Binding(get: { selection.contains(domain) }, set: { selected in
                    if selected { selection = Array(Set(selection + [domain])).sorted() }
                    else { selection.removeAll { $0 == domain } }
                }))
                .toggleStyle(.checkbox).font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading).padding(13)
                .background(selection.contains(domain) ? Palette.accent.opacity(0.06) : Palette.canvas, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(selection.contains(domain) ? Palette.accent.opacity(0.3) : Palette.line, lineWidth: 1))
            }
        }.tint(Palette.accent)
    }
}

private struct StartSessionView: View {
    @ObservedObject var model: AppModel
    private let shortcuts = [0, 30, 60, 90, 120]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("开始翻译").font(.system(size: 20, weight: .semibold))
            VStack(alignment: .leading, spacing: 8) {
                SmallLabel(title: "预计使用时长")
                HStack(spacing: 6) {
                    ForEach(shortcuts, id: \.self) { minutes in
                        let selected = model.selectedDurationMinutes == minutes
                        Button { model.selectedDurationMinutes = minutes } label: {
                            Text(minutes == 0 ? "不限" : "\(minutes) 分钟")
                                .font(.system(size: 12, weight: .medium)).fixedSize()
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .foregroundStyle(selected ? Palette.accent : Palette.muted)
                                .background(selected ? Palette.accent.opacity(0.12) : Palette.canvas, in: Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    Spacer(minLength: 4)
                    Button("−30 分") { changeDuration(by: -30) }
                        .disabled(model.selectedDurationMinutes == 0)
                    Button("+30 分") { changeDuration(by: 30) }
                        .disabled(model.selectedDurationMinutes >= 360)
                }.controlSize(.small)
                Text(model.selectedDurationMinutes == 0 ? "不限时长" : "预计 \(model.selectedDurationMinutes) 分钟")
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.muted)
                    .animation(.easeOut(duration: 0.18), value: model.selectedDurationMinutes)
            }
            if model.choosingMeetingDomains {
                SmallLabel(title: "专业领域")
                ScrollView {
                    MeetingDomainGrid(domains: model.terminologyDomainIDs, selection: $model.meetingDomainSelection)
                }.frame(height: 214)
            }
            HStack {
                Spacer()
                Button("取消") { model.cancelStartSession() }.keyboardShortcut(.cancelAction)
                Button("开始翻译") { model.confirmStartSession() }
                    .buttonStyle(.borderedProminent).tint(Palette.accent).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 510).fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Palette.ink).background(.regularMaterial).preferredColorScheme(.light)
    }

    private func changeDuration(by delta: Int) {
        model.selectedDurationMinutes = min(360, max(0, model.selectedDurationMinutes + delta))
    }
}

struct SessionCountdown: View {
    @ObservedObject var model: AppModel
    @Environment(\.captionSurfaceOpacity) private var surfaceOpacity

    var body: some View {
        if model.isRunning {
            HStack(spacing: 4) {
                if let seconds = model.sessionRemainingSeconds {
                    let tint = seconds <= 300 ? Color(red: 0.59, green: 0.36, blue: 0.12) : Palette.muted
                    Text(formatted(seconds)).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(tint).padding(.horizontal, 5).padding(.vertical, 3)
                        .background(tint.opacity(0.11 * surfaceOpacity), in: Capsule())
                        .accessibilityLabel("剩余时间")
                        .accessibilityValue(formatted(seconds))
                        .animation(.easeOut(duration: 0.18), value: seconds <= 300)
                }
                Menu {
                    ForEach([15, 30, 60], id: \.self) { minutes in
                        Button("+\(minutes) 分钟") { model.extendSessionTimer(minutes: minutes) }
                    }
                    if model.sessionTimerEndAt != nil {
                        Divider()
                        Button("改为不限时长") { model.extendSessionTimer(minutes: 0) }
                    }
                } label: {
                    Image(systemName: model.sessionTimerEndAt == nil ? "timer" : "plus.circle")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(model.sessionTimerEndAt == nil ? "设定时长" : "延长时长")
                    .accessibilityLabel(model.sessionTimerEndAt == nil ? "设定时长" : "延长时长")
            }.fixedSize()
        }
    }

    private func formatted(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        let tail = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, tail)
            : String(format: "%02d:%02d", minutes, tail)
    }
}

struct Sidebar: View {
    @ObservedObject var model: AppModel
    @Environment(\.workspaceLayout) private var layout
    let items = [("会议翻译", "waveform"), ("手机字幕", "iphone"), ("语音播报", "headphones"), ("会议记录", "text.book.closed"), ("翻译设置", "slider.horizontal.3"), ("问答大模型设置", "bubble.left.and.bubble.right")]

    var body: some View {
        VStack(alignment: layout.compactSidebar ? .center : .leading, spacing: 5) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.circle").font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Palette.accent).frame(width: 36, height: 36)
                    .background(Palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                if !layout.compactSidebar {
                    Text("听桥").font(.system(size: 21, weight: .semibold))
                }
            }
            .padding(.horizontal, layout.compactSidebar ? 0 : 18)
            .padding(.top, 19 + 12 * layout.density).padding(.bottom, 15 + 7 * layout.density)
            .help("听桥")

            ForEach(items, id: \.0) { title, icon in
                navigationButton(title: title, icon: icon)
            }

            Spacer(minLength: 8)
            HStack(spacing: 7) {
                Image(systemName: "lock.shield")
                if !layout.compactSidebar { Text("记录保存在这台 Mac").lineLimit(1) }
            }
            .font(.system(size: 10)).foregroundStyle(Palette.muted)
            .padding(.horizontal, layout.compactSidebar ? 0 : 18).padding(.bottom, 12 + 6 * layout.density)
            .help("记录保存在这台 Mac")
        }
        .frame(width: layout.sidebarWidth)
        .background(Palette.sidebar.opacity(0.72))
        .background(.ultraThinMaterial)
    }

    private func navigationButton(title: String, icon: String) -> some View {
        let selected = model.section == title
        let label = title == "问答大模型设置" ? "会议助手" : title
        let connected = title == "手机字幕" && model.phoneEnabled
        return Button { model.section = title } label: {
            Group {
                if layout.compactSidebar {
                    Image(systemName: icon).font(.system(size: 15, weight: selected ? .semibold : .regular))
                        .frame(width: 40, height: 36)
                        .overlay(alignment: .topTrailing) {
                            if connected { Circle().fill(Palette.mint).frame(width: 5, height: 5).padding(5) }
                        }
                } else {
                    HStack(spacing: 9) {
                        Image(systemName: icon).font(.system(size: 14)).frame(width: 20)
                        Text(label).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                        Spacer(minLength: 0)
                        if connected { Circle().fill(Palette.mint).frame(width: 5, height: 5) }
                    }.padding(.horizontal, 10).frame(height: 36)
                }
            }
            .foregroundStyle(selected ? Palette.accent : Palette.muted)
            .background(selected ? Palette.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .animation(.easeOut(duration: 0.18), value: selected)
        }
        .buttonStyle(InteractiveButtonStyle())
        .padding(.horizontal, layout.compactSidebar ? 0 : 11)
        .help(label).accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MeetingView: View {
    @ObservedObject var model: AppModel
    @Environment(\.workspaceLayout) private var layout
    var body: some View {
        VStack(spacing: layout.gap) {
            sourceCard
            HStack(alignment: .top, spacing: layout.gap + 2) {
                VStack(spacing: 10) {
                    if !model.notice.isEmpty { NoticeBar(text: model.notice) { model.notice = "" } }
                    captionsArea.frame(maxWidth: .infinity, maxHeight: .infinity)
                    AssistantReplyRegion(presentation: model.assistantPresentation, compact: layout.density < 0.4)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                ScrollView(.vertical, showsIndicators: false) {
                    rail.frame(width: layout.railWidth)
                }.frame(width: layout.railWidth)
            }.frame(maxHeight: .infinity)
            controlBar
        }.padding(layout.padding)
    }
    private var sourceCard: some View {
        SoftCard(padding: 12 + 6 * layout.density) {
            HStack(spacing: 14 + 8 * layout.density) {
                HStack(spacing: 4) {
                    ForEach(MeetingMode.allCases, id: \.self) { mode in
                        Button { model.settings.mode = mode; model.settings.save() } label: {
                            Label(mode.rawValue, systemImage: mode.icon).font(.system(size: 12, weight: .medium)).padding(.horizontal, 12 + 3 * layout.density).padding(.vertical, 8 + 3 * layout.density)
                                .foregroundStyle(model.settings.mode == mode ? Palette.accent : Palette.muted)
                                .background(model.settings.mode == mode ? .white : .clear, in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(InteractiveButtonStyle(cornerRadius: 9))
                    }
                }.padding(4).background(Palette.canvas, in: RoundedRectangle(cornerRadius: 12))
                    .animation(.easeOut(duration: 0.18), value: model.settings.mode)
                    .disabled(model.isRunning || model.isStarting || model.isStopping)
                VStack(alignment: .leading, spacing: 5) {
                    SmallLabel(title: model.settings.mode == .online ? "声音来源" : "麦克风")
                    if model.settings.mode == .online {
                        Picker("", selection: $model.settings.applicationID) {
                            Text("全部系统声音").tag("")
                            ForEach(model.applications) { Text($0.name).tag($0.id) }
                        }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Picker("", selection: $model.settings.microphoneID) {
                            Text("系统默认麦克风").tag("")
                            ForEach(model.devices) { Text($0.name).tag($0.id) }
                        }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.disabled(model.isRunning || model.isStarting || model.isStopping)
                Button { if model.settings.mode == .online { model.refreshApplications() } else { model.refreshDevices() } } label: { Image(systemName: "arrow.clockwise").foregroundStyle(Palette.muted) }.buttonStyle(.plain).help("刷新声音来源").disabled(model.isRunning || model.isStarting)
            }
        }
    }
    private var captionsArea: some View {
        let captions = model.captions
        return VStack(alignment: .leading, spacing: 10 + 6 * layout.density) {
            HStack {
                Label("实时字幕", systemImage: "captions.bubble").font(.system(size: 13, weight: .semibold))
                if model.stylePreview { Text("样式预览").font(.system(size: 10)).foregroundStyle(Palette.accent).padding(.horizontal, 7).padding(.vertical, 3).background(Palette.accent.opacity(0.08), in: Capsule()) }
                Spacer()
                if !model.mainFollowsLatest {
                    Button("回到最新") { model.mainFollowsLatest = true }.font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Palette.accent)
                }
                RecordActions(model: model)
                Button { model.settings.showOriginal.toggle(); model.settings.save() } label: { Label(model.settings.showOriginal ? "双语" : "只看译文", systemImage: "character.bubble").font(.system(size: 11)).foregroundStyle(Palette.muted) }.buttonStyle(.plain)
            }
            if captions.isEmpty && !model.stylePreview {
                emptyCaptions
            } else {
                MeetingCaptionList(captions: captions.isEmpty ? sampleCaptions : captions,
                                   showOriginal: model.settings.showOriginal, fontSize: model.settings.fontSize,
                                   reading: model.spoken.reading, followsLatest: $model.mainFollowsLatest,
                                   hasMoreHistory: captions.isEmpty ? false : model.hasMoreMainCaptions,
                                   onLoadMore: { model.loadMoreMainCaptions() }) { id in
                    model.removeRecords([id])
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            SpokenMeetingStatus(playback: model.spoken, available: true) {
                if model.settings.liveTranslationProvider == .aliyun {
                    model.section = "翻译设置"
                    model.focusLiveTranslateVoice()
                } else {
                    model.section = "语音播报"
                }
            }
        }
    }
    private var emptyCaptions: some View {
        GeometryReader { geometry in
            VStack(spacing: 9) {
                if geometry.size.height >= 115 {
                    Image(systemName: "captions.bubble").font(.system(size: 29, weight: .light))
                        .foregroundStyle(Palette.accent.opacity(0.65))
                }
                Text("等待开始翻译").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.muted)
                Button("预览字幕样式") { model.stylePreview = true }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.accent)
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }.background(.white.opacity(0.57), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false))
    }
    private var rail: some View {
        VStack(spacing: 10 + 6 * layout.density) {
            SoftCard(padding: 13 + 5 * layout.density) {
                VStack(alignment: .leading, spacing: 9 + 3 * layout.density) {
                    Button {
                        model.terminologySetupRequested = true; model.section = "翻译设置"
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Label("专业领域", systemImage: "text.book.closed").font(.system(size: 11, weight: .medium))
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Palette.muted)
                            }
                            Text(MeetingDomain.summary(model.settings.terminologyDomains)).font(.system(size: 10))
                                .foregroundStyle(Palette.muted).lineLimit(2)
                        }
                    }.buttonStyle(.plain).disabled(model.languageSelectionLocked)
                    railLanguages
                    if !model.settings.liveTranslateEnabled && model.settings.language == model.settings.targetLanguage.rawValue {
                        Text("仅生成原文字幕").font(.system(size: 10)).foregroundStyle(Palette.muted)
                    }
                    Rectangle().fill(Palette.line).frame(height: 0.5)
                    HStack(spacing: 9) {
                        Image(systemName: model.settings.liveTranslateEnabled ? "waveform.badge.magnifyingglass" : model.settings.provider == .custom ? "sparkles" : "globe.asia.australia")
                            .foregroundStyle(Palette.accent).frame(width: 30, height: 30)
                            .background(Palette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(engineTitle)
                                .font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Text(engineSummary)
                                .font(.system(size: 10)).foregroundStyle(Palette.muted).lineLimit(1)
                        }
                    }
                    HStack(spacing: 10) {
                        Button { model.section = "翻译设置" } label: { Label("翻译设置", systemImage: "slider.horizontal.3") }
                        Spacer(minLength: 0)
                        Button { model.section = "问答大模型设置" } label: { Label("助手设置", systemImage: "bubble.left.and.bubble.right") }
                    }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.muted)
                    AssistantButtons(model: model)
                }
            }
            Button { model.section = "手机字幕" } label: {
                SoftCard(padding: 12 + 3 * layout.density) {
                    HStack(spacing: 10) {
                        Image(systemName: "iphone").font(.system(size: 21)).foregroundStyle(Palette.accent)
                            .frame(width: 32, height: 34)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("随身字幕").font(.system(size: 12, weight: .semibold))
                            Text(model.phoneEnabled || model.bluetoothEnabled ? "查看手机连接" : "连接手机阅读字幕")
                                .font(.system(size: 10)).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 0)
                        if model.phoneEnabled || model.bluetoothConnections > 0 { Circle().fill(Palette.mint).frame(width: 5, height: 5) }
                        Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(Palette.accent)
                    }
                }
            }.buttonStyle(InteractiveButtonStyle(cornerRadius: 16, lift: true))
            if model.stylePreview {
                Button("退出样式预览") { model.stylePreview = false }.buttonStyle(.plain)
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
    }

    private var railLanguages: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    SmallLabel(title: "原文")
                    railSourceLanguage
                }
                Image(systemName: "arrow.right").font(.system(size: 10))
                    .foregroundStyle(Palette.muted).padding(.bottom, 5).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    SmallLabel(title: "译文")
                    railTargetLanguage
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) { SmallLabel(title: "原文"); railSourceLanguage }
                HStack(spacing: 8) { SmallLabel(title: "译文"); railTargetLanguage }
            }
        }.controlSize(.small).disabled(model.languageSelectionLocked)
    }

    @ViewBuilder private var railSourceLanguage: some View {
        if model.settings.liveTranslateEnabled {
            Text("自动检测").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                .fixedSize().padding(.vertical, 3)
        } else {
            SourceLanguagePicker(model: model).labelsHidden().fixedSize()
        }
    }

    private var railTargetLanguage: some View {
        Picker("目标语言", selection: Binding(get: { model.settings.targetLanguage }, set: model.selectTargetLanguage)) {
            ForEach(MeetingLanguage.allCases, id: \.self) { Text($0.title).tag($0) }
        }.labelsHidden().fixedSize()
    }

    private var controlBar: some View {
        HStack(spacing: layout.narrowControlBar ? 6 : 8 + 6 * layout.density) {
            if !layout.narrowControlBar {
                AudioLevelMeter(presentation: model.audioLevel, running: model.isRunning, density: layout.density)
                    .accessibilityHidden(true)
            }
            SpokenMeetingToggle(playback: model.spoken, change: model.setSpokenEnabled)
            Toggle("字幕悬浮窗", isOn: Binding(get: { model.floatingVisible }, set: { model.setFloating($0) }))
                .toggleStyle(.switch).controlSize(.mini).font(.system(size: 11))
                .foregroundStyle(model.floatingVisible ? Palette.accent : Palette.muted)
                .fixedSize().animation(.easeOut(duration: 0.18), value: model.floatingVisible)
            VisionAssistQuickControl(model: model)
            Spacer(minLength: 4)
            SessionCountdown(model: model)
            if model.pendingCount > 0 {
                Button { model.retryPending() } label: { Image(systemName: "arrow.clockwise") }
                    .help("重试待处理内容").buttonStyle(.plain).foregroundStyle(Palette.accent)
            }
            Button { if model.isRunning { model.stop() } else { model.start() } } label: {
                HStack(spacing: layout.narrowControlBar ? 6 : 9) {
                    Image(systemName: model.isRunning ? "stop.fill" : "play.fill")
                    Text(model.isStarting ? "正在准备…" : model.isStopping ? "正在停止…" : model.isRunning ? "结束收音" : "开始翻译")
                }.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .fixedSize().padding(.horizontal, layout.narrowControlBar ? 12 : 14 + 6 * layout.density).padding(.vertical, 9 + 3 * layout.density)
            }.buttonStyle(InteractiveButtonStyle(lift: true, fill: model.isRunning ? Palette.ink : Palette.accent))
                .animation(.easeOut(duration: 0.18), value: model.isRunning)
                .disabled(model.isStarting || model.isStopping || model.installingAppleLanguage || model.downloadingWhisper)
                .keyboardShortcut(.return, modifiers: .command)
        }.padding(layout.narrowControlBar ? 9 : 10 + 5 * layout.density)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line, lineWidth: 0.75).allowsHitTesting(false))
            .overlay { ControlBarSeasonalOverlay(mode: model.settings.seasonalEffect) }
    }
    private var engineTitle: String {
        switch model.settings.liveTranslationProvider {
        case .off: return model.settings.provider.rawValue
        case .aliyun: return "Qwen3.8 LiveTranslate"
        case .soniox: return "Soniox Real-Time"
        }
    }

    private var engineSummary: String {
        switch model.settings.liveTranslationProvider {
        case .aliyun: return "云端一体化 · \(model.settings.liveTranslateRegion.shortTitle)"
        case .soniox: return "云端一体化 · Soniox"
        case .off: break
        }
        if model.settings.recognitionEngine.isCloudStreaming {
            return "Qwen-Audio 3.1 · 在线流式"
        }
        return model.settings.recognitionEngine.isLocalModel
            ? "\(model.settings.recognitionEngine.shortTitle) · 本机识别"
            : model.settings.localRecognition ? "Apple · 本机识别" : "Apple 在线识别"
    }

    private var sampleCaptions: [Caption] {
        [Caption(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, date: Date(), original: "Let's start with a quick overview of the project.", translated: "我们先来快速了解一下项目的整体情况。"), Caption(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, date: Date(), original: "이번 주에는 사용자 피드백을 중심으로 논의하겠습니다.", translated: "这周我们将围绕用户反馈展开讨论。"), Caption(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, date: Date(), original: "We want to make the experience simpler for everyone.", translated: "我们希望让每个人都能更轻松地使用。")]
    }
}

struct AudioLevelMeter: View {
    @ObservedObject var presentation: AudioLevelPresentation
    var running: Bool
    var density: CGFloat
    private let heights = [9,14,21,14,25,33,18,26,15,22,31,20,14,24,16,10,17,8]
    var body: some View {
        HStack(spacing: 2+density) {
            ForEach(heights.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(running ? Palette.mint.opacity(Double(index) < presentation.value*18+1 ? 0.8 : 0.12) : Palette.line)
                    .frame(width: 2+density, height: CGFloat(heights[index])*(0.7+0.3*density))
            }
        }.frame(height: 24+10*density)
    }
}

struct CaptionCard: View {
    var caption: Caption
    var showOriginal: Bool
    var fontSize: Double
    var spokenRange: NSRange? = nil
    private var displayText: AttributedString {
        let text = NSMutableAttributedString(string: caption.displayText)
        if !caption.translated.isEmpty, let range = spokenRange,
           range.location != NSNotFound, range.location >= 0, range.length > 0,
           range.location <= text.length, range.length <= text.length - range.location {
            text.addAttribute(.backgroundColor, value: NSColor(calibratedRed: 1, green: 0.85, blue: 0.25, alpha: 0.85), range: range)
        }
        return AttributedString(text)
    }
    var body: some View {
        let isFinal = caption.isDraft != true && caption.isProvisional != true
        SoftCard(padding: 20) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 7) {
                    Circle().fill(Palette.accent.opacity(0.45)).frame(width: 5, height: 5)
                    Text(caption.date.formatted(date: .omitted, time: .standard)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                    if caption.isProvisional == true {
                        Text("预译中").font(.system(size: 10)).foregroundStyle(Palette.accent.opacity(0.8))
                            .padding(.horizontal, 6).padding(.vertical, 1).background(Palette.accent.opacity(0.08), in: Capsule())
                    }
                }
                if !caption.original.isEmpty && (showOriginal || caption.isDraft == true || caption.translated.isEmpty) {
                    if isFinal {
                        Text(caption.original).font(.system(size: 13)).foregroundStyle(Palette.muted).lineSpacing(5).textSelection(.enabled)
                    } else {
                        Text(caption.original).font(.system(size: 13)).foregroundStyle(Palette.muted).lineSpacing(5)
                    }
                }
                if isFinal {
                    Text(displayText).font(.system(size: fontSize, weight: .medium)).foregroundStyle(caption.translated.isEmpty ? Palette.muted : Palette.ink).lineSpacing(7).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(displayText).font(.system(size: fontSize, weight: .medium)).foregroundStyle(caption.translated.isEmpty ? Palette.muted : Palette.ink).lineSpacing(7).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct NoticeBar: View {
    var text: String
    var dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(Palette.accent)
            Text(text).font(.system(size: 11)).lineSpacing(4).lineLimit(3).help(text)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(Palette.muted) }.buttonStyle(.plain)
        }.padding(13).background(Palette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
    }
}

private struct SourceLanguagePicker: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Picker("原文语言", selection: Binding(get: { model.settings.language }, set: model.selectSourceLanguage)) {
            ForEach(MeetingLanguage.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        }.disabled(model.languageSelectionLocked)
    }
}

private enum TranslationSettingsTab: String, CaseIterable {
    case recognition = "语音识别", translation = "翻译接口", terminology = "术语与语境", display = "字幕显示"
    var icon: String {
        switch self {
        case .recognition: return "waveform"
        case .translation: return "character.bubble"
        case .terminology: return "text.book.closed"
        case .display: return "textformat.size"
        }
    }
}

struct SettingsPanel<Content: View>: View {
    var title = ""
    var subtitle = ""
    @ViewBuilder var content: Content
    var body: some View {
        SoftCard(padding: 22) {
            VStack(alignment: .leading, spacing: 17) {
                if !title.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.system(size: 16, weight: .semibold))
                        if !subtitle.isEmpty {
                            Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.muted)
                        }
                    }
                }
                content
            }
        }
    }
}

struct SettingsRow<Content: View>: View {
    var title: String
    var detail: String = ""
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 12, weight: .medium))
                if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(3) }
            }.frame(width: 116, alignment: .leading).padding(.top, 6)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct VisionAssistToggle: View {
    @ObservedObject var model: AppModel
    let title: String

    var body: some View {
        let available = model.settings.visionAssistAvailable
        let enabled = available && model.settings.visionAssistEnabled
        Toggle(title, isOn: Binding(get: {
            model.settings.visionAssistAvailable && model.settings.visionAssistEnabled
        }, set: { value in
            guard model.settings.visionAssistAvailable, !model.isStarting else { return }
            model.setVisionAssistEnabled(value)
        }))
            .toggleStyle(.switch).tint(Palette.accent)
            .foregroundStyle(enabled ? Palette.accent : Palette.muted.opacity(available ? 1 : 0.66))
            .fixedSize().disabled(!available || model.isStarting)
            .animation(.easeOut(duration: 0.18), value: enabled)
    }
}

private final class VisionAssistQuickState: ObservableObject {
    @Published var showingSettings = false
    @Published var showingUnavailableHint = false
}

private struct VisionAssistQuickControl: View {
    @ObservedObject var model: AppModel
    @StateObject private var state = VisionAssistQuickState()
    private let unavailableHint = "仅在使用阿里云 Qwen3.8 实时翻译时可用"

    var body: some View {
        let available = model.settings.visionAssistAvailable
        HStack(spacing: 4) {
            VisionAssistToggle(model: model, title: "画面辅助").controlSize(.mini)
                .accessibilityHidden(!available)
            Button { state.showingSettings.toggle() } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(state.showingSettings ? Palette.accent : Palette.muted)
                    .frame(width: 26, height: 24)
                    .background(state.showingSettings ? Palette.accent.opacity(0.10) : .clear,
                                in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(InteractiveButtonStyle(cornerRadius: 9))
            .accessibilityLabel("画面辅助设置")
            .accessibilityHidden(!available)
            .disabled(!available)
            .popover(isPresented: $state.showingSettings, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("画面辅助翻译（480p）").font(.system(size: 13, weight: .semibold))
                    VisionAssistOptions(model: model)
                }
                .padding(16).frame(width: 388)
                .foregroundStyle(Palette.ink).tint(Palette.accent)
            }
        }
        .font(.system(size: 11)).fixedSize().contentShape(Rectangle())
        .overlay {
            if !available {
                Button { state.showingUnavailableHint = true } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("画面辅助")
                .accessibilityHint(unavailableHint)
                .popover(isPresented: $state.showingUnavailableHint, arrowEdge: .top) {
                    Text(unavailableHint)
                        .font(.system(size: 12)).foregroundStyle(Palette.ink)
                        .fixedSize().padding(12)
                        .task {
                            try? await Task.sleep(for: .seconds(2.5))
                            if !Task.isCancelled { state.showingUnavailableHint = false }
                        }
                }
            }
        }
        .help(available ? "画面辅助设置" : "")
        .onChange(of: available) {
            if available { state.showingUnavailableHint = false }
            else { state.showingSettings = false }
        }
    }
}

private struct VisionAssistOptions: View {
    @ObservedObject var model: AppModel
    private let intervals: [Double] = [1, 2, 3, 5]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("灵敏度", selection: option(\.visionSensitivity)) {
                ForEach(VisionSensitivity.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("检测方式", selection: option(\.visionTriggerMode)) {
                ForEach(VisionTriggerMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if model.settings.visionTriggerMode == .scheduled {
                Picker("定时周期", selection: option(\.visionIntervalSeconds)) {
                    ForEach(intervals, id: \.self) { Text("\(Int($0))秒").tag($0) }
                }
                .transition(.opacity)
            }
            if !model.visionStatusHint.isEmpty {
                HStack(spacing: 8) {
                    Text(model.visionStatusHint.trimmingCharacters(in: .whitespacesAndNewlines))
                        .lineLimit(1).foregroundStyle(Palette.muted)
                    Button("打开系统权限", action: openPermissions)
                        .buttonStyle(.link).fixedSize()
                }
                .font(.system(size: 11))
            }
        }
        .pickerStyle(.menu).controlSize(.regular)
        .disabled(!model.settings.visionAssistAvailable)
        .animation(.easeOut(duration: 0.18), value: model.settings.visionTriggerMode)
    }

    private func option<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: keyPath] }, set: { value in
            guard model.settings.visionAssistAvailable else { return }
            model.settings[keyPath: keyPath] = value
            if model.isRunning && model.settings.visionAssistEnabled {
                model.setVisionAssistEnabled(true)
            } else {
                model.settings.save()
            }
        })
    }

    private func openPermissions() {
        let pane: String
        if model.visionStatusHint.contains("键鼠") {
            pane = AXIsProcessTrusted() ? "Privacy_ListenEvent" : "Privacy_Accessibility"
        } else {
            pane = "Privacy_ScreenCapture"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private final class TranslationSettingsState: ObservableObject {
    @Published var tab: TranslationSettingsTab = .recognition
    @Published var showingRules = false
    @Published var showingAppleInstall = false
}

struct TranslationSettingsView: View {
    @ObservedObject var model: AppModel
    @StateObject private var form = TranslationSettingsState()
    private let lastCloudProviderKey = "recognition.lastCloudProvider"
    private static let voiceRowID = "live-translate-voice"

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(TranslationSettingsTab.allCases, id: \.self) { item in
                    Button { form.tab = item } label: {
                        Label(item.rawValue, systemImage: item.icon)
                            .font(.system(size: 12, weight: form.tab == item ? .semibold : .medium))
                            .foregroundStyle(form.tab == item ? Palette.accent : Palette.muted)
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .background(form.tab == item ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                            .animation(.easeOut(duration: 0.18), value: form.tab)
                    }.buttonStyle(InteractiveButtonStyle(cornerRadius: 9))
                        .accessibilityAddTraits(form.tab == item ? .isSelected : [])
                }
            }.padding(4).background(Palette.sidebar.opacity(0.72), in: RoundedRectangle(cornerRadius: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 16)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if model.secretsLoading {
                            hint("请在 macOS 提示中允许读取已保存的密钥。")
                        } else if model.keychainNeedsAccess {
                            HStack {
                                hint("尚未读取密钥，请允许访问钥匙串后重试。")
                                Button("重新读取") { model.loadSecrets() }
                            }
                        }
                        if !model.notice.isEmpty { NoticeBar(text: model.notice) { model.notice = "" } }
                        switch form.tab {
                        case .recognition:
                            recognitionPanel.task(id: model.liveTranslateVoiceFocusRequest) {
                                guard let request = model.liveTranslateVoiceFocusRequest else { return }
                                await Task.yield()
                                guard !Task.isCancelled, model.liveTranslateVoiceFocusRequest == request,
                                      model.settings.liveTranslationProvider == .aliyun else { return }
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(Self.voiceRowID, anchor: .center)
                                }
                                model.didFocusLiveTranslateVoice(request)
                            }
                        case .translation: translationPanel
                        case .terminology: terminologyPanel
                        case .display: displayPanel
                        }
                    }.padding(.horizontal, 28).padding(.bottom, 24)
                }
                .onChange(of: model.liveTranslateVoiceFocusRequest, initial: true) {
                    if model.liveTranslateVoiceFocusRequest != nil { form.tab = .recognition }
                }
            }
            HStack(spacing: 12) {
                if form.tab == .recognition || form.tab == .translation {
                    Label("密钥存入钥匙串", systemImage: "lock.shield")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer()
                if form.tab == .translation {
                    Button(model.checkingAPI ? "正在测试…" : "测试翻译连接") { model.testAPI() }
                        .disabled(model.checkingAPI || model.settings.liveTranslateEnabled)
                }
                Button { model.saveSettings() } label: {
                    Text("保存设置").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                }.buttonStyle(InteractiveButtonStyle(lift: true, fill: Palette.accent)).disabled(model.secretsSaving)
            }.padding(.horizontal, 28).padding(.vertical, 10)
                .background(.ultraThinMaterial)
        }
        .tint(Palette.accent)
        .onAppear {
            if model.terminologySetupRequested { form.tab = .terminology; model.terminologySetupRequested = false }
            followWalkthrough()
        }
        .onChange(of: model.walkthroughStep) { followWalkthrough() }
        .onAppear { model.refreshLocalModels() }
        .sheet(item: $model.modelInstallPrompt) { item in
            ModelInstallSheet(model: model, item: item)
        }
        .sheet(isPresented: $form.showingAppleInstall) {
            AppleModelInstallSheet(language: MeetingLanguage.sourceName(model.settings.language), cancel: { form.showingAppleInstall = false }, install: {
                form.showingAppleInstall = false; model.installAppleLanguage()
            })
        }
        .alert("移除本地模型？", isPresented: Binding(get: { model.modelRemovalPrompt != nil }, set: { if !$0 { model.modelRemovalPrompt = nil } }), presenting: model.modelRemovalPrompt) { item in
            Button("取消", role: .cancel) { model.modelRemovalPrompt = nil }
            Button("移除模型", role: .destructive) { model.removeLocalModel(item) }
        } message: { item in
            Text("将移除 \(item.title)，释放 \(item.installedSize) 空间。需要时可重新下载。")
        }

    }

    private func followWalkthrough() {
        if model.walkthroughStep == .recognition { form.tab = .recognition }
        if model.walkthroughStep == .translation { form.tab = .translation }
    }
    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Palette.muted)
            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
    }
    private var separator: some View { Rectangle().fill(Palette.line).frame(height: 0.5) }

    private var recognitionPanel: some View {
        SettingsPanel {
            Picker("识别方式", selection: recognitionMode) {
                Text("本地 / 单独识别").tag(false)
                Text("云端一体化实时翻译").tag(true)
            }
            .pickerStyle(.segmented).controlSize(.large).labelsHidden().fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(model.languageSelectionLocked)
            .animation(.easeOut(duration: 0.18), value: model.settings.liveTranslateEnabled)
            if model.settings.liveTranslateEnabled {
                SettingsRow(title: "服务商") {
                    Picker("服务商", selection: Binding(get: { model.settings.liveTranslationProvider }, set: selectCloudProvider)) {
                        Text(LiveTranslationProvider.aliyun.title).tag(LiveTranslationProvider.aliyun)
                        Text(LiveTranslationProvider.soniox.title).tag(LiveTranslationProvider.soniox)
                    }.labelsHidden().pickerStyle(.menu).fixedSize().disabled(model.languageSelectionLocked)
                }
                liveTargetLanguage
                if model.settings.visionAssistAvailable {
                    aliyunLiveTranslateFields
                    VStack(alignment: .leading, spacing: 12) {
                        VisionAssistToggle(model: model, title: "画面辅助翻译（480p）")
                            .font(.system(size: 13, weight: .semibold)).controlSize(.small)
                        VisionAssistOptions(model: model)
                    }
                    .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 14))
                    aliyunVoiceFields
                } else {
                    sonioxFields
                }
            } else {
                standardRecognitionFields
            }
        }
    }

    private var recognitionMode: Binding<Bool> {
        Binding(get: { model.settings.liveTranslateEnabled }, set: { cloud in
            guard !model.languageSelectionLocked, cloud != model.settings.liveTranslateEnabled else { return }
            if cloud {
                let saved = UserDefaults.standard.string(forKey: lastCloudProviderKey).flatMap(LiveTranslationProvider.init(rawValue:))
                selectCloudProvider(saved == .soniox ? .soniox : .aliyun)
            } else {
                UserDefaults.standard.set(model.settings.liveTranslationProvider.rawValue, forKey: lastCloudProviderKey)
                model.settings.liveTranslationProvider = .off
            }
        })
    }

    private func selectCloudProvider(_ provider: LiveTranslationProvider) {
        guard !model.languageSelectionLocked, provider != .off else { return }
        model.settings.liveTranslationProvider = provider
        UserDefaults.standard.set(provider.rawValue, forKey: lastCloudProviderKey)
    }

    private var liveTargetLanguage: some View {
        SettingsRow(title: "译文语言") {
            Picker("目标语言", selection: Binding(get: { model.settings.targetLanguage }, set: model.selectTargetLanguage)) {
                ForEach(MeetingLanguage.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().fixedSize().disabled(model.languageSelectionLocked)
        }
    }

    @ViewBuilder private var aliyunLiveTranslateFields: some View {
        SettingsRow(title: "服务地域") {
            Picker("服务地域", selection: $model.settings.liveTranslateRegion) {
                ForEach(AliyunRegion.allCases) { region in Text(region.title).tag(region) }
            }.labelsHidden().fixedSize().disabled(model.languageSelectionLocked)
        }
        aliyunCredentialRows(for: model.settings.liveTranslateRegion, compact: true)
        SettingsRow(title: "服务商网页") {
            VStack(alignment: .leading, spacing: 6) {
                Link("阿里云百炼控制台（\(model.settings.liveTranslateRegion.shortTitle)） ↗", destination: model.settings.liveTranslateRegion.consoleURL)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.accent)
                GuideButton(model: model, topic: .aliyun)
                Link("Qwen3.8 LiveTranslate 官方说明 ↗", destination: URL(string: "https://help.aliyun.com/zh/model-studio/qwen3-5-livetranslate-flash-realtime")!)
                    .font(.system(size: 11)).foregroundStyle(Palette.accent)
            }
        }
    }

    private var aliyunVoiceFields: some View {
        SettingsRow(title: "播报音色") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("克隆发言人音色", isOn: $model.settings.liveTranslateVoiceClone)
                    .toggleStyle(.switch).disabled(model.languageSelectionLocked)
                if !model.settings.liveTranslateVoiceClone {
                    Picker("预设音色", selection: $model.settings.liveTranslateVoice) {
                        Text("Tina（默认）").tag("Tina")
                        Text("Cherry").tag("Cherry")
                        Text("Nofish").tag("Nofish")
                        Text("Sunny").tag("Sunny")
                    }.frame(maxWidth: 220).disabled(model.languageSelectionLocked)
                }
            }
        }
        .padding(8).padding(.horizontal, -8)
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Palette.accent.opacity(model.highlightLiveTranslateVoice ? 0.56 : 0), lineWidth: 1.25)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.2), value: model.highlightLiveTranslateVoice)
        .id(Self.voiceRowID)
    }

    @ViewBuilder private var sonioxFields: some View {
        SettingsRow(title: "API Key") {
            RevealableKeyField(placeholder: "输入 Soniox API Key", text: $model.sonioxKey)
        }
        SettingsRow(title: "服务商网页") {
            VStack(alignment: .leading, spacing: 6) {
                Link("Soniox 控制台 ↗", destination: URL(string: "https://console.soniox.com")!)
                Link("实时翻译文档 ↗", destination: URL(string: "https://docs.soniox.com/translation/stt-translation/rt-translation")!)
                GuideButton(model: model, topic: .soniox)
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.accent)
        }
    }

    @ViewBuilder private var standardRecognitionFields: some View {
        SettingsRow(title: "识别引擎") {
            Picker("识别引擎", selection: $model.settings.recognitionEngine) {
                Text("Apple 系统识别").tag(RecognitionEngine.apple)
                Text("Whisper Turbo · 本地").tag(RecognitionEngine.whisperTurbo)
                Text("Whisper Large V3 · 本地").tag(RecognitionEngine.whisperLarge)
                Text("Qwen3-ASR · 本地").tag(RecognitionEngine.qwenASR)
                Text("阿里云在线识别").tag(RecognitionEngine.qwenAudioStreaming)
            }.labelsHidden().fixedSize().frame(maxWidth: 330, alignment: .leading).disabled(model.languageSelectionLocked)
                .onChange(of: model.settings.recognitionEngine) { model.recognitionInfo = ""; model.refreshLocalModels() }
        }
        SettingsRow(title: "语言方向") {
            HStack(spacing: 12) {
                SourceLanguagePicker(model: model).labelsHidden().fixedSize()
                Image(systemName: "arrow.right").foregroundStyle(Palette.muted)
                Picker("目标语言", selection: Binding(get: { model.settings.targetLanguage }, set: model.selectTargetLanguage)) {
                    ForEach(MeetingLanguage.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize().disabled(model.languageSelectionLocked)
            }.frame(maxWidth: 430, alignment: .leading)
        }
        separator
        if model.settings.recognitionEngine.isCloudStreaming {
            SettingsRow(title: "服务地域") {
                Picker("服务地域", selection: $model.settings.cloudASRRegion) {
                    ForEach(AliyunRegion.allCases) { region in Text(region.title).tag(region) }
                }.labelsHidden().fixedSize().disabled(model.languageSelectionLocked)
                    .onChange(of: model.settings.cloudASRRegion) { model.recognitionInfo = "" }
            }
            SettingsRow(title: "服务商网页") {
                VStack(alignment: .leading, spacing: 6) {
                    Link("阿里云百炼控制台（\(model.settings.cloudASRRegion.shortTitle)） ↗", destination: model.settings.cloudASRRegion.consoleURL)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.accent)
                    Link("Qwen-Audio 3.1 Streaming 官方说明 ↗", destination: URL(string: "https://help.aliyun.com/zh/model-studio/qwen-audio-3-1-asr-flash-streaming")!)
                        .font(.system(size: 11)).foregroundStyle(Palette.accent)
                }
            }
            aliyunCredentialRows(for: model.settings.cloudASRRegion)
        } else if let localModel = LocalModel.find(model.settings.recognitionEngine) {
            SettingsRow(title: "本地模型") {
                LocalModelControls(model: model, item: localModel)
            }
        } else {
            SettingsRow(title: "本地识别") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("只在本机识别语音", isOn: $model.settings.localRecognition).toggleStyle(.switch).disabled(model.languageSelectionLocked)
                    if !model.settings.localRecognition { hint("在线识别会把声音发送给 Apple。") }
                    HStack(spacing: 10) {
                        Button("打开系统语言设置 ↗") { model.openAppleLanguageSettings() }
                        if #available(macOS 26.0, *), model.settings.localRecognition {
                            Button(model.installingAppleLanguage ? "正在准备…" : "下载当前语言资源") { form.showingAppleInstall = true }.disabled(model.languageSelectionLocked)
                        }
                    }
                }
            }
        }
        SettingsRow(title: "语言支持") {
            VStack(alignment: .leading, spacing: 8) {
                Button(model.settings.recognitionEngine.isCloudStreaming ? "检查云端配置" : "检查本机语言支持") { model.checkRecognitionSupport() }.disabled(model.installingAppleLanguage)
                if !model.recognitionInfo.isEmpty { hint(model.recognitionInfo) }
            }
        }
        if !model.settings.recognitionEngine.isCloudStreaming {
            separator
            SettingsRow(title: "人声检测") {
                HStack(spacing: 8) {
                    Text("Silero · 本机").font(.system(size: 12)).foregroundStyle(Palette.muted)
                    Button { form.showingRules.toggle() } label: { Image(systemName: "info.circle") }
                        .buttonStyle(.plain).foregroundStyle(Palette.accent).font(.system(size: 11))
                        .help("识别与音频保护").accessibilityLabel("识别与音频保护")
                        .popover(isPresented: $form.showingRules) {
                            VStack(alignment: .leading, spacing: 13) {
                                Text("识别与音频保护").font(.system(size: 15, weight: .semibold))
                                hint("当前检测状态：\(model.vadStatus)")
                                hint("Silero 检测讲话和停顿，结合句尾确定分段时机。")
                                hint("临时原文用于预览；整段确认后再翻译，正式片段优先处理。")
                                hint("连续讲话强切时，下一段附带前面 1.5 秒声音。")
                                hint("1～10 个词或字组成的内容连续重复 10 次，会复核这一段；未通过时保留音频。")
                            }.padding(22).frame(width: 370)
                        }
                }
            }
        }
    }

    @ViewBuilder private func aliyunCredentialRows(for region: AliyunRegion, compact: Bool = false) -> some View {
        SettingsRow(title: "阿里云 Key", detail: compact ? "" : "\(region.shortTitle) · 钥匙串保存") {
            RevealableKeyField(placeholder: "DashScope \(region.shortTitle) API Key",
                               text: region == .beijing ? $model.aliyunBeijingKey : $model.aliyunSingaporeKey)
        }
        SettingsRow(title: "Workspace ID", detail: "可选") {
            VStack(alignment: .leading, spacing: 6) {
                TextField("输入 Workspace ID",
                          text: region == .beijing ? $model.settings.aliyunBeijingWorkspaceID : $model.settings.aliyunSingaporeWorkspaceID)
                    .textFieldStyle(.roundedBorder).disabled(model.languageSelectionLocked)
                if !compact { hint("同一地域的实时识别和实时同传共用这份配置。") }
            }
        }
    }

    private var translationPanel: some View {
        SettingsPanel(title: "文字翻译") {
            if model.settings.liveTranslateEnabled {
                hint("文字翻译接口已停用")
            }
            translationFields
                .disabled(model.settings.liveTranslateEnabled)
                .opacity(model.settings.liveTranslateEnabled ? 0.5 : 1)
        }.controlSize(.large)
    }

    private var translationFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsRow(title: model.settings.useTwoStageTranslation ? "完整句翻译" : "翻译服务") {
                Picker("翻译服务", selection: $model.settings.provider) {
                    ForEach(TranslationProvider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize().frame(maxWidth: 350, alignment: .leading)
            }
            separator
            providerFields
            separator
            SettingsRow(title: "双层翻译", detail: "先出预译，整句再精翻") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("分别选择预翻译与完整句模型", isOn: $model.settings.useTwoStageTranslation).toggleStyle(.switch)
                    if model.settings.useTwoStageTranslation { hint("耳机只播报完整句。") }
                }
            }
            if model.settings.useTwoStageTranslation {
                SettingsRow(title: "预翻译服务") {
                    Picker("预翻译服务", selection: $model.settings.preTranslateProvider) {
                        ForEach(TranslationProvider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fixedSize().frame(maxWidth: 350, alignment: .leading)
                }
                if model.settings.preTranslateProvider == .custom {
                    SettingsRow(title: "预翻译地址") { TextField("https://你的服务商/v1", text: $model.settings.preTranslateBaseURL).textFieldStyle(.roundedBorder) }
                    SettingsRow(title: "预翻译模型") { TextField("服务商提供的模型名称", text: $model.settings.preTranslateModel).textFieldStyle(.roundedBorder) }
                    SettingsRow(title: "预翻译 Key") { RevealableKeyField(placeholder: "输入密钥；本机服务可留空", text: $model.preTranslateCustomKey) }
                } else if model.settings.preTranslateProvider == .googleCloud {
                    SettingsRow(title: "密钥说明") {
                        VStack(alignment: .leading, spacing: 6) {
                            hint("预翻译共用上方已保存的 Google Cloud API Key。")
                            Link("Google Cloud Translation 官网 ↗", destination: URL(string: "https://cloud.google.com/translate")!)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.accent)
                        }
                    }
                } else if model.settings.preTranslateProvider == .googleFree {
                    SettingsRow(title: "服务商网页") {
                        Link("Google 翻译官网 ↗", destination: URL(string: "https://translate.google.com/")!)
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.accent)
                    }
                } else if model.settings.preTranslateProvider == .indexTranslate {
                    SettingsRow(title: "服务商网页") {
                        Link("B 站 Index Translate 官网 ↗", destination: URL(string: "https://index-translate.bilibili.com/")!)
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.accent)
                    }
                }
                SettingsRow(title: "预翻译测试") {
                    VStack(alignment: .leading, spacing: 8) {
                        Button(model.checkingPreTranslateAPI ? "正在测试…" : "测试预翻译连接") { model.testPreTranslateAPI() }
                            .disabled(model.checkingPreTranslateAPI)
                        if !model.settings.liveTranslateEnabled && !model.preTranslateAPIResult.isEmpty {
                            Text(model.preTranslateAPIResult).font(.system(size: 11)).foregroundStyle(Palette.accent).textSelection(.enabled)
                        }
                    }
                }
            }
            if model.settings.provider == .custom || model.settings.provider == .indexTranslate {
                separator
                SettingsRow(title: "上文参考", detail: "仅输出当前段译文") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("参考同一会议的前文", isOn: $model.settings.useTranslationContext).toggleStyle(.switch)
                        if model.settings.useTranslationContext {
                            Stepper("参考前 \(model.settings.translationContextCount) 段", value: $model.settings.translationContextCount, in: 1...6).frame(maxWidth: 235)
                        }
                        hint("将前文的原文与已有译文一并发送给翻译服务，帮助理解指代和术语。")
                    }
                }
            }
            if !model.settings.liveTranslateEnabled && !model.apiResult.isEmpty {
                Text(model.apiResult).font(.system(size: 12)).foregroundStyle(Palette.accent).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var providerFields: some View {
        switch model.settings.provider {
        case .googleFree:
            SettingsRow(title: "免 Key 试用") {
                VStack(alignment: .leading, spacing: 7) {
                    hint("无需密钥，适合体验；长时间会议推荐官方接口或自定义模型。")
                    Link("打开 Google 翻译官网 ↗", destination: URL(string: "https://translate.google.com/")!)
                        .font(.system(size: 11)).foregroundStyle(Palette.accent)
                }
            }
        case .googleCloud:
            SettingsRow(title: "API Key") { RevealableKeyField(placeholder: "Google Cloud API Key", text: $model.googleKey) }
            SettingsRow(title: "计费说明") {
                VStack(alignment: .leading, spacing: 7) {
                    hint("需自行开通 Cloud Translation；免费额度与实际费用以 Google 控制台为准。")
                    Link("前往 Google Cloud Translation 官网 ↗", destination: URL(string: "https://cloud.google.com/translate")!)
                        .font(.system(size: 11)).foregroundStyle(Palette.accent)
                }
            }
        case .indexTranslate:
            SettingsRow(title: "Index 翻译") {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Index-Translate-35B-A3B").font(.system(size: 13, weight: .medium))
                    hint("B 站提供的免费翻译接口，无需 API Key。")
                    Link("前往 Index Translate 官网 ↗", destination: URL(string: "https://index-translate.bilibili.com/")!)
                        .font(.system(size: 11)).foregroundStyle(Palette.accent)
                }
            }
        case .custom:
            SettingsRow(title: "选型建议", detail: "成本与效果的平衡") {
                hint("建议使用 HY-MT 系列的模型，在成本和效果之间寻求平衡。")
            }
            SettingsRow(title: "API 地址") { TextField("https://你的服务商/v1", text: $model.settings.baseURL).textFieldStyle(.roundedBorder) }
            SettingsRow(title: "模型名称") { TextField("服务商提供的模型名称", text: $model.settings.model).textFieldStyle(.roundedBorder) }
            SettingsRow(title: "API Key") { RevealableKeyField(placeholder: "输入密钥；本机服务可留空", text: $model.customKey) }
            SettingsRow(title: "接口格式") { hint("支持 Chat Completions 格式，自动补上 /chat/completions，也可以填写完整地址。此处模型只用于文字翻译。") }
        }
    }

    private var terminologyPanel: some View {
        SettingsPanel(title: "术语与语境") {
            SettingsRow(title: "常用领域", detail: "开始收音时默认勾选") {
                MeetingDomainGrid(domains: model.terminologyDomainIDs, selection: Binding(get: { model.settings.terminologyDomains }, set: model.rememberMeetingDomains))
                    .disabled(model.languageSelectionLocked)
            }
            separator
            SettingsRow(title: "专业术语") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用本地术语检索", isOn: $model.settings.useTerminology).toggleStyle(.switch)
                }
            }
            SettingsRow(title: "会议语境") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("参考最近 60 秒的术语语境", isOn: $model.settings.useTerminologyMemory).toggleStyle(.switch).disabled(!model.settings.useTerminology)
                }
            }
            separator
            SettingsRow(title: "本地词库", detail: "用户自定义优先") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent)
                        Text(model.terminologyLoading ? "正在加载…" : "当前可用 \(model.terminologyCount.formatted()) 条").font(.system(size: 12, weight: .medium))
                    }
                    hint(model.terminologySourceInfo)
                    HStack(spacing: 10) {
                        Button("导入词库…") { model.importTerminology() }
                        Button("导出词库…") { model.exportTerminology() }
                        Button { model.reloadTerminology() } label: { Label("重新加载", systemImage: "arrow.clockwise") }
                    }.disabled(model.terminologyLoading)
                    if !model.terminologyInfo.isEmpty { hint(model.terminologyInfo) }
                }
            }
            separator
            SettingsRow(title: "使用范围") {
                hint("专业词库适用于 Index 和自定义翻译接口。")
            }
        }.controlSize(.large)
    }

    private var displayPanel: some View {
        SettingsPanel(title: "字幕显示") {
            SettingsRow(title: "字幕字号") {
                HStack(spacing: 14) {
                    Text("小").font(.system(size: 11)).foregroundStyle(Palette.muted)
                    Slider(value: $model.settings.fontSize, in: 18...34, step: 1)
                    Text("\(Int(model.settings.fontSize))").monospacedDigit().frame(width: 28)
                }.frame(maxWidth: 420)
            }
            SettingsRow(title: "双语显示") {
                Toggle("同时显示原文", isOn: $model.settings.showOriginal).toggleStyle(.switch)
            }
            SettingsRow(title: "季节氛围") {
                Picker("季节氛围", selection: Binding(get: { model.settings.seasonalEffect }, set: {
                    model.settings.seasonalEffect = $0
                    model.settings.save()
                })) {
                    ForEach(SeasonalEffectMode.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize()
            }
            SettingsRow(title: "收音快捷键", detail: "全局静默开关") {
                ShortcutRecorderControl(current: model.settings.toggleRecordingShortcut) { spec in
                    model.updateToggleRecordingShortcut(spec)
                }
            }
            separator
            VStack(alignment: .leading, spacing: 10) {
                Text("字幕预览").font(.system(size: 11)).foregroundStyle(Palette.muted)
                if model.settings.showOriginal { Text("Let’s understand every conversation.").font(.system(size: 13)).foregroundStyle(Palette.muted) }
                Text("让每一句，都听得懂。").font(.system(size: model.settings.fontSize, weight: .medium))
            }.padding(.vertical, 8)
        }
    }
}

struct PhoneSettingsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                SoftCard(padding: 28) {
                    HStack(alignment: .top, spacing: 28) {
                        VStack(alignment: .leading, spacing: 18) {
                            Label("Wi-Fi 随身字幕", systemImage: "wifi").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.accent)
                            Text("把字幕，放到手机上").font(.system(size: 24, weight: .semibold))
                            Text("手机和电脑连接同一个 Wi-Fi，任选一种方式开始阅读。")
                                .font(.system(size: 13)).foregroundStyle(Palette.muted).lineSpacing(5)
                            VStack(alignment: .leading, spacing: 15) {
                                connectionOption(icon: "safari", title: "浏览器直接看", detail: "无需下载 App，用手机相机扫码，在浏览器打开即可。")
                                Divider().overlay(Palette.line)
                                connectionOption(icon: "apps.iphone", title: "安卓 App 里看", detail: "在「听桥字幕」中扫码，或粘贴电脑上的配对链接。")
                            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 13))
                            HStack(spacing: 12) {
                                HStack(spacing: 6) {
                                    Circle().fill(model.phoneEnabled ? Palette.mint : Palette.muted).frame(width: 6, height: 6)
                                    Text(model.phoneEnabled ? "Wi-Fi 字幕已开启" : "Wi-Fi 字幕未开启").font(.system(size: 11)).foregroundStyle(Palette.muted)
                                }
                                Spacer(minLength: 4)
                                Button(model.phoneEnabled ? "关闭 Wi-Fi 字幕" : "开启 Wi-Fi 字幕") { model.togglePhone() }
                                    .buttonStyle(.borderedProminent).tint(Palette.accent)
                            }
                            if model.phoneEnabled {
                                Button { model.copyPhoneURL() } label: { Label("复制配对链接", systemImage: "link") }
                                    .disabled(model.phoneURL.isEmpty).buttonStyle(.plain).foregroundStyle(Palette.accent)
                                Text(model.phoneURL.isEmpty ? "正在启动…" : model.phoneURL)
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(spacing: 13) {
                            if let image = qrImage(model.phoneURL), !model.phoneURL.isEmpty { Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(width: 175, height: 175) }
                            else { Image(systemName: "qrcode").font(.system(size: 110, weight: .ultraLight)).foregroundStyle(Palette.line).frame(width: 175, height: 175) }
                            Text(model.phoneEnabled ? "扫码后用浏览器打开" : "开启后生成二维码")
                                .font(.system(size: 11)).foregroundStyle(Palette.muted)
                            Text("浏览器 · 安卓 App")
                                .font(.system(size: 10)).foregroundStyle(Palette.accent)
                        }.padding(20).background(Palette.canvas, in: RoundedRectangle(cornerRadius: 17))
                    }
                }
                SoftCard(padding: 28) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label("蓝牙字幕", systemImage: "antenna.radiowaves.left.and.right").font(.system(size: 20, weight: .semibold))
                            Spacer()
                            Button(model.bluetoothEnabled ? "关闭蓝牙字幕" : "开启蓝牙字幕") { model.toggleBluetooth() }.buttonStyle(.borderedProminent).tint(Palette.accent)
                        }
                        Text("在安卓 App 中选择「蓝牙连接」，首次输入配对码；之后可在已配对设备中直接连接，无需 Wi-Fi。").font(.system(size: 13)).foregroundStyle(Palette.muted).lineSpacing(5)
                        if model.bluetoothEnabled {
                            HStack(spacing: 20) {
                                Text(model.bluetoothCode).font(.system(size: 32, weight: .semibold, design: .monospaced)).tracking(7).textSelection(.enabled)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(model.bluetoothStatus).font(.system(size: 12))
                                    Text("已连接 \(model.bluetoothConnections) 台手机").font(.system(size: 11)).foregroundStyle(Palette.muted)
                                }
                            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Palette.canvas, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                if !model.pairedPhones.isEmpty {
                    SoftCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("已记住的手机").font(.system(size: 14, weight: .semibold))
                            ForEach(model.pairedPhones) { peer in
                                HStack { Text(peer.name); Spacer(); Button("取消配对") { model.forgetPhone(peer.id) } }
                            }
                        }
                    }
                }
                SoftCard {
                    VStack(alignment: .leading, spacing: 17) {
                        Label("安卓 App 也可以粘贴配对链接连接", systemImage: "apps.iphone").font(.system(size: 13, weight: .medium))
                        Text("连接遇到问题时，可尝试手机热点或蓝牙；系统询问本地网络访问时，请允许连接。").font(.system(size: 12)).foregroundStyle(Palette.muted).lineSpacing(6)
                        Text("请在可信 Wi-Fi 下使用，配对链接仅分享给自己的设备。").font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(5)
                    }
                }
                if !model.notice.isEmpty { NoticeBar(text: model.notice) { model.notice = "" } }
            }.padding(28).frame(maxWidth: 950)
        }
    }
    private func connectionOption(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(Palette.accent).frame(width: 23)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(Palette.muted)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func qrImage(_ value: String) -> NSImage? {
        guard !value.isEmpty else { return nil }
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(value.utf8)
        guard let output = generator.outputImage?.transformed(by: CGAffineTransform(scaleX: 7, y: 7)), let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}

private final class HistoryViewState: ObservableObject {
    @Published var expandedSessionID: UUID? = nil
    @Published var visibleLimit = 100
    @Published var pendingDelete: MeetingSessionSummary? = nil

    func toggle(_ id: UUID) {
        if expandedSessionID == id {
            expandedSessionID = nil
        } else {
            expandedSessionID = id
            visibleLimit = 100
        }
    }
}

struct HistoryView: View {
    @ObservedObject var model: AppModel
    @StateObject private var state = HistoryViewState()
    @Environment(\.workspaceLayout) private var layout

    var body: some View {
        let sessions = model.meetingSessions
        let totalSegments = sessions.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text("共 \(sessions.count) 场会议")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("·").foregroundStyle(Palette.muted)
                    Text("\(totalSegments) 段对话")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    if model.pendingCount > 0 {
                        Text("\(model.pendingCount) 段待处理")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(.orange)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.orange.opacity(0.10), in: Capsule())
                    }
                }
                Spacer()
                if model.pendingCount > 0 {
                    Button("重试待处理") { model.retryPending() }.font(.system(size: 11))
                }
                RecordActions(model: model, historyMode: true)
                Button { model.openDataFolder() } label: { Image(systemName: "folder") }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted).help("打开本机数据文件夹")
            }
            if !model.notice.isEmpty { NoticeBar(text: model.notice) { model.notice = "" } }
            if sessions.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "text.book.closed").font(.system(size: 32, weight: .light))
                        .foregroundStyle(Palette.accent.opacity(0.65))
                    Text("还没有会议记录").font(.system(size: 15, weight: .medium))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(sessions) { session in
                            sessionCard(session)
                        }
                    }.padding(.bottom, 8)
                }
            }
        }.padding(layout.padding + 6)
            .alert("永久删除这场会议记录？", isPresented: Binding(
                get: { state.pendingDelete != nil },
                set: { if !$0 { state.pendingDelete = nil } }
            ), presenting: state.pendingDelete) { target in
                Button("取消", role: .cancel) { state.pendingDelete = nil }
                Button("永久删除（\(target.count) 段）", role: .destructive) {
                    if state.expandedSessionID == target.id { state.expandedSessionID = nil }
                    model.removeSession(target.id)
                    state.pendingDelete = nil
                }
            } message: { target in
                Text("将永久删除 \(MeetingSessionSummary.formatRange(start: target.startedAt, end: target.endedAt, ongoing: target.isOngoing)) 的全部 \(target.count) 段记录及对应音频，删除后无法撤销。")
            }
    }

    private func sessionCard(_ session: MeetingSessionSummary) -> some View {
        let isExpanded = state.expandedSessionID == session.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { state.toggle(session.id) } label: {
                    sessionHeading(session, isExpanded: isExpanded)
                }.buttonStyle(InteractiveButtonStyle())
                    .accessibilityHint(isExpanded ? "收起会议明细" : "展开会议明细")

                Button { model.exportSession(session.id) } label: {
                    Label("导出", systemImage: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 9).frame(height: 28)
                        .background(Palette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(InteractiveButtonStyle(cornerRadius: 9)).help("导出 TXT")
                Button { state.pendingDelete = session } label: {
                    Image(systemName: "trash").font(.system(size: 12))
                        .foregroundStyle(Palette.muted).frame(width: 28, height: 28)
                }.buttonStyle(InteractiveButtonStyle(cornerRadius: 9))
                    .help("删除本场记录").accessibilityLabel("删除本场记录")
            }.padding(10)

            if isExpanded {
                expandedSessionContent(session.id).transition(.opacity)
            }
        }
        .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(isExpanded ? Palette.accent.opacity(0.23) : Palette.line, lineWidth: 0.75).allowsHitTesting(false))
        .shadow(color: Palette.ink.opacity(0.04), radius: 13, y: 4)
        .animation(.easeOut(duration: 0.18), value: isExpanded)
    }

    private func sessionHeading(_ session: MeetingSessionSummary, isExpanded: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.muted)
                .rotationEffect(.degrees(isExpanded ? 90 : 0)).frame(width: 17)
            Image(systemName: session.isOngoing ? "waveform" : "clock")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(session.isOngoing ? Palette.mint : Palette.accent)
                .frame(width: 32, height: 32)
                .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(MeetingSessionSummary.formatRange(start: session.startedAt, end: session.endedAt, ongoing: session.isOngoing))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1).layoutPriority(1)
                    Label(MeetingSessionSummary.formatDuration(session.duration), systemImage: "timer")
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit().foregroundStyle(Palette.muted).fixedSize()
                    Text("\(session.count) 段")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Palette.canvas, in: Capsule()).fixedSize()
                    if session.pendingCount > 0 {
                        Text("\(session.pendingCount) 待处理")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color.orange.opacity(0.10), in: Capsule()).fixedSize()
                    }
                }
                if !session.preview.isEmpty {
                    Text(session.preview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 4)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
    }

    @ViewBuilder
    private func expandedSessionContent(_ sessionID: UUID) -> some View {
        let allJobs = model.jobsForSession(sessionID)
        let shownJobs = Array(allJobs.prefix(state.visibleLimit))
        let remaining = allJobs.count - shownJobs.count
        VStack(alignment: .leading, spacing: 10) {
            ForEach(shownJobs) { job in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(job.created.formatted(date: .omitted, time: .standard))
                            .font(.system(size: 10)).monospacedDigit().foregroundStyle(Palette.muted)
                        Spacer()
                        if job.stage != .done {
                            Text(job.stage == .blocked ? "需检查设置" : job.stage == .recognize ? "待识别" : "待翻译")
                                .font(.system(size: 10)).foregroundStyle(.orange)
                        }
                    }
                    if !job.original.isEmpty {
                        Text(job.original).font(.system(size: 12)).foregroundStyle(Palette.muted).textSelection(.enabled)
                    }
                    if !job.translated.isEmpty {
                        Text(job.translated).font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.ink).textSelection(.enabled)
                    }
                    if !job.error.isEmpty {
                        Text(job.error).font(.system(size: 11)).foregroundStyle(.orange).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 13).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                .contextMenu {
                    Button("永久删除这条记录") { model.permanentlyDeleteRecords([job.id]) }
                }
            }
            if remaining > 0 {
                Button("加载更多（\(remaining) 段）") {
                    state.visibleLimit += 100
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.accent)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }
}
