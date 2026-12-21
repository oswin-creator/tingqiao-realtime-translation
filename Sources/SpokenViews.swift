import SwiftUI
import AppKit
import Combine

struct SpokenMeetingToggle: View {
    @ObservedObject var playback: SpokenPlayback
    let change: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { playback.enabled }, set: change)) {
            Label("耳机播报", systemImage: "headphones")
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .font(.system(size: 11))
        .foregroundStyle(playback.enabled ? Palette.accent : Palette.muted)
        .fixedSize()
        .animation(.easeOut(duration: 0.18), value: playback.enabled)
    }
}

struct SpokenMeetingStatus: View {
    @ObservedObject var playback: SpokenPlayback
    var available = true
    let openSettings: () -> Void

    var body: some View {
        if available && playback.enabled {
            HStack(spacing: 9) {
                Label(playback.status, systemImage: "headphones").lineLimit(1)
                Spacer(minLength: 4)
                SpokenVolumeControl(playback: playback)
                if playback.lag >= 4 {
                    Text("落后约 \(playback.lag) 秒").monospacedDigit().lineLimit(1)
                }
                if playback.canSkip && playback.lag >= 4 {
                    Button("跳到最新") { playback.jumpToLatest() }.foregroundStyle(Palette.accent)
                }
                if playback.canRetry {
                    Button("重试") { playback.retry() }.foregroundStyle(Palette.accent)
                }
                Button("播报设置", action: openSettings).foregroundStyle(Palette.accent)
            }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.muted)
        }
    }
}

struct SpokenVolumeControl: View {
    @ObservedObject var playback: SpokenPlayback

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: playback.settings.volume == 0 ? "speaker.slash" : "speaker.wave.2")
                .foregroundStyle(Palette.accent).frame(width: 15)
            Slider(value: Binding(get: { playback.settings.volume }, set: {
                var settings = playback.settings
                settings.volume = $0
                playback.update(settings)
            }), in: 0...1).frame(width: 68).controlSize(.mini).tint(Palette.accent)
                .accessibilityLabel("播报音量")
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Palette.accent.opacity(0.06), in: Capsule())
        .help("播报音量 \(Int(playback.settings.volume * 100))%")
    }
}

private final class SpokenSettingsForm: ObservableObject {
    @Published var removing: SpokenEngine?
    @Published var usesCustomRegion = false
}

struct SpokenSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var playback: SpokenPlayback
    @ObservedObject var downloads: SpokenModelDownloads
    @StateObject private var form = SpokenSettingsForm()
    private var selected: SpokenEngine { playback.settings.engine }
    private var language: MeetingLanguage { model.settings.targetLanguage }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                if selected.isCloud && !model.notice.isEmpty {
                    NoticeBar(text: model.notice) { model.notice = "" }
                }
                GuideButton(model: model, topic: .speech)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                SettingsPanel {
                    Picker("播报方式", selection: playbackMode) {
                        Text("本地离线播报").tag(false)
                        Text("云端在线播报").tag(true)
                    }
                    .pickerStyle(.segmented).controlSize(.large).labelsHidden().fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(model.languageSelectionLocked)
                    .animation(.easeOut(duration: 0.18), value: selected.isCloud)

                    if model.settings.liveTranslationProvider == .aliyun {
                        Label("当前会议由阿里云 Qwen3.8 LiveTranslate 云端播报", systemImage: "info.circle")
                            .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    }
                    if selected.isCloud { azureFields }
                    else { localFields }
                }
                outputPanel
            }
            .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 24)
        }
        .tint(Palette.accent)
        .onAppear { playback.refreshOutputs() }
        .alert("移除本地模型？", isPresented: Binding(
            get: { form.removing != nil }, set: { if !$0 { form.removing = nil } }), presenting: form.removing) { engine in
            Button("取消", role: .cancel) { form.removing = nil }
            Button("移除模型", role: .destructive) { downloads.remove(engine); form.removing = nil }
        } message: { engine in
            Text(engine.title)
        }
    }

    private var playbackMode: Binding<Bool> {
        Binding(get: { selected.isCloud }, set: { cloud in
            guard !model.languageSelectionLocked, cloud != selected.isCloud else { return }
            var settings = playback.settings
            settings.selectCloudMode(cloud)
            playback.update(settings)
        })
    }

    @ViewBuilder private var localFields: some View {
        SettingsRow(title: "播报引擎") {
            Picker("播报引擎", selection: setting(\.engine)) {
                ForEach(SpokenEngine.localCases) { engine in Text(engine.title).tag(engine) }
            }.labelsHidden().fixedSize().disabled(model.languageSelectionLocked)
        }
        if selected.isSystem {
            SettingsRow(title: "系统声音") {
                Button("打开系统语音设置 ↗") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension")!)
                }
            }
        } else {
            SettingsRow(title: "本地模型") {
                modelDownload(selected)
            }
        }
        SettingsRow(title: "播报音色") {
            let engine = selected
            let voices = engine.voices(for: language)
            let choices = Binding(get: {
                voices.first { $0.id == playback.settings.voices[engine] }?.id ?? ""
            }, set: { choice in
                var settings = playback.settings
                settings.voices[engine] = choice.isEmpty ? nil : choice
                playback.update(settings)
            })
            Picker("播报音色", selection: choices) {
                Text("随译文语言").tag("")
                ForEach(voices) { voice in Text(voice.title).tag(voice.id) }
            }.labelsHidden().frame(maxWidth: 280, alignment: .leading).disabled(voices.isEmpty)
        }
        if !selected.supports(language) {
            Text(selected.isSystem ? "系统缺少\(language.title)音色" : "此引擎暂不支持播报\(language.title)")
                .font(.system(size: 11)).foregroundStyle(Palette.accent)
        }
        if !downloads.message.isEmpty {
            Text(downloads.message).font(.system(size: 11)).foregroundStyle(Palette.muted)
        }
    }

    @ViewBuilder private var azureFields: some View {
        SettingsRow(title: "服务商") {
            Text(SpokenEngine.azure.title).font(.system(size: 12, weight: .medium)).padding(.top, 6)
        }
        SettingsRow(title: "服务地域") { azureRegionField }
        SettingsRow(title: "API Key") {
            HStack(spacing: 10) {
                RevealableKeyField(placeholder: "输入 Azure 语音密钥", text: $model.azureSpeechKey)
                    .frame(maxWidth: 340).disabled(model.secretsSaving)
                Button("保存密钥") { model.saveAzureSpeechKey() }
                    .buttonStyle(.borderedProminent).fixedSize()
                    .disabled(model.secretsLoading || model.secretsSaving || (!model.azureSpeechKeyLoaded && model.azureSpeechKey.isEmpty))
            }
        }
        SettingsRow(title: "播报音色") {
            let voices = SpokenEngine.azure.voices(for: language)
            let currentVoice = playback.settings.voice(for: language)
            Picker("播报音色", selection: Binding(get: { playback.settings.voice(for: language) }, set: {
                setting(\.azureVoice).wrappedValue = $0
            })) {
                if !voices.contains(where: { $0.id == currentVoice }) {
                    Text(currentVoice).tag(currentVoice)
                }
                ForEach(voices) { voice in Text(voice.title).tag(voice.id) }
            }.labelsHidden().fixedSize().disabled(model.languageSelectionLocked)
        }
        SettingsRow(title: "服务商网页") {
            VStack(alignment: .leading, spacing: 6) {
                Link("Azure 门户 ↗", destination: URL(string: "https://portal.azure.com")!)
                Link("Azure 语音定价与文档 ↗", destination: URL(string: "https://azure.microsoft.com/pricing/details/cognitive-services/speech-services/")!)
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.accent)
        }
    }

    private var azureRegionField: some View {
        let region = setting(\.azureRegion)
        let presets = SpokenSettings.azureRegions
        let isCustom = form.usesCustomRegion || !presets.contains { $0.id == region.wrappedValue }
        let choice = Binding(get: { isCustom ? "" : region.wrappedValue }, set: { value in
            form.usesCustomRegion = value.isEmpty
            if !value.isEmpty { region.wrappedValue = value }
        })
        return VStack(alignment: .leading, spacing: 8) {
            Picker("服务地域", selection: choice) {
                ForEach(presets, id: \.id) { item in
                    Text("\(item.title) · \(item.id)").tag(item.id)
                }
                Text("自定义").tag("")
            }.labelsHidden().fixedSize()
            if isCustom {
                TextField("输入 Azure 地域代码", text: region)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 280)
            }
        }
        .disabled(model.languageSelectionLocked)
    }

    private var outputPanel: some View {
        SettingsPanel(title: "播放设置") {
            SettingsRow(title: "播报耳机") {
                HStack {
                    Picker("播报耳机", selection: setting(\.outputUID)) {
                        Text("当前系统耳机").tag("")
                        if !playback.settings.outputUID.isEmpty && !playback.outputs.contains(where: { $0.uid == playback.settings.outputUID }) {
                            Text("已选耳机未连接").tag(playback.settings.outputUID)
                        }
                        ForEach(playback.outputs) { output in Text(output.name).tag(output.uid) }
                    }.labelsHidden().frame(maxWidth: 300)
                    Button { playback.refreshOutputs() } label: { Image(systemName: "arrow.clockwise") }
                        .help("刷新耳机列表")
                }
            }
            SettingsRow(title: "播放语速") {
                HStack {
                    Slider(value: setting(\.rate), in: 0.75...1.35, step: 0.05).frame(maxWidth: 245)
                        .accessibilityLabel("播放语速")
                    Text(String(format: "%.2f×", playback.settings.rate)).monospacedDigit().frame(width: 52)
                }
            }
            SettingsRow(title: "自动追赶语速") {
                Toggle("自动追赶语速", isOn: setting(\.automaticRate)).toggleStyle(.switch).labelsHidden()
            }
            SettingsRow(title: "播报音量") {
                HStack {
                    Slider(value: setting(\.volume), in: 0...1, step: 0.01).frame(maxWidth: 245)
                        .accessibilityLabel("播报音量")
                    Text(playback.settings.volume, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().frame(width: 52)
                }
            }
            HStack(spacing: 12) {
                Button(playback.previewing ? "停止试听" : "用耳机试听") { playback.preview(language: language) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!playback.previewing && !canPreview)
                if !playback.status.isEmpty {
                    Text(playback.status).font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private var canPreview: Bool {
        guard !model.isRunning, !model.isStarting, !model.isStopping,
              selected.supportedSystem, selected.supports(language) else { return false }
        return selected.isCloud || selected.isSystem || downloads.installed.contains(selected)
    }

    private func modelDownload(_ engine: SpokenEngine) -> some View {
        let installed = downloads.installed.contains(engine)
        let busy = downloads.downloading == engine
        let partial = !installed && downloads.hasModelFiles(engine)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Label(engine.title, systemImage: installed ? "checkmark.circle.fill" : "shippingbox")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                if busy {
                    Button("取消下载") { downloads.cancel() }
                } else {
                    if !installed && engine.supportedSystem {
                        Button(partial ? "补全" : "下载") { downloads.install(engine) }
                            .buttonStyle(.borderedProminent).disabled(downloads.downloading != nil)
                    }
                    if installed || partial {
                        Button("移除", role: .destructive) { form.removing = engine }
                            .disabled(playback.enabled || playback.previewing)
                    }
                }
            }
            if busy, let progress = downloads.progress {
                ProgressView(value: progress) {
                    Text(progress < 1 ? "正在下载 · \(Int(progress * 100))%" : "正在安装…")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            } else {
                HStack(spacing: 10) {
                    if !engine.supportedSystem {
                        Text("需要 \(engine.minimumSystem) 或更新版本")
                    } else {
                        Text(installed ? "已安装" : partial ? "待补全" : engine.downloadSize)
                    }
                    Link("模型来源 ↗", destination: engine.source).foregroundStyle(Palette.accent)
                }.font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .controlSize(.small)
        .padding(14)
        .background(Palette.canvas.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false))
    }

    private func setting<T>(_ key: WritableKeyPath<SpokenSettings, T>) -> Binding<T> {
        Binding(get: { playback.settings[keyPath: key] }, set: {
            var settings = playback.settings
            settings[keyPath: key] = $0
            playback.update(settings)
        })
    }
}
