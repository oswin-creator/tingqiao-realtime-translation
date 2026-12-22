import Foundation
import AVFoundation
import ImageIO

private final class MockWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var incoming: [Result<WebSocketFrame, Error>] = []
    private var waiter: CheckedContinuation<WebSocketFrame, Error>?
    private var frames: [WebSocketFrame] = []
    private var didClose = false
    var sentFrames: [WebSocketFrame] { lock.withLock { frames } }
    var closed: Bool { lock.withLock { didClose } }
    var onSend: ((WebSocketFrame, MockWebSocketConnection) -> Void)?
    var pingDelay: Double = 0
    var pingFails = false
    var failAudioSend = false
    var failBinarySend = false
    private(set) var pingCount = 0

    func push(_ frame: WebSocketFrame) {
        lock.lock()
        if let waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(returning: frame)
        } else {
            incoming.append(.success(frame))
            lock.unlock()
        }
    }

    func pushText(_ jsonObject: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: jsonObject)
        push(.text(String(decoding: data, as: UTF8.self)))
    }

    func fail(_ error: Error) {
        lock.lock()
        if let waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(throwing: error)
        } else {
            incoming.append(.failure(error))
            lock.unlock()
        }
    }

    func send(_ frame: WebSocketFrame) async throws {
        let hook = lock.withLock { () -> ((WebSocketFrame, MockWebSocketConnection) -> Void)? in
            frames.append(frame)
            return onSend
        }
        hook?(frame, self)
        if failAudioSend, case .text(let text) = frame, text.contains("input_audio_buffer.append") {
            failAudioSend = false
            throw BridgeError("test send failure")
        }
        if failBinarySend, case .data = frame {
            failBinarySend = false
            throw BridgeError("test binary send failure")
        }
    }

    func ping() async throws {
        lock.withLock { pingCount += 1 }
        if pingDelay > 0 { try await Task.sleep(nanoseconds: UInt64(pingDelay * 1_000_000_000)) }
        if pingFails { throw BridgeError("test ping failure") }
    }

    func receive() async throws -> WebSocketFrame {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if didClose {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
            } else if !incoming.isEmpty {
                let next = incoming.removeFirst()
                lock.unlock()
                continuation.resume(with: next)
            } else {
                waiter = continuation
                lock.unlock()
            }
        }
    }

    func close(code: URLSessionWebSocketTask.CloseCode) {
        lock.lock()
        didClose = true
        let activeWaiter = waiter
        waiter = nil
        lock.unlock()
        activeWaiter?.resume(throwing: CancellationError())
    }
}

private final class MockWebSocketDialer: WebSocketDialing, @unchecked Sendable {
    private let lock = NSLock()
    private var dialedRequests: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { dialedRequests } }
    private var connections: [MockWebSocketConnection]

    init(connections: [MockWebSocketConnection]) {
        self.connections = connections
    }

    func connect(request: URLRequest) async throws -> any WebSocketConnection {
        try lock.withLock {
            dialedRequests.append(request)
            guard !connections.isEmpty else { throw BridgeError("no mock WebSocket available") }
            return connections.removeFirst()
        }
    }
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

private final class SendableBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []
    func append(_ item: T) { lock.withLock { items.append(item) } }
    var values: [T] { lock.withLock { items } }
}

@MainActor
private final class MockHeadphonePlayer: SpokenPlaying {
    var playedClips: [SpokenClip] = []
    var volumes: [Double] = []
    var speeds: [Double] = []
    var stopCount = 0

    func matches(_ output: SpokenOutput, sampleRate: Int) -> Bool { true }
    func play(_ clip: SpokenClip, speed: Double, completion: @escaping @Sendable () -> Void) throws {
        speeds.append(speed)
        try enqueue(clip, completion: completion)
    }
    func enqueue(_ clip: SpokenClip, completion: @escaping @Sendable () -> Void) throws {
        playedClips.append(clip)
        Task {
            try? await Task.sleep(for: .milliseconds(5))
            completion()
        }
    }
    func setSpeed(_ speed: Double) { speeds.append(speed) }
    func setVolume(_ volume: Double) { volumes.append(volume) }
    func pause() {}
    func finishLine() {}
    func stop() { stopCount += 1 }
}

@main
struct RealtimeAndSystemSpeechTests {
    static var checks = 0
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !condition() { fatalError("FAIL: \(message)") }
    }

    @MainActor
    static func main() async throws {
        let allowSandboxSpeechSkip = CommandLine.arguments.contains("--allow-sandbox-speech-skip")
        try verifySettingsMigrationAndURLs()
        try await verifySonioxConfigurationAndStop()
        verifySonioxTokenAssembly()
        verifySonioxSoftSplit()
        try await verifySonioxIncrementalSpeech()
        try await verifySonioxReconnect()
        try await verifySonioxHeartbeatTimeout()
        try await verifySonioxBufferLimit()
        try await verifySonioxTranslationStallAutoHeal()
        try await verifySonioxTerminology()
        try verifyLiveTranslate38NestedSchema()
        try verifyVisionBasics()
        try await verifyVisionReconnect()
        try await verifyStartedSessionModeReconnect()
        try await verifyLiveTranslateModalitiesToggleAndGracefulStop()
        try await verifyAppModelLiveTranslateInitialAudioAndRestart()
        try await verifyLiveTranslateInterleavedPairing()
        verifyLiveTranslateSoftSplit()
        try await verifyLiveTranslateSoftSplitTransport()
        try await verifyLiveTranslateModalityReconnectFallback()
        try await verifyLiveTranslateRecovery()
        try await verifyLiveTranslateStallAndReplay()
        try await verifyCloudASRStreamingKoreanAndReconnectHygiene()
        verifyCloudASRLocalSegmentation()
        try verifyStreamingAudioSegmenter()
        try verifyTwoStageRefinementAndTranslation()
        try await verifySystemSpeechSynthesis(allowSandboxSkip: allowSandboxSpeechSkip)
        print("PASS: \(checks) realtime & system speech checks — Soniox, LiveTranslate 3.8, Qwen-Audio 3.1, macOS system speech, regressions")
    }

    private static func verifyVisionBasics() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        check(!settings.visionAssistEnabled && settings.visionSensitivity == .slideChange && settings.visionTriggerMode == .smart && settings.visionIntervalSeconds == 2, "vision defaults migrate")
        let config = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .english, audioEnabled: false, visionEnabled: true)
        let session = LiveTranslateProtocol.sessionUpdatePayload(config: config)["session"] as! [String: Any]
        check(session["input_modalities"] as? [String] == ["audio", "video"], "vision requests video input")
        check(session["output_modalities"] as? [String] == ["text"], "vision does not enable spoken output")
        let jpeg = Data([1, 2, 3])
        check(LiveTranslateProtocol.appendImagePayload(jpeg)["image"] as? String == jpeg.base64EncodedString(), "image uses plain base64")
        let base = [UInt8](repeating: 0, count: 2304)
        var small = base; for i in 0..<50 { small[i] = 255 }
        let now = Date(timeIntervalSince1970: 100)
        var precise = ScreenFrameDiffer(sensitivity: .precise), slides = ScreenFrameDiffer(sensitivity: .slideChange), major = ScreenFrameDiffer(sensitivity: .majorChange)
        check(precise.shouldSend(base, at: now) && slides.shouldSend(base, at: now) && major.shouldSend(base, at: now), "first frame sent")
        check(!precise.shouldSend(small, at: now.addingTimeInterval(1)), "cooldown blocks changes")
        check(precise.shouldSend(small, at: now.addingTimeInterval(2)), "precise detects local changes")
        check(!slides.shouldSend(small, at: now.addingTimeInterval(2)) && !major.shouldSend(small, at: now.addingTimeInterval(2)), "small changes ignored")
        let full = [UInt8](repeating: 255, count: 2304)
        check(slides.shouldSend(full, at: now.addingTimeInterval(3)) && major.shouldSend(full, at: now.addingTimeInterval(3)), "full slide detected")
        let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.5, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let encoded = ScreenVisionJPEG.encode(context.makeImage()!)!
        check(encoded.count < 500 * 1024, "JPEG under size limit")
        let source = CGImageSourceCreateWithData(encoded as CFData, nil)!
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        check(image.height == 480 && image.width <= 854, "JPEG scaled to 480p")
    }
    @MainActor
    private static func verifyVisionReconnect() async throws {
        let first = MockWebSocketConnection(), second = MockWebSocketConnection()
        for conn in [first, second] {
            conn.onSend = { frame, socket in
                if case .text(let text) = frame, text.contains("session.update") {
                    socket.pushText(["type": "session.updated", "session": ["output_modalities": ["text"]]])
                }
            }
            conn.pushText(["type": "session.created"])
        }
        let config = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .english, audioEnabled: false, visionEnabled: true)
        let client = LiveTranslateClient(config: config, apiKey: "test", dialer: MockWebSocketDialer(connections: [first, second]), finishTimeoutSeconds: 0.01, reconnectDelayScale: 0.001, onAction: { _ in }, onError: { _, _ in })
        func types(_ conn: MockWebSocketConnection) -> [String] {
            conn.sentFrames.compactMap { frame in
                guard case .text(let text) = frame, let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                return object["type"] as? String
            }
        }
        try await client.start(); try await Task.sleep(for: .milliseconds(30))
        await client.sendImageJPEG(Data([4, 5, 6]))
        try await Task.sleep(for: .milliseconds(20))
        check(!types(first).contains("input_image_buffer.append"), "image waits for audio")
        await client.sendPCM16k(Data(repeating: 0, count: 320))
        try await Task.sleep(for: .milliseconds(40))
        let one = types(first)
        check(one.firstIndex(of: "input_audio_buffer.append")! < one.firstIndex(of: "input_image_buffer.append")!, "audio precedes image")
        first.fail(BridgeError("disconnect")); try await Task.sleep(for: .milliseconds(80))
        await client.sendPCM16k(Data(repeating: 0, count: 320)); try await Task.sleep(for: .milliseconds(80))
        let two = types(second)
        check(two.contains("input_audio_buffer.append") && two.contains("input_image_buffer.append"), "reconnect replays latest image")
        check(two.firstIndex(of: "input_audio_buffer.append")! < two.firstIndex(of: "input_image_buffer.append")!, "replay follows audio")
        await client.stop()
    }

    private static func verifySettingsMigrationAndURLs() throws {
        let legacyJSON = Data(#"{"mode":"线上会议","language":"ko-KR","targetLanguage":"zh-CN","recognitionEngine":"Whisper Medium KomixV2"}"#.utf8)
        let restored = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        check(!restored.liveTranslateEnabled, "legacy settings keep LiveTranslate disabled by default")
        let legacyEnabled = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"liveTranslateEnabled":true,"liveTranslateRegion":"ap-southeast-1","liveTranslateVoice":"Cherry","liveTranslateVoiceClone":true}"#.utf8))
        let legacyDisabled = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"liveTranslateEnabled":false}"#.utf8))
        check(legacyEnabled.liveTranslationProvider == .aliyun && legacyEnabled.liveTranslateEnabled,
              "old enabled flag migrates to Aliyun")
        check(legacyEnabled.liveTranslateRegion == .singapore && legacyEnabled.liveTranslateVoice == "Cherry" && legacyEnabled.liveTranslateVoiceClone,
              "migration preserves Aliyun settings")
        check(legacyDisabled.liveTranslationProvider == .off && !legacyDisabled.liveTranslateEnabled,
              "old disabled flag migrates to off")
        let explicitOff = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"liveTranslationProvider":"off","liveTranslateEnabled":true}"#.utf8))
        check(explicitOff.liveTranslationProvider == .off, "new provider takes priority over old flag")
        var soniox = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"liveTranslationProvider":"soniox","liveTranslateEnabled":false}"#.utf8))
        soniox.liveTranslateEnabled = true
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(soniox))
        check(roundTripped.liveTranslationProvider == .soniox && roundTripped.liveTranslateEnabled, "Soniox survives encoding and compatibility setter")
        soniox.liveTranslateEnabled = false
        check(soniox.liveTranslationProvider == .off, "compatibility setter still turns integrated translation off")
        check(restored.liveTranslateRegion == .beijing, "default Aliyun region is Beijing")
        check(restored.recognitionEngine == .whisperTurbo, "removed KomixV2 migrates to Whisper Turbo")
        check(AppModel.skipsRecognition("MBC 뉴스 김성현입니다.", language: "ko-KR"), "filters Korean MBC news hallucination")
        check(AppModel.skipsRecognition("오늘 MBC 뉴스 김성현입니다", language: "ko-KR"), "filters Korean MBC news hallucination inside sentence")
        check(!AppModel.skipsRecognition("MBC 뉴스에서 발표했습니다.", language: "ko-KR"), "keeps normal Korean MBC news mention")
        check(!AppModel.skipsRecognition("MBC 뉴스 김성현입니다.", language: "en-US"), "noise filter scoped to Korean")
        check(SpokenSettings().engine == .system, "default spoken engine is system")

        let bjDefault = try AliyunRegion.beijing.liveTranslateURL()
        check(bjDefault.absoluteString == "wss://dashscope.aliyuncs.com/api-ws/v1/realtime?model=qwen3.8-livetranslate-flash-realtime", "Beijing default LiveTranslate URL")
        let bjWS = try AliyunRegion.beijing.liveTranslateURL(workspaceID: "ws-abc123")
        check(bjWS.absoluteString == "wss://ws-abc123.cn-beijing.maas.aliyuncs.com/api-ws/v1/realtime?model=qwen3.8-livetranslate-flash-realtime", "Beijing workspace LiveTranslate URL")
        let sgDefault = try AliyunRegion.singapore.liveTranslateURL()
        check(sgDefault.absoluteString == "wss://dashscope-intl.aliyuncs.com/api-ws/v1/realtime?model=qwen3.8-livetranslate-flash-realtime", "Singapore default LiveTranslate URL")
        let sgWS = try AliyunRegion.singapore.liveTranslateURL(workspaceID: "ws-sg01")
        check(sgWS.absoluteString == "wss://ws-sg01.ap-southeast-1.maas.aliyuncs.com/api-ws/v1/realtime?model=qwen3.8-livetranslate-flash-realtime", "Singapore workspace LiveTranslate URL")

        let asrDefault = try AliyunRegion.beijing.cloudASRURL()
        check(asrDefault.absoluteString == "wss://dashscope.aliyuncs.com/api-ws/v1/inference", "Beijing default ASR URL")
        let asrBeijing = try AliyunRegion.beijing.cloudASRURL(workspaceID: "ws-beijing")
        let asrSingapore = try AliyunRegion.singapore.cloudASRURL(workspaceID: "ws-singapore")
        check(asrBeijing.absoluteString == "wss://ws-beijing.cn-beijing.maas.aliyuncs.com/api-ws/v1/inference", "Beijing workspace ASR URL")
        check(asrSingapore.absoluteString == "wss://ws-singapore.ap-southeast-1.maas.aliyuncs.com/api-ws/v1/inference", "Singapore workspace ASR URL")

        do {
            _ = try AliyunRegion.sanitizedWorkspaceID("bad/host?inject=1")
            fatalError("invalid workspace ID must throw")
        } catch {
            checks += 1
        }
    }

    private static func socketJSON(_ frame: WebSocketFrame?) -> [String: Any]? {
        guard case .text(let text) = frame else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    @MainActor
    private static func waitForSocket(_ condition: () -> Bool, _ message: String) async throws {
        for _ in 0..<150 {
            if condition() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        check(condition(), message)
    }

    @MainActor
    private static func verifySonioxConfigurationAndStop() async throws {
        let connection = MockWebSocketConnection()
        let dialer = MockWebSocketDialer(connections: [connection])
        let longTerms = (0..<100).map { "\($0) " + String(repeating: "术", count: 36) + #" "/""# }
        let config = SonioxRealtimeConfig(targetLanguage: .traditionalChinese, terms: ["Custom term", "custom term"] + longTerms)
        let actions = SendableBox<LiveTranslateAction>()
        let client = SonioxRealtimeClient(config: config, apiKey: " test-soniox-key ", dialer: dialer,
                                          finishTimeout: 0.8, onAction: { actions.append($0) }, onError: { _, _ in })
        try await client.start()
        let request = dialer.requests.first
        let payload = socketJSON(connection.sentFrames.first)
        check(request?.url == SonioxRealtimeProtocol.endpoint && request?.value(forHTTPHeaderField: "Authorization") == "Bearer test-soniox-key",
              "Soniox configuration uses Bearer auth on the WebSocket request")
        check(payload?["model"] as? String == "stt-rt-v6" && payload?["api_key"] == nil, "Soniox first frame omits the key")
        check(payload?["audio_format"] as? String == "pcm_s16le" && payload?["sample_rate"] as? Int == 16000 &&
              payload?["num_channels"] as? Int == 1, "Soniox audio format is 16kHz mono PCM")
        check(payload?["enable_endpoint_detection"] as? Bool == true && payload?["enable_reconnect"] as? Bool == true,
              "Soniox enables endpoint detection and reconnect")
        check(payload?["translation"] as? [String: String] == ["type": "one_way", "target_language": "zh"],
              "Soniox one-way translation uses the target speech code")
        let context = payload?["context"] as? [String: [String]] ?? [:]
        let terms = context["terms"] ?? []
        let contextBytes = try JSONSerialization.data(withJSONObject: context).count
        check(terms.first == "Custom term" && !terms.contains("custom term") && terms.count > 1 &&
              terms.count < 100 && contextBytes <= 4096, "Soniox keeps priority and caps the encoded context budget")
        let manyTerms = SonioxRealtimeConfig(targetLanguage: .japanese, terms: (0..<120).map { "term-\($0)" })
        let many = try SonioxRealtimeProtocol.configuration(manyTerms)
        let manyContext = socketJSON(.text(many))?["context"] as? [String: [String]]
        check(manyContext?["terms"]?.count == 100 && manyContext?["terms"]?.last == "term-99", "Soniox caps terms at 100")
        let withoutTerms = try SonioxRealtimeProtocol.configuration(.init(targetLanguage: .french))
        check(socketJSON(.text(withoutTerms))?["context"] == nil, "Soniox omits empty context")

        let pcm = Data(repeating: 42, count: 6400)
        await client.sendPCM16k(pcm)
        let stopped = AtomicFlag()
        let stop = Task { await client.stop(); stopped.set() }
        try await waitForSocket({ connection.sentFrames.contains(.text("")) }, "Soniox sends the empty text frame")
        check(connection.sentFrames.dropFirst() == [.data(Data(pcm.prefix(3200))), .data(Data(pcm.suffix(3200))), .text("")],
              "Soniox drains binary PCM and then sends the empty text frame")
        connection.pushText(["finished": false, "tokens": [["text": "Tail", "is_final": true, "translation_status": "original"]]])
        try await waitForSocket({ actions.values.count == 1 }, "Soniox reads response frames while finishing")
        check(!connection.closed && !stopped.isSet, "Soniox keeps the connection open until finished")
        connection.pushText(["finished": true, "tokens": [["text": "会议结束", "is_final": true, "translation_status": "translation"]]])
        await stop.value
        check(connection.closed && actions.values.contains {
            if case .commit(_, _, "Tail", "會議結束") = $0 { return true }
            return false
        }, "Soniox commits the final tail and closes after finished")
    }

    private static func verifySonioxTokenAssembly() {
        func token(_ text: String, _ status: String? = nil, final: Bool = true) -> SonioxToken {
            SonioxToken(text: text, isFinal: final, translationStatus: status)
        }
        let end = token("<end>")
        let time = Date(timeIntervalSince1970: 100)
        var assembler = SonioxTurnAssembler(targetLanguage: .traditionalChinese)
        let first = assembler.consume([token("Good", "original"), token(" day", "original", final: false),
                                       token("你好", "translation", final: false)], now: time)
        guard case .draft(let id, time, "Good day", "你好") = first.first else {
            fatalError("FAIL: Soniox joins final tokens and the provisional tail")
        }
        let revised = assembler.consume([token(" morning", "original", final: false),
                                         token("早安", "translation", final: false), token("<end>", final: false)])
        check(revised == [.draft(id: id, date: time, original: "Good morning", translated: "早安")],
              "Soniox replaces both non-final tails and ignores non-final boundaries")
        let atBoundary = assembler.consume([token(" morning.", "original"), end])
        check(atBoundary == [.draft(id: id, date: time, original: "Good morning.", translated: "")],
              "Soniox waits for translation after the source endpoint")
        let late = assembler.consume([token("早安，", "translation"), token("朋友", "translation", final: false)])
        check(late == [.draft(id: id, date: time, original: "Good morning.", translated: "早安，朋友")],
              "Soniox holds a final translation prefix while the remaining tail is provisional")
        let complete = assembler.consume([token("大家好。", "translation")])
        check(complete == [.commit(id: id, date: time, original: "Good morning.", translated: "早安，大家好。")],
              "Soniox pairs the late complete translation with the original turn")

        let noTranslation = assembler.consume([token("会议开始。", "none"), end])
        check(noTranslation.contains {
            if case .commit(_, _, "會議開始。", "") = $0 { return true }
            return false
        }, "Soniox immediately commits only the original when all tokens are none")

        _ = assembler.consume([token("Translated later.", "original"), end])
        let whileWaiting = assembler.consume([token("本来就是中文。", "none"), end])
        check(whileWaiting.contains {
            if case .commit(_, _, "本來就是中文。", "") = $0 { return true }
            return false
        }, "Soniox commits an already-target-language segment while the previous translation is pending")
        let afterNone = assembler.consume([token("译文来了。", "translation")])
        check(afterNone.contains {
            if case .commit(_, _, "Translated later.", "譯文來了。") = $0 { return true }
            return false
        }, "Soniox keeps the preceding translation paired across a same-language segment")

        let adjacent = assembler.consume([token("One.", "original"), end, token("Two.", "original"), end])
        check(adjacent.contains {
            if case .draft(_, _, "One. Two.", "") = $0 { return true }
            return false
        }, "Soniox merges adjacent source segments with ambiguous translation boundaries")
        let one = assembler.consume([token("第一句。", "translation")])
        check(one.allSatisfy { if case .commit = $0 { return false }; return true },
              "Soniox leaves two ambiguous endpoints open when only one translation has arrived")
        let merged = assembler.consume([token(" 第二句。", "translation")], finished: true)
        check(merged.contains {
            if case .commit(_, _, "One. Two.", "第一句。 第二句。") = $0 { return true }
            return false
        }, "Soniox flushes both late translations in one caption on finished")

        let distinct = assembler.consume([
            token("First.", "original"), token("第一句。", "translation"), end,
            token("Second.", "original"), token("第二句。", "translation"), end
        ])
        check(distinct.count == 2 && distinct.allSatisfy { if case .commit = $0 { return true }; return false },
              "Soniox preserves clear boundaries within a single response")
        let tail = assembler.consume([token("Last phrase", "original"), token("最后一句", "translation")], finished: true)
        check(tail.contains {
            if case .commit(_, _, "Last phrase", "最後一句") = $0 { return true }
            return false
        }, "Soniox flushes a confirmed tail without an endpoint")
    }

    private static func verifySonioxSoftSplit() {
        func token(_ text: String, _ status: String) -> SonioxToken {
            SonioxToken(text: text, isFinal: true, translationStatus: status)
        }
        var assembler = SonioxTurnAssembler(targetLanguage: .simplifiedChinese)
        let first = assembler.consume([token("First sentence.", "original"), token("第一句。", "translation")])
        guard case .draft(let id, _, _, _) = first.last else { fatalError("missing first draft") }
        let waiting = assembler.consume([token(" Second sentence.", "original"),
                                         token(String(repeating: "译", count: 27), "translation")])
        check(!waiting.contains { if case .commit = $0 { return true }; return false }, "soft split waits for translated punctuation")
        let split = assembler.consume([token("。", "translation"), token(" tail", "original"), token("尾巴", "translation")])
        check(split.contains { if case .commit(let actual, _, "First sentence. Second sentence.", let translated) = $0 {
            return actual == id && translated == "第一句。" + String(repeating: "译", count: 27) + "。"
        }; return false }, "soft split commits aligned confirmed sentences")
        check(split.contains { if case .draft(let next, _, "tail", "尾巴") = $0 { return next != id }; return false },
              "soft split carries both tails to a new caption")
        var decimal = SonioxTurnAssembler(targetLanguage: .english, softSplitMinChars: 1)
        let result = decimal.consume([token("Value 3.14", "none")])
        check(!result.contains { if case .commit = $0 { return true }; return false }, "soft split does not split decimal numbers")
    }

    @MainActor
    private static func verifySonioxIncrementalSpeech() async throws {
        final class Worker: SpokenSynthesizing, @unchecked Sendable {
            let requests = SendableBox<String>()
            func stop() {}
            func stream(_ text: String, voice: String, language: MeetingLanguage, id: UUID?) -> AsyncThrowingStream<SpokenClip, Error> {
                requests.append(text)
                return AsyncThrowingStream { continuation in
                    continuation.yield(SpokenClip(pcm: Data(repeating: 16, count: 48000), sampleRate: 24000))
                    continuation.finish()
                }
            }
        }
        let worker = Worker(), player = MockHeadphonePlayer()
        var voice = SpokenSettings()
        voice.outputUID = "test"
        let playback = SpokenPlayback(settings: voice, makeWorker: { _, _ in worker }, makePlayer: { _, _ in player },
            availableOutputs: { [SpokenOutput(id: 1, uid: "test", name: "test", automaticEligible: true)] },
            installed: { _ in true }, monitorsOutputs: false)
        var settings = AppSettings()
        settings.liveTranslationProvider = .soniox
        settings.targetLanguage = .simplifiedChinese
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("soniox-speech-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        let model = AppModel(store: store, settings: settings, spoken: playback, startBackgroundWork: false)
        model.setSpokenEnabled(true)
        check(playback.enabled && !playback.externalAudioMode, "Soniox enables local speech")
        let id = UUID(), date = Date(), epoch = model.currentCaptureEpoch
        model.handleLiveTranslateAction(.draft(id: id, date: date, original: "source", translated: "第一句。"), epoch: epoch, settings: settings)
        model.handleLiveTranslateAction(.draft(id: id, date: date, original: "source", translated: "第一句。第二句！"), epoch: epoch, settings: settings)
        let commit = LiveTranslateAction.commit(id: id, date: date, original: "source", translated: "第一句。第二句！尾巴")
        model.handleLiveTranslateAction(commit, epoch: epoch, settings: settings)
        model.handleLiveTranslateAction(commit, epoch: epoch, settings: settings)
        for _ in 0..<100 {
            if worker.requests.values.count == 3 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        check(worker.requests.values == ["第一句。", "第二句！", "尾巴"], "Soniox queues each increment exactly once in order")
        playback.shutdown()
    }

    @MainActor
    private static func verifySonioxReconnect() async throws {
        let first = MockWebSocketConnection()
        let second = MockWebSocketConnection()
        let dialer = MockWebSocketDialer(connections: [first, second])
        let actions = SendableBox<LiveTranslateAction>()
        let reconnectURL = "wss://stt-rt.soniox.com/transcribe-websocket?reconnect=true&r=test"
        let pcmA = Data(repeating: 1, count: 3200)
        let pcmB = Data(repeating: 2, count: 3200)
        let pcmC = Data(repeating: 3, count: 3200)
        first.onSend = { frame, socket in
            if frame == .data(pcmB) { socket.failBinarySend = true }
        }
        second.onSend = { frame, socket in
            if frame == .text("") { socket.pushText(["seq": 3, "finished": true]) }
        }
        let client = SonioxRealtimeClient(config: .init(targetLanguage: .french), apiKey: "test-soniox-key",
                                          dialer: dialer, finishTimeout: 0.8, reconnectDelayScale: 0.03,
                                          onAction: { actions.append($0) }, onError: { _, _ in })
        try await client.start()
        first.pushText(["type": "reconnect", "reconnect_token": "token-1", "reconnect_url": reconnectURL])
        first.pushText(["seq": 1, "tokens": [
            ["text": "Hi", "is_final": true, "translation_status": "original"], ["text": "<end>", "is_final": true]
        ]])
        try await waitForSocket({ !actions.values.isEmpty }, "Soniox receives the first sequenced result")
        await client.sendPCM16k(pcmA)
        await client.sendPCM16k(pcmB)
        try await waitForSocket({ !second.sentFrames.isEmpty }, "Soniox reconnects after binary send failure")
        await client.sendPCM16k(pcmC)
        check(first.closed && dialer.requests.last?.url?.absoluteString == reconnectURL &&
              dialer.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer test-soniox-key",
              "Soniox uses the server's resume URL and Bearer auth")
        check(second.sentFrames.count == 1 && socketJSON(second.sentFrames.first)?["type"] as? String == "reconnect" &&
              socketJSON(second.sentFrames.first)?["reconnect_token"] as? String == "token-1" &&
              socketJSON(second.sentFrames.first)?["last_seq"] as? Int == 1,
              "Soniox waits for reconnected with the latest response sequence")
        first.pushText(["seq": 99, "finished": true])
        second.pushText(["type": "reconnected", "reconnect_token": "token-2", "last_request": 1])
        second.pushText(["seq": 1, "tokens": [["text": "duplicate", "is_final": true, "translation_status": "original"]]])
        second.pushText(["seq": 2, "tokens": [["text": "Salut", "is_final": true, "translation_status": "translation"]]])
        try await waitForSocket({ second.sentFrames.contains(.data(pcmC)) }, "Soniox resumes sending buffered PCM")
        check(second.sentFrames.dropFirst() == [.data(pcmB), .data(pcmC)],
              "Soniox resends only audio after the server acknowledgement, in order")
        await client.stop()
        let commits = actions.values.filter { if case .commit = $0 { return true }; return false }
        check(commits.count == 1 && commits.contains {
            if case .commit(_, _, "Hi", "Salut") = $0 { return true }
            return false
        }, "Soniox resumes the unfinished caption and ignores stale or replayed results")
    }

    @MainActor
    private static func verifySonioxHeartbeatTimeout() async throws {
        let first = MockWebSocketConnection()
        let second = MockWebSocketConnection()
        let dialer = MockWebSocketDialer(connections: [first, second])
        second.onSend = { frame, socket in
            if let message = socketJSON(frame), message["type"] as? String == "ping", let id = message["id"] {
                socket.pushText(["type": "pong", "id": id])
            }
        }
        let client = SonioxRealtimeClient(config: .init(targetLanguage: .english), apiKey: "test-soniox-key",
                                          dialer: dialer, heartbeatInterval: 0.03, finishTimeout: 0.1,
                                          reconnectDelayScale: 0.01, onAction: { _ in }, onError: { _, _ in })
        try await client.start()
        try await waitForSocket({ !second.sentFrames.isEmpty }, "Soniox reconnects after heartbeat timeout without audio")
        let pings = first.sentFrames.compactMap { socketJSON($0) }.filter { $0["type"] as? String == "ping" }
        check(pings.count == 2 && first.closed && pings[0]["id"] as? Int != pings[1]["id"] as? Int,
              "Soniox sends numbered JSON pings and reconnects after two consecutive misses")
        await client.stop()
        check(second.closed && second.sentFrames.contains(.text("")) && dialer.requests.count == 2,
              "Soniox closes after the bounded finish timeout and matching pongs prevent reconnects")
    }

    private static func verifySonioxTerminology() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tingqiao-soniox-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let domains = [TermDomain(id: "science", cues: [:]), TermDomain(id: "law", cues: [:])]
        func term(_ id: String, _ domain: String, _ english: String, _ chinese: String) -> ProfessionalTerm {
            ProfessionalTerm(id: id, domain: domain, kind: .fixed,
                             forms: ["en": .init(preferred: english), "zh-CN": .init(preferred: chinese)])
        }
        let builtIn = TermLibrary(version: 1, domains: domains, entries: [
            term("builtin", "science", "Built-in", "内置词"), term("other", "law", "Contract", "合同")
        ])
        let builtInURL = root.appendingPathComponent("builtin.json")
        try JSONEncoder().encode(builtIn).write(to: builtInURL)
        let custom = TermLibrary(version: 1, domains: domains, entries: [
            term("custom", "science", "Custom term", "自定义词"), term("duplicate", "science", "CUSTOM TERM", "新词")
        ])
        let customURL = root.appendingPathComponent("custom.json")
        try JSONEncoder().encode(custom).write(to: customURL)
        let service = TerminologyService(root: root, bundledURL: builtInURL, bundledWikidataURL: nil)
        _ = try await service.importLibrary(customURL)
        let selected = await service.realtimeTerms(selectedDomains: ["science"])
        let noDomains = await service.realtimeTerms(selectedDomains: [])
        check(selected == ["Custom term", "自定义词", "新词", "Built-in", "内置词"],
              "Soniox terminology filters selected domains, deduplicates, and prioritizes custom terms")
        check(noDomains.isEmpty, "Soniox terminology omits unselected domains")
    }

    @MainActor
    private static func verifySonioxBufferLimit() async throws {
        let first = MockWebSocketConnection()
        let second = MockWebSocketConnection()
        second.onSend = { frame, socket in
            if frame == .text("") { socket.pushText(["finished": true]) }
        }
        let dialer = MockWebSocketDialer(connections: [first, second])
        let client = SonioxRealtimeClient(config: .init(targetLanguage: .english), apiKey: "test-soniox-key",
                                          dialer: dialer, finishTimeout: 0.5, catchUpDelay: 0,
                                          reconnectDelayScale: 0.2, onAction: { _ in }, onError: { _, _ in })
        try await client.start()
        first.fail(BridgeError("test disconnect"))
        try await waitForSocket({ first.closed }, "Soniox invalidates the failed connection")
        let secondOfAudio = 16000 * 2
        let oldPCM = Data(repeating: 10, count: secondOfAudio)
        let recentPCM = Data(repeating: 20, count: 15 * secondOfAudio)
        await client.sendPCM16k(oldPCM + recentPCM)
        try await waitForSocket({ !second.sentFrames.isEmpty }, "Soniox starts a fresh stream when no resume token is available")
        await client.stop()
        let chunks = second.sentFrames.compactMap { frame -> Data? in
            if case .data(let pcm) = frame { return pcm }
            return nil
        }
        check(chunks.allSatisfy { $0.count <= 3200 } && chunks.reduce(into: Data(), { $0.append($1) }) == recentPCM,
              "Soniox replays the latest 15 seconds in ordered binary chunks")
    }

    @MainActor
    private static func verifySonioxTranslationStallAutoHeal() async throws {
        let first = MockWebSocketConnection()
        let second = MockWebSocketConnection()
        second.onSend = { frame, socket in
            if frame == .text("") { socket.pushText(["finished": true]) }
        }
        let dialer = MockWebSocketDialer(connections: [first, second])
        let actions = SendableBox<LiveTranslateAction>()
        let client = SonioxRealtimeClient(
            config: .init(targetLanguage: .simplifiedChinese),
            apiKey: "test-soniox-key",
            dialer: dialer,
            heartbeatInterval: 60,
            finishTimeout: 0.5,
            catchUpDelay: 0,
            reconnectDelayScale: 0.05,
            translationNudgeSeconds: 0.15,
            translationReconnectSeconds: 0.15,
            translationCheckInterval: 0.04,
            onAction: { actions.append($0) },
            onError: { _, _ in }
        )
        try await client.start()
        // Push finalized multi-sentence Korean text (>120 chars) with ZERO translation tokens
        let longKorean = "가설이 두 개 있는데 하나가 기각이 되면 어떡해? 뭐라고 얘기를 할 거야? 본인이 써 놓고도 본인이 뭘 가설로 삼았는지 모르면 어떡해? 10%면 통과했다고 할 수가 없잖아. 그럼 그걸 가지고 어떤 얘기를 할 수가 있어? 데이터 분석을 했는데 H2가 기각이 돼 버려서."
        first.pushText([
            "tokens": [
                ["text": longKorean, "is_final": true, "translation_status": "original", "language": "ko"]
            ]
        ])
        try await waitForSocket({
            first.sentFrames.contains {
                if case .text(let t) = $0 { return t.contains("\"finalize\"") }
                return false
            }
        }, "Soniox sends finalize nudge when translation stalls")
        try await waitForSocket({ dialer.requests.count == 2 && !second.sentFrames.isEmpty },
                                "Soniox opens a fresh stream after translation remains stalled")
        if case .text(let initText)? = second.sentFrames.first {
            check(initText.contains("\"translation\"") && !initText.contains("\"reconnect\""),
                  "Soniox stall recovery opens fresh stream with full translation config")
        } else {
            fatalError("FAIL: expected fresh configuration text frame on second connection")
        }
        let flushedCommits: [(String, String)] = actions.values.compactMap {
            if case .commit(_, _, let orig, let trans) = $0 { return (orig, trans) }
            return nil
        }
        check(flushedCommits.count >= 2 && flushedCommits.allSatisfy { !$0.0.isEmpty && $0.1.isEmpty },
              "Soniox splits accumulated untranslated text into multiple clean commits for backfill")
        // Verify new stream translates normally
        second.pushText([
            "tokens": [
                ["text": "새 연결입니다.", "is_final": true, "translation_status": "original", "language": "ko"],
                ["text": "这是新连接。", "is_final": true, "translation_status": "translation", "language": "zh"],
                ["text": "<end>", "is_final": true]
            ]
        ])
        try await waitForSocket({
            actions.values.contains {
                if case .commit(_, _, let orig, let trans) = $0 { return orig == "새 연결입니다." && trans == "这是新连接。" }
                return false
            }
        }, "Soniox resumes translating on the fresh connection")
        await client.stop()
    }

    private static func verifyLiveTranslate38NestedSchema() throws {
        // Text-only config
        let textConfig = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .simplifiedChinese, audioEnabled: false, voice: "Tina", voiceClone: false)
        let textPayload = LiveTranslateProtocol.sessionUpdatePayload(config: textConfig)
        let textSession = textPayload["session"] as! [String: Any]
        let textAudio = textSession["audio"] as! [String: Any]
        let textInput = textAudio["input"] as! [String: Any]
        let textFormat = textInput["format"] as! [String: Any]
        check((textSession["output_modalities"] as? [String]) == ["text"], "3.8 text-only output_modalities")
        check((textFormat["type"] as? String) == "pcm", "3.8 audio.input.format.type == pcm")
        check((textFormat["sample_rate"] as? Int) == 16000, "3.8 audio.input.format.sample_rate == 16000")
        check(textInput["sample_rate"] == nil, "3.8 sample_rate must be nested inside format, not input")
        check(textSession["voice"] == nil, "3.8 voice must not be top-level on session")
        check(textAudio["output"] == nil, "3.8 audio.output omitted in text-only mode")

        // Audio + preset voice config
        let audioConfig = LiveTranslateConfig(region: .singapore, workspaceID: "", targetLanguage: .english, audioEnabled: true, voice: "Cherry", voiceClone: false)
        let audioPayload = LiveTranslateProtocol.sessionUpdatePayload(config: audioConfig)
        let audioSession = audioPayload["session"] as! [String: Any]
        let audioObj = audioSession["audio"] as! [String: Any]
        let audioOutput = audioObj["output"] as! [String: Any]
        check((audioSession["output_modalities"] as? [String]) == ["text", "audio"], "3.8 audio+text output_modalities")
        check(audioSession["voice"] == nil, "3.8 voice is never top-level")
        check((audioOutput["voice"] as? String) == "Cherry", "3.8 voice nested under audio.output.voice")

        // Audio + voice clone config
        let cloneConfig = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .korean, audioEnabled: true, voice: "Tina", voiceClone: true)
        let cloneSession = LiveTranslateProtocol.sessionUpdatePayload(config: cloneConfig)["session"] as! [String: Any]
        let cloneOutput = (cloneSession["audio"] as! [String: Any])["output"] as! [String: Any]
        check((cloneOutput["voice"] as? String) == "default", "3.8 voice clone sets audio.output.voice = default")
        check((cloneSession["enable_voice_clone"] as? Bool) == true, "3.8 voice clone flag set")
    }

    @MainActor
    private static func verifyStartedSessionModeReconnect() async throws {
        for mode in ["vision", "audio", "server-error"] {
            let first = MockWebSocketConnection()
            let second = MockWebSocketConnection()
            let dialer = MockWebSocketDialer(connections: [first, second])
            let errors = SendableBox<String>()
            let actions = SendableBox<LiveTranslateAction>()
            for connection in [first, second] {
                connection.onSend = { frame, conn in
                    guard case .text(let text) = frame, let data = text.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          object["type"] as? String == "session.update",
                          let session = object["session"] as? [String: Any] else { return }
                    conn.pushText(["type": "session.updated", "session": session])
                }
            }
            let config = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .english, audioEnabled: false)
            let client = LiveTranslateClient(config: config, apiKey: "test", dialer: dialer, finishTimeoutSeconds: 0.01,
                                             onAction: { actions.append($0) }, onError: { message, _ in errors.append(message) })
            try await client.start()
            first.pushText(["type": "session.created"])
            try await Task.sleep(for: .milliseconds(40))
            await client.sendPCM16k(Data(repeating: 42, count: 3200))
            try await Task.sleep(for: .milliseconds(40))
            check(first.sentFrames.contains { if case .text(let text) = $0 { return text.contains("input_audio_buffer.append") }; return false }, "first audio sent before \(mode) switch")
            switch mode {
            case "vision": await client.setVisionEnabled(true)
            case "audio": await client.setAudioEnabled(true)
            default: first.pushText(["type": "error", "error": ["code": "invalid_value", "message": "Session already started or finished"]])
            }
            try await Task.sleep(for: .milliseconds(40))
            check(dialer.requests.count == 2 && first.closed, "\(mode) immediately reconnects")
            let oldUpdates = first.sentFrames.filter { if case .text(let text) = $0 { return text.contains("session.update") }; return false }
            check(oldUpdates.count == 1, "\(mode) does not update started connection")
            second.pushText(["type": "session.created"])
            try await Task.sleep(for: .milliseconds(40))
            let sessions: [[String: Any]] = second.sentFrames.compactMap { frame in
                guard case .text(let text) = frame, let data = text.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      object["type"] as? String == "session.update" else { return nil }
                return object["session"] as? [String: Any]
            }
            check(sessions.count == 1, "\(mode) sends one new session update")
            if let session = sessions.first {
                check(mode == "vision" ? session["input_modalities"] as? [String] == ["audio", "video"] : session["input_modalities"] == nil, "\(mode) reconnect input modalities")
                check(session["output_modalities"] as? [String] == (mode == "audio" ? ["text", "audio"] : ["text"]), "\(mode) reconnect output modalities")
            }
            check(errors.values.isEmpty, "\(mode) reconnect has no error banner")
            check(actions.values.contains { if case .status = $0 { return true }; return false }, "\(mode) reconnect reports status")
            await client.stop()
        }
    }

    @MainActor
    private static func verifyLiveTranslateModalitiesToggleAndGracefulStop() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tingqiao-live-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)

        let conn = MockWebSocketConnection()
        let sessionUpdates = SendableBox<[String: Any]>()
        let sawFinish = AtomicFlag()
        conn.onSend = { frame, connection in
            guard case .text(let text) = frame,
                  let data = text.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String else { return }
            if type == "session.update", let session = obj["session"] as? [String: Any] {
                sessionUpdates.append(session)
                connection.pushText(["type": "session.updated", "session": session])
            } else if type == "session.finish" {
                sawFinish.set()
                // Server emits final turn AFTER receiving session.finish, then sends session.finished!
                connection.pushText(["type": "conversation.item.created", "previous_item_id": "in-final", "item": ["id": "out-final", "role": "assistant"]])
                connection.pushText(["type": "conversation.item.input_audio_transcription.completed", "item_id": "in-final", "transcript": "Goodbye."])
                connection.pushText(["type": "response.created", "response": ["id": "resp-final"]])
                connection.pushText(["type": "response.text.done", "response_id": "resp-final", "item_id": "out-final", "text": "再见。"])
                connection.pushText(["type": "response.done", "response": ["id": "resp-final", "status": "completed"]])
                connection.pushText(["type": "session.finished"])
            }
        }
        let dialer = MockWebSocketDialer(connections: [conn])

        let fakeHeadphone = SpokenOutput(id: 99, uid: "mock-headphones", name: "Mock Headphones", automaticEligible: true)
        let mockPlayer = MockHeadphonePlayer()
        let localTTSCalled = AtomicFlag()
        final class GuardWorker: SpokenSynthesizing, @unchecked Sendable {
            let onCall: @Sendable () -> Void
            init(onCall: @escaping @Sendable () -> Void) { self.onCall = onCall }
            func stream(_ text: String, voice: String, language: MeetingLanguage, id: UUID?) -> AsyncThrowingStream<SpokenClip, Error> {
                onCall()
                return AsyncThrowingStream { $0.finish() }
            }
            func stop() {}
        }

        var spokenSettings = SpokenSettings()
        spokenSettings.outputUID = "mock-headphones"
        spokenSettings.volume = 0.75
        let playback = SpokenPlayback(
            settings: spokenSettings,
            makeWorker: { _, _ in GuardWorker { localTTSCalled.set() } },
            makePlayer: { _, _ in mockPlayer },
            availableOutputs: { [fakeHeadphone] },
            installed: { _ in true },
            monitorsOutputs: false
        )
        playback.setExternalAudioMode(true)
        check(!playback.enabled, "broadcast toggle defaults to OFF")

        var settings = AppSettings()
        settings.liveTranslateEnabled = true
        settings.liveTranslateRegion = .beijing
        settings.targetLanguage = .simplifiedChinese
        let model = AppModel(store: store, settings: settings, startBackgroundWork: false)
        let epoch = model.currentCaptureEpoch

        let config = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .simplifiedChinese, audioEnabled: false, voice: "Tina", voiceClone: false)
        let client = LiveTranslateClient(config: config, apiKey: "sk-test-fake-key-12345678", dialer: dialer, initialAudioEpoch: playback.externalEpoch, onAction: { action in
            Task { @MainActor in
                switch action {
                case .audio(let pcm, let rate, let audioEpoch, let id):
                    _ = playback.enqueueExternalAudio(pcm, sampleRate: rate, epoch: audioEpoch, captionID: id)
                case .resetAudio(let audioEpoch):
                    playback.resetExternalAudio(epoch: audioEpoch)
                default:
                    model.handleLiveTranslateAction(action, epoch: epoch, settings: settings)
                }
            }
        }, onError: { _, _ in })

        try await client.start()
        conn.pushText(["type": "session.created"])
        try await Task.sleep(for: .milliseconds(40))

        let updates1 = sessionUpdates.values
        check(updates1.count == 1, "initial session.update sent after session.created")
        check((updates1[0]["output_modalities"] as? [String]) == ["text"], "text-only modality when broadcast switch is OFF")

        // Turn 1: text-only
        conn.pushText(["type": "conversation.item.created", "previous_item_id": "in-1", "item": ["id": "out-1", "role": "assistant"]])
        conn.pushText(["type": "conversation.item.input_audio_transcription.completed", "item_id": "in-1", "transcript": "Hello everyone."])
        conn.pushText(["type": "response.created", "response": ["id": "resp-1"]])
        conn.pushText(["type": "response.text.delta", "response_id": "resp-1", "item_id": "out-1", "delta": "大家好。"])
        let samplePCM = Data(repeating: 42, count: 4800)
        conn.pushText(["type": "response.audio.delta", "response_id": "resp-1", "item_id": "out-1", "delta": samplePCM.base64EncodedString()])
        conn.pushText(["type": "response.done", "response": ["id": "resp-1", "status": "completed"]])
        try await Task.sleep(for: .milliseconds(60))

        check(model.jobs.count == 1 && model.jobs[0].stage == .done, "LiveTranslate commits completed job directly")
        check(model.jobs[0].original == "Hello everyone." && model.jobs[0].translated == "大家好。", "source and target paired")
        check(mockPlayer.playedClips.isEmpty, "no audio played when broadcast switch is OFF")
        check(!localTTSCalled.isSet, "local TTS never invoked")

        // Runtime toggle ON: confirmed via session.updated -> audio plays
        playback.setEnabled(true)
        await client.setAudioEnabled(true, audioEpoch: playback.externalEpoch)
        try await Task.sleep(for: .milliseconds(40))
        let updates2 = sessionUpdates.values
        check(updates2.count == 2 && (updates2[1]["output_modalities"] as? [String]) == ["text", "audio"], "runtime toggle ON confirmed")
        let audioOut = (updates2[1]["audio"] as? [String: Any])?["output"] as? [String: Any]
        check((audioOut?["voice"] as? String) == "Tina", "audio.output.voice configured on toggle ON")

        conn.pushText(["type": "conversation.item.created", "previous_item_id": "in-2", "item": ["id": "out-2", "role": "assistant"]])
        conn.pushText(["type": "conversation.item.input_audio_transcription.completed", "item_id": "in-2", "transcript": "Let's begin."])
        conn.pushText(["type": "response.created", "response": ["id": "resp-2"]])
        conn.pushText(["type": "response.audio_transcript.delta", "response_id": "resp-2", "item_id": "out-2", "delta": "我们开始吧。"])
        conn.pushText(["type": "response.audio.delta", "response_id": "resp-2", "item_id": "out-2", "delta": samplePCM.base64EncodedString()])
        try await Task.sleep(for: .milliseconds(60))
        check(mockPlayer.playedClips.count == 1 && mockPlayer.playedClips[0].sampleRate == 24_000, "cloud 24kHz audio routed to headphone player")
        check(mockPlayer.volumes.last == 0.75, "headphone player honors shared volume")

        // Runtime toggle OFF mid-response: stops immediately & drops stale audio
        let stopsBefore = mockPlayer.stopCount
        playback.setEnabled(false)
        await client.setAudioEnabled(false, audioEpoch: playback.externalEpoch)
        try await Task.sleep(for: .milliseconds(40))
        check(mockPlayer.stopCount > stopsBefore, "toggling OFF stops active playback immediately")
        conn.pushText(["type": "response.audio.delta", "response_id": "resp-2", "item_id": "out-2", "delta": samplePCM.base64EncodedString()])
        conn.pushText(["type": "response.done", "response": ["id": "resp-2", "status": "completed"]])
        try await Task.sleep(for: .milliseconds(50))
        check(mockPlayer.playedClips.count == 1, "stale in-flight audio dropped after toggle OFF")

        // Graceful stop: sends session.finish, waits for final turn + session.finished before closing!
        await client.stop()
        try await Task.sleep(for: .milliseconds(40))
        check(sawFinish.isSet && conn.closed, "stop sends session.finish and closes after session.finished")
        check(model.jobs.count == 3, "final turn emitted during session.finish is persisted")
        check(model.jobs[2].original == "Goodbye." && model.jobs[2].translated == "再见。", "final turn text intact")
        check(!localTTSCalled.isSet, "local TTS never called")

        playback.shutdown()
        await model.shutdown()
    }

    @MainActor
    private static func verifyAppModelLiveTranslateInitialAudioAndRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tingqiao-appmodel-live-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)

        final class ManualCompletionPlayer: SpokenPlaying {
            var playedClips: [SpokenClip] = []
            var pendingCompletions: [@Sendable () -> Void] = []
            var stopCount = 0
            func matches(_ output: SpokenOutput, sampleRate: Int) -> Bool { true }
            func play(_ clip: SpokenClip, speed: Double, completion: @escaping @Sendable () -> Void) throws {
                try enqueue(clip, completion: completion)
            }
            func enqueue(_ clip: SpokenClip, completion: @escaping @Sendable () -> Void) throws {
                playedClips.append(clip)
                pendingCompletions.append(completion)
            }
            func setSpeed(_ speed: Double) {}
            func setVolume(_ volume: Double) {}
            func pause() {}
            func finishLine() {}
            func stop() { stopCount += 1 }
        }

        let fakeHeadphone = SpokenOutput(id: 55, uid: "wired-hp", name: "Wired Headphones", automaticEligible: true)
        let player = ManualCompletionPlayer()
        var spokenSettings = SpokenSettings()
        spokenSettings.outputUID = "wired-hp"
        let spoken = SpokenPlayback(
            settings: spokenSettings,
            makePlayer: { _, _ in player },
            availableOutputs: { [fakeHeadphone] },
            installed: { _ in true },
            monitorsOutputs: false
        )

        var settings = AppSettings()
        settings.liveTranslateEnabled = true
        settings.liveTranslateRegion = .beijing
        settings.targetLanguage = .simplifiedChinese
        let model = AppModel(store: store, settings: settings, spoken: spoken, startBackgroundWork: false)

        // 1. User enables headphone broadcast BEFORE starting the meeting.
        model.setSpokenEnabled(true)
        check(model.spoken.enabled, "broadcast toggle enabled before start")

        let conn1 = MockWebSocketConnection()
        let conn2 = MockWebSocketConnection()
        let conn3 = MockWebSocketConnection()
        for c in [conn1, conn2, conn3] {
            c.onSend = { frame, connection in
                guard case .text(let text) = frame,
                      let data = text.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let type = obj["type"] as? String else { return }
                if type == "session.update", let session = obj["session"] as? [String: Any] {
                    connection.pushText(["type": "session.updated", "session": session])
                } else if type == "session.finish" {
                    connection.pushText(["type": "session.finished"])
                }
            }
        }
        model.webSocketDialer = MockWebSocketDialer(connections: [conn1, conn2, conn3])

        // Session 1: mirrors AppModel.beginCapture() LiveTranslate wiring
        model.spoken.setExternalAudioMode(true)
        let epoch1 = model.currentCaptureEpoch
        let config1 = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .simplifiedChinese, audioEnabled: model.spoken.enabled)
        let client1 = model.makeLiveTranslateClient(config: config1, apiKey: "sk-test-fake-12345678",
                                                    initialAudioEpoch: model.spoken.externalEpoch,
                                                    captureEpoch: epoch1, settings: settings)
        model.attachLiveTranslateForTesting(client1)
        try await client1.start()
        conn1.pushText(["type": "session.created"])
        try await Task.sleep(for: .milliseconds(30))

        let pcmChunk = Data(repeating: 21, count: 4800)
        conn1.pushText(["type": "conversation.item.created", "previous_item_id": "u1", "item": ["id": "a1", "role": "assistant"]])
        conn1.pushText(["type": "response.created", "response": ["id": "r1"]])
        conn1.pushText(["type": "response.audio_transcript.delta", "response_id": "r1", "item_id": "a1", "delta": "第一句语音。"])
        conn1.pushText(["type": "response.audio.delta", "response_id": "r1", "item_id": "a1", "delta": pcmChunk.base64EncodedString()])
        try await Task.sleep(for: .milliseconds(50))

        check(player.playedClips.count == 1, "initial cloud audio reaches enabled player on first start without toggling")
        check(model.spoken.reading.id != nil, "reading highlight active for initial cloud audio")
        let staleCompletion = player.pendingCompletions.removeFirst()

        // Toggle OFF then ON via AppModel.setSpokenEnabled, and verify stale completion callback cannot corrupt new playback
        model.setSpokenEnabled(false)
        try await Task.sleep(for: .milliseconds(30))
        model.setSpokenEnabled(true)
        try await Task.sleep(for: .milliseconds(30))

        conn1.pushText(["type": "conversation.item.created", "previous_item_id": "u2", "item": ["id": "a2", "role": "assistant"]])
        conn1.pushText(["type": "response.created", "response": ["id": "r2"]])
        conn1.pushText(["type": "response.audio.delta", "response_id": "r2", "item_id": "a2", "delta": pcmChunk.base64EncodedString()])
        try await Task.sleep(for: .milliseconds(50))
        check(player.playedClips.count == 2, "cloud audio resumes playing after runtime toggle OFF->ON")
        let activeHighlight = model.spoken.reading.id
        check(activeHighlight != nil, "new playback sets reading highlight")

        // Fire stale completion from playback #1 — MUST be ignored!
        staleCompletion()
        try await Task.sleep(for: .milliseconds(20))
        check(model.spoken.reading.id == activeHighlight, "old player completion callback ignored after reset")

        // Stop Session 1
        let session1AudioEpoch = model.spoken.externalEpoch
        await client1.stop()
        model.attachLiveTranslateForTesting(nil)
        model.spoken.endMeeting()
        model.spoken.setExternalAudioMode(false)

        // Late audio buffer from Session 1 must be rejected!
        model.handleLiveTranslateAction(.audio(pcm: pcmChunk, sampleRate: 24_000, epoch: session1AudioEpoch, captionID: UUID()),
                                        epoch: epoch1, settings: settings)
        check(player.playedClips.count == 2, "late audio buffer after stop rejected")

        // Session 2 (restart with toggle STILL ON): initial audio must play immediately again!
        model.spoken.setExternalAudioMode(true)
        let config2 = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .simplifiedChinese, audioEnabled: model.spoken.enabled)
        let client2 = model.makeLiveTranslateClient(config: config2, apiKey: "sk-test-fake-12345678",
                                                    initialAudioEpoch: model.spoken.externalEpoch,
                                                    captureEpoch: model.currentCaptureEpoch, settings: settings)
        model.attachLiveTranslateForTesting(client2)
        try await client2.start()
        conn2.pushText(["type": "session.created"])
        try await Task.sleep(for: .milliseconds(30))
        conn2.pushText(["type": "conversation.item.created", "previous_item_id": "u3", "item": ["id": "a3", "role": "assistant"]])
        conn2.pushText(["type": "response.created", "response": ["id": "r3"]])
        conn2.pushText(["type": "response.audio.delta", "response_id": "r3", "item_id": "a3", "delta": pcmChunk.base64EncodedString()])
        try await Task.sleep(for: .milliseconds(50))
        check(player.playedClips.count == 3, "restarted session plays initial cloud audio immediately")
        // Late buffer with Session 1's old audio epoch during Session 2 is also rejected!
        model.handleLiveTranslateAction(.audio(pcm: pcmChunk, sampleRate: 24_000, epoch: session1AudioEpoch, captionID: UUID()),
                                        epoch: model.currentCaptureEpoch, settings: settings)
        check(player.playedClips.count == 3, "stale epoch buffer from previous session rejected during new session")
        await client2.stop()
        model.attachLiveTranslateForTesting(nil)
        model.spoken.endMeeting()
        model.spoken.setExternalAudioMode(false)

        // Session 3 (text-only start with toggle OFF): never plays audio
        model.setSpokenEnabled(false)
        model.spoken.setExternalAudioMode(true)
        let config3 = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .simplifiedChinese, audioEnabled: model.spoken.enabled)
        let client3 = model.makeLiveTranslateClient(config: config3, apiKey: "sk-test-fake-12345678",
                                                    initialAudioEpoch: model.spoken.externalEpoch,
                                                    captureEpoch: model.currentCaptureEpoch, settings: settings)
        model.attachLiveTranslateForTesting(client3)
        try await client3.start()
        conn3.pushText(["type": "session.created"])
        try await Task.sleep(for: .milliseconds(30))
        conn3.pushText(["type": "response.created", "response": ["id": "r4"]])
        conn3.pushText(["type": "response.audio.delta", "response_id": "r4", "item_id": "a4", "delta": pcmChunk.base64EncodedString()])
        try await Task.sleep(for: .milliseconds(40))
        check(player.playedClips.count == 3, "text-only start never plays audio")

        await client3.stop()
        model.attachLiveTranslateForTesting(nil)
        await model.shutdown()
    }

    private static func verifyLiveTranslateSoftSplit() {
        let t = Date(timeIntervalSince1970: 1000)
        var c = LiveTranslateTurnCoordinator(audioEnabled: true, confirmedAudioEnabled: true, initialAudioEpoch: 7)
        _ = c.handle(.conversationItemCreated(itemID: "a", role: "assistant", previousItemID: "u"), now: t)
        _ = c.handle(.responseCreated(responseID: "r"), now: t)
        _ = c.handle(.inputTranscriptionDelta(itemID: "u", delta: "First source."), now: t)
        let early = c.handle(.responseTextDelta(responseID: "r", itemID: "a", delta: "First. Second."), now: t.addingTimeInterval(29))
        guard case let .draft(firstID, firstDate, _, _) = early.first else { fatalError("FAIL: expected early draft") }
        check(firstDate == t, "first segment retains its start time")
        let decimal = c.handle(.responseTextDelta(responseID: "r", itemID: "a", delta: " Value 3.14"), now: t.addingTimeInterval(30))
        guard case let .draft(decimalID, _, _, _) = decimal.first else { fatalError("FAIL: decimal must not split") }
        check(decimalID == firstID, "multiple early sentences and decimal remain on the first card")
        let split = c.handle(.responseTextDelta(responseID: "r", itemID: "a", delta: "!"), now: t.addingTimeInterval(31))
        check(split == [.commit(id: firstID, date: t, original: "First source.", translated: "First. Second. Value 3.14!")], "sentence boundary commits first card")
        let next = c.handle(.responseTextDelta(responseID: "r", itemID: "a", delta: " Next part"), now: t.addingTimeInterval(32))
        guard case let .draft(secondID, secondDate, original, translated) = next.first else { fatalError("FAIL: expected second draft") }
        check(secondID != firstID && secondDate == t.addingTimeInterval(31) && original.isEmpty && translated == " Next part", "new card contains only remaining translation")
        let audio = c.handle(.responseAudioDelta(responseID: "r", itemID: "a", pcm: Data([1, 2])), now: t.addingTimeInterval(32))
        check(audio == [.audio(pcm: Data([1, 2]), sampleRate: 24_000, epoch: 7, captionID: secondID)], "audio epoch and permission survive splitting")
        _ = c.handle(.inputTranscriptionDelta(itemID: "u", delta: " Next source"), now: t.addingTimeInterval(33))
        let done = c.handle(.responseTextDone(responseID: "r", itemID: "a", text: "First. Second. Value 3.14! Next part."), now: t.addingTimeInterval(34))
        check(done == [.draft(id: secondID, date: secondDate, original: " Next source", translated: " Next part.")], "full text done strips committed prefix")
        let completed = c.handle(.inputTranscriptionCompleted(itemID: "u", transcript: "First source. Next source."), now: t.addingTimeInterval(35))
        check(completed == [.draft(id: secondID, date: secondDate, original: " Next source.", translated: " Next part.")], "full source completed strips committed prefix")
        let final = c.handle(.responseDone(responseID: "r", outputItemIDs: ["a"], status: "completed", errorMessage: nil), now: t.addingTimeInterval(36))
        check(final == [.commit(id: secondID, date: secondDate, original: "Next source.", translated: "Next part.")], "response done commits only second card")
        check(c.flush().isEmpty, "flush does not duplicate final card")

        var revised = LiveTranslateTurnCoordinator(audioEnabled: false, softSplitIntervalSeconds: 1)
        _ = revised.handle(.conversationItemCreated(itemID: "a", role: "assistant", previousItemID: "u"), now: t)
        _ = revised.handle(.inputTranscriptionDelta(itemID: "u", delta: "原始句子。"), now: t)
        _ = revised.handle(.responseAudioTranscriptDelta(responseID: "r", itemID: "a", delta: "前面的句子。"), now: t.addingTimeInterval(1))
        let revision = revised.handle(.responseAudioTranscriptDone(responseID: "r", itemID: "a", transcript: "前面的句子！后续。"), now: t.addingTimeInterval(1.1))
        guard case let .draft(_, _, _, revisionText) = revision.first else { fatalError("FAIL: expected revised draft") }
        check(revisionText == "后续。", "revised punctuation does not repeat committed text")
        let revisionOriginal = revised.handle(.inputTranscriptionCompleted(itemID: "u", transcript: "原始句子！后续原文。"), now: t.addingTimeInterval(1.2))
        guard case let .draft(_, _, revisionSource, _) = revisionOriginal.first else { fatalError("FAIL: expected revised source") }
        check(revisionSource == "后续原文。", "revised source does not repeat committed text")
        check(revised.flush().count == 1 && revised.flush().isEmpty, "flush commits remainder once")

        var empty = LiveTranslateTurnCoordinator(audioEnabled: false, softSplitIntervalSeconds: 1)
        _ = empty.handle(.responseTextDelta(responseID: "r", itemID: "a", delta: "结束。"), now: t)
        _ = empty.handle(.responseTextDone(responseID: "r", itemID: "a", text: "结束。"), now: t.addingTimeInterval(1))
        check(empty.handle(.responseDone(responseID: "r", outputItemIDs: ["a"], status: "completed", errorMessage: nil), now: t.addingTimeInterval(2)).isEmpty && empty.flush().isEmpty, "empty remainder is never committed")
    }

    private static func verifyLiveTranslateSoftSplitTransport() async throws {
        let connection = MockWebSocketConnection()
        connection.onSend = { frame, socket in
            if case .text(let text) = frame, text.contains("session.update") {
                socket.pushText(["type": "session.updated", "session": ["output_modalities": ["text"]]])
            }
        }
        let actions = SendableBox<LiveTranslateAction>()
        let config = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .english, audioEnabled: false)
        let client = LiveTranslateClient(config: config, apiKey: "test-key", dialer: MockWebSocketDialer(connections: [connection]),
            finishTimeoutSeconds: 0.01, heartbeatIntervalSeconds: 120, onAction: { actions.append($0) }, onError: { _, _ in })
        try await client.start()
        connection.pushText(["type": "session.created"])
        try await Task.sleep(for: .milliseconds(100))
        connection.pushText(["type": "response.text.delta", "response_id": "r", "item_id": "a", "delta": "First"])
        try await Task.sleep(for: .milliseconds(100))
        let framesBefore = connection.sentFrames
        try await Task.sleep(for: .milliseconds(30100))
        connection.pushText(["type": "response.text.delta", "response_id": "r", "item_id": "a", "delta": "."])
        try await Task.sleep(for: .milliseconds(150))
        check(actions.values.contains { if case .commit(_, _, _, "First.") = $0 { return true }; return false }, "client performs real timed soft split")
        check(connection.sentFrames == framesBefore && !connection.closed, "soft split sends no WebSocket frames and keeps connection open")
        await client.stop()
    }

    @MainActor
    private static func verifyLiveTranslateInterleavedPairing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tingqiao-interleave-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        var settings = AppSettings()
        settings.liveTranslateEnabled = true
        let model = AppModel(store: store, settings: settings, startBackgroundWork: false)
        let epoch = model.currentCaptureEpoch

        var coordinator = LiveTranslateTurnCoordinator(audioEnabled: false, confirmedAudioEnabled: false)
        let t0 = Date(timeIntervalSince1970: 2000)

        func feed(_ event: LiveTranslateServerEvent, at date: Date = t0) {
            for action in coordinator.handle(event, now: date) {
                model.handleLiveTranslateAction(action, epoch: epoch, settings: settings)
            }
        }

        // Exact interleaved sequence: A translation -> B original -> A response.done -> A late original -> B translation -> B response.done
        feed(.conversationItemCreated(itemID: "asst-A", role: "assistant", previousItemID: "user-A"), at: t0)
        feed(.responseCreated(responseID: "resp-A"), at: t0)
        feed(.responseTextDelta(responseID: "resp-A", itemID: "asst-A", delta: "来自 A 的问候。"), at: t0.addingTimeInterval(0.1))

        // Turn B original arrives while Turn A is still in progress!
        feed(.inputTranscriptionDelta(itemID: "user-B", delta: "Second "), at: t0.addingTimeInterval(0.2))
        feed(.inputTranscriptionCompleted(itemID: "user-B", transcript: "Second turn B."), at: t0.addingTimeInterval(0.3))

        // Turn A finishes BEFORE A's original arrives
        feed(.responseDone(responseID: "resp-A", outputItemIDs: ["asst-A"], status: "completed", errorMessage: nil), at: t0.addingTimeInterval(0.4))
        check(model.jobs.count == 1 && model.jobs[0].translated == "来自 A 的问候。" && model.jobs[0].original.isEmpty, "A commits translation while waiting for late original")
        let turnAID = model.jobs[0].id

        // Late original for Turn A arrives AFTER A response.done and AFTER B original!
        feed(.inputTranscriptionCompleted(itemID: "user-A", transcript: "Hello from A."), at: t0.addingTimeInterval(0.5))
        check(model.jobs.count == 1, "late original updates A in place without creating a duplicate row")
        check(model.jobs[0].id == turnAID && model.jobs[0].original == "Hello from A." && model.jobs[0].translated == "来自 A 的问候。", "A paired cleanly with late original and stable UUID")

        // Turn B pairs via conversation.item.created and completes
        feed(.conversationItemCreated(itemID: "asst-B", role: "assistant", previousItemID: "user-B"), at: t0.addingTimeInterval(0.6))
        feed(.responseCreated(responseID: "resp-B"), at: t0.addingTimeInterval(0.6))
        feed(.responseTextDone(responseID: "resp-B", itemID: "asst-B", text: "第二句 B。"), at: t0.addingTimeInterval(0.7))
        feed(.responseDone(responseID: "resp-B", outputItemIDs: ["asst-B"], status: "completed", errorMessage: nil), at: t0.addingTimeInterval(0.8))

        check(model.jobs.count == 2, "two distinct turns recorded")
        check(model.jobs[1].original == "Second turn B." && model.jobs[1].translated == "第二句 B。", "B has zero cross-talk with A")

        // Unpaired turn C flushed at stop is preserved without cross-wiring
        feed(.inputTranscriptionCompleted(itemID: "user-C", transcript: "Orphan original C."), at: t0.addingTimeInterval(0.9))
        for action in coordinator.flush() {
            model.handleLiveTranslateAction(action, epoch: epoch, settings: settings)
        }
        check(model.jobs.count == 3 && model.jobs[2].original == "Orphan original C." && model.jobs[2].translated.isEmpty, "unpaired turn preserved cleanly on flush")
        await model.shutdown()
    }

    @MainActor
    private static func verifyLiveTranslateModalityReconnectFallback() async throws {
        // Simulate server refusing live modality downgrade (stays ["text", "audio"] when client asks for ["text"])
        // -> client MUST detect mismatch and reconnect in text-only mode so it never silently bills for audio!
        let conn1 = MockWebSocketConnection()
        let conn2 = MockWebSocketConnection()
        let conn2SessionModalities = SendableBox<[String]>()

        var conn1Updates = 0
        conn1.onSend = { frame, connection in
            guard case .text(let text) = frame,
                  let data = text.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["type"] as? String == "session.update",
                  let session = obj["session"] as? [String: Any] else { return }
            conn1Updates += 1
            if conn1Updates == 1 {
                connection.pushText(["type": "session.updated", "session": session])
            } else {
                // Server ignores downgrade and replies still containing "audio"!
                connection.pushText(["type": "session.updated", "session": ["output_modalities": ["text", "audio"]]])
            }
        }
        conn2.onSend = { frame, connection in
            guard case .text(let text) = frame,
                  let data = text.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["type"] as? String == "session.update",
                  let session = obj["session"] as? [String: Any] else { return }
            if let mods = session["output_modalities"] as? [String] {
                conn2SessionModalities.append(mods)
            }
            connection.pushText(["type": "session.updated", "session": session])
        }

        let dialer = MockWebSocketDialer(connections: [conn1, conn2])
        let statuses = SendableBox<String>()
        let config = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .simplifiedChinese, audioEnabled: true, voice: "Tina", voiceClone: false)
        let client = LiveTranslateClient(config: config, apiKey: "sk-test-fake-key-12345678", dialer: dialer, modalityConfirmTimeoutSeconds: 0.2, finishTimeoutSeconds: 0.2, onAction: { action in
            if case .status(let msg) = action { statuses.append(msg) }
        }, onError: { _, _ in })

        try await client.start()
        conn1.pushText(["type": "session.created"])
        try await Task.sleep(for: .milliseconds(30))

        // Toggle OFF -> conn1 refuses -> client closes conn1 and opens conn2 in text-only mode!
        await client.setAudioEnabled(false)
        try await Task.sleep(for: .milliseconds(60))
        conn2.pushText(["type": "session.created"])
        try await Task.sleep(for: .milliseconds(40))

        check(conn1.closed, "old connection closed when server refused modality downgrade")
        check(dialer.requests.count == 2, "client reconnected to enforce text-only mode")
        check(conn2SessionModalities.values.last == ["text"], "reconnected session requests text-only modality")
        check(statuses.values.contains { $0.contains("重连") }, "user notified of modality reconnect")

        await client.stop()
    }

    @MainActor
    private static func verifyLiveTranslateRecovery() async throws {
        let config = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .simplifiedChinese, audioEnabled: false)
        func handshake(_ conn: MockWebSocketConnection) {
            conn.onSend = { frame, socket in
                guard case .text(let text) = frame, text.contains("session.update") else { return }
                socket.pushText(["type": "session.updated", "session": ["output_modalities": ["text"]]])
            }
            conn.pushText(["type": "session.created"])
        }
        func make(_ dialer: MockWebSocketDialer, heartbeat: Double = 10, pong: Double = 0.02, stall: Double = 10, delay: Double = 0.001) -> LiveTranslateClient {
            LiveTranslateClient(config: config, apiKey: "test-key", dialer: dialer, finishTimeoutSeconds: 0.01,
                heartbeatIntervalSeconds: heartbeat, pongTimeoutSeconds: pong, speechStallTimeoutSeconds: stall,
                catchUpChunkDelaySeconds: delay, reconnectDelayScale: 0.001, onAction: { _ in }, onError: { _, _ in })
        }
        check((1...5).map { LiveTranslateClient.reconnectDelay(attempt: $0) } == [1, 2, 4, 8, 10], "reconnect delay staircase")
        let p1 = MockWebSocketConnection(), p2 = MockWebSocketConnection()
        p1.pingDelay = 0.2
        let pc = make(MockWebSocketDialer(connections: [p1, p2]), heartbeat: 0.04, pong: 0.03)
        handshake(p1); try await pc.start()
        try await Task.sleep(for: .milliseconds(85))
        check(!p1.closed, "one missed pong does not reconnect")
        try await Task.sleep(for: .milliseconds(80))
        check(p1.closed, "two missed pongs reconnect")
        await pc.stop()

        let s1 = MockWebSocketConnection(), s2 = MockWebSocketConnection()
        let sc = make(MockWebSocketDialer(connections: [s1, s2]), stall: 0.12)
        handshake(s1); try await sc.start(); try await Task.sleep(for: .milliseconds(20))
        let voice = Data(repeating: 16, count: 3200)
        for _ in 0..<7 {
            await sc.sendPCM16k(voice)
            s1.pushText(["type": "response.text.delta", "delta": "a"])
            try await Task.sleep(for: .milliseconds(30))
        }
        check(!s1.closed, "deltas keep long speech alive")
        for _ in 0..<7 { await sc.sendPCM16k(voice); try await Task.sleep(for: .milliseconds(30)) }
        check(s1.closed, "continuous speech with no server events reconnects")
        await sc.stop()

        let f1 = MockWebSocketConnection(), f2 = MockWebSocketConnection()
        let fc = make(MockWebSocketDialer(connections: [f1, f2]), delay: 0.01)
        handshake(f1); try await fc.start(); try await Task.sleep(for: .milliseconds(20))
        f1.failAudioSend = true
        await fc.sendPCM16k(Data(repeating: 1, count: 6400))
        try await Task.sleep(for: .milliseconds(30))
        check(f1.closed, "send failure immediately closes connection")
        await fc.sendPCM16k(Data(repeating: 2, count: 16_000 * 2 * 16))
        handshake(f2)
        try await Task.sleep(for: .milliseconds(100))
        let frames = f2.sentFrames.compactMap { frame -> [String: Any]? in
            guard case .text(let text) = frame, let data = text.data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        check(frames.first?["type"] as? String == "session.update", "configuration restored before audio")
        let audio = frames.compactMap { ($0["audio"] as? String).flatMap { Data(base64Encoded: $0) } }
        check(!audio.isEmpty && audio.allSatisfy { $0.count <= 3200 }, "buffer sent in small chunks")
        check(audio.count < 20, "catch-up is paced")
        check(LiveTranslateClient.maxBufferedAudioBytes == 480_000, "buffer limit is fifteen seconds")
        f1.fail(BridgeError("late old error"))
        try await Task.sleep(for: .milliseconds(20))
        check(!f2.closed, "old connection error ignored")
        await fc.stop()
    }

    @MainActor
    private static func verifyLiveTranslateStallAndReplay() async throws {
        let config = LiveTranslateConfig(region: .beijing, workspaceID: "", targetLanguage: .simplifiedChinese, audioEnabled: false)
        let voice = Data(repeating: 16, count: 3200)
        let silence = Data(repeating: 0, count: 3200)
        func handshake(_ conn: MockWebSocketConnection) {
            conn.onSend = { frame, socket in
                if case .text(let text) = frame, text.contains("session.update") {
                    socket.pushText(["type": "session.updated", "session": ["output_modalities": ["text"]]])
                }
            }
            conn.pushText(["type": "session.created"])
        }
        func audio(_ conn: MockWebSocketConnection) -> Data {
            conn.sentFrames.reduce(into: Data()) { result, frame in
                guard case .text(let text) = frame, let bytes = text.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                      let encoded = object["audio"] as? String, let pcm = Data(base64Encoded: encoded) else { return }
                result.append(pcm)
            }
        }
        func make(_ connections: [MockWebSocketConnection], stall: Double = 0.35, reset: Double = 0.25) -> LiveTranslateClient {
            LiveTranslateClient(config: config, apiKey: "test-key", dialer: MockWebSocketDialer(connections: connections),
                finishTimeoutSeconds: 0.01, heartbeatIntervalSeconds: 0.05, pongTimeoutSeconds: 0.02,
                speechStallTimeoutSeconds: stall, catchUpChunkDelaySeconds: 0.001, reconnectDelayScale: 0.001,
                silenceResetSeconds: reset, minSpeechSecondsForStall: 0.2, onAction: { _ in }, onError: { _, _ in })
        }

        let first = MockWebSocketConnection(), second = MockWebSocketConnection()
        handshake(first)
        let client = make([first, second], stall: 0.65, reset: 0.55)
        try await client.start(); try await Task.sleep(for: .milliseconds(30))
        await client.sendPCM16k(voice)
        for _ in 0..<2 {
            try await Task.sleep(for: .milliseconds(210))
            await client.sendPCM16k(silence)
            await client.sendPCM16k(voice)
        }
        try await Task.sleep(for: .milliseconds(500))
        check(first.closed && first.pingCount > 0, "short breathing pauses and successful pongs do not hide stalled speech")
        check(audio(first) == voice + silence + voice + silence + voice, "all original audio was sent before reconnect")
        check(audio(second).isEmpty, "replay waits for session confirmation")
        handshake(second); try await Task.sleep(for: .milliseconds(120))
        check(audio(second) == audio(first), "unacknowledged sent audio is replayed in order")
        await client.stop()

        let quiet = MockWebSocketConnection(), unused = MockWebSocketConnection()
        handshake(quiet)
        let qc = make([quiet, unused], stall: 0.45, reset: 0.15)
        try await qc.start(); try await Task.sleep(for: .milliseconds(30))
        await qc.sendPCM16k(voice); await qc.sendPCM16k(voice)
        try await Task.sleep(for: .milliseconds(180)); await qc.sendPCM16k(silence)
        try await Task.sleep(for: .milliseconds(350))
        check(!quiet.closed, "long silence resets speech stall detection")
        await qc.stop()

        for event in ["response.text.delta", "conversation.item.input_audio_transcription.completed"] {
            let acknowledged = MockWebSocketConnection(), replacement = MockWebSocketConnection()
            handshake(acknowledged)
            let ac = make([acknowledged, replacement], stall: 2)
            try await ac.start(); try await Task.sleep(for: .milliseconds(30))
            await ac.sendPCM16k(voice); try await Task.sleep(for: .milliseconds(30))
            acknowledged.pushText(["type": event, "delta": "ok", "transcript": "ok"])
            try await Task.sleep(for: .milliseconds(30))
            acknowledged.fail(BridgeError("disconnect"))
            try await Task.sleep(for: .milliseconds(30)); handshake(replacement)
            try await Task.sleep(for: .milliseconds(80))
            check(audio(replacement).isEmpty, "\(event) acknowledges previously sent audio")
            await ac.stop()
        }
    }

    @MainActor
    private static func verifyCloudASRStreamingKoreanAndReconnectHygiene() async throws {
        for mode in MeetingMode.allCases {
            let request = CloudASRProtocol.runTaskPayload(taskID: "test", language: "ko-KR", mode: mode)
            let payload = request["payload"] as? [String: Any]
            let parameters = payload?["parameters"] as? [String: Any]
            check(payload?["model"] as? String == "qwen-audio-3.1-asr-flash-streaming", "requests the new streaming model")
            check(parameters?["language_hints"] as? [String] == ["ko"], "passes the selected Korean language")
            let expectedVAD = mode == .inPerson ? "far_field_meeting_16k" : "near_meeting_16k"
            check(parameters?["vad_model"] as? String == expectedVAD, "VAD matches the audio source")
            check(parameters?["max_sentence_silence"] as? Int == 1200 && parameters?["multi_threshold_mode_enabled"] as? Bool == true,
                  "enables short-pause and long-segment handling")
            check(parameters?["heartbeat"] as? Bool == true, "keeps the ASR session open through silence")
        }
        let heartbeat = #"{"header":{"event":"result-generated"},"payload":{"output":{"sentence":{"heartbeat":true,"sentence_id":0,"text":""}}}}"#
        check(CloudASRProtocol.parseServerEvent(heartbeat) == .ignored("heartbeat"), "heartbeat is not a subtitle")
        var assembler = CloudASRUtteranceAssembler(language: "ko-KR", holdIdleTimeout: 1.6, holdMaxWait: 3.5)
        let t0 = Date(timeIntervalSince1970: 1000)

        // Interim text -> draft only
        let a1 = assembler.handle(CloudASRSentence(sentenceID: 1, text: "이 모델은 데이터가", beginTimeMs: 0, endTimeMs: nil, sentenceEnd: false, words: []), streamClockMs: 1200, now: t0)
        check(a1 == [.draft("이 모델은 데이터가")], "interim sentence produces draft only")

        // Flush with ONLY unconfirmed interim text -> MUST NOT send unconfirmed interim text to translation!
        var interimOnly = CloudASRUtteranceAssembler(language: "ko-KR")
        _ = interimOnly.handle(CloudASRSentence(sentenceID: 1, text: "아직 확정되지 않은", beginTimeMs: 0, endTimeMs: nil, sentenceEnd: false, words: []), streamClockMs: 800, now: t0)
        check(interimOnly.flush().isEmpty, "flush never commits unconfirmed interim hypothesis")

        // Incomplete Korean connective clause (-지만) with sentence_end=true -> held as draft
        let a2 = assembler.handle(CloudASRSentence(sentenceID: 1, text: "이 모델은 데이터가 부족하지만", beginTimeMs: 0, endTimeMs: 2200, sentenceEnd: true, words: [
            CloudASRWord(text: "이", beginTimeMs: 0, endTimeMs: 200, punctuation: " "),
            CloudASRWord(text: "부족하지만", beginTimeMs: 1500, endTimeMs: 2200, punctuation: "")
        ]), streamClockMs: 2200, now: t0.addingTimeInterval(2.2))
        check(a2 == [.draft("이 모델은 데이터가 부족하지만")], "incomplete Korean clause held as draft waiting for verb")

        // Continuation with final verb ending -> merges and commits
        let a3 = assembler.handle(CloudASRSentence(sentenceID: 2, text: "충분히 적용할 수 있습니다.", beginTimeMs: 2400, endTimeMs: 4200, sentenceEnd: true, words: []), streamClockMs: 4200, now: t0.addingTimeInterval(4.2))
        check(a3.count == 1, "merged Korean verb-final sentence emits single commit")
        if case .commit(let t, let b, let e, _) = a3[0] {
            check(t == "이 모델은 데이터가 부족하지만 충분히 적용할 수 있습니다." && b == 0 && e == 4200, "merged Korean verb-final sentence committed cleanly")
        } else { fatalError("FAIL: expected commit") }

        // Reconnect overlap replay
        assembler.beginTask(originMs: 3000)
        let dup = assembler.handle(CloudASRSentence(sentenceID: 1, text: "충분히 적용할 수 있습니다.", beginTimeMs: 0, endTimeMs: 1200, sentenceEnd: true, words: []), streamClockMs: 4300, now: t0.addingTimeInterval(4.3))
        check(dup.isEmpty, "duplicate sentence from reconnect overlap dropped")

        let partial = assembler.handle(CloudASRSentence(sentenceID: 2, text: "적용할 수 있습니다. 다음으로 넘어갈까요?", beginTimeMs: 500, endTimeMs: 2600, sentenceEnd: true, words: [
            CloudASRWord(text: "적용할 수 있습니다", beginTimeMs: 500, endTimeMs: 1150, punctuation: ". "),
            CloudASRWord(text: "다음으로 ", beginTimeMs: 1300, endTimeMs: 1900, punctuation: ""),
            CloudASRWord(text: "넘어갈까요", beginTimeMs: 1900, endTimeMs: 2600, punctuation: "?")
        ]), streamClockMs: 5600, now: t0.addingTimeInterval(5.6))
        check(partial.count == 1, "word-level trim emits single commit")
        if case .commit(let t, let b, let e, _) = partial[0] {
            check(t == "다음으로 넘어갈까요?" && b == 3500 && e == 5600, "word-level timeline trims overlapping prefix after reconnect")
        } else { fatalError("FAIL: expected commit") }

        // Missing timestamps + hold timeout commits confirmed clause (never waits forever)
        let noTS = assembler.handle(CloudASRSentence(sentenceID: 3, text: "질문이 있는데요", beginTimeMs: nil, endTimeMs: nil, sentenceEnd: true, words: []), streamClockMs: 7000, now: t0.addingTimeInterval(7.0))
        check(noTS == [.draft("질문이 있는데요")], "incomplete clause with nil timestamps held safely")
        check(assembler.tick(now: t0.addingTimeInterval(7.5)).isEmpty, "does not commit before hold timeout")
        let timedOut = assembler.tick(now: t0.addingTimeInterval(8.7))
        check(timedOut.count == 1, "hold timeout emits single commit")
        if case .commit(let t, let b, let e, _) = timedOut[0] {
            check(t == "질문이 있는데요" && b == 5600 && e == 7000, "hold timeout commits confirmed clause so it never waits forever")
        } else { fatalError("FAIL: expected commit") }

        // Verify CloudASRClient does NOT duplicate unsent chunks across replayBuffer & pendingSendChunks,
        // and properly waits for task-finished after finish-task.
        let conn = MockWebSocketConnection()
        let sentBinarySizes = SendableBox<Int>()
        let sawRunTask = AtomicFlag()
        let sawFinishTask = AtomicFlag()
        conn.onSend = { frame, connection in
            switch frame {
            case .text(let s):
                if s.contains("\"run-task\"") {
                    sawRunTask.set()
                    // Delay task-started slightly so pre-start PCM goes into pendingSendChunks
                } else if s.contains("\"finish-task\"") {
                    sawFinishTask.set()
                    connection.pushText([
                        "header": ["event": "result-generated", "task_id": "t1"],
                        "payload": ["output": ["sentence": [
                            "text": "마지막 문장입니다.",
                            "begin_time": 0,
                            "end_time": 900,
                            "sentence_end": true,
                            "words": []
                        ]]]
                    ])
                    connection.pushText(["header": ["event": "task-finished", "task_id": "t1"]])
                }
            case .data(let data):
                sentBinarySizes.append(data.count)
            }
        }
        let dialer = MockWebSocketDialer(connections: [conn])
        let committed = SendableBox<String>()
        let client = CloudASRClient(region: .beijing, workspaceID: "", apiKey: "sk-test-beijing-12345678", language: "ko-KR", mode: .online, dialer: dialer, finishTimeoutSeconds: 1.0, onAction: { action in
            if case .commit(let text, _, _, _) = action { committed.append(text) }
        }, onError: { _, _ in })

        try await client.start()
        // Send a chunk BEFORE task-started (queued in pendingSendChunks, NOT replayBuffer)
        await client.sendPCM16k(Data(repeating: 5, count: 3200))
        conn.pushText(["header": ["event": "task-started", "task_id": "t1"]])
        try await Task.sleep(for: .milliseconds(30))
        // Send a chunk AFTER task-started
        await client.sendPCM16k(Data(repeating: 7, count: 3200))
        try await Task.sleep(for: .milliseconds(30))
        await client.finish()

        check(sawRunTask.isSet && sawFinishTask.isSet, "CloudASR follows run-task -> finish-task protocol")
        check(sentBinarySizes.values == [3200, 3200], "each PCM chunk sent exactly once in order (no replay/pending duplication)")
        check(committed.values == ["마지막 문장입니다."], "finish-task waits for task-finished and flushes final sentence")
    }

    private static func verifyCloudASRLocalSegmentation() {
        let start = Date(timeIntervalSince1970: 2_000)
        func sentence(_ tokens: [String], ends: [Int], final: Bool = false) -> CloudASRSentence {
            let words = zip(tokens, ends).map { token, end in
                CloudASRWord(text: token.trimmingCharacters(in: .punctuationCharacters),
                             beginTimeMs: max(0, end - 800), endTimeMs: end, punctuation: "")
            }
            return CloudASRSentence(sentenceID: 1, text: tokens.joined(separator: " "), beginTimeMs: 0,
                                    endTimeMs: final ? ends.last : nil, sentenceEnd: final, words: words)
        }
        func commits(_ actions: [CloudASRAction]) -> [String] {
            actions.compactMap { if case .commit(let text, _, _, _) = $0 { return text }; return nil }
        }
        var stable = CloudASRUtteranceAssembler(language: "ko-KR")
        let first = stable.handle(sentence(["효과가", "있습니다."], ends: [800, 1600]), streamClockMs: 1600, now: start)
        check(first == [.draft("효과가 있습니다.")], "a potential sentence end is kept as a preview initially")
        let revision = sentence(["효과가", "없습니다.", "다음은", "표본입니다."], ends: [800, 1600, 2400, 3200])
        _ = stable.handle(revision, streamClockMs: 3200, now: start.addingTimeInterval(0.6))
        check(stable.tick(now: start.addingTimeInterval(1.2)).isEmpty, "edited prefix resets the stability timer")
        let cut = stable.tick(now: start.addingTimeInterval(1.7))
        check(commits(cut) == ["효과가 없습니다."] && cut.last == .draft("다음은 표본입니다."),
              "a stable internal sentence is translated and the following words stay visible")
        let updated = sentence(["효과는", "없었습니다.", "다음은", "표본입니다."], ends: [810, 1650, 2400, 3200], final: true)
        let remainder = stable.handle(updated, streamClockMs: 3200, now: start.addingTimeInterval(1.8))
        check(commits(remainder) == ["다음은 표본입니다."], "the later final result cannot resubmit a rewritten prefix")
        check(stable.handle(updated, streamClockMs: 3200, now: start.addingTimeInterval(2)).isEmpty,
              "duplicate final packet does not translate twice")

        let continuous = (1...25).map { "word\($0)" }
        let ends = (1...25).map { $0 * 800 }
        var bounded = CloudASRUtteranceAssembler(language: "en-US")
        let long = bounded.handle(sentence(continuous, ends: ends), streamClockMs: 20_000, now: start)
        check(commits(long) == [continuous.prefix(12).joined(separator: " "), continuous[12..<24].joined(separator: " ")],
              "continuous interim speech cuts on word boundaries near ten seconds without waiting for a final")
        check(long.last == .draft("word25"), "the unsent word remains in the preview")
        var punctuation = continuous
        punctuation[24] += "."
        let final = bounded.handle(sentence(punctuation, ends: ends, final: true), streamClockMs: 20_000, now: start)
        check(commits(final) == ["word25."], "the real final result supplies only the unsubmitted tail")

        var natural = CloudASRUtteranceAssembler(language: "en-US")
        let pausedEnds = ends.prefix(11) + ends.dropFirst(11).map { $0 + 350 }
        let paused = natural.handle(sentence(Array(continuous.prefix(14)), ends: Array(pausedEnds.prefix(14))),
                                    streamClockMs: 11_550, now: start)
        check(commits(paused) == [continuous.prefix(11).joined(separator: " ")], "a natural pause near the limit wins over a later word cut")

        var connective = CloudASRUtteranceAssembler(language: "ko-KR")
        _ = connective.handle(sentence(["표본이", "부족하지만."], ends: [800, 1600]), streamClockMs: 1600, now: start)
        check(connective.tick(now: start.addingTimeInterval(2)).isEmpty, "Korean connective is not submitted just because punctuation was added")
    }

    private static func verifyStreamingAudioSegmenter() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tingqiao-stream-seg-\(UUID())")
        let seg = AudioSegmenter(directory: dir, streamingOnly: true)
        var chunks: [Data] = []
        var windowCount = 0
        seg.onPCM16k = { chunks.append($0) }
        seg.onWindow = { _ in windowCount += 1 }
        let tone = (0..<4000).map { Float(sin(Double($0) * 0.1) * 0.2) }
        seg.appendPCM(tone)
        check(chunks.count == 2 && chunks.allSatisfy { $0.count == 3200 }, "streaming mode emits 100ms 16kHz Int16 PCM chunks")
        seg.flush()
        check(chunks.count == 3 && chunks[2].count == 1600, "flush emits remaining streaming tail")
        check(windowCount == 0, "streaming mode never triggers 10s AudioSegmenter windows")
    }

    @MainActor
    private static func verifyTwoStageRefinementAndTranslation() throws {
        var settings = AppSettings()
        settings.language = "ko-KR"
        settings.targetLanguage = .simplifiedChinese
        settings.provider = .custom
        settings.baseURL = "https://example.com/v1"
        settings.model = "hy-mt3-pro"
        settings.useTwoStageTranslation = true
        settings.preTranslateProvider = .indexTranslate
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        check(roundTrip.useTwoStageTranslation && roundTrip.preTranslateProvider == .indexTranslate && roundTrip.hasDistinctPreTranslator,
              "two-stage translation settings persist and detect distinct pre-translator")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tingqiao-twostage-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        let playback = SpokenPlayback(settings: SpokenSettings(), availableOutputs: { [] }, monitorsOutputs: false)
        let model = AppModel(store: store, settings: settings, spoken: playback, startBackgroundWork: false)
        model.isRunning = true
        let epoch = model.currentCaptureEpoch

        // 1. Incomplete Korean half-sentence becomes provisional and accepts pre-translation.
        model.handleCloudASRAction(.commit(text: "만약에 우리가", beginMs: 0, endMs: 1200), epoch: epoch, settings: settings)
        check(model.jobs.count == 1 && model.jobs[0].isProvisional == true, "incomplete cloud clause is marked provisional")
        let firstID = model.jobs[0].id
        check(model.commitTranslation("如果我们", for: firstID, isPreTranslation: true), "pre-translation commits on provisional job")
        check(model.jobs[0].needsFinalTranslation == true && model.jobs[0].translated == "如果我们", "provisional pre-translation marks job for final translation")

        // 2. Provisional half-sentences are excluded from subsequent 4-turn context.
        var probeJob = AudioJob(id: UUID(), sessionID: model.jobs[0].sessionID, created: Date(), audioFile: "", language: "ko-KR", localRecognition: false)
        probeJob.original = "테스트"
        check(TranslationHistory.context(before: probeJob, in: model.jobs + [probeJob], limit: 4).isEmpty,
              "TranslationHistory excludes provisional half-sentences")

        // 3. Completing half merges in-place into the same card and queues full translation.
        model.handleCloudASRAction(.commit(text: "결과를 확인합니다.", beginMs: 1200, endMs: 2800), epoch: epoch, settings: settings)
        check(model.jobs.count == 1 && model.jobs[0].id == firstID, "completion merges in-place without duplicating caption cards")
        check(model.jobs[0].original == "만약에 우리가 결과를 확인합니다.", "merged original contains full sentence")
        check(model.jobs[0].isProvisional == nil && model.jobs[0].stage == .translate, "merged complete sentence queues full translation")
        check(model.commitTranslation("如果我们确认一下结果。", for: firstID, isPreTranslation: false), "full translation overwrites pre-translation")
        check(model.jobs[0].translated == "如果我们确认一下结果。" && model.jobs[0].needsFinalTranslation == nil, "final translation clears pending final flag")

        // 4. Timeout finalization promotes an unmerged pre-translated half-sentence to full translation.
        model.handleCloudASRAction(.commit(text: "그런데 이 부분은", beginMs: 3000, endMs: 4200), epoch: epoch, settings: settings)
        let secondID = model.jobs[1].id
        check(model.jobs[1].isProvisional == true, "second incomplete clause is provisional")
        check(model.commitTranslation("不过这部分", for: secondID, isPreTranslation: true), "second clause pre-translated")
        model.finalizeProvisionalJobs(now: Date().addingTimeInterval(15), force: false)
        check(model.jobs[1].isProvisional == nil && model.jobs[1].stage == .translate && model.jobs[1].needsFinalTranslation == nil,
              "12s timeout finalizes provisional clause and schedules full-sentence translation")

        // 5. Cloud full-sentence refinement replaces ONLY segments with the matching sentenceKey, NEVER deleting an earlier unrelated sentence!
        model.handleCloudASRAction(.commit(text: "이전 문장은 유지되어야 합니다.", beginMs: 4500, endMs: 5000, sentenceKey: "sent-A"), epoch: epoch, settings: settings)
        let prevSentenceID = model.jobs.last!.id
        model.handleCloudASRAction(.commit(text: "만약에 이 조건이", beginMs: 5000, endMs: 6500, sentenceKey: "sent-B"), epoch: epoch, settings: settings)
        model.handleCloudASRAction(.commit(text: "충족됩니다.", beginMs: 6500, endMs: 8000, sentenceKey: "sent-B"), epoch: epoch, settings: settings)
        let beforeRefineCount = model.jobs.count
        model.handleCloudASRAction(.refine(sentenceKey: "sent-B", text: "만약 이 조건이 충족됩니다."), epoch: epoch, settings: settings)
        check(model.jobs.count == beforeRefineCount, "cloud refine after provisional merge keeps exact row count without deleting previous sentence")
        check(model.jobs.contains(where: { $0.id == prevSentenceID && $0.original == "이전 문장은 유지되어야 합니다." }),
              "earlier unrelated sentence A is never overwritten or deleted by sentence B's refine")
        check(model.jobs.last?.original == "만약 이 조건이 충족됩니다." && model.jobs.last?.stage == .translate,
              "cloud refine updates sentence B with authoritative full text and queues full translation")

        // 6. When 2 separate segments share the same sentenceKey (not pre-merged), refine merges those 2 into 1 while keeping earlier sentences intact.
        model.handleCloudASRAction(.commit(text: "효과가 없습니다.", beginMs: 8500, endMs: 9500, sentenceKey: "sent-C"), epoch: epoch, settings: settings)
        model.handleCloudASRAction(.commit(text: "다음은 표본입니다.", beginMs: 9500, endMs: 11000, sentenceKey: "sent-C"), epoch: epoch, settings: settings)
        let beforeMergeC = model.jobs.count
        model.handleCloudASRAction(.refine(sentenceKey: "sent-C", text: "효과는 없었습니다. 다음은 표본입니다."), epoch: epoch, settings: settings)
        check(model.jobs.count == beforeMergeC - 1, "cloud refine merges 2 segments with same sentenceKey into 1")
        check(model.jobs.contains(where: { $0.id == prevSentenceID }), "sentence A still untouched after sentence C refine")
        check(model.jobs.last?.original == "효과는 없었습니다. 다음은 표본입니다.", "sentence C updated cleanly")
    }

    @MainActor
    private static func verifySystemSpeechSynthesis(allowSandboxSkip: Bool) async throws {
        check(SpokenEngine.allCases.contains(.system), "SpokenEngine includes macOS system speech")
        check(SpokenEngine.system.supportedSystem, "macOS system speech supported on macOS 14+")
        check(SpokenModelFiles.installed(.system), "macOS system speech requires no model download")

        let prepared = SystemSpeechText.prepare("这节课我们用DID估计政策效应！！真的吗？！", language: .simplifiedChinese)
        check(prepared == "这节课我们用 DID 估计政策效应。真的吗？", "mixed zh-en spacing and calm punctuation normalization")
        check(SystemSpeechText.isPurelyLatin("difference-in-differences"), "purely Latin detection")
        check(!SystemSpeechText.isPurelyLatin("用 DID 估计"), "mixed zh-en is not purely Latin")

        let zhVoices = SystemSpeechVoices.voices(for: .simplifiedChinese)
        let enVoices = SystemSpeechVoices.voices(for: .english)
        let koVoices = SystemSpeechVoices.voices(for: .korean)
        print("INFO: macOS system voices discovered — zh:\(zhVoices.count), en:\(enVoices.count), ko:\(koVoices.count)")

        let testLanguage: MeetingLanguage? = !zhVoices.isEmpty ? .simplifiedChinese : !enVoices.isEmpty ? .english : !koVoices.isEmpty ? .korean : nil
        if let lang = testLanguage {
            let synth = SystemSpokenSynthesis()
            defer { synth.stop() }
            let sampleText = lang == .simplifiedChinese ? "今天我们讨论 DID 模型。" : lang == .english ? "Today we discuss the model." : "오늘은 모델을 논의합니다."
            var clips: [SpokenClip] = []
            do {
                for try await clip in synth.stream(sampleText, voice: "", language: lang) {
                    clips.append(clip)
                }
            } catch {
                if allowSandboxSkip {
                    print("SKIP: AVSpeechSynthesizer.write blocked by sandbox XPC (\(error.localizedDescription))")
                    return
                }
                throw error
            }
            let totalBytes = clips.reduce(0) { $0 + $1.pcm.count }
            check(!clips.isEmpty && totalBytes > 1000, "AVSpeechSynthesizer.write generates real in-memory PCM audio")
            check(clips.allSatisfy { $0.sampleRate == SystemSpokenSynthesis.outputSampleRate && $0.pcm.count.isMultiple(of: 2) }, "consistent 24kHz mono Int16 PCM format")
            check(clips[0].textRange == NSRange(location: 0, length: sampleText.utf16.count), "textRange preserved for caption highlight")

            let fakeHeadphone = SpokenOutput(id: 77, uid: "sys-hp", name: "System HP", automaticEligible: true)
            let mockPlayer = MockHeadphonePlayer()
            var spokenSettings = SpokenSettings()
            spokenSettings.engine = .system
            spokenSettings.outputUID = "sys-hp"
            spokenSettings.rate = 1.2
            spokenSettings.volume = 0.8
            spokenSettings.automaticRate = false
            let playback = SpokenPlayback(
                settings: spokenSettings,
                makePlayer: { _, _ in mockPlayer },
                availableOutputs: { [fakeHeadphone] },
                monitorsOutputs: false
            )
            playback.setEnabled(true)
            defer { playback.shutdown() }
            playback.offer(id: UUID(), text: sampleText, language: lang)
            for _ in 0..<80 where mockPlayer.playedClips.isEmpty {
                try await Task.sleep(for: .milliseconds(50))
            }
            check(!mockPlayer.playedClips.isEmpty, "SpokenPlayback plays system speech through headphone player")
            check(mockPlayer.volumes.last == 0.8, "SpokenPlayback applies volume to system speech")
            check(mockPlayer.speeds.contains(1.2), "SpokenPlayback applies mechanical speed to system speech")
        } else {
            check(SystemSpeechVoices.availabilitySummary(for: .simplifiedChinese).contains("系统设置"), "missing voice hint guides user")
        }
    }
}
