import Foundation
import Security
import LocalAuthentication
import SQLite3

enum MeetingMode: String, Codable, CaseIterable {
    case online = "线上会议", inPerson = "线下会议"
    var icon: String { self == .online ? "desktopcomputer" : "mic" }
}

enum TranslationProvider: String, Codable, CaseIterable {
    case googleFree = "谷歌 · 免费试用", googleCloud = "谷歌 · 官方接口", custom = "自定义大模型", indexTranslate = "Index · 免费"
}

enum AliyunRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case beijing = "cn-beijing"
    case singapore = "ap-southeast-1"

    var id: Self { self }

    var title: String {
        switch self {
        case .beijing: return "中国（北京）"
        case .singapore: return "新加坡（国际）"
        }
    }

    var shortTitle: String {
        switch self {
        case .beijing: return "北京区"
        case .singapore: return "新加坡区"
        }
    }

    var consoleURL: URL {
        switch self {
        case .beijing: return URL(string: "https://bailian.console.aliyun.com/")!
        case .singapore: return URL(string: "https://modelstudio.console.alibabacloud.com/")!
        }
    }

    var keychainAccount: String {
        switch self {
        case .beijing: return "aliyun-dashscope-beijing"
        case .singapore: return "aliyun-dashscope-singapore"
        }
    }

    static func sanitizedWorkspaceID(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let valid = trimmed.count <= 64 && trimmed.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90)
                || ($0.value >= 97 && $0.value <= 122) || $0.value == 45
        }
        guard valid, !trimmed.hasPrefix("-"), !trimmed.hasSuffix("-") else {
            throw BridgeError("阿里云 Workspace ID 格式无效，仅支持字母、数字与连字符。", retryable: false)
        }
        return trimmed
    }

    func liveTranslateURL(workspaceID: String = "", model: String = "qwen3.8-livetranslate-flash-realtime") throws -> URL {
        let ws = try Self.sanitizedWorkspaceID(workspaceID)
        let host: String
        switch self {
        case .beijing:
            host = ws.isEmpty ? "dashscope.aliyuncs.com" : "\(ws).cn-beijing.maas.aliyuncs.com"
        case .singapore:
            host = ws.isEmpty ? "dashscope-intl.aliyuncs.com" : "\(ws).ap-southeast-1.maas.aliyuncs.com"
        }
        var components = URLComponents()
        components.scheme = "wss"
        components.host = host
        components.path = "/api-ws/v1/realtime"
        components.queryItems = [URLQueryItem(name: "model", value: model)]
        guard let url = components.url else { throw BridgeError("无法生成阿里云实时翻译地址。", retryable: false) }
        return url
    }

    func cloudASRURL(workspaceID: String = "") throws -> URL {
        let ws = try Self.sanitizedWorkspaceID(workspaceID)
        let host = ws.isEmpty
            ? (self == .beijing ? "dashscope.aliyuncs.com" : "dashscope-intl.aliyuncs.com")
            : "\(ws).\(rawValue).maas.aliyuncs.com"
        var components = URLComponents()
        components.scheme = "wss"
        components.host = host
        components.path = "/api-ws/v1/inference"
        guard let url = components.url else { throw BridgeError("无法生成 CloudASR 识别地址。", retryable: false) }
        return url
    }
}

enum RecognitionEngine: String, Codable, CaseIterable {
    case apple = "Apple 系统识别", whisperTurbo = "Whisper large-v3-turbo"
    case qwenASR = "Qwen3-ASR-1.7B"
    case whisperLarge = "Whisper Large V3"
    case qwenAudioStreaming = "Qwen-Audio 3.1 Streaming（在线）"

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        let name = try value.decode(String.self)
        if name == "Paraformer Realtime v2（在线）" {
            self = .qwenAudioStreaming
        } else if name == "Whisper Medium KomixV2" {
            self = .whisperTurbo
        } else if let engine = Self(rawValue: name) {
            self = engine
        } else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown recognition engine: \(name)")
        }
    }

    var isLocalModel: Bool { self != .apple && self != .qwenAudioStreaming }
    var isCloudStreaming: Bool { self == .qwenAudioStreaming }
    var isWhisper: Bool { self != .apple && self != .qwenASR && self != .qwenAudioStreaming }
    var shortTitle: String {
        switch self {
        case .apple: return "Apple"
        case .whisperTurbo: return "Whisper Turbo"
        case .qwenASR: return "Qwen3 ASR"
        case .whisperLarge: return "Whisper Large V3"
        case .qwenAudioStreaming: return "Qwen-Audio 3.1"
        }
    }
    func supports(_ language: String) -> Bool { true }
}

enum MeetingLanguage: String, Codable, CaseIterable {
    case english = "en-US", korean = "ko-KR", japanese = "ja-JP"
    case simplifiedChinese = "zh-CN", traditionalChinese = "zh-TW"
    case spanish = "es-ES", french = "fr-FR", german = "de-DE"
    case portuguese = "pt-BR", italian = "it-IT", russian = "ru-RU"
    case arabic = "ar-SA", hindi = "hi-IN", indonesian = "id-ID"
    case vietnamese = "vi-VN", thai = "th-TH"

    var title: String {
        switch self {
        case .english: return "英语"
        case .korean: return "韩语"
        case .japanese: return "日语"
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁体中文"
        case .spanish: return "西班牙语"
        case .french: return "法语"
        case .german: return "德语"
        case .portuguese: return "葡萄牙语"
        case .italian: return "意大利语"
        case .russian: return "俄语"
        case .arabic: return "阿拉伯语"
        case .hindi: return "印地语"
        case .indonesian: return "印尼语"
        case .vietnamese: return "越南语"
        case .thai: return "泰语"
        }
    }

    var speechCode: String { String(rawValue.prefix(2)) }
    var translationCode: String { speechCode == "zh" ? rawValue : speechCode }
    static func sourceName(_ locale: String) -> String { Self(rawValue: locale)?.title ?? locale }
}

enum LiveTranslationProvider: String, Codable, CaseIterable, Equatable, Sendable {
    case off, aliyun, soniox

    var title: String {
        switch self {
        case .off: return "关闭"
        case .aliyun: return "阿里云 Qwen3.8 LiveTranslate"
        case .soniox: return "Soniox Real-Time Translation"
        }
    }
}

enum VisionSensitivity: String, Codable, CaseIterable, Equatable, Sendable {
    case precise, slideChange, majorChange
    var title: String {
        switch self {
        case .precise: return "精确变化"
        case .slideChange: return "PPT 换页（推荐）"
        case .majorChange: return "大幅切换"
        }
    }
}
enum VisionTriggerMode: String, Codable, CaseIterable, Equatable, Sendable {
    case scheduled, inputTriggered, smart
    var title: String {
        switch self {
        case .scheduled: return "定时检测"
        case .inputTriggered: return "键鼠触发"
        case .smart: return "动态智能（推荐）"
        }
    }
}

enum GuideTopic: String, CaseIterable, Identifiable {
    case aliyun, soniox, speech

    var id: String { rawValue }
    var title: String {
        switch self {
        case .aliyun: return "阿里云 Qwen"
        case .soniox: return "Soniox"
        case .speech: return "语音播报"
        }
    }
}

enum FloatingCaptionMode: String, Codable, CaseIterable, Identifiable {
    case bilingual, translationOnly, originalOnly

    var id: String { rawValue }
    var title: String {
        switch self {
        case .bilingual: return "双语"
        case .translationOnly: return "仅译文"
        case .originalOnly: return "仅原文"
        }
    }
}

enum SeasonalEffectMode: String, Codable, CaseIterable, Identifiable {
    case auto, spring, summer, autumn, winter, off

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "自动按季节"
        case .spring: return "春·迎春花"
        case .summer: return "夏·椰风"
        case .autumn: return "秋·枫叶"
        case .winter: return "冬·落雪"
        case .off: return "关闭"
        }
    }

    func resolved(for date: Date, calendar: Calendar = .current) -> Self {
        guard self == .auto else { return self }
        switch calendar.component(.month, from: date) {
        case 3...5: return .spring
        case 6...8: return .summer
        case 9...11: return .autumn
        default: return .winter
        }
    }
}

struct HotKeySpec: Codable, Equatable, Sendable {
    static let cmdBit: UInt32 = 0x0100
    static let shiftBit: UInt32 = 0x0200
    static let optionBit: UInt32 = 0x0800
    static let controlBit: UInt32 = 0x1000

    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let defaultToggle = HotKeySpec(keyCode: 15, carbonModifiers: optionBit | cmdBit) // ⌥⌘R
    static let disabled = HotKeySpec(keyCode: 0, carbonModifiers: 0)

    var isEnabled: Bool { carbonModifiers != 0 && !keyLabel.isEmpty }

    var displayText: String {
        guard isEnabled else { return "" }
        var out = ""
        if carbonModifiers & Self.controlBit != 0 { out += "⌃" }
        if carbonModifiers & Self.optionBit != 0 { out += "⌥" }
        if carbonModifiers & Self.shiftBit != 0 { out += "⇧" }
        if carbonModifiers & Self.cmdBit != 0 { out += "⌘" }
        return out + keyLabel
    }

    var keyLabel: String {
        Self.keyLabels[keyCode] ?? ""
    }

    private static let keyLabels: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M",
        47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
        109: "F10", 111: "F12", 118: "F4", 120: "F2", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑"
    ]
}

struct AppSettings: Codable {
    var mode: MeetingMode = .online
    var language = "en-US"
    var targetLanguage: MeetingLanguage = .simplifiedChinese
    var microphoneID = ""
    var applicationID = ""
    var provider: TranslationProvider = .googleFree
    var baseURL = "https://api.deepseek.com"
    var model = ""
    var useTwoStageTranslation = false
    var preTranslateProvider: TranslationProvider = .indexTranslate
    var preTranslateBaseURL = "https://api.deepseek.com"
    var preTranslateModel = ""
    var recognitionEngine: RecognitionEngine = .apple
    var localRecognition = true
    var showOriginal = true
    var fontSize = 24.0
    var useTranslationContext = true
    var translationContextCount = 4
    var useTerminology = true
    var useTerminologyMemory = true
    var terminologyDomains: [String] = []
    var floatingOpacity = 1.0
    var floatingAlwaysOnTop = true
    var floatingFontSize = 24.0
    var floatingCaptionMode: FloatingCaptionMode = .bilingual
    var seasonalEffect: SeasonalEffectMode = .auto
    var guideFontSize: Double = 13
    var guideAlwaysOnTop = true
    var toggleRecordingShortcut: HotKeySpec = .defaultToggle
    var visionAssistEnabled = false
    var visionSensitivity: VisionSensitivity = .slideChange
    var visionTriggerMode: VisionTriggerMode = .smart
    var visionIntervalSeconds: Double = 2.0
    var visionAssistAvailable: Bool { liveTranslationProvider == .aliyun }
    var liveTranslationProvider: LiveTranslationProvider = .off
    var liveTranslateEnabled: Bool {
        get { liveTranslationProvider != .off }
        set {
            if !newValue { liveTranslationProvider = .off }
            else if liveTranslationProvider == .off { liveTranslationProvider = .aliyun }
        }
    }
    var liveTranslateRegion: AliyunRegion = .beijing
    var liveTranslateVoice = "Tina"
    var liveTranslateVoiceClone = false
    var cloudASRRegion: AliyunRegion = .beijing
    var aliyunBeijingWorkspaceID = ""
    var aliyunSingaporeWorkspaceID = ""
    func aliyunWorkspaceID(for region: AliyunRegion) -> String {
        region == .beijing ? aliyunBeijingWorkspaceID : aliyunSingaporeWorkspaceID
    }
    var effectiveTranslationContextCount: Int {
        useTranslationContext ? min(6, max(1, translationContextCount)) : 0
    }
    var preTranslationSettings: AppSettings {
        var copy = self
        copy.provider = preTranslateProvider
        copy.baseURL = preTranslateBaseURL
        copy.model = preTranslateModel
        return copy
    }
    var hasDistinctPreTranslator: Bool {
        guard useTwoStageTranslation else { return false }
        if preTranslateProvider != provider { return true }
        if preTranslateProvider == .custom {
            return preTranslateBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) != baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                || preTranslateModel.trimmingCharacters(in: .whitespacesAndNewlines) != model.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return false
    }
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "settings"), let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }
    func save() { if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: "settings") } }

    enum CodingKeys: String, CodingKey {
        case mode, language, targetLanguage, microphoneID, applicationID, provider, baseURL, model
        case useTwoStageTranslation, preTranslateProvider, preTranslateBaseURL, preTranslateModel
        case recognitionEngine, localRecognition, showOriginal, fontSize, useTranslationContext, translationContextCount
        case floatingOpacity, floatingAlwaysOnTop, floatingFontSize, floatingCaptionMode
        case seasonalEffect, guideFontSize, guideAlwaysOnTop, toggleRecordingShortcut
        case useTerminology, useTerminologyMemory, terminologyDomains
        case visionAssistEnabled, visionSensitivity, visionTriggerMode, visionIntervalSeconds
        case liveTranslationProvider, liveTranslateRegion, liveTranslateVoice, liveTranslateVoiceClone
        case aliyunBeijingWorkspaceID, aliyunSingaporeWorkspaceID, cloudASRRegion
    }
}

extension AppSettings {
    private enum LegacyCodingKeys: String, CodingKey { case liveTranslateEnabled }

    // Adding preferences must preserve the user's existing provider and audio setup.
    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mode = try values.decodeIfPresent(MeetingMode.self, forKey: .mode) ?? mode
        language = try values.decodeIfPresent(String.self, forKey: .language) ?? language
        targetLanguage = try values.decodeIfPresent(MeetingLanguage.self, forKey: .targetLanguage) ?? targetLanguage
        microphoneID = try values.decodeIfPresent(String.self, forKey: .microphoneID) ?? microphoneID
        applicationID = try values.decodeIfPresent(String.self, forKey: .applicationID) ?? applicationID
        provider = try values.decodeIfPresent(TranslationProvider.self, forKey: .provider) ?? provider
        baseURL = try values.decodeIfPresent(String.self, forKey: .baseURL) ?? baseURL
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? model
        useTwoStageTranslation = try values.decodeIfPresent(Bool.self, forKey: .useTwoStageTranslation) ?? useTwoStageTranslation
        preTranslateProvider = try values.decodeIfPresent(TranslationProvider.self, forKey: .preTranslateProvider) ?? preTranslateProvider
        preTranslateBaseURL = try values.decodeIfPresent(String.self, forKey: .preTranslateBaseURL) ?? preTranslateBaseURL
        preTranslateModel = try values.decodeIfPresent(String.self, forKey: .preTranslateModel) ?? preTranslateModel
        recognitionEngine = try values.decodeIfPresent(RecognitionEngine.self, forKey: .recognitionEngine) ?? .apple
        localRecognition = try values.decodeIfPresent(Bool.self, forKey: .localRecognition) ?? localRecognition
        showOriginal = try values.decodeIfPresent(Bool.self, forKey: .showOriginal) ?? showOriginal
        fontSize = try values.decodeIfPresent(Double.self, forKey: .fontSize) ?? fontSize
        useTranslationContext = try values.decodeIfPresent(Bool.self, forKey: .useTranslationContext) ?? useTranslationContext
        translationContextCount = try values.decodeIfPresent(Int.self, forKey: .translationContextCount) ?? translationContextCount
        useTerminology = try values.decodeIfPresent(Bool.self, forKey: .useTerminology) ?? useTerminology
        useTerminologyMemory = try values.decodeIfPresent(Bool.self, forKey: .useTerminologyMemory) ?? useTerminologyMemory
        terminologyDomains = Array(Set(try values.decodeIfPresent([String].self, forKey: .terminologyDomains) ?? [])).sorted()
        floatingOpacity = min(1, max(0, try values.decodeIfPresent(Double.self, forKey: .floatingOpacity) ?? floatingOpacity))
        floatingAlwaysOnTop = try values.decodeIfPresent(Bool.self, forKey: .floatingAlwaysOnTop) ?? floatingAlwaysOnTop
        floatingFontSize = min(48, max(12, try values.decodeIfPresent(Double.self, forKey: .floatingFontSize) ?? fontSize))
        floatingCaptionMode = try values.decodeIfPresent(FloatingCaptionMode.self, forKey: .floatingCaptionMode) ?? .bilingual
        seasonalEffect = try values.decodeIfPresent(SeasonalEffectMode.self, forKey: .seasonalEffect) ?? .auto
        guideFontSize = min(22, max(11, try values.decodeIfPresent(Double.self, forKey: .guideFontSize) ?? 13))
        guideAlwaysOnTop = try values.decodeIfPresent(Bool.self, forKey: .guideAlwaysOnTop) ?? true
        toggleRecordingShortcut = try values.decodeIfPresent(HotKeySpec.self, forKey: .toggleRecordingShortcut) ?? .defaultToggle
        if values.contains(.liveTranslationProvider) {
            liveTranslationProvider = try values.decode(LiveTranslationProvider.self, forKey: .liveTranslationProvider)
        } else {
            let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
            liveTranslateEnabled = try legacy.decodeIfPresent(Bool.self, forKey: .liveTranslateEnabled) ?? false
        }
        visionAssistEnabled = try values.decodeIfPresent(Bool.self, forKey: .visionAssistEnabled) ?? visionAssistEnabled
        visionSensitivity = try values.decodeIfPresent(VisionSensitivity.self, forKey: .visionSensitivity) ?? visionSensitivity
        visionTriggerMode = try values.decodeIfPresent(VisionTriggerMode.self, forKey: .visionTriggerMode) ?? visionTriggerMode
        visionIntervalSeconds = try values.decodeIfPresent(Double.self, forKey: .visionIntervalSeconds) ?? visionIntervalSeconds
        liveTranslateRegion = try values.decodeIfPresent(AliyunRegion.self, forKey: .liveTranslateRegion) ?? liveTranslateRegion
        liveTranslateVoice = try values.decodeIfPresent(String.self, forKey: .liveTranslateVoice) ?? liveTranslateVoice
        liveTranslateVoiceClone = try values.decodeIfPresent(Bool.self, forKey: .liveTranslateVoiceClone) ?? liveTranslateVoiceClone
        cloudASRRegion = try values.decodeIfPresent(AliyunRegion.self, forKey: .cloudASRRegion) ?? cloudASRRegion
        aliyunBeijingWorkspaceID = try values.decodeIfPresent(String.self, forKey: .aliyunBeijingWorkspaceID) ?? aliyunBeijingWorkspaceID
        aliyunSingaporeWorkspaceID = try values.decodeIfPresent(String.self, forKey: .aliyunSingaporeWorkspaceID) ?? aliyunSingaporeWorkspaceID
    }
}

struct TranslationContextTurn: Codable, Equatable {
    var original: String
    var translation: String?
}

enum RepeatedText {
    static let limit = 10
    static let translationLimit = 15
    static func containsRun(_ text: String, minimum: Int = limit) -> Bool {
        let normalized = text.precomposedStringWithCanonicalMapping.lowercased()
        let characters = Array(normalized.filter { !$0.isWhitespace && !$0.isPunctuation })
        let words = Array(normalized.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "'", with: "")
            .split { $0.isWhitespace || $0.isPunctuation })
        return (1...10).contains { containsRun(in: characters, unitLength: $0, minimum: minimum) }
            || (1...10).contains { containsRun(in: words, unitLength: $0, minimum: minimum) }
    }
    static func containsTranslationRun(_ text: String) -> Bool { containsRun(text, minimum: translationLimit) }
    private static func containsRun<Element: Equatable>(in elements: [Element], unitLength: Int, minimum: Int) -> Bool {
        guard elements.count >= minimum * unitLength else { return false }
        let requiredMatches = (minimum - 1) * unitLength
        var matches = 0
        for index in unitLength..<elements.count {
            matches = elements[index] == elements[index - unitLength] ? matches + 1 : 0
            if matches >= requiredMatches { return true }
        }
        return false
    }
}

struct RecognitionSpan: Codable, Equatable {
    var text: String
    var start: Double
    var end: Double
}

struct RecognitionResult: Equatable {
    var text: String
    var spans: [RecognitionSpan] = []
}

enum TranslationHistory {
    static func context(before job: AudioJob, in jobs: [AudioJob], limit: Int) -> [TranslationContextTurn] {
        let limit = min(6, max(0, limit))
        guard limit > 0, let index = jobs.firstIndex(where: { $0.id == job.id }) else { return [] }
        var history: [TranslationContextTurn] = []
        // Use capture order, not completion order: retries may complete after newer audio.
        for earlier in jobs[..<index].reversed() {
            guard earlier.deletedAt == nil, earlier.sessionID == job.sessionID, earlier.stage != .recognize,
                  earlier.isProvisional != true,
                  !earlier.original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !RepeatedText.containsRun(earlier.original), !RepeatedText.containsTranslationRun(earlier.translated) else { continue }
            let translation = earlier.resolvedTargetLanguage == job.resolvedTargetLanguage && !earlier.translated.isEmpty ? earlier.translated : nil
            history.append(TranslationContextTurn(original: earlier.original, translation: translation))
            if history.count == limit { break }
        }
        return history.reversed()
    }
}

enum JobStage: String, Codable { case recognize, translate, done, blocked }

enum AssistantAction: String, Codable, CaseIterable {
    case answer, explain, custom, preset
    var title: String {
        switch self {
        case .answer: return "帮我回答"
        case .explain: return "解释刚才"
        case .custom: return "自由提问"
        case .preset: return "预设提问"
        }
    }
    var icon: String {
        switch self {
        case .answer: return "bubble.left.and.bubble.right"
        case .explain: return "sparkle.magnifyingglass"
        case .custom: return "text.bubble"
        case .preset: return "bookmark"
        }
    }
}

struct AssistantRequest: Equatable {
    var action: AssistantAction
    var id: String
    var minutes: Int? = nil
    var question: String? = nil

    init?(action: String, id: String, minutes: Int? = nil, question: String? = nil) {
        guard let action = AssistantAction(rawValue: action), Self.validID(id) else { return nil }
        self.action = action
        self.id = id
        self.minutes = minutes.map { min(180, max(1, $0)) }
        self.question = question?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 12 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct AssistantReply: Codable, Equatable {
    var id: String
    var action: AssistantAction
    var state: State
    var text: String
    var reasoning: String? = nil

    enum State: String, Codable { case waiting, ready, error }
}

struct MeetingSessionMeta: Codable, Equatable, Identifiable {
    var id: UUID
    var startedAt: Date
    var endedAt: Date?
}

struct MeetingSessionSummary: Identifiable, Equatable {
    var id: UUID
    var startedAt: Date
    var endedAt: Date
    var count: Int
    var preview: String
    var isOngoing: Bool
    var pendingCount: Int

    var duration: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d小时%02d分%02d秒", h, m, s) }
        if m > 0 { return String(format: "%d分%02d秒", m, s) }
        return "\(s)秒"
    }

    static func formatRange(start: Date, end: Date, ongoing: Bool) -> String {
        let cal = Calendar.current
        let full = DateFormatter()
        full.dateFormat = "yyyy/MM/dd HH:mm:ss"
        if ongoing {
            return "\(full.string(from: start)) → 进行中"
        }
        if cal.isDate(start, inSameDayAs: end) {
            let timeOnly = DateFormatter()
            timeOnly.dateFormat = "HH:mm:ss"
            return "\(full.string(from: start)) → \(timeOnly.string(from: end))"
        }
        let shortDate = DateFormatter()
        shortDate.dateFormat = "MM/dd HH:mm:ss"
        return "\(full.string(from: start)) → \(shortDate.string(from: end))"
    }

    static func exportFilename(startedAt: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "听桥翻译-\(df.string(from: startedAt)).txt"
    }
}

struct Caption: Codable, Identifiable, Equatable {
    var isDraft: Bool? = nil
    var isProvisional: Bool? = nil
    var id: UUID
    var date: Date
    var original: String
    var translated: String
    var recognitionStatus: String? = nil

    var displayText: String {
        if let recognitionStatus { return recognitionStatus }
        if !translated.isEmpty { return translated }
        if isDraft == true { return "正在听 · 确认整句后翻译" }
        return "正在翻译…"
    }
}
struct AudioJob: Codable, Identifiable, Equatable {
    var id: UUID
    var sessionID: UUID
    var created: Date
    var audioFile: String
    var language: String
    var localRecognition: Bool
    var targetLanguage: MeetingLanguage? = nil
    var recognitionEngine: RecognitionEngine? = nil
    var terminologyDomains: [String]? = nil
    var previewText: String? = nil
    var repetitionRetries: Int? = nil
    var translationRepetitionRetries: Int? = nil
    var overlap: Bool = false
    var contextSampleCount: Int? = nil
    var audioStartSample: Int64? = nil
    var newAudioSampleCount: Int? = nil
    var audioTimelineID: UUID? = nil
    var recognitionSuspected: Bool? = nil
    var isProvisional: Bool? = nil
    var needsFinalTranslation: Bool? = nil
    var cloudSentenceKey: String? = nil
    var provisionalMergeCount: Int? = nil
    var effectiveContextSampleCount: Int { contextSampleCount ?? (overlap ? 8000 : 0) }
    var audioEndSample: Int64? {
        guard let start = audioStartSample, let count = newAudioSampleCount else { return nil }
        return start + Int64(effectiveContextSampleCount + count)
    }
    var stage: JobStage = .recognize
    var original = ""
    var translated = ""
    var attempts = 0
    var retryAfter = Date.distantPast
    var error = ""
    var deletedAt: Date?
    var resolvedTargetLanguage: MeetingLanguage { targetLanguage ?? .simplifiedChinese }

    var recognitionFailures: Int { max(attempts, repetitionRetries ?? 0) }
}

enum TranscriptExport {
    static func render(_ jobs: [AudioJob], includeArchived: Bool = false) -> String {
        jobs.enumerated().filter { (includeArchived || $0.element.deletedAt == nil) && !$0.element.original.isEmpty }
            .sorted { lhs, rhs in lhs.element.created == rhs.element.created ? lhs.offset < rhs.offset : lhs.element.created < rhs.element.created }
            .map { _, job in
                "[\(job.created.formatted(date: .numeric, time: .standard))]\n原文：\(job.original)\n译文：\(job.translated.isEmpty ? "（待翻译）" : job.translated)"
            }.joined(separator: "\n\n")
    }
}

struct BridgeError: LocalizedError {
    var message: String
    var retryable = true
    var errorDescription: String? { message }
    init(_ message: String, retryable: Bool = true) { self.message = message; self.retryable = retryable }
}

enum SecretStore {
    private static let service = "cn.tingqiao.bridge"
    private static let bundleAccount = "secrets-bundle-v1"
    private static let savedAccountsKey = "secretStore.savedAccounts.v1"
    private static let knownLegacyAccounts = [
        "custom-api",
        "google-cloud",
        "aliyun-beijing",
        "aliyun-singapore",
        "pretranslate-custom-api",
        "assistant-api",
        "soniox-api",
        "azure-speech-api"
    ]
    private static let lock = NSLock()
    private static var bundleLoaded = false
    private static var cache: [String: String] = [:]

    private static func rawContains(_ account: String) -> Bool {
        let authentication = LAContext()
        authentication.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: authentication
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private static func rawRead(_ account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw BridgeError("尚未读取到已保存的 API 密钥，请处理 macOS 钥匙串提示，或在翻译设置中重新读取（\(status)）。", retryable: false)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func rawWrite(_ value: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(query as CFDictionary)
        } else {
            let update = [kSecValueData as String: Data(value.utf8)]
            let existing = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            if existing == errSecItemNotFound {
                status = SecItemAdd(query.merging(update) { _, new in new } as CFDictionary, nil)
            } else { status = existing }
        }
        guard status == errSecSuccess || (value.isEmpty && status == errSecItemNotFound) else {
            throw BridgeError("钥匙串保存失败（\(status)），请重新保存。", retryable: false)
        }
    }

    private static func rawDelete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func saveBundleLocked() throws {
        let filtered = cache.filter { !$0.value.isEmpty }
        cache = filtered
        UserDefaults.standard.set(Array(filtered.keys).sorted(), forKey: savedAccountsKey)
        if filtered.isEmpty {
            rawDelete(bundleAccount)
            return
        }
        let data = try JSONEncoder().encode(filtered)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try rawWrite(text, account: bundleAccount)
    }

    private static func ensureLoadedLocked(extraAccount: String? = nil) throws {
        if !bundleLoaded {
            if let raw = try rawRead(bundleAccount),
               let data = raw.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
                cache = decoded
            } else {
                cache = [:]
            }
            var migrated = false
            var accountsToCheck = knownLegacyAccounts
            if let extraAccount, !accountsToCheck.contains(extraAccount) {
                accountsToCheck.append(extraAccount)
            }
            for legacy in accountsToCheck where rawContains(legacy) {
                if let val = try rawRead(legacy) {
                    if !val.isEmpty && (cache[legacy] ?? "").isEmpty {
                        cache[legacy] = val
                        migrated = true
                    }
                    rawDelete(legacy)
                }
            }
            if migrated {
                try saveBundleLocked()
            } else {
                UserDefaults.standard.set(Array(cache.keys.filter { !(cache[$0] ?? "").isEmpty }).sorted(), forKey: savedAccountsKey)
            }
            bundleLoaded = true
        } else if let extraAccount, cache[extraAccount] == nil, rawContains(extraAccount) {
            if let val = try rawRead(extraAccount) {
                if !val.isEmpty {
                    cache[extraAccount] = val
                    try saveBundleLocked()
                }
                rawDelete(extraAccount)
            }
        }
    }

    // Check item metadata only when not yet loaded. Never opens an authentication prompt just to show a saved indicator.
    static func contains(_ account: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if bundleLoaded {
            if let val = cache[account], !val.isEmpty { return true }
            return rawContains(account)
        }
        if rawContains(account) { return true }
        if rawContains(bundleAccount),
           let saved = UserDefaults.standard.stringArray(forKey: savedAccountsKey) {
            return saved.contains(account)
        }
        return false
    }

    static func read(_ account: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        try ensureLoadedLocked(extraAccount: account)
        return cache[account] ?? ""
    }

    static func write(_ value: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try ensureLoadedLocked(extraAccount: account)
        if value.isEmpty {
            cache.removeValue(forKey: account)
        } else {
            cache[account] = value
        }
        try saveBundleLocked()
        if rawContains(account) { rawDelete(account) }
    }
}

final class SessionStore {
    let root: URL
    let audio: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var database: OpaquePointer?
    private var saved: [AudioJob] = []
    init(root: URL? = nil) throws {
        let override = ProcessInfo.processInfo.environment["TINGQIAO_DATA_DIR"].map { URL(fileURLWithPath: $0) }
        self.root = root ?? override ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TingQiao")
        audio = self.root.appendingPathComponent("Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { if let database { sqlite3_close(database) } }

    func load() throws -> [AudioJob] {
        try open()
        return saved
    }
    func save(_ jobs: [AudioJob]) throws {
        try open()
        try writeChanges(jobs)
    }

    private func open() throws {
        guard database == nil else { return }
        let url = root.appendingPathComponent("jobs.sqlite3")
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard let handle else { throw BridgeError("无法打开会议记录数据库。") }
        database = handle
        do {
            try check(result)
            try check(sqlite3_busy_timeout(handle, 1500))
            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA synchronous=FULL")
            let version = try statement("PRAGMA user_version") { query -> Int32 in
                try check(sqlite3_step(query), expected: SQLITE_ROW)
                return sqlite3_column_int(query, 0)
            }
            switch version {
            case 0:
                let legacy = root.appendingPathComponent("jobs.json")
                let jobs: [AudioJob]
                if FileManager.default.fileExists(atPath: legacy.path) {
                    jobs = try decoder.decode([AudioJob].self, from: Data(contentsOf: legacy))
                } else { jobs = [] }
                try transaction {
                    try execute("CREATE TABLE jobs (id TEXT PRIMARY KEY, position INTEGER NOT NULL, payload BLOB NOT NULL)")
                    try upsert(Array(jobs.enumerated()))
                    try execute("PRAGMA user_version=1")
                }
                saved = jobs
            case 1:
                saved = try statement("SELECT payload FROM jobs ORDER BY position") { query in
                    var jobs: [AudioJob] = []
                    var result = sqlite3_step(query)
                    while result == SQLITE_ROW {
                        guard let bytes = sqlite3_column_blob(query, 0) else { throw BridgeError("会议记录数据不完整。") }
                        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(query, 0)))
                        jobs.append(try decoder.decode(AudioJob.self, from: data))
                        result = sqlite3_step(query)
                    }
                    try check(result, expected: SQLITE_DONE)
                    return jobs
                }
            default:
                throw BridgeError("当前版本无法读取这个会议记录数据库。")
            }
        } catch {
            sqlite3_close(handle)
            database = nil
            throw error
        }
    }

    private func writeChanges(_ jobs: [AudioJob]) throws {
        guard jobs != saved else { return }
        let old = Dictionary(uniqueKeysWithValues: saved.enumerated().map { ($0.element.id, $0) })
        let changes = jobs.enumerated().filter { index, job in
            guard let entry = old[job.id] else { return true }
            return entry.offset != index || entry.element != job
        }
        let ids = Set(jobs.map(\.id))
        let removed = saved.filter { !ids.contains($0.id) }
        try transaction {
            try upsert(changes)
            try statement("DELETE FROM jobs WHERE id = ?") { query in
                for job in removed {
                    try bindID(job.id, to: query)
                    try check(sqlite3_step(query), expected: SQLITE_DONE)
                    try check(sqlite3_reset(query))
                }
            }
        }
        saved = jobs
    }

    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bindID(_ id: UUID, to query: OpaquePointer) throws {
        try check(sqlite3_bind_text(query, 1, id.uuidString, -1, transient))
    }

    private func upsert(_ jobs: [(offset: Int, element: AudioJob)]) throws {
        try statement("""
            INSERT INTO jobs (id, position, payload) VALUES (?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET position=excluded.position, payload=excluded.payload
            """) { query in
            for (index, job) in jobs {
                let data = try encoder.encode(job)
                try bindID(job.id, to: query)
                try check(sqlite3_bind_int64(query, 2, Int64(index)))
                try data.withUnsafeBytes { bytes in
                    try check(sqlite3_bind_blob(query, 3, bytes.baseAddress, Int32(bytes.count), transient))
                }
                try check(sqlite3_step(query), expected: SQLITE_DONE)
                try check(sqlite3_reset(query))
            }
        }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do { try body(); try execute("COMMIT") }
        catch { try? execute("ROLLBACK"); throw error }
    }

    private func execute(_ sql: String) throws {
        try check(sqlite3_exec(database, sql, nil, nil, nil))
    }

    private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var query: OpaquePointer?
        try check(sqlite3_prepare_v2(database, sql, -1, &query, nil))
        guard let query else { throw BridgeError("无法准备会议记录查询。") }
        defer { sqlite3_finalize(query) }
        return try body(query)
    }

    private func check(_ result: Int32, expected: Int32 = SQLITE_OK) throws {
        guard result == expected else {
            let detail = sqlite3_errmsg(database).map { String(cString: $0) } ?? String(result)
            throw BridgeError("会议记录数据库：\(detail)")
        }
    }
    func removeAudio(_ job: AudioJob) { try? FileManager.default.removeItem(at: audio.appendingPathComponent(job.audioFile)) }
    func permanentlyRemoveAudio(_ job: AudioJob) throws {
        let url = audio.appendingPathComponent(job.audioFile)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    func recoverOrphanAudio(known: [AudioJob]) throws -> [URL] {
        let filenames = Set(known.map(\.audioFile))
        return try FileManager.default.contentsOfDirectory(at: audio, includingPropertiesForKeys: nil).filter { $0.pathExtension == "wav" && !filenames.contains($0.lastPathComponent) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

enum CaptionText {
    static func comparisonText(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation })
    }
    static func removingOverlap(previous: String, current: String) -> String {
        let left = Array(comparisonText(previous))
        let characters = Array(current.precomposedStringWithCanonicalMapping)
        var right: [Character] = [], offsets: [Int] = []
        for (index, character) in characters.enumerated() {
            for c in String(character).lowercased() where !c.isWhitespace && !c.isPunctuation {
                right.append(c); offsets.append(index + 1)
            }
        }
        let limit = min(80, left.count, right.count)
        guard limit >= 8 else { return current }
        for count in stride(from: limit, through: 8, by: -1) {
            if count < right.count && left.suffix(count).elementsEqual(right.prefix(count)) {
                let rest = String(characters.dropFirst(offsets[count - 1]))
                return String(rest.drop(while: { $0.isWhitespace || $0.isPunctuation })).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return current
    }
}

enum RecognitionBoundary {
    static func resolve(_ result: RecognitionResult, sharedSamples: Int, maximumDuration: Double) -> String? {
        guard sharedSamples > 0, !result.text.isEmpty else { return result.text }
        let boundary = Double(sharedSamples) / 16000
        let spans = result.spans
        let sameText = CaptionText.comparisonText(spans.map(\.text).joined()) == CaptionText.comparisonText(result.text)
        var lastStart = -1.0
        let valid = spans.count > 1 && sameText && spans.allSatisfy { span in
            defer { lastStart = span.start }
            return span.start.isFinite && span.end.isFinite && span.start >= 0 && span.end > span.start
                && span.start >= lastStart && span.end <= maximumDuration + 0.2
        }
        guard valid else { return nil }
        let text = spans.filter { $0.end > boundary }.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
    static func resolve(_ result: RecognitionResult, previous: String, sharedSamples: Int, maximumDuration: Double) -> String? {
        if let timed = resolve(result, sharedSamples: sharedSamples, maximumDuration: maximumDuration) { return timed }
        let aligned = CaptionText.removingOverlap(previous: previous, current: result.text)
        return aligned != result.text ? aligned : nil
    }
}
