import Foundation
import AppKit
import NaturalLanguage
import Speech
import SwiftUI

final class AudioLevelPresentation: ObservableObject {
    @Published var value = 0.0
}

@MainActor
final class AppModel: ObservableObject {
    @Published var settings = AppSettings.load() {
        didSet {
            if oldValue.liveTranslationProvider != settings.liveTranslationProvider && settings.liveTranslationProvider != .aliyun {
                stopVisionAssist()
            }
        }
    }
    @Published var visionStatusHint = ""
    private let screenVisionMonitor = ScreenVisionMonitor()
    private var globalHotKey: GlobalHotKeyManager?
    @Published var jobs: [AudioJob] = []
    @Published var isRunning = false
    @Published var isStarting = false
    @Published var isStopping = false
    @Published var isReconnecting = false
    let appUpdates = AppUpdateController()
    let audioLevel = AudioLevelPresentation()
    let spoken: SpokenPlayback
    private var spokenOrder: [UUID] = []
    private var liveSpokenPrefixes: [UUID: String] = [:]
    private var liveSpokenCompleted: Set<UUID> = []
    private static let audioMemoryLimit = 64 * 1024 * 1024
    private static let refinableAudioLimit = 16 * 1024 * 1024
    private static let maxRefinableAudioBytes = 16_000 * 2 * 22
    private static let provisionalTimeout: TimeInterval = 12
    private var pendingAudio: [UUID: Data] = [:]
    private var pendingAudioBytes = 0
    private var refinableAudio: [UUID: Data] = [:]
    private var refinableAudioBytes = 0
    private var refiningTasks: [UUID: Task<Void, Never>] = [:]
    var level: Double {
        get { audioLevel.value }
        set { audioLevel.value = newValue }
    }
    @Published var notice = ""
    @Published var devices: [InputDevice] = []
    @Published var applications: [MeetingApplication] = []
    @Published var phoneEnabled = false
    @Published var phoneURL = ""
    @Published var bluetoothEnabled = false
    @Published var bluetoothStatus = "蓝牙字幕未开启"
    @Published var bluetoothCode = ""
    @Published var bluetoothConnections = 0
    @Published var pairedPhones: [BluetoothPeer] = []
    @Published var floatingVisible = false
    @Published var startedAt: Date?
    @Published var showingStartSessionPrompt = false
    @Published var selectedDurationMinutes = 0
    @Published private(set) var sessionTimerEndAt: Date?
    @Published private(set) var sessionRemainingSeconds: Int?
    @Published private(set) var highlightLiveTranslateVoice = false
    @Published private(set) var liveTranslateVoiceFocusRequest: UUID?
    @Published var guideTopic: GuideTopic = .aliyun
    @Published var checkingAPI = false
    @Published var apiResult = ""
    @Published var checkingPreTranslateAPI = false
    @Published var preTranslateAPIResult = ""
    @Published var customKey = ""
    @Published var preTranslateCustomKey = ""
    @Published var googleKey = ""
    @Published var aliyunBeijingKey = ""
    @Published var aliyunSingaporeKey = ""
    @Published var sonioxKey = ""
    @Published var azureSpeechKey = ""
    @Published var azureSpeechKeyLoaded = false
    @Published var section = "会议翻译"
    @Published private(set) var walkthroughStep: WalkthroughStep?
    @Published var stylePreview = CommandLine.arguments.contains("--ui-preview")
    @Published var recognitionInfo = ""
    @Published var vadStatus = "Silero VAD · 开始收音时检查"
    @Published var terminologyCount = 0
    @Published var terminologyInfo = ""
    @Published var terminologySourceInfo = ""
    @Published var terminologyLoading = false
    @Published var installingAppleLanguage = false
    @Published var whisperInstalled = WhisperEngine.installed
    @Published var downloadingWhisper = false
    @Published var installedLocalModels = Set(LocalModel.all.filter { LocalModelFiles.installed($0) }.map(\.engine))
    @Published var downloadingModel: RecognitionEngine?
    @Published var modelDownloadedBytes: Int64 = 0
    @Published var modelDownloadProgress: Double?
    @Published var modelDownloadCanCancel = false
    @Published var modelInstallPrompt: LocalModel?
    @Published var modelRemovalPrompt: LocalModel?
    var modelDownloadSession: URLSession?
    @Published var draftText = ""
    @Published var terminologyDomainIDs = MeetingDomain.allCases.map(\.rawValue)
    @Published var terminologySetupRequested = false
    @Published var choosingMeetingDomains = false
    @Published var meetingDomainSelection: [String] = []
    @Published var assistantSettings = AssistantSettings.load() { didSet { publishPhone() } }
    let assistantPresentation = AssistantPresentation()
    var assistantReply: AssistantReply? {
        get { assistantPresentation.reply }
        set { if assistantPresentation.reply != newValue { assistantPresentation.reply = newValue } }
    }
    @Published private(set) var assistantBusy = false
    private var assistantTask: Task<Void, Never>?
    private var draftCaption: Caption?
    private var draftStability = DraftStability()
    private var draftWindowID: UUID?
    private var previewTask: Task<Void, Never>?
    private var previewActive = false
    private var previewCooldown = Date.distantPast
    private var finalizedWindows = Set<UUID>()
    @Published var isRecoveringPipeline = false
    @Published private(set) var pipelineRecoveryCount = 0
    private var pipelineGeneration = 0
    private var pipelineRecovery: Task<Void, Never>?
    @Published var secretsLoading = false
    @Published private(set) var secretsSaving = false
    @Published var keychainNeedsAccess = false
    private var customKeyLoaded = false
    private var preTranslateCustomKeyLoaded = false
    private var googleKeyLoaded = false
    private var aliyunBeijingKeyLoaded = false
    private var aliyunSingaporeKeyLoaded = false
    private var sonioxKeyLoaded = false
    @Published var isClearing = false
    @Published var floatingFollowsLatest = true
    @Published var mainFollowsLatest = true
    static let captionPageSize = 200
    @Published var mainCaptionLimit = captionPageSize
    @Published var floatingCaptionLimit = captionPageSize
    @Published var mainDisplayClearedAt: Date? = {
        let ts = UserDefaults.standard.double(forKey: "mainDisplayClearedAt")
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }()
    @Published var canUndoClearMainDisplay = false
    private var previousMainDisplayClearedAt: Date? = nil
    private var pendingLiveDraft: (id: UUID, date: Date, original: String, translated: String, epoch: UUID)?
    private var liveDraftFlushTask: Task<Void, Never>?
    private var lastLiveDraftPublishedAt: TimeInterval = 0
    private var draftPreTranslateTask: Task<Void, Never>?
    private var lastDraftPreTranslatedText = ""
    private var preTranslateCooldownUntil = Date.distantPast

    private var store: SessionStore?
    private var diagnostics: Diagnostics?
    private let speech = SpeechRecognition()
    private var capture: AudioCapture?
    private var liveTranslateClient: (any LiveTranslationStreaming)?
    private var liveTranslationStartupFailure: String?
    private var cloudASRClient: CloudASRClient?
    private var pcmStreamContinuation: AsyncStream<Data>.Continuation?
    private var pcmSenderTask: Task<Void, Never>?
    private var cloudASRDraftID = UUID()
    var webSocketDialer: any WebSocketDialing = URLSessionWebSocketDialer()
    private let server = PhoneServer()
    private let bluetooth = BluetoothCaptionServer()
    private var recognitionActive = false
    private var translationsActive = Set<UUID>()
    private var recognitionTask: Task<Void, Never>?
    private var recognitionJobID: UUID?
    private var translationTasks: [UUID: Task<Void, Never>] = [:]
    private var timer: Timer?
    private var captureRetry: Task<Void, Never>?
    private var captureSettings: AppSettings?
    private var terminologyService: TerminologyService?
    private var sessionID = UUID()
    private var sessionMetas: [UUID: MeetingSessionMeta] = [:]
    private var sleepActivity: NSObjectProtocol?
    private var storageHealthy = true
    private var speechAuthorized = false
    private var floating: NSPanel?
    private var guidePanel: NSPanel?
    private var voiceHighlightTask: Task<Void, Never>?
    private var terminating = false
    private var lastAudioAt = Date()
    private var lastDiskCheck = Date.distantPast
    private var lastRecognitionAt = Date.distantFuture
    private var sleepObservers: [NSObjectProtocol] = []
    private var captureEpoch = UUID()
    private var backgroundWorkEnabled = true
    private var floatingDelegate: FloatingWindowDelegate?

    var visibleJobs: [AudioJob] { jobs.filter { $0.deletedAt == nil } }
    var deletedCount: Int { jobs.filter { $0.deletedAt != nil }.count }
    var canUndoClear: Bool { deletedCount > 0 }
    var pendingCount: Int { jobs.filter { $0.deletedAt == nil && $0.stage != .done }.count }
    var blockedCount: Int { jobs.filter { $0.deletedAt == nil && $0.stage == .blocked }.count }
    var currentCaptureEpoch: UUID { captureEpoch }
    var currentPipelineGeneration: Int { pipelineGeneration }
    var languageSelectionLocked: Bool { isRunning || isStarting || isStopping || installingAppleLanguage || downloadingWhisper }
    var modelManagementLocked: Bool { languageSelectionLocked || recognitionActive || previewActive || choosingMeetingDomains || showingStartSessionPrompt || isRecoveringPipeline }

    func offerWalkthrough() {
        guard backgroundWorkEnabled, walkthroughStep == nil, !isRunning, !isStarting,
              !CommandLine.arguments.contains("--ui-preview"),
              !CommandLine.arguments.contains("--connection-check"),
              !UserDefaults.standard.bool(forKey: "walkthrough.completed.v1") else { return }
        beginWalkthrough()
    }

    func beginWalkthrough() {
        walkthroughStep = .meeting
        section = WalkthroughStep.meeting.section
    }

    func moveWalkthrough(_ offset: Int) {
        guard let current = walkthroughStep else { return }
        let next = current.rawValue + offset
        if next >= WalkthroughStep.allCases.count {
            finishWalkthrough()
        } else if let step = WalkthroughStep(rawValue: next) {
            walkthroughStep = step
            section = step.section
        }
    }

    func finishWalkthrough() {
        walkthroughStep = nil
        UserDefaults.standard.set(true, forKey: "walkthrough.completed.v1")
    }
    private func captionFromJob(_ job: AudioJob) -> Caption? {
        guard job.deletedAt == nil else { return nil }
        if !job.original.isEmpty {
            return Caption(isProvisional: job.isProvisional, id: job.id, date: job.created, original: job.original, translated: job.translated)
        }
        guard job.stage == .recognize || job.stage == .blocked else { return nil }
        let preview = job.previewText ?? ""
        let cleanPreview = RepeatedText.containsRun(preview) ? "" : preview
        let status: String? = job.stage == .blocked ? "这一段识别失败 · 音频已保留"
            : job.recognitionFailures > 0 ? (job.recognitionSuspected == true ? "正在复核识别…" : "正在重新识别…") : nil
        guard !cleanPreview.isEmpty || status != nil else { return nil }
        return Caption(isDraft: true, id: job.id, date: job.created, original: cleanPreview, translated: "", recognitionStatus: status)
    }
    private func isVisibleOnMainDisplay(_ job: AudioJob) -> Bool {
        guard job.deletedAt == nil else { return false }
        if let cutoff = mainDisplayClearedAt, job.created <= cutoff { return false }
        return true
    }
    var hasVisibleJobs: Bool {
        jobs.contains { $0.deletedAt == nil }
    }
    var hasAnyMainCaptions: Bool {
        if draftCaption != nil { return true }
        return jobs.reversed().contains { isVisibleOnMainDisplay($0) && captionFromJob($0) != nil }
    }
    var hasAnyCaptions: Bool {
        if draftCaption != nil { return true }
        return jobs.reversed().contains { captionFromJob($0) != nil }
    }
    var allCaptions: [Caption] {
        var result = jobs.compactMap(captionFromJob)
        if let draftCaption, !result.contains(where: { $0.id == draftCaption.id }) { result.append(draftCaption) }
        return result
    }
    private func recentCaptions(limit: Int, respectMainCutoff: Bool = true) -> (items: [Caption], hasMore: Bool) {
        let cap = max(1, limit)
        var reversed: [Caption] = []
        reversed.reserveCapacity(min(cap, jobs.count + 1))
        var hasMore = false
        let draftID = draftCaption?.id
        var seenDraftID = false
        if let draftCaption {
            reversed.append(draftCaption)
        }
        for job in jobs.reversed() {
            if respectMainCutoff, let cutoff = mainDisplayClearedAt, job.created <= cutoff { break }
            guard let caption = captionFromJob(job) else { continue }
            if let draftID, caption.id == draftID {
                seenDraftID = true
                // Replace the appended draft with the committed job version in place
                if let idx = reversed.firstIndex(where: { $0.id == draftID }) {
                    reversed[idx] = caption
                }
                continue
            }
            if reversed.count < cap {
                reversed.append(caption)
            } else {
                hasMore = true
                break
            }
        }
        _ = seenDraftID
        reversed.reverse()
        return (reversed, hasMore)
    }
    var captions: [Caption] {
        recentCaptions(limit: mainCaptionLimit).items
    }
    var floatingCaptions: [Caption] {
        recentCaptions(limit: floatingCaptionLimit).items
    }
    var hasMoreMainCaptions: Bool {
        recentCaptions(limit: mainCaptionLimit).hasMore
    }
    var hasMoreFloatingCaptions: Bool {
        recentCaptions(limit: floatingCaptionLimit).hasMore
    }
    func loadMoreMainCaptions() {
        let total = allCaptions.count
        guard mainCaptionLimit < total else { return }
        mainCaptionLimit = min(total, mainCaptionLimit + Self.captionPageSize)
    }
    func loadMoreFloatingCaptions() {
        let total = allCaptions.count
        guard floatingCaptionLimit < total else { return }
        floatingCaptionLimit = min(total, floatingCaptionLimit + Self.captionPageSize)
    }
    var status: String {
        if isStarting { return "正在准备收音" }
        if isStopping { return "正在结束收音" }
        if isReconnecting { return "收音中断，正在重新连接" }
        if isRecoveringPipeline { return "识别与翻译正在自动恢复 · 音频继续保存" }
        if isRunning {
            let configuration = captureSettings ?? settings
            if configuration.liveTranslateEnabled {
                let service = configuration.liveTranslationProvider == .soniox ? "Soniox" : configuration.liveTranslateRegion.shortTitle
                return "正在实时同传 · 自动识别 → \(configuration.targetLanguage.title)（\(service)）"
            }
            return "正在收音 · \(MeetingLanguage.sourceName(configuration.language)) → \(configuration.targetLanguage.title)"
        }
        if pendingCount > 0 && (recognitionActive || !translationsActive.isEmpty) { return "正在处理已保存的内容" }
        return pendingCount > 0 ? "已停止收音 · 有待处理内容" : "准备就绪，随时开始"
    }

    init(store providedStore: SessionStore? = nil, settings initialSettings: AppSettings? = nil,
         spoken providedSpoken: SpokenPlayback? = nil, startBackgroundWork: Bool = true) {
        self.spoken = providedSpoken ?? SpokenPlayback()
        spoken.azureKey = { [weak self] in self?.azureSpeechKey ?? "" }
        if let initialSettings { settings = initialSettings }
        backgroundWorkEnabled = startBackgroundWork
        do {
            let storage = try providedStore ?? SessionStore()
            store = storage
            if startBackgroundWork {
                diagnostics = Diagnostics(root: storage.root.appendingPathComponent("Diagnostics", isDirectory: true))
                spoken.diagnostics = diagnostics
            }
            terminologyService = TerminologyService(root: storage.root)
            jobs = try storage.load()
            loadSessionMetas(from: storage.root)
            for url in try storage.recoverOrphanAudio(known: jobs) {
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                jobs.append(AudioJob(id: UUID(), sessionID: UUID(), created: date, audioFile: url.lastPathComponent, language: settings.language, localRecognition: settings.localRecognition, targetLanguage: settings.targetLanguage))
                notice = "找回了上次意外退出前的音频。开始会议或点击“重试待处理”后继续识别；语言采用当前设置。"
            }
            jobs.sort { $0.created < $1.created }
            try storage.save(jobs)
        } catch { storageHealthy = false; notice = "历史数据无法读取或保存。为保护原文件，已暂停处理。请打开数据文件夹检查：\(error.localizedDescription)" }
        if startBackgroundWork { refreshDevices(); Task { await refreshTerminology() } }
        if jobs.contains(where: { $0.deletedAt == nil && $0.stage == .recognize }) && notice.isEmpty { notice = "有上次会议的音频等待识别，点击“重试待处理”可继续。" }
        server.onReady = { [weak self] port in Task { @MainActor in guard let self, self.phoneEnabled else { return }; self.phoneURL = self.server.pairingURL(port: port); self.publishPhone() } }
        server.onError = { [weak self] message in Task { @MainActor in self?.notice = message; self?.phoneEnabled = false; self?.phoneURL = "" } }
        let remoteAssistant: (AssistantRequest, @escaping (AssistantReply) -> Void) -> Void = { [weak self] request, deliver in
            Task { @MainActor in self?.requestAssistant(request, deliver: deliver) }
        }
        server.onAssistantRequest = remoteAssistant
        bluetooth.onAssistantRequest = remoteAssistant
        server.onTimerExtend = { [weak self] minutes in
            guard let self, self.phoneEnabled else { return }
            self.extendSessionTimer(minutes: minutes)
        }
        bluetooth.onTimerExtend = { [weak self] minutes in
            Task { @MainActor in
                guard let self, self.bluetoothEnabled else { return }
                self.extendSessionTimer(minutes: minutes)
            }
        }
        server.onRecordingAction = { [weak self] action in
            guard let self, self.phoneEnabled else { return }
            self.handleRemoteRecordingAction(action)
        }
        bluetooth.onRecordingAction = { [weak self] action in
            Task { @MainActor in
                guard let self, self.bluetoothEnabled else { return }
                self.handleRemoteRecordingAction(action)
            }
        }
        if backgroundWorkEnabled {
            let manager = GlobalHotKeyManager { [weak self] in
                self?.toggleRecordingSilently()
            }
            globalHotKey = manager
            manager.register(settings.toggleRecordingShortcut)
        }
        if CommandLine.arguments.contains("--ui-preview") || CommandLine.arguments.contains("--connection-check") {
            bluetooth.onDiagnostic = { print("[BLE test] " + $0); fflush(stdout) }
        }
        bluetooth.onState = { [weak self] status, count in
            Task { @MainActor in
                guard let self, self.bluetoothEnabled else { return }
                self.bluetoothStatus = status; self.bluetoothConnections = count
            }
        }
        bluetooth.onPeers = { [weak self] peers in Task { @MainActor in self?.pairedPhones = peers } }
        if startBackgroundWork { bluetooth.refreshPeers() }
        guard startBackgroundWork else { return }
        sleepObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in if self?.isRunning == true { self?.captureFailed("电脑即将休眠，唤醒后将尝试重新收音。") } } })
        sleepObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in if self?.isRunning == true { self?.captureFailed("电脑已唤醒，正在恢复收音。") } } })
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshSessionTimer()
                self?.pump()
            }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refreshDevices() { devices = AudioCapture.devices() }
    func refreshApplications() {
        Task {
            do { applications = try await AudioCapture.applications() }
            catch { notice = "读取应用列表需要系统录音权限。也可以先选择“全部系统声音”，点击开始后授权。" }
        }
    }
    func aliyunKey(for region: AliyunRegion) -> String {
        region == .beijing ? aliyunBeijingKey : aliyunSingaporeKey
    }

    func aliyunKeyReady(for region: AliyunRegion) -> Bool {
        region == .beijing
            ? (aliyunBeijingKeyLoaded || !aliyunBeijingKey.isEmpty)
            : (aliyunSingaporeKeyLoaded || !aliyunSingaporeKey.isEmpty)
    }

    func saveSettings() {
        guard !secretsSaving else { return }
        guard !secretsLoading else { notice = "请先处理正在等待的 macOS 钥匙串提示，再保存密钥。"; return }
        settings.save()
        let keys: [(String, String, ReferenceWritableKeyPath<AppModel, Bool>)] = [
            ("custom-api", customKey, \.customKeyLoaded),
            ("pretranslate-custom-api", preTranslateCustomKey, \.preTranslateCustomKeyLoaded),
            ("google-cloud", googleKey, \.googleKeyLoaded),
            (AliyunRegion.beijing.keychainAccount, aliyunBeijingKey, \.aliyunBeijingKeyLoaded),
            (AliyunRegion.singapore.keychainAccount, aliyunSingaporeKey, \.aliyunSingaporeKeyLoaded),
            ("soniox-api", sonioxKey, \.sonioxKeyLoaded),
            ("azure-speech-api", azureSpeechKey, \.azureSpeechKeyLoaded)
        ]
        secretsSaving = true
        Task {
            defer { secretsSaving = false }
            do {
                for (account, key, loaded) in keys where self[keyPath: loaded] || !key.isEmpty {
                    try await Task.detached(priority: .userInitiated) {
                        try SecretStore.write(key, account: account)
                    }.value
                    self[keyPath: loaded] = true
                }
                notice = "设置已保存，API 密钥存放在 macOS 钥匙串中。"
                retryTranslations()
            } catch { notice = error.localizedDescription }
        }
    }
    func saveAzureSpeechKey() {
        guard !secretsSaving else { return }
        guard !secretsLoading else { notice = "请先处理正在等待的 macOS 钥匙串提示，再保存密钥。"; return }
        guard azureSpeechKeyLoaded || !azureSpeechKey.isEmpty else { return }
        let key = azureSpeechKey
        secretsSaving = true
        Task {
            defer { secretsSaving = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try SecretStore.write(key, account: "azure-speech-api")
                }.value
                azureSpeechKeyLoaded = true
                notice = "Azure 语音密钥已保存到 macOS 钥匙串。"
            } catch { notice = error.localizedDescription }
        }
    }
    var providerKeyReady: Bool {
        switch settings.provider {
        case .googleFree, .indexTranslate: return true
        case .custom: return customKeyLoaded || !customKey.isEmpty
        case .googleCloud: return googleKeyLoaded || !googleKey.isEmpty
        }
    }
    var preTranslateKeyReady: Bool {
        switch settings.preTranslateProvider {
        case .googleFree, .indexTranslate: return true
        case .custom: return preTranslateCustomKeyLoaded || !preTranslateCustomKey.isEmpty
        case .googleCloud: return googleKeyLoaded || !googleKey.isEmpty
        }
    }
    func loadSecrets() {
        guard !CommandLine.arguments.contains("--ui-preview"), !CommandLine.arguments.contains("--connection-check"),
              !secretsLoading, !secretsSaving else { return }
        secretsLoading = true
        Task {
            // System keychain authorization can wait for the user. Keep the window responsive.
            let results = await Task.detached(priority: .userInitiated) {
                (
                    Result { try SecretStore.read("custom-api") },
                    Result { try SecretStore.read("google-cloud") },
                    Result { try SecretStore.read(AliyunRegion.beijing.keychainAccount) },
                    Result { try SecretStore.read(AliyunRegion.singapore.keychainAccount) },
                    Result { try SecretStore.read("pretranslate-custom-api") },
                    Result { try SecretStore.read("soniox-api") },
                    Result { try SecretStore.read("azure-speech-api") }
                )
            }.value
            var errors: [String] = []
            switch results.0 {
            case .success(let value): if customKey.isEmpty { customKey = value }; customKeyLoaded = true
            case .failure(let error): errors.append(error.localizedDescription)
            }
            switch results.1 {
            case .success(let value): if googleKey.isEmpty { googleKey = value }; googleKeyLoaded = true
            case .failure(let error): errors.append(error.localizedDescription)
            }
            switch results.2 {
            case .success(let value): if aliyunBeijingKey.isEmpty { aliyunBeijingKey = value }; aliyunBeijingKeyLoaded = true
            case .failure(let error): errors.append(error.localizedDescription)
            }
            switch results.3 {
            case .success(let value): if aliyunSingaporeKey.isEmpty { aliyunSingaporeKey = value }; aliyunSingaporeKeyLoaded = true
            case .failure(let error): errors.append(error.localizedDescription)
            }
            switch results.4 {
            case .success(let value): if preTranslateCustomKey.isEmpty { preTranslateCustomKey = value }; preTranslateCustomKeyLoaded = true
            case .failure(let error): errors.append(error.localizedDescription)
            }
            switch results.5 {
            case .success(let value): if sonioxKey.isEmpty { sonioxKey = value }; sonioxKeyLoaded = true
            case .failure(let error): errors.append(error.localizedDescription)
            }
            switch results.6 {
            case .success(let value): if azureSpeechKey.isEmpty { azureSpeechKey = value }; azureSpeechKeyLoaded = true
            case .failure(let error): errors.append(error.localizedDescription)
            }
            secretsLoading = false; keychainNeedsAccess = !errors.isEmpty
            if let error = errors.first { notice = error }
            pump()
        }
    }

    func start() {
        guard !languageSelectionLocked, !showingStartSessionPrompt, !terminating else { return }
        selectedDurationMinutes = 0
        choosingMeetingDomains = !settings.liveTranslateEnabled
        if choosingMeetingDomains { meetingDomainSelection = settings.terminologyDomains }
        showingStartSessionPrompt = true
        if backgroundWorkEnabled {
            NSApplication.shared.activate(ignoringOtherApps: true)
            NSApplication.shared.windows.first { $0.title == "听桥" }?.makeKeyAndOrderFront(nil)
        }
    }

    func cancelStartSession() {
        showingStartSessionPrompt = false
        choosingMeetingDomains = false
    }

    func confirmStartSession() {
        guard showingStartSessionPrompt, !languageSelectionLocked, !terminating else { return }
        if choosingMeetingDomains { rememberMeetingDomains(meetingDomainSelection) }
        let minutes = selectedDurationMinutes == 0 ? 0 : min(360, max(30, selectedDurationMinutes))
        cancelStartSession()
        stylePreview = false
        beginCapture(durationMinutes: minutes)
    }

    func startSilently() {
        guard !languageSelectionLocked, !terminating else { return }
        cancelStartSession()
        stylePreview = false
        beginCapture(durationMinutes: 0)
    }

    func toggleRecordingSilently() {
        guard !isStarting, !isStopping, !terminating else { return }
        if isRunning {
            stop()
        } else {
            startSilently()
        }
    }

    func handleRemoteRecordingAction(_ action: String) {
        guard !isStarting, !isStopping, !terminating else { return }
        switch action {
        case "start":
            if !isRunning { startSilently() }
        case "stop":
            if isRunning { stop() }
        default:
            toggleRecordingSilently()
        }
    }

    func updateToggleRecordingShortcut(_ spec: HotKeySpec) {
        settings.toggleRecordingShortcut = spec
        settings.save()
        if backgroundWorkEnabled {
            globalHotKey?.register(spec)
        }
        publishPhone()
    }

    func extendSessionTimer(minutes: Int) {
        guard isRunning else { return }
        let now = Date()
        sessionTimerEndAt = minutes > 0
            ? max(now, sessionTimerEndAt ?? now).addingTimeInterval(Double(minutes) * 60)
            : nil
        refreshSessionTimer(now: now)
        publishPhone()
    }

    func refreshSessionTimer(now: Date = Date()) {
        guard isRunning, let endAt = sessionTimerEndAt else {
            if sessionRemainingSeconds != nil { sessionRemainingSeconds = nil }
            return
        }
        let remaining = Int(ceil(endAt.timeIntervalSince(now)))
        if remaining <= 0 {
            notice = "已到达预计使用时长，已自动结束翻译。"
            stop()
        } else if sessionRemainingSeconds != remaining {
            sessionRemainingSeconds = remaining
        }
    }

    private func clearSessionTimer() {
        sessionTimerEndAt = nil
        sessionRemainingSeconds = nil
    }

    func focusLiveTranslateVoice() {
        voiceHighlightTask?.cancel()
        highlightLiveTranslateVoice = false
        liveTranslateVoiceFocusRequest = UUID()
    }

    func didFocusLiveTranslateVoice(_ request: UUID) {
        guard liveTranslateVoiceFocusRequest == request else { return }
        liveTranslateVoiceFocusRequest = nil
        highlightLiveTranslateVoice = true
        voiceHighlightTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.highlightLiveTranslateVoice = false
        }
    }

    func rememberMeetingDomains(_ domains: [String]) {
        settings.terminologyDomains = Array(Set(domains)).sorted()
        if backgroundWorkEnabled { settings.save() }
    }

    private func beginCapture(durationMinutes: Int) {
        guard !CommandLine.arguments.contains("--connection-check") else { notice = "连接检查模式仅显示测试字幕，不开启收音。请正常重开听桥后使用会议翻译。"; return }
        guard !languageSelectionLocked, storageHealthy, let store else { return }
        let liveProvider = settings.liveTranslationProvider
        let useLiveTranslate = settings.liveTranslateEnabled
        let useCloudASR = !useLiveTranslate && settings.recognitionEngine.isCloudStreaming
        let asrRegion = settings.cloudASRRegion
        let needsTranslation = !useLiveTranslate && settings.language != settings.targetLanguage.rawValue
        switch liveProvider {
        case .aliyun:
            guard aliyunKeyReady(for: settings.liveTranslateRegion) else {
                notice = "请先处理 macOS 钥匙串提示，或到「翻译设置」填写阿里云\(settings.liveTranslateRegion.shortTitle) API Key。"
                return
            }
        case .soniox:
            guard sonioxKeyLoaded || !sonioxKey.isEmpty else {
                notice = "请先读取钥匙串，或到「翻译设置」填写 Soniox API Key。"
                return
            }
        case .off:
            if useCloudASR {
                guard aliyunKeyReady(for: asrRegion) else {
                    notice = "请先处理 macOS 钥匙串提示，或到「翻译设置」填写阿里云\(asrRegion.shortTitle) API Key。"
                    return
                }
            }
            guard !needsTranslation || providerKeyReady else { notice = "请先处理 macOS 钥匙串提示，以读取已保存的翻译密钥；也可在翻译设置中重新读取。"; return }
        }
        isStarting = true; notice = ""; settings.save()
        liveTranslationStartupFailure = nil
        diagnostics?.record(.captureStart, code: settings.mode == .inPerson ? 0 : 1)
        Task { [self] in
            do {
                if let space = try? store.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, space < 250_000_000 { throw BridgeError("可用磁盘空间不足 250 MB，请先清理空间。", retryable: false) }
                if useLiveTranslate {
                    let activeSettings = settings
                    sessionID = UUID(); captureEpoch = UUID(); captureSettings = activeSettings
                    spoken.setExternalAudioMode(liveProvider == .aliyun)
                    spokenOrder.removeAll(); liveSpokenPrefixes.removeAll(); liveSpokenCompleted.removeAll()
                    let currentEpoch = captureEpoch
                    let client: any LiveTranslationStreaming
                    if liveProvider == .soniox {
                        let key = sonioxKey
                        _ = try SonioxRealtimeProtocol.makeRequest(apiKey: key)
                        let terms = activeSettings.useTerminology
                            ? await terminologyService?.realtimeTerms(selectedDomains: Set(activeSettings.terminologyDomains)) ?? []
                            : []
                        let config = SonioxRealtimeConfig(targetLanguage: activeSettings.targetLanguage, terms: terms)
                        let handlers = liveTranslationHandlers(epoch: currentEpoch, settings: activeSettings)
                        client = SonioxRealtimeClient(config: config, apiKey: key, dialer: webSocketDialer,
                                                      onAction: handlers.action, onError: handlers.error)
                    } else {
                        let region = activeSettings.liveTranslateRegion
                        let config = LiveTranslateConfig(
                            region: region, workspaceID: activeSettings.aliyunWorkspaceID(for: region),
                            targetLanguage: activeSettings.targetLanguage, audioEnabled: spoken.enabled,
                            voice: activeSettings.liveTranslateVoice, voiceClone: activeSettings.liveTranslateVoiceClone,
                            visionEnabled: activeSettings.visionAssistEnabled && settings.liveTranslationProvider == .aliyun
                        )
                        client = makeLiveTranslateClient(config: config, apiKey: aliyunKey(for: region),
                                                         initialAudioEpoch: spoken.externalEpoch,
                                                         captureEpoch: currentEpoch, settings: activeSettings)
                    }
                    guard !terminating else { throw CancellationError() }
                    liveTranslateClient = client
                    try await client.start()
                    guard !terminating else { throw CancellationError() }
                    startPCMSender { pcm in await client.sendPCM16k(pcm) }
                    let engine = makeCapture(settings: activeSettings, streamingOnly: true)
                    capture = engine
                    try await engine.start(settings: activeSettings)
                    if let failure = liveTranslationStartupFailure { throw BridgeError(failure, retryable: false) }
                } else {
                    spoken.setExternalAudioMode(false)
                    if needsTranslation && settings.provider == .custom { _ = try TranslationClient.endpoint(settings.baseURL); guard !settings.model.isEmpty else { throw BridgeError("请先到翻译设置填写模型名称并保存。", retryable: false) } }
                    if needsTranslation && settings.provider == .googleCloud && googleKey.isEmpty { throw BridgeError("请先到翻译设置保存谷歌 Cloud API Key。", retryable: false) }
                    if useCloudASR {
                        let key = aliyunKey(for: asrRegion)
                        let workspace = settings.aliyunWorkspaceID(for: asrRegion)
                        _ = try CloudASRProtocol.makeRequest(region: asrRegion, workspaceID: workspace, apiKey: key)
                        sessionID = UUID(); captureEpoch = UUID(); captureSettings = settings
                        cloudASRDraftID = UUID()
                        let currentEpoch = captureEpoch
                        let activeSettings = settings
                        let client = CloudASRClient(region: asrRegion, workspaceID: workspace, apiKey: key,
                                                   language: settings.language, mode: settings.mode, dialer: webSocketDialer, onAction: { [weak self] action in
                            Task { @MainActor in self?.handleCloudASRAction(action, epoch: currentEpoch, settings: activeSettings) }
                        }, onError: { [weak self] message, retryable in
                            Task { @MainActor in
                                guard let self, self.captureEpoch == currentEpoch else { return }
                                self.notice = message
                                if !retryable && self.isRunning { self.stop() }
                            }
                        })
                        cloudASRClient = client
                        try await client.start()
                        startPCMSender { pcm in await client.sendPCM16k(pcm) }
                        let engine = makeCapture(settings: settings, streamingOnly: true)
                        capture = engine
                        try await engine.start(settings: settings)
                    } else {
                        if settings.localRecognition { notice = "正在检查本机识别资源…" }
                        try await speech.authorize(language: settings.language, localOnly: settings.localRecognition, engine: settings.recognitionEngine)
                        speechAuthorized = true; lastRecognitionAt = Date()
                        sessionID = UUID(); captureEpoch = UUID(); captureSettings = settings
                        let engine = makeCapture(settings: settings, streamingOnly: false)
                        capture = engine
                        try await engine.start(settings: settings)
                    }
                }
                guard !terminating else { throw CancellationError() }
                finalizedWindows.removeAll(); draftCaption = nil; draftText = ""
                lastAudioAt = Date()
                if !useLiveTranslate {
                    spoken.endMeeting()
                    liveSpokenPrefixes.removeAll(); liveSpokenCompleted.removeAll()
                    spokenOrder.removeAll()
                }
                let sessionStart = Date()
                isRunning = true; startedAt = sessionStart; isStarting = false; notice = ""
                if durationMinutes > 0 {
                    sessionTimerEndAt = sessionStart.addingTimeInterval(Double(durationMinutes) * 60)
                    refreshSessionTimer(now: sessionStart)
                }
                if settings.liveTranslationProvider == .aliyun && settings.visionAssistEnabled { startVisionAssist() }
                recordSessionStart(id: sessionID, at: sessionStart)
                diagnostics?.record(.captureReady)
                sleepActivity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiatedAllowingIdleSystemSleep], reason: "听桥正在持续收音和翻译会议")
                publishPhone(); pump()
            } catch {
                diagnostics?.record(.captureFailure, code: (error as NSError).code)
                if let capture { await capture.stop() }; capture = nil
                await drainPCMSender()
                if let live = liveTranslateClient { await live.stop(); liveTranslateClient = nil }
                if let client = cloudASRClient { await client.finish(); cloudASRClient = nil }
                spoken.setExternalAudioMode(false)
                isStarting = false; notice = error.localizedDescription
                publishPhone()
            }
        }
    }

    func stop() {
        stopVisionAssist()
        guard !isStarting, !isStopping else { return }
        isRunning = false; isStopping = true; isReconnecting = false
        clearSessionTimer()
        publishPhone()
        recordSessionEnd(id: sessionID, at: Date())
        diagnostics?.record(.captureStop)
        spokenOrder.removeAll(); liveSpokenPrefixes.removeAll(); liveSpokenCompleted.removeAll(); spoken.endMeeting()
        captureRetry?.cancel(); captureRetry = nil
        let old = capture; capture = nil
        Task { [self] in
            // 1. Stop capture first so segmenter.flush() yields the final PCM chunk.
            await old?.stop()
            // 2. Drain all queued & flushed PCM chunks in order before finishing the WebSocket session.
            await drainPCMSender()
            // 3. Gracefully finish WebSocket sessions and wait (bounded) for final server events.
            let oldLive = liveTranslateClient
            let oldCloudASR = cloudASRClient
            await oldLive?.stop()
            await oldCloudASR?.finish()
            if liveTranslateClient === oldLive { liveTranslateClient = nil }
            if cloudASRClient === oldCloudASR { cloudASRClient = nil }
            spoken.setExternalAudioMode(false)
            clearPendingLiveDraft()
            cancelDraftPreTranslation()
            finalizeProvisionalJobs(force: true)
            draftCaption = nil; draftText = ""
            if let activity = sleepActivity { ProcessInfo.processInfo.endActivity(activity); sleepActivity = nil }
            level = 0; isStopping = false
            persist(); publishPhone(); pump()
        }
    }

    private func startVisionAssist() {
        guard isRunning, settings.liveTranslationProvider == .aliyun, settings.visionAssistEnabled,
              captureSettings?.liveTranslationProvider == .aliyun,
              let client = liveTranslateClient as? LiveTranslateClient else { return }
        screenVisionMonitor.start(settings: settings, onFrame: { [weak self, weak client] jpeg in
            guard let self, self.isRunning, self.settings.liveTranslationProvider == .aliyun,
                  self.settings.visionAssistEnabled, let client else { return }
            Task { await client.sendImageJPEG(jpeg) }
        }, onHint: { [weak self] hint in self?.visionStatusHint = hint })
    }
    private func stopVisionAssist() {
        screenVisionMonitor.stop(); visionStatusHint = ""
        if let client = liveTranslateClient as? LiveTranslateClient {
            Task { await client.setVisionEnabled(false) }
        }
    }
    func setVisionAssistEnabled(_ enabled: Bool) {
        settings.visionAssistEnabled = enabled
        settings.save()
        guard isRunning, settings.liveTranslationProvider == .aliyun,
              captureSettings?.liveTranslationProvider == .aliyun,
              let client = liveTranslateClient as? LiveTranslateClient else { if !enabled { stopVisionAssist() }; return }
        if enabled {
            Task { [weak self] in
                await client.setVisionEnabled(true)
                guard let self, self.isRunning, self.settings.visionAssistEnabled,
                      self.settings.liveTranslationProvider == .aliyun else { return }
                self.startVisionAssist()
            }
        } else { stopVisionAssist() }
    }

    private func startPCMSender(_ send: @escaping @Sendable (Data) async -> Void) {
        pcmStreamContinuation?.finish()
        pcmSenderTask?.cancel()
        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(80))
        pcmStreamContinuation = continuation
        pcmSenderTask = Task {
            for await pcm in stream {
                await send(pcm)
            }
        }
    }

    private func drainPCMSender() async {
        pcmStreamContinuation?.finish()
        pcmStreamContinuation = nil
        await pcmSenderTask?.value
        pcmSenderTask = nil
    }

    private func makeCapture(settings: AppSettings, streamingOnly: Bool = false) -> AudioCapture {
        let engine = AudioCapture(directory: store!.audio, epoch: captureEpoch, streamingOnly: streamingOnly)
        let diagnostics = self.diagnostics
        engine.onAudioHealth = { count in diagnostics?.record(.captureAudio, value: count) }
        engine.segmenter.onLevel = { [weak self] value in Task { @MainActor in self?.level = value; self?.lastAudioAt = Date() } }
        if streamingOnly {
            let continuation = pcmStreamContinuation
            let activeEpoch = captureEpoch
            engine.onPCM16k = { pcm, epoch in
                guard epoch == activeEpoch else { return }
                continuation?.yield(pcm)
            }
        } else {
            engine.onWindow = { [weak self] window, epoch in
                if window.isFinal {
                    diagnostics?.record(.audioReady, id: window.id, value: Int(window.duration * 1000))
                }
                Task { @MainActor in
                    guard let self else { return }
                    self.acceptWindow(window, epoch: epoch, settings: settings)
                }
            }
        }
        engine.segmenter.onFailure = { [weak self] message in
            diagnostics?.record(.audioWriteFailure)
            Task { @MainActor in self?.storageHealthy = false; self?.notice = message; self?.stop() }
        }
        engine.segmenter.onVADStatus = { [weak self] message in Task { @MainActor in self?.vadStatus = message } }
        engine.onFailure = { [weak self] message in Task { @MainActor in self?.captureFailed(message) } }
        return engine
    }

    func makeLiveTranslateClient(config: LiveTranslateConfig, apiKey: String, initialAudioEpoch: Int,
                                 captureEpoch: UUID, settings: AppSettings) -> LiveTranslateClient {
        let handlers = liveTranslationHandlers(epoch: captureEpoch, settings: settings)
        return LiveTranslateClient(config: config, apiKey: apiKey, dialer: webSocketDialer,
                                   initialAudioEpoch: initialAudioEpoch, onAction: handlers.action, onError: handlers.error)
    }

    private func liveTranslationHandlers(epoch: UUID, settings: AppSettings)
        -> (action: @Sendable (LiveTranslateAction) -> Void, error: @Sendable (String, Bool) -> Void) {
        (
            { [weak self] action in
                Task { @MainActor in self?.handleLiveTranslateAction(action, epoch: epoch, settings: settings) }
            },
            { [weak self] message, retryable in
                Task { @MainActor in
                    guard let self, self.captureEpoch == epoch, !self.terminating else { return }
                    self.notice = message
                    if !retryable {
                        if self.isRunning { self.stop() }
                        else if self.isStarting { self.liveTranslationStartupFailure = message }
                    }
                }
            }
        )
    }

    func attachLiveTranslateForTesting(_ client: LiveTranslateClient?) {
        liveTranslateClient = client
    }

    private func clearPendingLiveDraft() {
        liveDraftFlushTask?.cancel()
        liveDraftFlushTask = nil
        pendingLiveDraft = nil
    }

    private func applyLiveTranslateDraft(id: UUID, date: Date, original: String, translated: String) {
        lastLiveDraftPublishedAt = ProcessInfo.processInfo.systemUptime
        draftText = original
        draftCaption = Caption(isDraft: true, id: id, date: date, original: original, translated: translated)
        publishPhone()
    }

    private func scheduleLiveTranslateDraft(id: UUID, date: Date, original: String, translated: String, epoch: UUID) {
        let now = ProcessInfo.processInfo.systemUptime
        if liveDraftFlushTask == nil && (now - lastLiveDraftPublishedAt) >= 0.09 {
            pendingLiveDraft = nil
            applyLiveTranslateDraft(id: id, date: date, original: original, translated: translated)
            return
        }
        pendingLiveDraft = (id, date, original, translated, epoch)
        guard liveDraftFlushTask == nil else { return }
        liveDraftFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard let self, !Task.isCancelled else { return }
            self.liveDraftFlushTask = nil
            guard let pending = self.pendingLiveDraft else { return }
            self.pendingLiveDraft = nil
            guard pending.epoch == self.captureEpoch else { return }
            self.applyLiveTranslateDraft(id: pending.id, date: pending.date, original: pending.original, translated: pending.translated)
        }
    }

    func handleLiveTranslateAction(_ action: LiveTranslateAction, epoch: UUID, settings: AppSettings) {
        guard epoch == captureEpoch else { return }
        switch action {
        case .draft(let id, let date, let original, let translated):
            if original.isEmpty && translated.isEmpty {
                if pendingLiveDraft?.id == id { clearPendingLiveDraft() }
                if draftCaption?.id == id { draftCaption = nil; draftText = ""; publishPhone() }
                return
            }
            if Self.skipsRecognition(original, language: MeetingLanguage.korean.rawValue) { return }
            if settings.liveTranslationProvider == .soniox {
                enqueueLiveSpeech(id: id, text: translated, language: settings.targetLanguage, complete: false)
            }
            scheduleLiveTranslateDraft(id: id, date: date, original: original, translated: translated, epoch: epoch)
        case .commit(let id, let date, let original, let translated):
            if pendingLiveDraft?.id == id { clearPendingLiveDraft() }
            if draftCaption?.id == id { draftCaption = nil; draftText = "" }
            if Self.skipsRecognition(original, language: MeetingLanguage.korean.rawValue) {
                publishPhone()
                return
            }
            if settings.liveTranslationProvider == .soniox {
                enqueueLiveSpeech(id: id, text: translated, language: settings.targetLanguage, complete: true)
            }
            if let index = jobs.firstIndex(where: { $0.id == id && $0.deletedAt == nil }) {
                if !original.isEmpty { jobs[index].original = original }
                if !translated.isEmpty { jobs[index].translated = translated }
                jobs[index].stage = .done
            } else {
                var job = AudioJob(id: id, sessionID: sessionID, created: date, audioFile: "", language: settings.language,
                                   localRecognition: false, targetLanguage: settings.targetLanguage, recognitionEngine: nil)
                job.stage = .done
                job.original = original
                job.translated = translated
                jobs.append(job)
            }
            persist()
            publishPhone()
            if settings.liveTranslationProvider == .soniox,
               !original.isEmpty,
               translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !Self.looksAlreadyInTargetLanguage(original, target: settings.targetLanguage) {
                backfillSonioxTranslation(id: id, original: original, settings: settings)
            }
        case .audio(let pcm, let sampleRate, let audioEpoch, let captionID):
            _ = spoken.enqueueExternalAudio(pcm, sampleRate: sampleRate, epoch: audioEpoch, captionID: captionID)
        case .resetAudio(let audioEpoch):
            spoken.resetExternalAudio(epoch: audioEpoch)
        case .status(let message):
            notice = message
        }
    }

    private func cancelDraftPreTranslation() {
        draftPreTranslateTask?.cancel()
        draftPreTranslateTask = nil
        lastDraftPreTranslatedText = ""
    }

    static func looksAlreadyInTargetLanguage(_ text: String, target: MeetingLanguage) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        guard let dominant = recognizer.dominantLanguage else { return false }
        switch target {
        case .simplifiedChinese, .traditionalChinese:
            return dominant == .simplifiedChinese || dominant == .traditionalChinese
        default:
            let targetPrefix = String(target.rawValue.prefix(2)).lowercased()
            let dominantPrefix = String(dominant.rawValue.prefix(2)).lowercased()
            return !targetPrefix.isEmpty && targetPrefix == dominantPrefix
        }
    }

    static func inferredSourceLanguage(for text: String, fallback: String, target: MeetingLanguage) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        if let dominant = recognizer.dominantLanguage {
            switch dominant {
            case .simplifiedChinese: return MeetingLanguage.simplifiedChinese.rawValue
            case .traditionalChinese: return MeetingLanguage.traditionalChinese.rawValue
            default:
                let prefix = String(dominant.rawValue.prefix(2)).lowercased()
                if let matched = MeetingLanguage.allCases.first(where: { String($0.rawValue.prefix(2)).lowercased() == prefix }) {
                    return matched.rawValue
                }
            }
        }
        if fallback != target.rawValue { return fallback }
        return target == .english ? MeetingLanguage.korean.rawValue : MeetingLanguage.english.rawValue
    }

    private func backfillSonioxTranslation(id: UUID, original: String, settings: AppSettings) {
        guard backgroundWorkEnabled else { return }
        let sourceLanguage = Self.inferredSourceLanguage(for: original, fallback: settings.language, target: settings.targetLanguage)
        guard sourceLanguage != settings.targetLanguage.rawValue else { return }

        var candidates: [(AppSettings, String)] = []
        switch settings.provider {
        case .custom:
            if !settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                candidates.append((settings, customKey))
            }
        case .googleCloud:
            if !googleKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                candidates.append((settings, googleKey))
            }
        case .indexTranslate, .googleFree:
            candidates.append((settings, ""))
        }
        for fallbackProvider in [TranslationProvider.indexTranslate, .googleFree] {
            if !candidates.contains(where: { $0.0.provider == fallbackProvider }) {
                var fallbackSettings = settings
                fallbackSettings.provider = fallbackProvider
                candidates.append((fallbackSettings, ""))
            }
        }

        Task { @MainActor [weak self] in
            var translatedResult: String?
            for (candidateSettings, candidateKey) in candidates {
                if let output = try? await TranslationClient(settings: candidateSettings, key: candidateKey).translate(
                    original, language: sourceLanguage, targetLanguage: settings.targetLanguage
                ), !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    translatedResult = output.trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
            guard let self, !self.terminating, let translatedResult,
                  let index = self.jobs.firstIndex(where: { $0.id == id && $0.deletedAt == nil }),
                  self.jobs[index].translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self.jobs[index].translated = translatedResult
            self.persist()
            self.publishPhone()
            self.enqueueLiveSpeech(id: id, text: translatedResult, language: settings.targetLanguage, complete: true)
        }
    }

    private func scheduleDraftPreTranslation(id: UUID, text: String, language: String, targetLanguage: MeetingLanguage) {
        guard backgroundWorkEnabled, isRunning, settings.useTwoStageTranslation, preTranslateKeyReady,
              Date() >= preTranslateCooldownUntil,
              language != targetLanguage.rawValue else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed != lastDraftPreTranslatedText else { return }
        draftPreTranslateTask?.cancel()
        let preSettings = settings.preTranslationSettings
        let key = preSettings.provider == .googleCloud ? googleKey : preTranslateCustomKey
        let delayNs: UInt64 = preSettings.provider == .googleFree ? 1_200_000_000 : 650_000_000
        let epoch = captureEpoch
        draftPreTranslateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard let self, !Task.isCancelled, self.captureEpoch == epoch, self.draftCaption?.id == id else { return }
            self.lastDraftPreTranslatedText = trimmed
            do {
                let translated = try await TranslationClient(settings: preSettings, key: key)
                    .translate(trimmed, language: language, targetLanguage: targetLanguage)
                guard !Task.isCancelled, self.captureEpoch == epoch, self.draftCaption?.id == id else { return }
                self.draftCaption?.translated = translated
                self.publishPhone()
            } catch {
                if !Task.isCancelled {
                    self.preTranslateCooldownUntil = Date().addingTimeInterval(30)
                }
            }
        }
    }

    func handleCloudASRAction(_ action: CloudASRAction, epoch: UUID, settings: AppSettings) {
        guard epoch == captureEpoch else { return }
        switch action {
        case .draft(let text):
            guard !Self.skipsRecognition(text, language: settings.language) else { return }
            guard draftCaption?.id != cloudASRDraftID || draftCaption?.original != text else { return }
            let date = draftCaption?.id == cloudASRDraftID ? draftCaption?.date ?? Date() : Date()
            let carried = draftCaption?.id == cloudASRDraftID ? (draftCaption?.translated ?? "") : ""
            draftCaption = Caption(isDraft: true, id: cloudASRDraftID, date: date, original: text, translated: carried)
            draftText = text
            publishPhone()
            scheduleDraftPreTranslation(id: cloudASRDraftID, text: text, language: settings.language, targetLanguage: settings.targetLanguage)
        case .commit(let text, _, _, let sentenceKey):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !Self.skipsRecognition(cleaned, language: settings.language) else {
                if draftCaption?.id == cloudASRDraftID { cancelDraftPreTranslation(); draftCaption = nil; draftText = ""; publishPhone() }
                return
            }
            let id = cloudASRDraftID
            let carriedTranslation = draftCaption?.id == id ? (draftCaption?.translated ?? "") : ""
            cancelDraftPreTranslation()
            cloudASRDraftID = UUID()
            draftCaption = nil; draftText = ""
            let sameLanguage = settings.language == settings.targetLanguage.rawValue
            let looksComplete = !Self.isIncompleteClause(cleaned, language: settings.language)
            if let prevIndex = jobs.lastIndex(where: { $0.deletedAt == nil }),
               jobs[prevIndex].isProvisional == true,
               jobs[prevIndex].sessionID == sessionID,
               jobs[prevIndex].language == settings.language,
               jobs[prevIndex].recognitionEngine == .qwenAudioStreaming,
               (sentenceKey == nil || jobs[prevIndex].cloudSentenceKey == nil || jobs[prevIndex].cloudSentenceKey == sentenceKey),
               Date().timeIntervalSince(jobs[prevIndex].created) <= Self.provisionalTimeout,
               (jobs[prevIndex].provisionalMergeCount ?? 0) < 2 {
                let prevID = jobs[prevIndex].id
                translationTasks[prevID]?.cancel()
                let merged = Self.joinClauses(jobs[prevIndex].original, cleaned, language: settings.language)
                let mergeCount = (jobs[prevIndex].provisionalMergeCount ?? 0) + 1
                let stillProvisional = isRunning && !looksComplete && mergeCount < 2 && !sameLanguage
                jobs[prevIndex].original = merged
                if jobs[prevIndex].cloudSentenceKey == nil { jobs[prevIndex].cloudSentenceKey = sentenceKey }
                jobs[prevIndex].provisionalMergeCount = mergeCount
                jobs[prevIndex].isProvisional = stillProvisional ? true : nil
                jobs[prevIndex].needsFinalTranslation = nil
                jobs[prevIndex].translated = sameLanguage ? merged : jobs[prevIndex].translated
                jobs[prevIndex].stage = sameLanguage ? .done : .translate
                jobs[prevIndex].attempts = 0
                jobs[prevIndex].retryAfter = .distantPast
                jobs[prevIndex].error = ""
                persist()
                publishPhone()
                pump()
                return
            }
            var job = AudioJob(id: id, sessionID: sessionID, created: Date(), audioFile: "", language: settings.language,
                               localRecognition: false, targetLanguage: settings.targetLanguage, recognitionEngine: .qwenAudioStreaming,
                               terminologyDomains: settings.terminologyDomains)
            job.original = cleaned
            job.translated = sameLanguage ? cleaned : carriedTranslation
            job.stage = sameLanguage ? .done : .translate
            job.cloudSentenceKey = sentenceKey
            if !sameLanguage && !carriedTranslation.isEmpty {
                job.needsFinalTranslation = true
            }
            if isRunning && !looksComplete && !sameLanguage {
                job.isProvisional = true
                job.provisionalMergeCount = 0
            }
            jobs.append(job)
            if isRunning && spoken.enabled { spokenOrder.append(id) }
            persist()
            publishPhone()
            pump()
        case .refine(let sentenceKey, let fullText):
            let cleaned = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sentenceKey.isEmpty, !cleaned.isEmpty, !Self.skipsRecognition(cleaned, language: settings.language) else { return }
            let targetIndices = jobs.indices.filter {
                jobs[$0].deletedAt == nil && jobs[$0].sessionID == sessionID
                    && jobs[$0].recognitionEngine == .qwenAudioStreaming
                    && jobs[$0].cloudSentenceKey == sentenceKey
            }
            guard let firstIndex = targetIndices.first else { return }
            for idx in targetIndices {
                translationTasks[jobs[idx].id]?.cancel()
            }
            let sameLanguage = settings.language == settings.targetLanguage.rawValue
            jobs[firstIndex].original = cleaned
            jobs[firstIndex].isProvisional = nil
            jobs[firstIndex].needsFinalTranslation = nil
            jobs[firstIndex].stage = sameLanguage ? .done : .translate
            if sameLanguage { jobs[firstIndex].translated = cleaned }
            jobs[firstIndex].attempts = 0
            jobs[firstIndex].retryAfter = .distantPast
            jobs[firstIndex].error = ""
            for idx in targetIndices.dropFirst().reversed() {
                let removed = jobs.remove(at: idx)
                spokenOrder.removeAll { $0 == removed.id }
            }
            persist()
            publishPhone()
            pump()
        }
    }

    private func captureFailed(_ message: String) {
        guard isRunning, !isReconnecting else { return }
        diagnostics?.record(.captureFailure)
        notice = message; isReconnecting = true; publishPhone()
        captureRetry = Task { [weak self] in
            guard let self else { return }
            await self.capture?.stop(); self.capture = nil
            var attempt = 0
            while self.isRunning, !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: UInt64(min(20, 2 + attempt * 2)) * 1_000_000_000)
                    guard self.isRunning, !Task.isCancelled, let settings = self.captureSettings else { return }
                    let streaming = settings.liveTranslateEnabled || settings.recognitionEngine.isCloudStreaming
                    let engine = self.makeCapture(settings: settings, streamingOnly: streaming)
                    self.capture = engine
                    try await engine.start(settings: settings)
                    if !self.isRunning || Task.isCancelled { await engine.stop(); return }
                    self.isReconnecting = false; self.notice = "收音已恢复。中断期间未收到的声音无法补回。"; self.publishPhone(); return
                } catch is CancellationError { return }
                catch { await self.capture?.stop(); self.capture = nil; attempt += 1; self.notice = "正在重新连接（第 \(attempt) 次）：\(error.localizedDescription)" }
            }
        }
    }

    func retryPending() {
        Task {
            do {
                if let pending = jobs.first(where: { $0.deletedAt == nil && ($0.stage == .recognize || ($0.stage == .blocked && $0.original.isEmpty)) }) {
                    try await speech.authorize(language: pending.language, localOnly: settings.localRecognition, engine: settings.recognitionEngine)
                    speechAuthorized = true
                }
                for index in jobs.indices where jobs[index].deletedAt == nil && jobs[index].stage != .done {
                    if jobs[index].stage == .blocked { jobs[index].stage = jobs[index].original.isEmpty ? .recognize : .translate }
                    jobs[index].repetitionRetries = nil; jobs[index].translationRepetitionRetries = nil
                    jobs[index].recognitionEngine = settings.recognitionEngine
                    jobs[index].localRecognition = settings.localRecognition
                    jobs[index].retryAfter = .distantPast; jobs[index].attempts = 0; jobs[index].error = ""
                }
                notice = "正在重试待处理内容。"; persist(); pump()
            } catch { notice = error.localizedDescription }
        }
    }
    private func retryTranslations() {
        for index in jobs.indices where jobs[index].deletedAt == nil && jobs[index].stage == .blocked && !jobs[index].original.isEmpty {
            jobs[index].stage = .translate; jobs[index].retryAfter = .distantPast; jobs[index].attempts = 0
        }
        persist(); pump()
    }

    private func pump() {
        guard backgroundWorkEnabled, !terminating, storageHealthy, let store else { return }
        let now = Date()
        if !isRunning, !isStarting, !recognitionActive, !previewActive, now.timeIntervalSince(lastRecognitionAt) > 120 { WhisperEngine.shared.stop(); lastRecognitionAt = .distantFuture }
        if isRunning, !isReconnecting, now.timeIntervalSince(lastAudioAt) > 12 {
            lastAudioAt = now; captureFailed("暂未收到音频数据，正在重新连接。")
        }
        if isRunning, now.timeIntervalSince(lastDiskCheck) > 30 {
            lastDiskCheck = now
            if let space = try? store.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, space < 100_000_000 {
                notice = "磁盘可用空间不足 100 MB，已停止收音，现有片段已保留。请清理空间后重新开始。"; stop()
            }
        }
        guard !isRecoveringPipeline else { return }
        if isRunning && captureSettings?.liveTranslateEnabled == true { return }
        finalizeProvisionalJobs(now: now, force: false)
        drainSpokenTranslations()
        if speechAuthorized, !recognitionActive, !previewActive, let job = jobs.first(where: { $0.deletedAt == nil && $0.stage == .recognize && $0.retryAfter <= now }) {
            recognitionActive = true; recognitionJobID = job.id
            let generation = pipelineGeneration
            recognitionTask = Task {
                defer { recognitionActive = false; recognitionJobID = nil; recognitionTask = nil; pump() }
                do {
                    let retry = job.recognitionFailures > 0
                    diagnostics?.record(.recognitionStart, id: job.id, value: retry ? 1 : 0)
                    let result = try await speech.recognizeResult(
                        url: store.audio.appendingPathComponent(job.audioFile), language: job.language,
                        localOnly: job.localRecognition, engine: job.recognitionEngine ?? .apple, retry: retry,
                        skipSamples: retry ? job.effectiveContextSampleCount : 0,
                        withTimestamps: job.overlap && !retry, pcm: pendingAudio[job.id]
                    )
                    guard !Task.isCancelled, generation == pipelineGeneration else { return }
                    diagnostics?.record(.recognitionResult, id: job.id)
                    lastRecognitionAt = Date()
                    _ = commitRecognition(result, for: job.id, generation: generation)
                } catch { if generation == pipelineGeneration { failed(job.id, error: error) } }
            }
        }
        let maxConcurrent = (settings.provider == .indexTranslate || (settings.hasDistinctPreTranslator && settings.preTranslateProvider == .indexTranslate)) ? 1 : 2
        while translationsActive.count < maxConcurrent, let job = jobs.first(where: {
            guard $0.deletedAt == nil && $0.stage == .translate && $0.retryAfter <= now && !translationsActive.contains($0.id) else { return false }
            if $0.language == $0.resolvedTargetLanguage.rawValue { return true }
            let usePre = $0.isProvisional == true && settings.hasDistinctPreTranslator && now >= preTranslateCooldownUntil
            return usePre ? preTranslateKeyReady : providerKeyReady
        }) {
            if RepeatedText.containsRun(job.original) {
                if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index].stage = .blocked; jobs[index].error = "原文包含异常重复，已停止发送；请检查并重试保留的音频。" }
                guard persist() else { return }
                publishPhone(); continue
            }
            translationsActive.insert(job.id)
            let generation = pipelineGeneration
            let usePre = job.isProvisional == true && settings.hasDistinctPreTranslator && now >= preTranslateCooldownUntil
            let effectiveSettings = usePre ? settings.preTranslationSettings : settings
            let apiKey = effectiveSettings.provider == .googleCloud ? googleKey : (usePre ? preTranslateCustomKey : customKey)
            let client = TranslationClient(settings: effectiveSettings, key: apiKey)
            let context = (job.translationRepetitionRetries ?? 0) == 0 && (effectiveSettings.provider == .custom || effectiveSettings.provider == .indexTranslate)
                ? TranslationHistory.context(before: job, in: jobs, limit: effectiveSettings.effectiveTranslationContextCount)
                : []
            let supportsHints = effectiveSettings.provider == .custom || effectiveSettings.provider == .indexTranslate
            let useHints = effectiveSettings.useTerminology && supportsHints && (job.translationRepetitionRetries ?? 0) == 0
            let recentTerms = useHints && effectiveSettings.useTerminologyMemory ? TerminologyService.recent(before: job, in: jobs) : []
            let memory = effectiveSettings.useTerminologyMemory
            let selectedDomains = Set(job.terminologyDomains ?? effectiveSettings.terminologyDomains)
            translationTasks[job.id] = Task {
                defer { translationsActive.remove(job.id); translationTasks.removeValue(forKey: job.id); pump() }
                do {
                    let hint = useHints ? await terminologyService?.hint(text: job.original, source: MeetingLanguage(rawValue: job.language)?.translationCode ?? job.language, target: job.resolvedTargetLanguage.translationCode, recent: recentTerms, topic: "", now: job.created, memory: memory, selectedDomains: selectedDomains) : nil
                    guard !Task.isCancelled, generation == pipelineGeneration else { return }
                    diagnostics?.record(.translationStart, id: job.id)
                    let translation = try await client.translate(job.original, language: job.language, targetLanguage: job.resolvedTargetLanguage, context: context, terminology: hint)
                    guard !Task.isCancelled, generation == pipelineGeneration else { return }
                    diagnostics?.record(.translationResult, id: job.id)
                    _ = commitTranslation(translation, for: job.id, isPreTranslation: usePre, generation: generation)
                } catch {
                    guard generation == pipelineGeneration, !(error is CancellationError), !Task.isCancelled else { return }
                    if usePre {
                        // Pre-translator failed (e.g. Google Free 429): cool down pre-translator and fall back to main translator immediately without backoff delay.
                        preTranslateCooldownUntil = Date().addingTimeInterval(30)
                        if let idx = jobs.firstIndex(where: { $0.id == job.id && $0.deletedAt == nil }) {
                            jobs[idx].attempts = 0
                            jobs[idx].retryAfter = .distantPast
                            jobs[idx].error = ""
                        }
                    } else {
                        failed(job.id, error: error)
                    }
                }
            }
        }
    }
    func failed(_ id: UUID, error: Error) {
        guard !(error is CancellationError), !Task.isCancelled,
              let index = jobs.firstIndex(where: { $0.id == id && $0.deletedAt == nil }),
              jobs[index].stage == .recognize || jobs[index].stage == .translate else { return }
        diagnostics?.record(.jobFailure, id: id, value: jobs[index].stage == .recognize ? 0 : 1, code: (error as NSError).code)
        if jobs[index].stage == .recognize {
            jobs[index].attempts = jobs[index].recognitionFailures + 1
            let canRetry = jobs[index].attempts == 1 && (error as? BridgeError)?.retryable != false
            if canRetry {
                jobs[index].retryAfter = Date().addingTimeInterval(1)
                jobs[index].error = jobs[index].recognitionSuspected == true ? "识别内容疑似重复，正在复核这一段。" : "正在重新识别这段音频。\(error.localizedDescription)"
            } else {
                jobs[index].stage = .blocked
                jobs[index].error = "这一段识别失败，音频已保留。\(error.localizedDescription)"
            }
            notice = jobs[index].error
            persist(); publishPhone()
            return
        }
        jobs[index].attempts += 1
        jobs[index].error = error.localizedDescription
        if let bridge = error as? BridgeError, !bridge.retryable { jobs[index].stage = .blocked }
        else { jobs[index].retryAfter = Date().addingTimeInterval(min(60, pow(2, Double(min(6, jobs[index].attempts))))) }
        notice = error.localizedDescription
        persist(); publishPhone()
    }
    @discardableResult private func persist() -> Bool {
        guard storageHealthy else { return false }
        let started = ProcessInfo.processInfo.systemUptime
        diagnostics?.record(.saveStart, value: jobs.count)
        do {
            let durableJobs = pendingAudio.isEmpty ? jobs : jobs.filter {
                pendingAudio[$0.id] == nil || !$0.original.isEmpty || $0.stage == .done
            }
            try store?.save(durableJobs)
            diagnostics?.record(.saveEnd, value: Int((ProcessInfo.processInfo.systemUptime - started) * 1000))
            return true
        }
        catch {
            diagnostics?.record(.saveFailure, code: (error as NSError).code)
            storageHealthy = false; notice = "会议内容保存失败，已停止继续收音。原始片段仍保留：\(error.localizedDescription)"
            if isRunning { stop() }
            return false
        }
    }
    func togglePhone() {
        if phoneEnabled {
            phoneEnabled = false; phoneURL = ""; server.stop()
        } else {
            do { phoneEnabled = true; try server.start(); publishPhone() }
            catch { phoneEnabled = false; notice = "手机服务启动失败：\(error.localizedDescription)" }
        }
    }
    func toggleBluetooth() {
        if bluetoothEnabled {
            bluetoothEnabled = false; bluetooth.stop(); bluetoothCode = ""; bluetoothConnections = 0; bluetoothStatus = "蓝牙字幕未开启"
        } else {
            bluetoothEnabled = true
            let previewCode = ProcessInfo.processInfo.environment["TINGQIAO_BLE_TEST_CODE"] ?? ""
            if CommandLine.arguments.contains("--ui-preview"), previewCode.range(of: "^[0-9]{6}$", options: .regularExpression) != nil { bluetoothCode = previewCode }
            else { bluetoothCode = UserDefaults.standard.string(forKey: "bluetooth.pairingCode") ?? String(Int.random(in: 100000...999999)); UserDefaults.standard.set(bluetoothCode, forKey: "bluetooth.pairingCode") }
            bluetoothStatus = "正在准备蓝牙…"; bluetooth.start(code: bluetoothCode); publishPhone()
        }
    }
    func forgetPhone(_ id: String) { bluetooth.forget(id) }
    private func publishPhone() {
        guard phoneEnabled || bluetoothEnabled else { return }
        diagnostics?.record(.phonePublishStart)
        let recent = recentCaptions(limit: max(Self.captionPageSize, 1000))
        let displayable = recent.items.map { caption in
            // Older phone apps display this slot as the caption's second line.
            guard let recognitionStatus = caption.recognitionStatus else { return caption }
            var display = caption
            display.isDraft = false
            display.translated = recognitionStatus
            return display
        }
        let defaultCaptions = Array(displayable.suffix(Self.captionPageSize))
        let shortcutText = settings.toggleRecordingShortcut.displayText
        let snapshot = PhoneSnapshot(status: status, running: isRunning && !isReconnecting, captions: defaultCaptions, pending: pendingCount, totalCount: displayable.count, hasMore: displayable.count > defaultCaptions.count, presetTitle: assistantSettings.presetTitle,
                                     timerEndAt: sessionTimerEndAt?.timeIntervalSince1970,
                                     serverNow: sessionTimerEndAt.map { _ in Date().timeIntervalSince1970 },
                                     toggleShortcut: shortcutText.isEmpty ? nil : shortcutText)
        server.publish(snapshot, allCaptions: displayable)
        if bluetoothEnabled { bluetooth.publish(snapshot, allCaptions: displayable) }
        diagnostics?.record(.phonePublishEnd)
    }
    func copyPhoneURL() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(phoneURL, forType: .string) }

    func askAssistant(_ action: AssistantAction) {
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
        guard let request = AssistantRequest(action: action.rawValue, id: String(id)) else { return }
        assistantReply = AssistantReply(id: request.id, action: action, state: .waiting, text: "正在整理最近的对话…")
        requestAssistant(request) { [weak self] reply in
            guard self?.assistantReply?.id == reply.id else { return }
            self?.assistantReply = reply
        }
    }

    func askPresetAssistant() { askAssistant(.preset) }

    func askCustomAssistant(minutes: Int, question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let clamped = min(180, max(1, minutes))
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
        guard let request = AssistantRequest(action: AssistantAction.custom.rawValue, id: String(id), minutes: clamped, question: trimmed) else { return }
        assistantReply = AssistantReply(id: request.id, action: .custom, state: .waiting, text: "正在整理最近 \(clamped) 分钟的对话…")
        requestAssistant(request) { [weak self] reply in
            guard self?.assistantReply?.id == reply.id else { return }
            self?.assistantReply = reply
        }
    }

    private func requestAssistant(_ request: AssistantRequest, deliver: @escaping (AssistantReply) -> Void) {
        var reasoning: String?
        func reply(_ state: AssistantReply.State, _ text: String) {
            deliver(AssistantReply(id: request.id, action: request.action, state: state, text: text, reasoning: reasoning))
        }
        guard !terminating, !assistantBusy else { reply(.error, "已有一条问答在处理，请稍后再试。"); return }
        let configuration = assistantSettings
        if request.action == .preset && configuration.presetPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reply(.error, "请先在「会议助手」设置中填写预设提示词。"); return
        }
        guard configuration.configured else { reply(.error, "请先在 Mac 的「问答大模型设置」填写并保存接口。"); return }
        let context: [TranslationContextTurn]
        let background: [TranslationContextTurn]
        let minutes = request.minutes ?? 10
        let contextJobs: [AudioJob] = if let cutoff = mainDisplayClearedAt {
            jobs.filter { $0.created > cutoff }
        } else {
            jobs
        }
        if request.action == .preset {
            context = configuration.presetScope == .sentences
                ? AssistantContext.recentSentences(from: contextJobs, count: configuration.presetCount)
                : AssistantContext.window(from: contextJobs, minutes: configuration.presetCount)
            background = []
            guard !context.isEmpty else { reply(.error, "所选范围内还没有正式字幕。"); return }
        } else if request.action == .custom {
            guard let question = request.question, !question.isEmpty else { reply(.error, "请先输入要提问的问题。"); return }
            context = AssistantContext.window(from: contextJobs, minutes: minutes, at: Date())
            background = []
            guard !context.isEmpty else { reply(.error, "最近 \(minutes) 分钟内还没有正式字幕，可以调大时间范围后再试。"); return }
        } else {
            let snapshot = AssistantContext.snapshot(from: contextJobs, session: isRunning ? sessionID : nil, at: Date())
            context = snapshot.target
            background = snapshot.background
            guard !context.isEmpty else { reply(.error, "等有正式字幕后，再使用会议助手。"); return }
        }
        let language = captureSettings?.language ?? jobs.last(where: { $0.deletedAt == nil })?.language ?? settings.language
        let targetLanguage = settings.targetLanguage
        assistantBusy = true
        reply(.waiting, request.action == .custom ? "正在整理最近 \(minutes) 分钟的对话…" : "正在整理最近的对话…")
        assistantTask = Task {
            defer { assistantBusy = false; assistantTask = nil }
            do {
                let account = try configuration.keyAccountForEndpoint()
                let key = try await Task.detached { try SecretStore.read(account) }.value
                try Task.checkCancellation()
                let output = try await MeetingAssistantClient(settings: configuration, key: key).respond(
                    to: request.action, context: context, language: language, targetLanguage: targetLanguage,
                    background: background, question: request.question, minutes: request.action == .preset && configuration.presetScope == .minutes ? configuration.presetCount : request.minutes
                ) { progress in
                    guard !Task.isCancelled, progress != reasoning else { return }
                    reasoning = progress
                    reply(.waiting, "正在等待正式回答…")
                }
                try Task.checkCancellation()
                reasoning = output.reasoning
                reply(.ready, output.text)
            } catch is CancellationError {
                reply(.error, "这次问答已取消。")
            } catch let error as BridgeError {
                reply(.error, error.localizedDescription)
            } catch {
                reply(.error, "问答暂时未完成，请检查连接后再试。")
            }
        }
    }

    func testPreTranslateAPI() {
        guard !settings.liveTranslateEnabled else { return }
        guard preTranslateKeyReady else { preTranslateAPIResult = "请先完成钥匙串授权，或填写新的预翻译密钥。"; return }
        checkingPreTranslateAPI = true; preTranslateAPIResult = "正在测试预翻译连接…"
        let pre = settings.preTranslationSettings
        let key = pre.provider == .googleCloud ? googleKey : preTranslateCustomKey
        let client = TranslationClient(settings: pre, key: key)
        let source: MeetingLanguage = settings.targetLanguage == .english ? .korean : .english
        let sample = source == .korean ? "회의는 아홉 시에 시작합니다." : "The meeting starts at nine."
        Task {
            do { preTranslateAPIResult = "预翻译连接成功：" + (try await client.translate(sample, language: source.rawValue)) }
            catch { preTranslateAPIResult = error.localizedDescription }
            checkingPreTranslateAPI = false
        }
    }
    func testAPI() {
        guard !settings.liveTranslateEnabled else { return }
        guard providerKeyReady else { apiResult = "请先完成钥匙串授权，或填写新的密钥。"; return }
        checkingAPI = true; apiResult = "正在测试…"
        let client = TranslationClient(settings: settings, key: settings.provider == .googleCloud ? googleKey : customKey)
        let source: MeetingLanguage = settings.targetLanguage == .english ? .korean : .english
        let sample = source == .korean ? "회의는 아홉 시에 시작합니다." : "The meeting starts at nine."
        Task {
            do { apiResult = "连接成功：" + (try await client.translate(sample, language: source.rawValue)) }
            catch { apiResult = error.localizedDescription }
            checkingAPI = false
        }
    }
    func checkRecognitionSupport() {
        if settings.recognitionEngine.isCloudStreaming {
            let region = settings.cloudASRRegion
            if aliyunKey(for: region).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                recognitionInfo = "请先填写并保存阿里云\(region.shortTitle) API Key。"
            } else if (try? region.cloudASRURL(workspaceID: settings.aliyunWorkspaceID(for: region))) == nil {
                recognitionInfo = "阿里云\(region.shortTitle) Workspace ID 格式无效。"
            } else {
                recognitionInfo = "\(region.shortTitle)配置已就绪，开始收音时连接。"
            }
            return
        }
        guard settings.recognitionEngine == .apple else {
            refreshLocalModels()
            let engine = settings.recognitionEngine
            if !engine.supports(settings.language) { recognitionInfo = "此模型针对韩语训练，请选择韩语作为原文语言。" }
            else { recognitionInfo = installedLocalModels.contains(engine) ? "\(engine.rawValue) 已安装。" : "请先下载或导入 \(engine.rawValue)。" }
            return
        }
        let language = settings.language
        let name = MeetingLanguage.sourceName(language)
        Task {
            let info: String
            if #available(macOS 26.0, *), let status = await ModernSpeech.assetStatus(language), status != .unsupported {
                info = status == .installed ? "Apple 本机\(name)资源已安装。" : "Apple 本机\(name)资源尚未就绪，可手动下载。"
            } else {
                let local = SFSpeechRecognizer(locale: Locale(identifier: language))?.supportsOnDeviceRecognition == true
                info = local ? "这台 Mac 支持 Apple 本机\(name)识别。" : "这台 Mac 暂不支持 Apple 本机\(name)识别，可使用 Whisper。"
            }
            guard settings.language == language, settings.recognitionEngine == .apple, !installingAppleLanguage else { return }
            recognitionInfo = info
        }
    }
    func selectSourceLanguage(_ language: String) {
        guard !languageSelectionLocked else { return }
        settings.language = language
        recognitionInfo = ""
        settings.save()
    }
    func selectTargetLanguage(_ language: MeetingLanguage) {
        guard !languageSelectionLocked else { return }
        settings.targetLanguage = language
        settings.save()
    }
    func openAppleLanguageSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
        if !NSWorkspace.shared.open(url) { recognitionInfo = "请手动打开「系统设置 → 键盘 → 听写」。" }
    }
    func installAppleLanguage() {
        guard #available(macOS 26.0, *), settings.recognitionEngine == .apple, !installingAppleLanguage, !isRunning, !isStarting, !isStopping else { return }
        let language = settings.language
        let name = MeetingLanguage.sourceName(language)
        installingAppleLanguage = true
        recognitionInfo = "正在准备 Apple 本机\(name)资源…"
        Task {
            defer { installingAppleLanguage = false }
            do {
                if try await ModernSpeech.installLanguage(language) {
                    recognitionInfo = "Apple 本机\(name)资源已安装。"
                } else {
                    recognitionInfo = "暂时无法准备\(name)本机识别资源，请检查语言支持。"
                }
            } catch {
                recognitionInfo = "Apple 本机\(name)资源准备失败：\(error.localizedDescription)"
            }
        }
    }
    private var sessionMetaURL: URL? {
        store?.root.appendingPathComponent("sessions.json")
    }
    private func loadSessionMetas(from root: URL) {
        let url = root.appendingPathComponent("sessions.json")
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([MeetingSessionMeta].self, from: data) else { return }
        sessionMetas = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }
    private func saveSessionMetas() {
        guard let url = sessionMetaURL else { return }
        let list = Array(sessionMetas.values)
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: url, options: .atomic)
        }
    }
    private func recordSessionStart(id: UUID, at date: Date) {
        sessionMetas[id] = MeetingSessionMeta(id: id, startedAt: date, endedAt: nil)
        saveSessionMetas()
    }
    private func recordSessionEnd(id: UUID, at date: Date) {
        if var meta = sessionMetas[id] {
            meta.endedAt = max(meta.startedAt, date)
            sessionMetas[id] = meta
        } else if let start = startedAt {
            sessionMetas[id] = MeetingSessionMeta(id: id, startedAt: start, endedAt: max(start, date))
        }
        saveSessionMetas()
    }

    var hasAnyHistoryRecords: Bool {
        jobs.contains { !$0.original.isEmpty || ($0.deletedAt == nil && $0.stage != .done) }
    }
    var meetingSessions: [MeetingSessionSummary] {
        var groups: [UUID: (first: Date, last: Date, count: Int, pending: Int, preview: String)] = [:]
        for job in jobs {
            let activePending = job.deletedAt == nil && job.stage != .done
            guard !job.original.isEmpty || activePending else { continue }
            let sample = !job.translated.isEmpty ? job.translated : job.original
            if var existing = groups[job.sessionID] {
                if job.created < existing.first { existing.first = job.created }
                if job.created > existing.last { existing.last = job.created }
                existing.count += 1
                if activePending { existing.pending += 1 }
                if existing.preview.isEmpty && !sample.isEmpty { existing.preview = sample }
                groups[job.sessionID] = existing
            } else {
                groups[job.sessionID] = (job.created, job.created, 1, activePending ? 1 : 0, sample)
            }
        }
        let now = Date()
        return groups.map { id, info in
            let meta = sessionMetas[id]
            let ongoing = isRunning && id == sessionID
            let start = meta?.startedAt ?? info.first
            let end = ongoing ? now : max(start, meta?.endedAt ?? info.last)
            return MeetingSessionSummary(id: id, startedAt: start, endedAt: end,
                                         count: info.count, preview: info.preview,
                                         isOngoing: ongoing, pendingCount: info.pending)
        }.sorted { $0.startedAt > $1.startedAt }
    }

    func jobsForSession(_ id: UUID) -> [AudioJob] {
        jobs.filter { $0.sessionID == id && (!$0.original.isEmpty || ($0.deletedAt == nil && $0.stage != .done)) }
    }

    func removeSession(_ id: UUID) {
        let ids = Set(jobs.filter { $0.sessionID == id }.map(\.id))
        guard !ids.isEmpty else { return }
        permanentlyDeleteRecords(ids)
        sessionMetas.removeValue(forKey: id)
        saveSessionMetas()
    }

    func permanentlyDeleteRecords(_ ids: Set<UUID>) {
        guard storageHealthy, !ids.isEmpty else { return }
        let removed = jobs.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let old = jobs
        if let store {
            for job in removed { try? store.permanentlyRemoveAudio(job) }
        }
        jobs.removeAll { ids.contains($0.id) }
        guard persist() else { jobs = old; return }
        for job in removed { releaseAudio(job.id) }
        spokenOrder.removeAll { ids.contains($0) }
        spoken.remove(ids)
        if let id = recognitionJobID, ids.contains(id) { recognitionTask?.cancel() }
        for id in ids {
            translationTasks[id]?.cancel()
            refiningTasks[id]?.cancel(); refiningTasks.removeValue(forKey: id)
            releaseRefinableAudio(id)
        }
        if let draftCaption, ids.contains(draftCaption.id) { self.draftCaption = nil; draftText = "" }
        publishPhone()
        notice = "已永久删除 \(removed.count) 段记录。"
    }

    func permanentlyClearAllHistory() {
        guard storageHealthy, !jobs.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "永久清空全部会议记录？"
        alert.informativeText = "将永久删除全部 \(meetingSessions.count) 场会议（共 \(jobs.count) 条数据库记录及对应音频），之后无法撤销。"
        alert.addButton(withTitle: "取消"); alert.addButton(withTitle: "永久清空")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        let ids = Set(jobs.map(\.id))
        permanentlyDeleteRecords(ids)
        sessionMetas.removeAll()
        saveSessionMetas()
    }

    func exportSession(_ id: UUID) {
        let sessionJobs = jobsForSession(id)
        guard !sessionJobs.isEmpty else { return }
        let start = sessionMetas[id]?.startedAt ?? sessionJobs.first?.created ?? Date()
        exportJobs(sessionJobs, startedAt: start, includeArchived: true)
    }

    func exportCurrentView() {
        let targetJobs = jobs.filter { isVisibleOnMainDisplay($0) }
        guard !targetJobs.isEmpty else { return }
        let start = startedAt ?? targetJobs.first?.created ?? Date()
        exportJobs(targetJobs, startedAt: start, includeArchived: false)
    }

    func export() {
        let start = startedAt ?? meetingSessions.first?.startedAt ?? Date()
        exportJobs(jobs, startedAt: start, includeArchived: true)
    }

    func clearMainDisplay() {
        previousMainDisplayClearedAt = mainDisplayClearedAt
        let now = Date()
        mainDisplayClearedAt = now
        canUndoClearMainDisplay = true
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "mainDisplayClearedAt")
        assistantReply = nil; assistantTask?.cancel()
        clearPendingLiveDraft()
        cancelDraftPreTranslation()
        previewTask?.cancel(); draftCaption = nil; draftText = ""; draftWindowID = nil; draftStability = DraftStability()
        spokenOrder.removeAll(); liveSpokenPrefixes.removeAll(); liveSpokenCompleted.removeAll()
        mainCaptionLimit = Self.captionPageSize
        floatingCaptionLimit = Self.captionPageSize
        publishPhone()
        notice = "已清空当前界面上下文，历史记录仍保留在「会议记录」中。"
    }

    func undoClearMainDisplay() {
        guard canUndoClearMainDisplay else { return }
        mainDisplayClearedAt = previousMainDisplayClearedAt
        previousMainDisplayClearedAt = nil
        canUndoClearMainDisplay = false
        if let restored = mainDisplayClearedAt {
            UserDefaults.standard.set(restored.timeIntervalSince1970, forKey: "mainDisplayClearedAt")
        } else {
            UserDefaults.standard.removeObject(forKey: "mainDisplayClearedAt")
        }
        publishPhone()
        notice = "已恢复刚才清空的主界面记录。"
    }

    private func exportJobs(_ targetJobs: [AudioJob], startedAt: Date, includeArchived: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = MeetingSessionSummary.exportFilename(startedAt: startedAt)
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = TranscriptExport.render(targetJobs, includeArchived: includeArchived)
        do { try text.write(to: url, atomically: true, encoding: .utf8); notice = "会议记录已导出。" }
        catch { notice = "导出失败：\(error.localizedDescription)" }
    }
    func openDataFolder() { if let store { NSWorkspace.shared.open(store.root) } }
    func exportDiagnostics() {
        guard let diagnostics else { notice = "故障记录暂不可用。"; return }
        diagnostics.record(.userMarker)
        let panel = NSSavePanel()
        panel.title = "导出故障记录"
        panel.message = "包含应用版本、运行事件和可用的卡顿采样。"
        panel.nameFieldStringValue = "听桥故障记录-\(Date().formatted(.iso8601.year().month().day())).txt"
        panel.allowedContentTypes = [.plainText]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let report = try await diagnostics.report()
                    try report.write(to: url, atomically: true, encoding: .utf8)
                    self.notice = "故障记录已导出。"
                } catch {
                    self.notice = "无法导出故障记录。"
                }
            }
        }
    }
    func refreshTerminology() async {
        guard let terminologyService else { return }
        let result = await terminologyService.load()
        terminologyCount = result.0; terminologyInfo = result.1
        terminologySourceInfo = await terminologyService.sourceSummary
        terminologyDomainIDs = await terminologyService.availableDomains()
        if settings.useTerminology { await terminologyService.prepare(source: MeetingLanguage(rawValue: settings.language)?.translationCode ?? settings.language) }
    }
    func reloadTerminology() {
        guard !terminologyLoading, let terminologyService else { return }
        terminologyLoading = true
        Task {
            defer { terminologyLoading = false }
            _ = await terminologyService.reload()
            await refreshTerminology()
        }
    }
    func importTerminology() {
        guard !terminologyLoading, let terminologyService else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        panel.message = "导入用户自定义词库，优先于 Wikidata 与内置词条；同 ID 或同领域的相同英文标准词覆盖低优先级版本。替换前会保留本地备份。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        terminologyLoading = true
        Task {
            defer { terminologyLoading = false }
            do { terminologyCount = try await terminologyService.importLibrary(url); terminologyInfo = "词库已导入；仅检索出的少量术语会发送给支持提示的翻译服务。" }
            catch { terminologyInfo = "导入失败，原词库未覆盖：\(error.localizedDescription)" }
        }
    }
    func exportTerminology() {
        guard !terminologyLoading, let terminologyService else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "听桥专业术语库.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        terminologyLoading = true
        Task {
            defer { terminologyLoading = false }
            do { let data = try await terminologyService.exportLibrary(); try data.write(to: url, options: .atomic); terminologyInfo = "已导出完整词库，可编辑后重新导入。" }
            catch { terminologyInfo = "导出失败：\(error.localizedDescription)" }
        }
    }
    func clearHistory() {
        guard !isClearing, !visibleJobs.isEmpty || draftCaption != nil else { return }
        Task { await clearRecords() }
    }
    func clearRecords() async {
        guard !isClearing, storageHealthy else { return }
        isClearing = true
        assistantReply = nil; assistantTask?.cancel()
        defer { isClearing = false }
        // Advance before awaiting the capture queue: old queued callbacks cannot return.
        captureEpoch = UUID(); sessionID = UUID()
        clearPendingLiveDraft()
        cancelDraftPreTranslation()
        previewTask?.cancel(); draftCaption = nil; draftText = ""; draftWindowID = nil; draftStability = DraftStability()
        mainCaptionLimit = Self.captionPageSize
        floatingCaptionLimit = Self.captionPageSize
        let ids = Set(visibleJobs.map(\.id))
        removeRecords(ids)
        await capture?.discardPendingAudio(epoch: captureEpoch)
    }
    func removeRecords(_ ids: Set<UUID>) {
        guard storageHealthy else { return }
        let old = jobs, date = Date()
        for index in jobs.indices where ids.contains(jobs[index].id) && jobs[index].deletedAt == nil {
            jobs[index].deletedAt = date
        }
        guard persist() else { jobs = old; return }
        spokenOrder.removeAll { ids.contains($0) }
        spoken.remove(ids)
        if let id = recognitionJobID, ids.contains(id) { recognitionTask?.cancel() }
        for id in ids {
            translationTasks[id]?.cancel()
            refiningTasks[id]?.cancel(); refiningTasks.removeValue(forKey: id)
            releaseRefinableAudio(id)
        }
        if let draftCaption, ids.contains(draftCaption.id) { self.draftCaption = nil; draftText = "" }
        stylePreview = false
        notice = "记录已清空，可点击“撤销清空”恢复。"
        publishPhone()
    }
    func undoClear() {
        guard storageHealthy, let date = jobs.compactMap(\.deletedAt).max() else { return }
        let old = jobs
        for index in jobs.indices where jobs[index].deletedAt == date {
            jobs[index].deletedAt = nil
            jobs[index].retryAfter = .distantPast
        }
        guard persist() else { jobs = old; return }
        notice = "已恢复上一次清除的记录。"; publishPhone(); pump()
    }
    func purgeDeleted() {
        guard storageHealthy, deletedCount > 0 else { return }
        let alert = NSAlert()
        alert.messageText = "永久删除最近清除的记录？"
        alert.informativeText = "将删除 \(deletedCount) 段记录和对应音频，之后无法撤销。"
        alert.addButton(withTitle: "取消"); alert.addButton(withTitle: "永久删除")
        guard alert.runModal() == .alertSecondButtonReturn, let store else { return }
        do {
            for job in jobs where job.deletedAt != nil { try store.permanentlyRemoveAudio(job) }
            let old = jobs; jobs.removeAll { $0.deletedAt != nil }
            guard persist() else { jobs = old; return }
            for job in old where job.deletedAt != nil { releaseAudio(job.id) }
            notice = "最近清除的记录已永久删除。"
        } catch { notice = "删除音频失败，记录已保留：\(error.localizedDescription)" }
    }
    func acceptWindow(_ window: SpeechWindow, epoch: UUID, settings: AppSettings) {
        guard epoch == captureEpoch else { try? FileManager.default.removeItem(at: window.url); return }
        if window.isFinal {
            finalizedWindows.insert(window.id)
            if finalizedWindows.count > 256 { finalizedWindows = [window.id] }
            let preview = draftCaption?.id == window.id ? draftCaption?.original : nil
            let carriedPreTranslation = draftCaption?.id == window.id ? (draftCaption?.translated ?? "") : ""
            cancelDraftPreTranslation()
            // Journal the same row before retiring the draft, so there is no gap.
            acceptCapturedAudio(url: window.url, date: window.date, overlap: window.overlap, epoch: epoch, settings: settings, id: window.id, preview: preview, carriedTranslation: carriedPreTranslation, window: window)
            if draftWindowID == window.id { draftCaption = nil; draftText = "" }
            return
        }
        // Drop superseded preview work, never final audio. Final jobs have priority.
        guard isRunning, !isRecoveringPipeline, !previewActive, !recognitionActive, Date() >= previewCooldown,
              !jobs.contains(where: { $0.deletedAt == nil && $0.stage == .recognize }) else {
            try? FileManager.default.removeItem(at: window.url); return
        }
        previewActive = true
        if draftWindowID != window.id { draftWindowID = window.id; draftStability = DraftStability() }
        let began = Date()
        let generation = pipelineGeneration
        previewTask = Task {
            defer {
                try? FileManager.default.removeItem(at: window.url)
                previewActive = false; previewTask = nil
                previewCooldown = Date().addingTimeInterval(max(1, Date().timeIntervalSince(began)))
                pump()
            }
            do {
                diagnostics?.record(.previewStart, id: window.id)
                let result = try await speech.recognizeResult(url: window.url, language: settings.language, localOnly: settings.localRecognition, engine: settings.recognitionEngine, withTimestamps: window.overlap, pcm: window.pcm)
                guard !Task.isCancelled, generation == pipelineGeneration else { return }
                diagnostics?.record(.previewResult, id: window.id)
                lastRecognitionAt = Date()
                _ = commitPreview(result, window: window, epoch: epoch)
            } catch {
                if !Task.isCancelled { diagnostics?.record(.previewFailure, id: window.id, code: (error as NSError).code) }
            }
        }
    }
    private func recognitionText(_ result: RecognitionResult, for job: AudioJob) throws -> String {
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !RepeatedText.containsRun(text) else { throw BridgeError("识别内容疑似重复。") }
        guard job.overlap, job.recognitionFailures == 0, !text.isEmpty else { return text }
        let previous = jobs.last { earlier in
            guard earlier.id != job.id, earlier.deletedAt == nil, earlier.created < job.created,
                  !earlier.original.isEmpty, !RepeatedText.containsRun(earlier.original) else { return false }
            if let timeline = job.audioTimelineID { return earlier.audioTimelineID == timeline }
            return earlier.sessionID == job.sessionID
        }
        guard let previous else { return text }
        var shared = job.effectiveContextSampleCount
        if let start = job.audioStartSample, let end = previous.audioEndSample {
            shared = max(0, min(shared, Int(end - start)))
        }
        guard shared > 0 else { return text }
        let maximumDuration = Double(job.effectiveContextSampleCount + (job.newAudioSampleCount ?? 160000)) / 16000
        guard let resolved = RecognitionBoundary.resolve(RecognitionResult(text: text, spans: result.spans), previous: previous.original,
            sharedSamples: shared, maximumDuration: maximumDuration) else { throw BridgeError("正在确认接续音频中的新内容。") }
        return resolved
    }
    nonisolated static func skipsRecognition(_ text: String, language: String) -> Bool {
        guard language == MeetingLanguage.korean.rawValue else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "감사합니다." { return true }
        let compact = trimmed.precomposedStringWithCanonicalMapping.lowercased()
            .filter { !$0.isWhitespace && !$0.isPunctuation }
        if compact.contains("mbc뉴스김성현입니다") { return true }
        return false
    }
    private func skipsRecognition(_ text: String, language: String) -> Bool {
        Self.skipsRecognition(text, language: language)
    }

    @discardableResult func commitPreview(_ text: String, window: SpeechWindow, epoch: UUID) -> Bool {
        commitPreview(RecognitionResult(text: text), window: window, epoch: epoch)
    }
    @discardableResult func commitPreview(_ result: RecognitionResult, window: SpeechWindow, epoch: UUID) -> Bool {
        guard epoch == captureEpoch, !finalizedWindows.contains(window.id), !result.text.isEmpty else { return false }
        var draft = AudioJob(id: window.id, sessionID: sessionID, created: window.date, audioFile: window.url.lastPathComponent,
            language: captureSettings?.language ?? settings.language, localRecognition: settings.localRecognition, overlap: window.overlap)
        draft.contextSampleCount = window.contextSampleCount; draft.audioStartSample = window.audioStartSample
        draft.newAudioSampleCount = Int((window.duration * 16000).rounded()); draft.audioTimelineID = window.audioTimelineID
        guard !skipsRecognition(result.text, language: draft.language),
              let text = try? recognitionText(result, for: draft), !text.isEmpty,
              !skipsRecognition(text, language: draft.language) else { return false }
        if draftWindowID != window.id { draftWindowID = window.id; draftStability = DraftStability() }
        draftText = draftStability.update(text)
        let carried = draftCaption?.id == window.id ? (draftCaption?.translated ?? "") : ""
        draftCaption = Caption(isDraft: true, id: window.id, date: window.date, original: draftText, translated: carried)
        capture?.setComplete(MeetingRules.looksComplete(text, language: captureSettings?.language ?? settings.language), id: window.id)
        publishPhone()
        scheduleDraftPreTranslation(id: window.id, text: draftText, language: draft.language, targetLanguage: settings.targetLanguage)
        return true
    }
    func acceptCapturedAudio(url: URL, date: Date, overlap: Bool, epoch: UUID, settings: AppSettings, id: UUID = UUID(), preview: String? = nil, carriedTranslation: String = "", window: SpeechWindow? = nil) {
        guard epoch == captureEpoch else { try? FileManager.default.removeItem(at: url); return }
        if let pcm = window?.pcm {
            if let old = pendingAudio.updateValue(pcm, forKey: id) { pendingAudioBytes -= old.count }
            pendingAudioBytes += pcm.count
        }
        var job = AudioJob(id: id, sessionID: sessionID, created: date, audioFile: url.lastPathComponent, language: settings.language,
            localRecognition: settings.localRecognition, targetLanguage: settings.targetLanguage, recognitionEngine: settings.recognitionEngine,
            terminologyDomains: settings.terminologyDomains, previewText: preview, overlap: overlap)
        if !carriedTranslation.isEmpty {
            job.translated = carriedTranslation
            job.needsFinalTranslation = true
        }
        if let window {
            job.contextSampleCount = window.contextSampleCount; job.audioStartSample = window.audioStartSample
            job.newAudioSampleCount = Int((window.duration * 16000).rounded()); job.audioTimelineID = window.audioTimelineID
        }
        jobs.append(job)
        if isRunning && spoken.enabled { spokenOrder.append(id) }
        if window?.pcm == nil { persist() }
        publishPhone(); pump()
        if isRunning, pendingAudioBytes >= Self.audioMemoryLimit {
            notice = "待识别音频暂存已满，已停止收音。可重试待处理内容，或清除不需要的片段。"
            stop()
        }
    }

    private func releaseAudio(_ id: UUID) {
        if let pcm = pendingAudio.removeValue(forKey: id) { pendingAudioBytes -= pcm.count }
    }
    private func storeRefinableAudio(_ pcm: Data, for id: UUID) {
        guard !pcm.isEmpty, pcm.count <= Self.maxRefinableAudioBytes else { return }
        if let old = refinableAudio.removeValue(forKey: id) { refinableAudioBytes -= old.count }
        while refinableAudioBytes + pcm.count > Self.refinableAudioLimit, let firstKey = refinableAudio.keys.first {
            if let dropped = refinableAudio.removeValue(forKey: firstKey) { refinableAudioBytes -= dropped.count }
        }
        refinableAudio[id] = pcm
        refinableAudioBytes += pcm.count
    }
    private func releaseRefinableAudio(_ id: UUID) {
        if let pcm = refinableAudio.removeValue(forKey: id) { refinableAudioBytes -= pcm.count }
    }
    private func clearAllRefinableAudio() {
        refiningTasks.values.forEach { $0.cancel() }
        refiningTasks.removeAll()
        refinableAudio.removeAll()
        refinableAudioBytes = 0
    }
    private static func isIncompleteClause(_ text: String, language: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if MeetingRules.looksComplete(trimmed, language: language) { return false }
        let withoutTrailingIndex = trimmed.trimmingCharacters(in: .decimalDigits.union(.whitespaces))
        if !withoutTrailingIndex.isEmpty, withoutTrailingIndex != trimmed,
           MeetingRules.looksComplete(withoutTrailingIndex, language: language) {
            return false
        }
        return true
    }
    private static func joinClauses(_ left: String, _ right: String, language: String) -> String {
        let a = left.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = right.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if language.hasPrefix("zh") || language.hasPrefix("ja") { return a + b }
        return a + " " + b
    }
    func finalizeProvisionalJobs(now: Date = Date(), force: Bool = false) {
        var changed = false
        for index in jobs.indices where jobs[index].deletedAt == nil && jobs[index].isProvisional == true {
            guard force || now.timeIntervalSince(jobs[index].created) >= Self.provisionalTimeout else { continue }
            let id = jobs[index].id
            jobs[index].isProvisional = nil
            releaseRefinableAudio(id)
            if jobs[index].needsFinalTranslation == true || jobs[index].stage == .translate {
                jobs[index].needsFinalTranslation = nil
                jobs[index].stage = .translate
                jobs[index].retryAfter = .distantPast
                jobs[index].attempts = 0
            }
            changed = true
        }
        if changed {
            persist()
            publishPhone()
            drainSpokenTranslations()
        }
    }
    private func refineMergedAudio(_ combinedPCM: Data, for id: UUID, language: String, localOnly: Bool, engine: RecognitionEngine, generation: Int?) {
        refiningTasks[id]?.cancel()
        guard let store else { return }
        refiningTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer { self.refiningTasks.removeValue(forKey: id); self.pump() }
            do {
                let dummyURL = store.audio.appendingPathComponent("\(id.uuidString)-refine.wav")
                let result = try await self.speech.recognizeResult(url: dummyURL, language: language, localOnly: localOnly, engine: engine, retry: false, skipSamples: 0, withTimestamps: false, pcm: combinedPCM)
                guard !Task.isCancelled, generation == nil || generation == self.pipelineGeneration else { return }
                let refined = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let idx = self.jobs.firstIndex(where: { $0.id == id && $0.deletedAt == nil }) else { return }
                if !refined.isEmpty, !RepeatedText.containsRun(refined), !Self.skipsRecognition(refined, language: language) {
                    self.jobs[idx].original = refined
                }
                self.jobs[idx].isProvisional = nil
                self.jobs[idx].needsFinalTranslation = nil
                self.jobs[idx].stage = self.jobs[idx].language == self.jobs[idx].resolvedTargetLanguage.rawValue ? .done : .translate
                if self.jobs[idx].stage == .done { self.jobs[idx].translated = self.jobs[idx].original }
                self.jobs[idx].attempts = 0
                self.jobs[idx].retryAfter = .distantPast
                self.persist()
                self.publishPhone()
            } catch {
                guard !Task.isCancelled, let idx = self.jobs.firstIndex(where: { $0.id == id && $0.deletedAt == nil }) else { return }
                // Fallback gracefully to the already-merged text if audio re-recognition fails.
                self.jobs[idx].isProvisional = nil
                self.jobs[idx].needsFinalTranslation = nil
                self.jobs[idx].stage = self.jobs[idx].language == self.jobs[idx].resolvedTargetLanguage.rawValue ? .done : .translate
                self.jobs[idx].attempts = 0
                self.jobs[idx].retryAfter = .distantPast
                self.persist()
                self.publishPhone()
            }
        }
    }
    @discardableResult func commitRecognition(_ text: String, for id: UUID, generation: Int? = nil) -> Bool {
        commitRecognition(RecognitionResult(text: text), for: id, generation: generation)
    }
    @discardableResult func commitRecognition(_ result: RecognitionResult, for id: UUID, generation: Int? = nil) -> Bool {
        guard generation == nil || generation == pipelineGeneration else { return false }
        guard let index = jobs.firstIndex(where: { $0.id == id && $0.deletedAt == nil && $0.stage == .recognize }) else { return false }
        if RepeatedText.containsRun(result.text) {
            jobs[index].recognitionSuspected = true
            failed(id, error: BridgeError("识别内容疑似重复。")); return false
        }
        let language = jobs[index].language
        let resolved: String
        do {
            resolved = skipsRecognition(result.text, language: language) ? result.text
                : try recognitionText(result, for: jobs[index])
        }
        catch { failed(id, error: error); return false }
        if resolved.isEmpty, jobs[index].recognitionFailures > 0 || jobs[index].previewText?.isEmpty == false {
            failed(id, error: BridgeError("识别未返回可用文字。")); return false
        }
        let text = skipsRecognition(resolved, language: language) ? "" : resolved
        let rawPCM = pendingAudio[id]
        let skipBytes = jobs[index].overlap ? min(rawPCM?.count ?? 0, jobs[index].effectiveContextSampleCount * 2) : 0
        let newPCM = rawPCM.map { skipBytes > 0 ? Data($0.dropFirst(skipBytes)) : $0 } ?? Data()

        // Check if we can merge this segment into an immediately preceding provisional half-sentence.
        if !text.isEmpty,
           let prevIndex = jobs[..<index].lastIndex(where: { $0.deletedAt == nil }),
           jobs[prevIndex].isProvisional == true,
           jobs[prevIndex].sessionID == jobs[index].sessionID,
           jobs[prevIndex].language == language,
           Date().timeIntervalSince(jobs[prevIndex].created) <= Self.provisionalTimeout,
           (jobs[prevIndex].provisionalMergeCount ?? 0) < 2 {
            let prevID = jobs[prevIndex].id
            let mergedText = Self.joinClauses(jobs[prevIndex].original, text, language: language)
            let mergeCount = (jobs[prevIndex].provisionalMergeCount ?? 0) + 1
            let prevPCM = refinableAudio[prevID]
            let combinedPCM: Data? = {
                guard let prevPCM, !newPCM.isEmpty, prevPCM.count + newPCM.count <= Self.maxRefinableAudioBytes else { return nil }
                var data = Data(capacity: prevPCM.count + newPCM.count)
                data.append(prevPCM)
                data.append(newPCM)
                return data
            }()
            let looksComplete = !Self.isIncompleteClause(text, language: language) || mergeCount >= 2 || (combinedPCM?.count ?? 0) >= 16_000 * 2 * 18
            let sameLanguage = language == jobs[prevIndex].resolvedTargetLanguage.rawValue
            translationTasks[prevID]?.cancel()
            jobs[prevIndex].original = mergedText
            jobs[prevIndex].provisionalMergeCount = mergeCount
            jobs[prevIndex].isProvisional = looksComplete ? nil : true
            jobs[prevIndex].needsFinalTranslation = nil
            // Remove absorbed child job cleanly without triggering Undo Clear.
            let absorbed = jobs.remove(at: index)
            spokenOrder.removeAll { $0 == absorbed.id }
            if pendingAudio[absorbed.id] != nil { releaseAudio(absorbed.id) }
            else { store?.removeAudio(absorbed) }
            if looksComplete {
                releaseRefinableAudio(prevID)
                if let combinedPCM, backgroundWorkEnabled && isRunning {
                    jobs[prevIndex].stage = .done // hold translation until full-audio refinement finishes
                    persist(); publishPhone()
                    refineMergedAudio(combinedPCM, for: prevID, language: language, localOnly: jobs[prevIndex].localRecognition, engine: jobs[prevIndex].recognitionEngine ?? settings.recognitionEngine, generation: generation)
                    return true
                }
                jobs[prevIndex].stage = sameLanguage ? .done : .translate
                if sameLanguage { jobs[prevIndex].translated = mergedText }
            } else {
                if let combinedPCM { storeRefinableAudio(combinedPCM, for: prevID) }
                jobs[prevIndex].stage = sameLanguage ? .done : .translate
                if sameLanguage { jobs[prevIndex].translated = mergedText }
            }
            jobs[prevIndex].attempts = 0; jobs[prevIndex].retryAfter = .distantPast; jobs[prevIndex].error = ""
            persist(); publishPhone(); return true
        }

        jobs[index].original = text
        jobs[index].previewText = nil; jobs[index].recognitionSuspected = false
        jobs[index].stage = text.isEmpty ? .done : .translate
        jobs[index].attempts = 0; jobs[index].repetitionRetries = nil; jobs[index].error = ""
        let sameLanguage = language == jobs[index].resolvedTargetLanguage.rawValue
        if !text.isEmpty && isRunning && !sameLanguage && Self.isIncompleteClause(text, language: language) && newPCM.count <= 16_000 * 2 * 14 {
            jobs[index].isProvisional = true
            jobs[index].provisionalMergeCount = 0
            if !newPCM.isEmpty { storeRefinableAudio(newPCM, for: id) }
        }
        if persist() {
            if pendingAudio[id] != nil { releaseAudio(id) }
            else { store?.removeAudio(jobs[index]) }
        }
        publishPhone(); return true
    }
    @discardableResult func commitTranslation(_ text: String, for id: UUID, isPreTranslation: Bool = false, generation: Int? = nil) -> Bool {
        guard generation == nil || generation == pipelineGeneration else { return false }
        guard let index = jobs.firstIndex(where: { $0.id == id && $0.deletedAt == nil && $0.stage == .translate }) else { return false }
        if RepeatedText.containsTranslationRun(text) { recoverRepeatedTranslation(jobID: id); return false }
        jobs[index].translated = text; jobs[index].stage = .done; jobs[index].error = ""
        jobs[index].needsFinalTranslation = (isPreTranslation && jobs[index].isProvisional == true) ? true : nil
        persist(); publishPhone()
        drainSpokenTranslations()
        return true
    }

    func setSpokenEnabled(_ value: Bool) {
        spokenOrder.removeAll()
        spoken.setEnabled(value)
        if let liveTranslateClient = liveTranslateClient as? LiveTranslateClient {
            let epoch = spoken.externalEpoch
            Task { await liveTranslateClient.setAudioEnabled(value, audioEpoch: epoch) }
        }
    }

    private func enqueueLiveSpeech(id: UUID, text: String, language: MeetingLanguage, complete: Bool) {
        guard spoken.enabled, !spoken.externalAudioMode, !liveSpokenCompleted.contains(id) else { return }
        let prefix = liveSpokenPrefixes[id] ?? ""
        guard text.hasPrefix(prefix) else { return }
        let start = text.index(text.startIndex, offsetBy: prefix.count)
        var segmentStart = start
        var index = start
        while index < text.endIndex {
            let next = text.index(after: index)
            let character = text[index]
            if "。！？!?".contains(character) || (character == "." && next < text.endIndex && text[next].isWhitespace) {
                spoken.enqueueIncremental(captionID: id, text: String(text[segmentStart..<next]),
                    offsetInCaption: text[..<segmentStart].utf16.count, language: language)
                segmentStart = next
            }
            index = next
        }
        if complete && segmentStart < text.endIndex {
            spoken.enqueueIncremental(captionID: id, text: String(text[segmentStart...]),
                offsetInCaption: text[..<segmentStart].utf16.count, language: language)
            segmentStart = text.endIndex
        }
        liveSpokenPrefixes[id] = String(text[..<segmentStart])
        if complete { liveSpokenCompleted.insert(id) }
    }

    private func drainSpokenTranslations() {
        guard isRunning, spoken.enabled, !spoken.externalAudioMode else { return }
        guard captureSettings?.liveTranslationProvider != .soniox else { return }
        while let id = spokenOrder.first {
            guard let job = jobs.first(where: { $0.id == id && $0.deletedAt == nil }) else {
                spokenOrder.removeFirst()
                continue
            }
            guard job.stage == .done || job.stage == .blocked else { return }
            if job.stage == .done && (job.isProvisional == true || job.needsFinalTranslation == true) { return }
            spokenOrder.removeFirst()
            if job.stage == .done {
                spoken.offer(id: id, text: job.translated, language: job.resolvedTargetLanguage)
            }
        }
    }

    private func recoverRepeatedTranslation(jobID: UUID) {
        guard !terminating, !isRecoveringPipeline, storageHealthy,
              let index = jobs.firstIndex(where: { $0.id == jobID && $0.deletedAt == nil }) else { return }
        let retries = (jobs[index].translationRepetitionRetries ?? 0) + 1
        jobs[index].translationRepetitionRetries = retries
        jobs[index].retryAfter = Date().addingTimeInterval(2)
        jobs[index].error = "检测到译文异常重复，正在无旧上下文重试。"
        if retries > 1 {
            jobs[index].stage = .blocked
            jobs[index].error = "自动恢复后译文仍出现重复，原文已保留。可稍后点击重试待处理。"
            notice = jobs[index].error; persist(); publishPhone(); return
        }
        isRecoveringPipeline = true; pipelineGeneration += 1; pipelineRecoveryCount += 1
        let generation = pipelineGeneration
        let pendingRecognition = recognitionTask, pendingPreview = previewTask
        let pendingTranslations = Array(translationTasks.values)
        pendingRecognition?.cancel(); pendingPreview?.cancel(); pendingTranslations.forEach { $0.cancel() }
        // New audio keeps its epoch and continues to journal. Only context changes.
        sessionID = UUID()
        for index in jobs.indices where jobs[index].deletedAt == nil && (jobs[index].stage == .recognize || jobs[index].stage == .translate) {
            jobs[index].sessionID = sessionID
        }
        draftStability = DraftStability(); previewCooldown = .distantPast
        notice = "检测到译文异常重复，正在重建识别与翻译任务；收音继续，已有字幕保留。"
        persist(); publishPhone()
        pipelineRecovery = Task {
            await pendingRecognition?.value; await pendingPreview?.value
            for task in pendingTranslations { await task.value }
            guard !Task.isCancelled, !terminating, generation == pipelineGeneration else { return }
            speech.reset()
            do {
                if backgroundWorkEnabled {
                    let configuration = captureSettings ?? settings
                    try await speech.authorize(language: configuration.language, localOnly: configuration.localRecognition, engine: configuration.recognitionEngine)
                    speechAuthorized = true
                }
                guard !Task.isCancelled, !terminating else { return }
                isRecoveringPipeline = false; pipelineRecovery = nil
                notice = "识别与翻译任务已恢复，正在继续处理保留的片段。"
                persist(); publishPhone(); pump()
            } catch {
                isRecoveringPipeline = false; pipelineRecovery = nil; speechAuthorized = false
                notice = "自动恢复暂未完成，音频继续保存：\(error.localizedDescription)"; publishPhone()
            }
        }
    }
    var canInstallAppUpdate: Bool {
        !languageSelectionLocked && !recognitionActive && !previewActive && translationsActive.isEmpty
            && !assistantBusy && !isRecoveringPipeline && !showingStartSessionPrompt && !choosingMeetingDomains && !isClearing
            && !downloadingWhisper && downloadingModel == nil && !installingAppleLanguage
    }
    func installAppUpdate() {
        guard canInstallAppUpdate else { return }
        appUpdates.install(canInstall: { [weak self] in self?.canInstallAppUpdate == true }) { [weak self] in
            Task { @MainActor in
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2.5) {
                    Darwin._exit(0)
                }
                for window in NSApplication.shared.windows {
                    for sheet in window.sheets { window.endSheet(sheet) }
                }
                await self?.shutdownWithTimeout(seconds: 2.0)
                NSApplication.shared.terminate(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    Darwin._exit(0)
                }
            }
        }
    }
    func waitForPipelineRecovery() async { await pipelineRecovery?.value }
    func shutdownWithTimeout(seconds: TimeInterval) async {
        let task = Task { @MainActor in await self.shutdown() }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0.1, seconds) * 1_000_000_000))
            }
            _ = await group.next()
            group.cancelAll()
        }
    }
    func shutdown() async {
        globalHotKey?.unregister()
        stopVisionAssist()
        if isRunning { recordSessionEnd(id: sessionID, at: Date()) }
        terminating = true; isRunning = false
        clearSessionTimer()
        cancelStartSession()
        guidePanel?.close()
        guidePanel = nil
        clearPendingLiveDraft()
        cancelDraftPreTranslation()
        clearAllRefinableAudio()
        spoken.shutdown()
        assistantTask?.cancel()
        timer?.invalidate(); captureRetry?.cancel(); pipelineRecovery?.cancel()
        await capture?.stop(); capture = nil
        await drainPCMSender()
        await liveTranslateClient?.stop(); liveTranslateClient = nil
        await cloudASRClient?.finish(); cloudASRClient = nil
        // Segment callbacks enqueue main-actor jobs; give those jobs a chance to journal.
        await Task.yield()
        previewTask?.cancel(); WhisperEngine.shared.stop()
        persist(); server.stop(); bluetooth.stop()
        if let activity = sleepActivity { ProcessInfo.processInfo.endActivity(activity); sleepActivity = nil }
        await diagnostics?.finish()
    }
    func openGuide(_ topic: GuideTopic) {
        guideTopic = topic
        if guidePanel == nil {
            let visible = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 720, height: 740)
            let width = min(720, max(360, visible.width - 24))
            let height = min(740, max(300, visible.height - 24))
            let frame = NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
            let panel = CaptionPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                     backing: .buffered, defer: false)
            panel.title = "听桥 · 配置教程"
            panel.hidesOnDeactivate = false
            panel.titlebarAppearsTransparent = true
            panel.titleVisibility = .hidden
            panel.isReleasedWhenClosed = false
            panel.minSize = NSSize(width: 360, height: 300)
            panel.contentView = DeferredResizeContainer(rootView: GuideFloatingView(model: self))
            panel.setFrame(frame, display: false)
            guidePanel = panel
        }
        guidePanel?.level = settings.guideAlwaysOnTop ? .floating : .normal
        guidePanel?.makeKeyAndOrderFront(nil)
    }

    func toggleGuideOnTop() {
        settings.guideAlwaysOnTop.toggle()
        settings.save()
        guidePanel?.level = settings.guideAlwaysOnTop ? .floating : .normal
    }

    func updateFloatingAppearance() {
        floating?.alphaValue = 1
        floating?.hasShadow = settings.floatingOpacity > 0.001
        floating?.level = settings.floatingAlwaysOnTop ? .floating : .normal
        floating?.isFloatingPanel = settings.floatingAlwaysOnTop
        settings.save()
    }
    func setFloating(_ visible: Bool) {
        floatingVisible = visible
        if visible {
            if floating == nil {
                let panel = CaptionPanel(contentRect: NSRect(x: 160, y: 120, width: 720, height: 330), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
                panel.title = "听桥 · 实时字幕"; panel.titleVisibility = .hidden
                panel.titlebarAppearsTransparent = true; panel.isMovableByWindowBackground = true
                panel.isOpaque = false; panel.backgroundColor = .clear
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                panel.isReleasedWhenClosed = false; panel.minSize = NSSize(width: 190, height: 96)
                panel.contentView = DeferredResizeContainer(rootView: FloatingCaptions(model: self), showResizeOutline: true)
                let delegate = FloatingWindowDelegate { [weak self] in self?.floatingVisible = false }
                floatingDelegate = delegate; panel.delegate = delegate
                floating = panel
            }
            updateFloatingAppearance(); floating?.makeKeyAndOrderFront(nil)
        } else { floating?.orderOut(nil) }
    }
}
