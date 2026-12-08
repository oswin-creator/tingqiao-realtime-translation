import Foundation
import AVFoundation

private final class MockWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var incoming: [Result<WebSocketFrame, Error>] = []
    private var waiter: CheckedContinuation<WebSocketFrame, Error>?
    private(set) var sentFrames: [WebSocketFrame] = []
    private(set) var closed = false
    var onSend: ((WebSocketFrame, MockWebSocketConnection) -> Void)?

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
            sentFrames.append(frame)
            return onSend
        }
        hook?(frame, self)
    }

    func receive() async throws -> WebSocketFrame {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if !incoming.isEmpty {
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
        closed = true
        let activeWaiter = waiter
        waiter = nil
        lock.unlock()
        activeWaiter?.resume(throwing: CancellationError())
    }
}

private final class MockWebSocketDialer: WebSocketDialing, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    private var connections: [MockWebSocketConnection]

    init(connections: [MockWebSocketConnection]) {
        self.connections = connections
    }

    func connect(request: URLRequest) async throws -> any WebSocketConnection {
        lock.withLock {
            requests.append(request)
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
        try verifyLiveTranslate38NestedSchema()
        try await verifyLiveTranslateModalitiesToggleAndGracefulStop()
        try await verifyAppModelLiveTranslateInitialAudioAndRestart()
        try await verifyLiveTranslateInterleavedPairing()
        try await verifyLiveTranslateModalityReconnectFallback()
        try await verifyCloudASRStreamingKoreanAndReconnectHygiene()
        verifyCloudASRLocalSegmentation()
        try verifyStreamingAudioSegmenter()
        try verifyTwoStageRefinementAndTranslation()
        try await verifySystemSpeechSynthesis(allowSandboxSkip: allowSandboxSpeechSkip)
        print("PASS: \(checks) realtime & system speech checks — LiveTranslate 3.8 schema/pairing/stop/modality, Qwen-Audio 3.1, macOS system speech, regressions")
    }

    private static func verifySettingsMigrationAndURLs() throws {
        let legacyJSON = Data(#"{"mode":"线上会议","language":"ko-KR","targetLanguage":"zh-CN","recognitionEngine":"Whisper Medium KomixV2"}"#.utf8)
        let restored = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        check(!restored.liveTranslateEnabled, "legacy settings keep LiveTranslate disabled by default")
        check(restored.liveTranslateRegion == .beijing, "default Aliyun region is Beijing")
        check(restored.recognitionEngine == .whisperTurbo, "removed KomixV2 migrates to Whisper Turbo")
        check(AppModel.skipsRecognition("MBC 뉴스 김성현입니다.", language: "ko-KR"), "filters Korean MBC news hallucination")
        check(AppModel.skipsRecognition("오늘 MBC 뉴스 김성현입니다", language: "ko-KR"), "filters Korean MBC news hallucination inside sentence")
        check(!AppModel.skipsRecognition("MBC 뉴스에서 발표했습니다.", language: "ko-KR"), "keeps normal Korean MBC news mention")
        check(!AppModel.skipsRecognition("MBC 뉴스 김성현입니다.", language: "en-US"), "noise filter scoped to Korean")
        check(SpokenSettings().engine == .melo, "default spoken engine stays MeloTTS")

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
