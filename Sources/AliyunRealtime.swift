import Foundation

// MARK: - Testable WebSocket Transport

enum WebSocketFrame: Sendable, Equatable {
    case text(String)
    case data(Data)
}

protocol WebSocketConnection: AnyObject, Sendable {
    func send(_ frame: WebSocketFrame) async throws
    func receive() async throws -> WebSocketFrame
    func ping() async throws
    func close(code: URLSessionWebSocketTask.CloseCode)
}

protocol WebSocketDialing: Sendable {
    func connect(request: URLRequest) async throws -> any WebSocketConnection
}

final class URLSessionWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private let lock = NSLock()
    private var closed = false

    init(request: URLRequest) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 3600
        self.session = URLSession(configuration: config)
        self.task = session.webSocketTask(with: request)
        self.task.maximumMessageSize = 4 * 1024 * 1024
        self.task.resume()
    }

    func send(_ frame: WebSocketFrame) async throws {
        switch frame {
        case .text(let string):
            try await task.send(.string(string))
        case .data(let data):
            try await task.send(.data(data))
        }
    }

    func ping() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = NSLock()
            var resumed = false
            task.sendPing { error in
                once.lock()
                let shouldResume = !resumed
                resumed = true
                once.unlock()
                guard shouldResume else { return }
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    func receive() async throws -> WebSocketFrame {
        let message = try await task.receive()
        switch message {
        case .string(let string):
            return .text(string)
        case .data(let data):
            return .data(data)
        @unknown default:
            throw BridgeError("收到无法识别的 WebSocket 消息。")
        }
    }

    func close(code: URLSessionWebSocketTask.CloseCode) {
        lock.lock()
        let shouldClose = !closed
        closed = true
        lock.unlock()
        guard shouldClose else { return }
        task.cancel(with: code, reason: nil)
        session.invalidateAndCancel()
    }

    deinit {
        close(code: .goingAway)
    }
}

struct URLSessionWebSocketDialer: WebSocketDialing {
    func connect(request: URLRequest) async throws -> any WebSocketConnection {
        URLSessionWebSocketConnection(request: request)
    }
}

// MARK: - Qwen3.8 LiveTranslate Flash Realtime

struct LiveTranslateConfig: Equatable, Sendable {
    var region: AliyunRegion
    var workspaceID: String
    var targetLanguage: MeetingLanguage
    var audioEnabled: Bool
    var voice: String = "Tina"
    var voiceClone: Bool = false
    var visionEnabled: Bool = false
}

enum LiveTranslateServerEvent: Equatable, Sendable {
    case sessionCreated
    case sessionUpdated(modalities: [String])
    case sessionFinished
    case conversationItemCreated(itemID: String, role: String, previousItemID: String?)
    case inputTranscriptionDelta(itemID: String, delta: String)
    case inputTranscriptionCompleted(itemID: String, transcript: String)
    case responseCreated(responseID: String)
    case responseOutputItemAdded(responseID: String, itemID: String)
    case responseTextDelta(responseID: String, itemID: String, delta: String)
    case responseTextDone(responseID: String, itemID: String, text: String?)
    case responseAudioTranscriptDelta(responseID: String, itemID: String, delta: String)
    case responseAudioTranscriptDone(responseID: String, itemID: String, transcript: String?)
    case responseAudioDelta(responseID: String, itemID: String, pcm: Data)
    case responseAudioDone(responseID: String, itemID: String)
    case responseDone(responseID: String, outputItemIDs: [String], status: String, errorMessage: String?)
    case error(code: String, message: String)
    case ignored(String)
}

enum LiveTranslateProtocol {
    static let modelName = "qwen3.8-livetranslate-flash-realtime"
    static let inputSampleRate = 16_000
    static let outputSampleRate = 24_000

    static func makeRequest(config: LiveTranslateConfig, apiKey: String) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw BridgeError("请先在「翻译设置」填写并保存阿里云\(config.region.shortTitle) API Key。", retryable: false)
        }
        let url = try config.region.liveTranslateURL(workspaceID: config.workspaceID, model: modelName)
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func sessionUpdatePayload(config: LiveTranslateConfig) -> [String: Any] {
        var audio: [String: Any] = [
            "input": [
                "format": [
                    "type": "pcm",
                    "sample_rate": inputSampleRate
                ]
            ]
        ]
        var session: [String: Any] = [
            "output_modalities": config.audioEnabled ? ["text", "audio"] : ["text"],
            "translation": [
                "language": config.targetLanguage.speechCode
            ]
        ]
        if config.visionEnabled { session["input_modalities"] = ["audio", "video"] }
        if config.audioEnabled {
            let voice = config.voiceClone ? "default" : (config.voice.isEmpty ? "Tina" : config.voice)
            audio["output"] = ["voice": voice]
            if config.voiceClone {
                session["enable_voice_clone"] = true
                session["voice_clone_options"] = ["frequency": "once"]
            }
        }
        session["audio"] = audio
        return [
            "type": "session.update",
            "session": session
        ]
    }

    static func appendAudioPayload(_ pcm16k: Data) -> [String: Any] {
        [
            "type": "input_audio_buffer.append",
            "audio": pcm16k.base64EncodedString()
        ]
    }

    static func appendImagePayload(_ jpegData: Data) -> [String: Any] {
        ["type": "input_image_buffer.append", "image": jpegData.base64EncodedString()]
    }

    static func finishSessionPayload() -> [String: Any] {
        ["type": "session.finish"]
    }

    static func encodeJSON(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard let text = String(data: data, encoding: .utf8) else {
            throw BridgeError("无法编码实时翻译请求。")
        }
        return text
    }

    static func parseServerEvent(_ rawText: String) -> LiveTranslateServerEvent {
        guard let data = rawText.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else {
            return .ignored("invalid-json")
        }

        switch type {
        case "session.created":
            return .sessionCreated
        case "session.updated":
            let session = json["session"] as? [String: Any]
            let modalities = (session?["output_modalities"] as? [String])
                ?? (session?["modalities"] as? [String]) ?? []
            return .sessionUpdated(modalities: modalities)
        case "session.finished":
            return .sessionFinished
        case "conversation.item.created":
            let item = json["item"] as? [String: Any]
            let itemID = (item?["id"] as? String) ?? (json["item_id"] as? String) ?? ""
            let role = (item?["role"] as? String) ?? ""
            let previousItemID = json["previous_item_id"] as? String
            return .conversationItemCreated(itemID: itemID, role: role, previousItemID: previousItemID)
        case "conversation.item.input_audio_transcription.delta":
            let itemID = json["item_id"] as? String ?? ""
            let delta = (json["delta"] as? String) ?? (json["text"] as? String) ?? ""
            return .inputTranscriptionDelta(itemID: itemID, delta: delta)
        case "conversation.item.input_audio_transcription.completed":
            let itemID = json["item_id"] as? String ?? ""
            let transcript = (json["transcript"] as? String) ?? (json["text"] as? String) ?? ""
            return .inputTranscriptionCompleted(itemID: itemID, transcript: transcript)
        case "response.created":
            let response = json["response"] as? [String: Any]
            let responseID = (response?["id"] as? String) ?? (json["response_id"] as? String) ?? ""
            return .responseCreated(responseID: responseID)
        case "response.output_item.added", "response.output_item.done":
            let responseID = json["response_id"] as? String ?? ""
            let item = json["item"] as? [String: Any]
            let itemID = (item?["id"] as? String) ?? (json["item_id"] as? String) ?? ""
            guard !itemID.isEmpty else { return .ignored(type) }
            return .responseOutputItemAdded(responseID: responseID, itemID: itemID)
        case "response.text.delta":
            return .responseTextDelta(
                responseID: json["response_id"] as? String ?? "",
                itemID: json["item_id"] as? String ?? "",
                delta: json["delta"] as? String ?? ""
            )
        case "response.text.done":
            return .responseTextDone(
                responseID: json["response_id"] as? String ?? "",
                itemID: json["item_id"] as? String ?? "",
                text: json["text"] as? String
            )
        case "response.audio_transcript.delta":
            return .responseAudioTranscriptDelta(
                responseID: json["response_id"] as? String ?? "",
                itemID: json["item_id"] as? String ?? "",
                delta: json["delta"] as? String ?? ""
            )
        case "response.audio_transcript.done":
            return .responseAudioTranscriptDone(
                responseID: json["response_id"] as? String ?? "",
                itemID: json["item_id"] as? String ?? "",
                transcript: (json["transcript"] as? String) ?? (json["text"] as? String)
            )
        case "response.audio.delta":
            let encoded = json["delta"] as? String ?? ""
            let pcm = Data(base64Encoded: encoded) ?? Data()
            return .responseAudioDelta(
                responseID: json["response_id"] as? String ?? "",
                itemID: json["item_id"] as? String ?? "",
                pcm: pcm
            )
        case "response.audio.done":
            return .responseAudioDone(
                responseID: json["response_id"] as? String ?? "",
                itemID: json["item_id"] as? String ?? ""
            )
        case "response.done":
            let response = json["response"] as? [String: Any]
            let responseID = (response?["id"] as? String) ?? (json["response_id"] as? String) ?? ""
            let status = (response?["status"] as? String) ?? "completed"
            let details = response?["status_details"] as? [String: Any]
            let errObj = details?["error"] as? [String: Any]
            let errorMessage = errObj?["message"] as? String
            let outputItems = (response?["output"] as? [[String: Any]]) ?? []
            let outputItemIDs = outputItems.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
            return .responseDone(responseID: responseID, outputItemIDs: outputItemIDs, status: status, errorMessage: errorMessage)
        case "error":
            let errObj = json["error"] as? [String: Any]
            let code = (errObj?["code"] as? String) ?? (json["code"] as? String) ?? "unknown"
            let message = (errObj?["message"] as? String) ?? (json["message"] as? String) ?? "服务端返回错误"
            return .error(code: code, message: message)
        default:
            return .ignored(type)
        }
    }
}

enum LiveTranslateAction: Equatable, Sendable {
    case draft(id: UUID, date: Date, original: String, translated: String)
    case commit(id: UUID, date: Date, original: String, translated: String)
    case audio(pcm: Data, sampleRate: Int, epoch: Int, captionID: UUID)
    case resetAudio(epoch: Int)
    case status(String)
}

/// Correlates interleaved source transcriptions and target translations by official item/response IDs
/// (`conversation.item.created` assistant `item.id` <-> `previous_item_id`) within a bounded table,
/// ensuring late originals update their paired record without cross-talk or duplication.
struct LiveTranslateTurnCoordinator: Sendable {
    private static let maxTrackedTurns = 64

    private struct Turn {
        var id: UUID
        var segmentStartDate: Date
        var userItemID: String?
        var assistantItemID: String?
        var responseID: String?
        var fullOriginal: String = ""
        var committedOriginalPrefix: String = ""
        var originalCompleted: Bool = false
        var fullTranslated: String = ""
        var committedTranslatedPrefix: String = ""
        var responseDone: Bool = false
        var committed: Bool = false
        var audioEpoch: Int
        var audioAllowed: Bool
    }

    private(set) var audioEnabled: Bool
    private(set) var confirmedAudioEnabled: Bool
    private(set) var audioEpoch: Int = 0
    private let softSplitIntervalSeconds: TimeInterval

    private var turns: [UUID: Turn] = [:]
    private var turnOrder: [UUID] = []
    private var byUserItemID: [String: UUID] = [:]
    private var byAssistantItemID: [String: UUID] = [:]
    private var byResponseID: [String: UUID] = [:]
    private var responseAudioEpoch: [String: Int] = [:]
    private var responseAudioAllowed: [String: Bool] = [:]
    private var mutedResponses = Set<String>()

    init(audioEnabled: Bool, confirmedAudioEnabled: Bool = false, initialAudioEpoch: Int = 0,
         softSplitIntervalSeconds: TimeInterval = 30.0) {
        self.audioEnabled = audioEnabled
        self.confirmedAudioEnabled = confirmedAudioEnabled
        self.audioEpoch = initialAudioEpoch
        self.softSplitIntervalSeconds = softSplitIntervalSeconds
    }

    mutating func setAudioEnabled(_ enabled: Bool, audioEpoch nextEpoch: Int? = nil) -> LiveTranslateAction? {
        guard enabled != audioEnabled || (nextEpoch != nil && nextEpoch != audioEpoch) else { return nil }
        audioEnabled = enabled
        if let nextEpoch {
            audioEpoch = max(audioEpoch &+ 1, nextEpoch)
        } else {
            audioEpoch &+= 1
        }
        // Mute all currently in-flight turns/responses so stale or pre-toggle audio never plays.
        for (id, var turn) in turns where !turn.responseDone {
            if let rid = turn.responseID, !rid.isEmpty { mutedResponses.insert(rid) }
            turn.audioAllowed = false
            turns[id] = turn
        }
        for rid in responseAudioAllowed.keys {
            mutedResponses.insert(rid)
            responseAudioAllowed[rid] = false
        }
        if !enabled {
            confirmedAudioEnabled = false
        }
        return .resetAudio(epoch: audioEpoch)
    }

    mutating func setConfirmedAudioEnabled(_ confirmed: Bool) {
        confirmedAudioEnabled = confirmed
    }

    mutating func handle(_ event: LiveTranslateServerEvent, now: Date = Date()) -> [LiveTranslateAction] {
        switch event {
        case .sessionCreated, .sessionFinished, .responseAudioDone, .ignored:
            return []

        case .sessionUpdated(let modalities):
            if !modalities.isEmpty {
                confirmedAudioEnabled = modalities.contains("audio")
            }
            return []

        case .conversationItemCreated(let itemID, let role, let previousItemID):
            guard !itemID.isEmpty else { return [] }
            if role == "assistant" {
                let pairedUserID = (previousItemID?.isEmpty == false) ? previousItemID : nil
                let id = pairAssistantItem(assistantItemID: itemID, userItemID: pairedUserID, now: now)
                return emitState(for: id, now: now)
            } else if role == "user" {
                _ = ensureTurn(userItemID: itemID, now: now)
                return []
            }
            return []

        case .inputTranscriptionDelta(let itemID, let delta):
            guard !delta.isEmpty else { return [] }
            let id = ensureTurn(userItemID: itemID.isEmpty ? nil : itemID, now: now)
            turns[id]?.fullOriginal += delta
            return emitState(for: id, now: now)

        case .inputTranscriptionCompleted(let itemID, let transcript):
            let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return [] }
            let id = ensureTurn(userItemID: itemID.isEmpty ? nil : itemID, now: now)
            turns[id]?.fullOriginal = cleaned
            turns[id]?.originalCompleted = true
            return emitState(for: id, now: now)

        case .responseCreated(let responseID):
            guard !responseID.isEmpty else { return [] }
            let allowed = audioEnabled && confirmedAudioEnabled && !mutedResponses.contains(responseID)
            responseAudioEpoch[responseID] = audioEpoch
            responseAudioAllowed[responseID] = allowed
            if let id = byResponseID[responseID] {
                turns[id]?.audioEpoch = audioEpoch
                turns[id]?.audioAllowed = allowed
            }
            return []

        case .responseOutputItemAdded(let responseID, let itemID):
            let id = ensureTurn(assistantItemID: itemID, responseID: responseID.isEmpty ? nil : responseID, now: now)
            if !responseID.isEmpty, let epoch = responseAudioEpoch[responseID], let allowed = responseAudioAllowed[responseID] {
                turns[id]?.audioEpoch = epoch
                turns[id]?.audioAllowed = allowed
            }
            return []

        case .responseTextDelta(let responseID, let itemID, let delta),
             .responseAudioTranscriptDelta(let responseID, let itemID, let delta):
            guard !delta.isEmpty else { return [] }
            let id = ensureTurn(assistantItemID: itemID.isEmpty ? nil : itemID,
                                responseID: responseID.isEmpty ? nil : responseID, now: now)
            turns[id]?.fullTranslated += delta
            return emitState(for: id, now: now)

        case .responseTextDone(let responseID, let itemID, let text):
            let id = ensureTurn(assistantItemID: itemID.isEmpty ? nil : itemID,
                                responseID: responseID.isEmpty ? nil : responseID, now: now)
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                turns[id]?.fullTranslated = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return emitState(for: id, now: now)

        case .responseAudioTranscriptDone(let responseID, let itemID, let transcript):
            let id = ensureTurn(assistantItemID: itemID.isEmpty ? nil : itemID,
                                responseID: responseID.isEmpty ? nil : responseID, now: now)
            if let transcript, !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                turns[id]?.fullTranslated = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return emitState(for: id, now: now)

        case .responseAudioDelta(let responseID, let itemID, let pcm):
            guard audioEnabled, confirmedAudioEnabled, !pcm.isEmpty else { return [] }
            if !responseID.isEmpty, mutedResponses.contains(responseID) { return [] }
            let id = ensureTurn(assistantItemID: itemID.isEmpty ? nil : itemID,
                                responseID: responseID.isEmpty ? nil : responseID, now: now)
            guard let turn = turns[id], turn.audioAllowed, turn.audioEpoch == audioEpoch else { return [] }
            return [.audio(pcm: pcm, sampleRate: LiveTranslateProtocol.outputSampleRate, epoch: audioEpoch, captionID: id)]

        case .responseDone(let responseID, let outputItemIDs, let status, let errorMessage):
            if !responseID.isEmpty {
                mutedResponses.remove(responseID)
                responseAudioEpoch.removeValue(forKey: responseID)
                responseAudioAllowed.removeValue(forKey: responseID)
            }
            if mutedResponses.count > 64 { mutedResponses.removeAll() }

            var actions: [LiveTranslateAction] = []
            if status != "completed", let errorMessage, !errorMessage.isEmpty {
                actions.append(.status("实时翻译响应未完成：\(errorMessage)"))
            }

            let matchedID: UUID? = (!responseID.isEmpty ? byResponseID[responseID] : nil)
                ?? outputItemIDs.compactMap { byAssistantItemID[$0] }.first
            if let id = matchedID, var turn = turns[id] {
                turn.responseDone = true
                let original = Self.remainder(turn.fullOriginal, after: turn.committedOriginalPrefix).trimmingCharacters(in: .whitespacesAndNewlines)
                let translated = Self.remainder(turn.fullTranslated, after: turn.committedTranslatedPrefix).trimmingCharacters(in: .whitespacesAndNewlines)
                if !original.isEmpty || !translated.isEmpty {
                    turn.committed = true
                    turns[id] = turn
                    actions.append(.commit(id: turn.id, date: turn.segmentStartDate, original: original, translated: translated))
                } else {
                    turns[id] = turn
                }
            }
            pruneIfNeeded()
            return actions

        case .error(let code, let message):
            return [.status("阿里云实时翻译错误（\(code)）：\(message)")]
        }
    }

    mutating func flush() -> [LiveTranslateAction] {
        var actions: [LiveTranslateAction] = []
        for id in turnOrder {
            guard var turn = turns[id], !turn.committed else { continue }
            let original = Self.remainder(turn.fullOriginal, after: turn.committedOriginalPrefix).trimmingCharacters(in: .whitespacesAndNewlines)
            let translated = Self.remainder(turn.fullTranslated, after: turn.committedTranslatedPrefix).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !original.isEmpty || !translated.isEmpty else { continue }
            turn.committed = true
            turns[id] = turn
            actions.append(.commit(id: turn.id, date: turn.segmentStartDate, original: original, translated: translated))
        }
        return actions
    }

    private static func remainder(_ full: String, after prefix: String) -> String {
        guard !prefix.isEmpty else { return full }
        if full.hasPrefix(prefix) { return String(full.dropFirst(prefix.count)) }
        // A final transcript can revise the committed text. Look for an unchanged
        // anchor near its end to account for small insertions or deletions.
        let anchor = String(prefix.suffix( min(12, prefix.count)))
        let expected = prefix.count
        let lower = max(0, expected - anchor.count - 24)
        let upper = min(full.count, expected + 24)
        if lower < upper {
            let start = full.index(full.startIndex, offsetBy: lower)
            let end = full.index(full.startIndex, offsetBy: upper)
            if let range = full.range(of: anchor, options: .backwards, range: start..<end) {
                return String(full[range.upperBound...])
            }
        }
        return String(full.dropFirst(min(prefix.count, full.count)))
    }

    private static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return false }
        return "。！？!?.".contains(last)
    }

    private mutating func emitState(for id: UUID, now: Date) -> [LiveTranslateAction] {
        guard var turn = turns[id] else { return [] }
        let original = Self.remainder(turn.fullOriginal, after: turn.committedOriginalPrefix)
        let translated = Self.remainder(turn.fullTranslated, after: turn.committedTranslatedPrefix)
        let cleanOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTranslated = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOriginal.isEmpty || !cleanTranslated.isEmpty else { return [] }
        if turn.committed {
            return [.commit(id: turn.id, date: turn.segmentStartDate, original: cleanOriginal, translated: cleanTranslated)]
        }
        if now.timeIntervalSince(turn.segmentStartDate) >= softSplitIntervalSeconds,
           !cleanTranslated.isEmpty, Self.endsSentence(translated) {
            let action = LiveTranslateAction.commit(id: id, date: turn.segmentStartDate, original: cleanOriginal, translated: cleanTranslated)
            turn.committedOriginalPrefix = turn.fullOriginal
            turn.committedTranslatedPrefix = turn.fullTranslated
            let newID = UUID()
            turn.id = newID
            turn.segmentStartDate = now
            turn.committed = false
            turns.removeValue(forKey: id)
            turns[newID] = turn
            if let index = turnOrder.firstIndex(of: id) { turnOrder[index] = newID }
            for (key, value) in byUserItemID where value == id { byUserItemID[key] = newID }
            for (key, value) in byAssistantItemID where value == id { byAssistantItemID[key] = newID }
            for (key, value) in byResponseID where value == id { byResponseID[key] = newID }
            return [action]
        }
        return [.draft(id: turn.id, date: turn.segmentStartDate, original: original, translated: translated)]
    }

    private mutating func pairAssistantItem(assistantItemID: String, userItemID: String?, now: Date) -> UUID {
        let existingAsst = byAssistantItemID[assistantItemID]
        let existingUser = userItemID.flatMap { byUserItemID[$0] }

        if let asstUUID = existingAsst, let userUUID = existingUser, asstUUID != userUUID,
           let asstTurn = turns[asstUUID], var userTurn = turns[userUUID] {
            // Merge assistant turn into user turn so one stable UUID represents the pair.
            if userTurn.fullTranslated.isEmpty {
                userTurn.fullTranslated = asstTurn.fullTranslated
                userTurn.committedTranslatedPrefix = asstTurn.committedTranslatedPrefix
            }
            if userTurn.responseID == nil { userTurn.responseID = asstTurn.responseID }
            userTurn.assistantItemID = assistantItemID
            userTurn.responseDone = userTurn.responseDone || asstTurn.responseDone
            userTurn.committed = userTurn.committed || asstTurn.committed
            userTurn.audioEpoch = asstTurn.audioEpoch
            userTurn.audioAllowed = asstTurn.audioAllowed
            turns[userUUID] = userTurn
            turns.removeValue(forKey: asstUUID)
            turnOrder.removeAll { $0 == asstUUID }
            byAssistantItemID[assistantItemID] = userUUID
            if let rid = asstTurn.responseID, !rid.isEmpty { byResponseID[rid] = userUUID }
            return userUUID
        }

        if let id = existingUser ?? existingAsst {
            turns[id]?.assistantItemID = assistantItemID
            byAssistantItemID[assistantItemID] = id
            if let userItemID {
                turns[id]?.userItemID = userItemID
                byUserItemID[userItemID] = id
            }
            return id
        }

        let id = createTurn(userItemID: userItemID, assistantItemID: assistantItemID, responseID: nil, now: now)
        return id
    }

    private mutating func ensureTurn(userItemID: String?, now: Date) -> UUID {
        if let userItemID, let id = byUserItemID[userItemID] {
            return id
        }
        return createTurn(userItemID: userItemID, assistantItemID: nil, responseID: nil, now: now)
    }

    private mutating func ensureTurn(assistantItemID: String?, responseID: String?, now: Date) -> UUID {
        let byAsst = assistantItemID.flatMap { byAssistantItemID[$0] }
        let byResp = responseID.flatMap { byResponseID[$0] }
        if let id = byAsst ?? byResp {
            if let assistantItemID {
                turns[id]?.assistantItemID = assistantItemID
                byAssistantItemID[assistantItemID] = id
            }
            if let responseID {
                turns[id]?.responseID = responseID
                byResponseID[responseID] = id
                if let epoch = responseAudioEpoch[responseID], let allowed = responseAudioAllowed[responseID] {
                    turns[id]?.audioEpoch = epoch
                    turns[id]?.audioAllowed = allowed
                }
            }
            return id
        }
        return createTurn(userItemID: nil, assistantItemID: assistantItemID, responseID: responseID, now: now)
    }

    private mutating func createTurn(userItemID: String?, assistantItemID: String?, responseID: String?, now: Date) -> UUID {
        let id = UUID()
        let epoch = responseID.flatMap { responseAudioEpoch[$0] } ?? audioEpoch
        let allowed = responseID.flatMap { responseAudioAllowed[$0] }
            ?? (audioEnabled && confirmedAudioEnabled && (responseID.map { !mutedResponses.contains($0) } ?? true))
        let turn = Turn(id: id, segmentStartDate: now, userItemID: userItemID, assistantItemID: assistantItemID,
                        responseID: responseID, audioEpoch: epoch, audioAllowed: allowed)
        turns[id] = turn
        turnOrder.append(id)
        if let userItemID { byUserItemID[userItemID] = id }
        if let assistantItemID { byAssistantItemID[assistantItemID] = id }
        if let responseID { byResponseID[responseID] = id }
        pruneIfNeeded()
        return id
    }

    private mutating func pruneIfNeeded() {
        while turnOrder.count > Self.maxTrackedTurns {
            let oldest = turnOrder.removeFirst()
            if let removed = turns.removeValue(forKey: oldest) {
                if let uid = removed.userItemID, byUserItemID[uid] == oldest { byUserItemID.removeValue(forKey: uid) }
                if let aid = removed.assistantItemID, byAssistantItemID[aid] == oldest { byAssistantItemID.removeValue(forKey: aid) }
                if let rid = removed.responseID, byResponseID[rid] == oldest { byResponseID.removeValue(forKey: rid) }
            }
        }
    }
}

// Completes a ping timeout without waiting for an uncooperative transport to cancel.
private final class PingRace: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var result: Bool?
    func wait() async -> Bool {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let result { lock.unlock(); continuation.resume(returning: result) }
            else { self.continuation = continuation; lock.unlock() }
        }
    }
    func resolve(_ value: Bool) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = value
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }
}

actor LiveTranslateClient {
    static let maxBufferedAudioBytes = 16_000 * 2 * 15
    static func reconnectDelay(attempt: Int) -> Int { min(10, 1 << min(max(0, attempt - 1), 4)) }

    private var config: LiveTranslateConfig
    private let apiKey: String
    private let dialer: any WebSocketDialing
    private let modalityConfirmTimeoutSeconds: Double
    private let finishTimeoutSeconds: Double
    private let heartbeatIntervalSeconds: Double
    private let pongTimeoutSeconds: Double
    private let maxMissedPongs: Int
    private let speechStallTimeoutSeconds: Double
    private let silenceResetSeconds: Double
    private let minSpeechSecondsForStall: Double
    private let catchUpChunkDelaySeconds: Double
    private let reconnectDelayScale: Double
    private let onAction: @Sendable (LiveTranslateAction) -> Void
    private let onError: @Sendable (String, Bool) -> Void
    private var connection: (any WebSocketConnection)?
    private var coordinator: LiveTranslateTurnCoordinator
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var modalityConfirmTask: Task<Void, Never>?
    private var finishContinuation: CheckedContinuation<Void, Never>?
    private var awaitingModalityConfirmation = false
    private var stopped = false
    private var finishing = false
    private var sessionReady = false
    private var hasSentAudioOnConnection = false
    private var latestImageJPEG: Data?
    private var pendingImageJPEG: Data?
    private var sendingImage = false
    private var bufferedPCM = Data()
    private var inFlightPCM: Data?
    private var activeConnectionID: UInt64 = 0
    private var reconnectAttempt = 0
    private var missedPongs = 0
    private var activityGeneration: UInt64 = 0
    private var unansweredSpeechStart: Date?
    private var lastSpeechAt: Date?
    private var cumulativeSpeechSeconds: Double = 0
    private var unackedSentPCM: [(sentAt: Date, pcm: Data)] = []
    private var unackedBytes = 0
    private var lastServerMessage = Date()

    init(config: LiveTranslateConfig, apiKey: String, dialer: any WebSocketDialing = URLSessionWebSocketDialer(),
         initialAudioEpoch: Int = 0, modalityConfirmTimeoutSeconds: Double = 3.0,
         finishTimeoutSeconds: Double = 3.5, heartbeatIntervalSeconds: Double = 6.0,
         pongTimeoutSeconds: Double = 4.0, maxMissedPongs: Int = 2,
         speechStallTimeoutSeconds: Double = 8.0, catchUpChunkDelaySeconds: Double = 0.045,
         reconnectDelayScale: Double = 1.0, silenceResetSeconds: Double = 3.0,
         minSpeechSecondsForStall: Double? = nil,
         onAction: @escaping @Sendable (LiveTranslateAction) -> Void,
         onError: @escaping @Sendable (String, Bool) -> Void) {
        self.config = config; self.apiKey = apiKey; self.dialer = dialer
        self.modalityConfirmTimeoutSeconds = modalityConfirmTimeoutSeconds
        self.finishTimeoutSeconds = finishTimeoutSeconds
        self.heartbeatIntervalSeconds = heartbeatIntervalSeconds; self.pongTimeoutSeconds = pongTimeoutSeconds
        self.maxMissedPongs = max(1, maxMissedPongs); self.speechStallTimeoutSeconds = speechStallTimeoutSeconds
        self.silenceResetSeconds = silenceResetSeconds
        self.minSpeechSecondsForStall = minSpeechSecondsForStall ?? min(2.5, speechStallTimeoutSeconds * 0.4)
        self.catchUpChunkDelaySeconds = catchUpChunkDelaySeconds; self.reconnectDelayScale = reconnectDelayScale
        self.coordinator = LiveTranslateTurnCoordinator(audioEnabled: config.audioEnabled, confirmedAudioEnabled: false, initialAudioEpoch: initialAudioEpoch)
        self.onAction = onAction; self.onError = onError
    }

    private static func sleep(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
    func start() async throws { stopped = false; finishing = false; try await openConnection() }

    func sendPCM16k(_ pcm: Data) async {
        guard !stopped, !finishing, !pcm.isEmpty else { return }
        if sessionReady {
            let now = Date()
            if Self.hasSpeech(pcm) {
                if unansweredSpeechStart == nil { unansweredSpeechStart = now }
                lastSpeechAt = now
                cumulativeSpeechSeconds += Double(pcm.count) / 32000.0
            } else if let last = lastSpeechAt, now.timeIntervalSince(last) >= silenceResetSeconds {
                resetSpeechStall()
            }
        }
        bufferedPCM.append(pcm)
        trimBuffer()
        startFlush()
    }
    private func resetSpeechStall() {
        unansweredSpeechStart = nil; lastSpeechAt = nil; cumulativeSpeechSeconds = 0
    }
    private static func hasSpeech(_ pcm: Data) -> Bool {
        let bytes = [UInt8](pcm); guard bytes.count >= 2 else { return false }
        var sum = 0.0; var count = 0
        for i in stride(from: 0, to: bytes.count - 1, by: 2) {
            let sample = Int16(bitPattern: UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8))
            sum += Double(sample) * Double(sample); count += 1
        }
        return sqrt(sum / Double(count)) > 300
    }
    private func trimBuffer() {
        let limit = Self.maxBufferedAudioBytes - (inFlightPCM?.count ?? 0)
        if bufferedPCM.count > limit { bufferedPCM.removeFirst(bufferedPCM.count - limit) }
    }
    private func startFlush() {
        guard sessionReady, flushTask == nil, let conn = connection, !bufferedPCM.isEmpty else { return }
        let id = activeConnectionID
        flushTask = Task { [weak self] in await self?.flushBufferedAudio(on: conn, id: id) }
    }
    private func flushBufferedAudio(on conn: any WebSocketConnection, id: UInt64) async {
        while id == activeConnectionID && sessionReady && !Task.isCancelled && !bufferedPCM.isEmpty {
            let count = min(3200, bufferedPCM.count)
            let chunk = Data(bufferedPCM.prefix(count))
            bufferedPCM.removeFirst(count)
            inFlightPCM = chunk
            do {
                let payload = try LiveTranslateProtocol.encodeJSON(LiveTranslateProtocol.appendAudioPayload(chunk))
                try await conn.send(.text(payload))
            } catch {
                // The in-flight chunk has not been acknowledged by send; preserve it before newer audio.
                guard id == activeConnectionID else { return }
                inFlightPCM = nil
                bufferedPCM.insert(contentsOf: chunk, at: bufferedPCM.startIndex); trimBuffer()
                flushTask = nil; scheduleReconnect(id: id)
                return
            }
            guard id == activeConnectionID, !Task.isCancelled else { return }
            inFlightPCM = nil
            if !hasSentAudioOnConnection {
                hasSentAudioOnConnection = true
                if pendingImageJPEG == nil { pendingImageJPEG = latestImageJPEG }
                await flushImage()
            }
            do {
                unackedSentPCM.append((sentAt: Date(), pcm: chunk))
                unackedBytes += chunk.count
                while unackedBytes > Self.maxBufferedAudioBytes {
                    let excess = unackedBytes - Self.maxBufferedAudioBytes
                    if unackedSentPCM[0].pcm.count <= excess {
                        unackedBytes -= unackedSentPCM.removeFirst().pcm.count
                    } else {
                        unackedSentPCM[0].pcm.removeFirst(excess)
                        unackedBytes -= excess
                    }
                }
            }
            if !bufferedPCM.isEmpty { try? await Self.sleep(catchUpChunkDelaySeconds) }
        }
        if id == activeConnectionID { flushTask = nil; startFlush() }
    }

    func sendImageJPEG(_ jpeg: Data) async {
        guard config.visionEnabled, !stopped, !finishing, !jpeg.isEmpty else { return }
        latestImageJPEG = jpeg; pendingImageJPEG = jpeg
        await flushImage()
    }
    private func flushImage() async {
        guard config.visionEnabled, sessionReady, hasSentAudioOnConnection, !sendingImage,
              let conn = connection, let jpeg = pendingImageJPEG else { return }
        let id = activeConnectionID
        pendingImageJPEG = nil; sendingImage = true
        do {
            let payload = try LiveTranslateProtocol.encodeJSON(LiveTranslateProtocol.appendImagePayload(jpeg))
            try await conn.send(.text(payload))
        } catch {
            if id == activeConnectionID { sendingImage = false; scheduleReconnect(id: id) }
            return
        }
        guard id == activeConnectionID else { return }
        sendingImage = false
        if pendingImageJPEG != nil { await flushImage() }
    }
    func setVisionEnabled(_ enabled: Bool) async {
        guard config.visionEnabled != enabled else { return }
        config.visionEnabled = enabled
        if !enabled { latestImageJPEG = nil; pendingImageJPEG = nil }
        guard !stopped, !finishing, sessionReady else { return }
        let id = activeConnectionID
        scheduleReconnect(id: id, immediate: true, statusMessage: "正在切换画面辅助模式…")
    }
    func setAudioEnabled(_ enabled: Bool, audioEpoch: Int? = nil) async {
        config.audioEnabled = enabled
        if let reset = coordinator.setAudioEnabled(enabled, audioEpoch: audioEpoch) { onAction(reset) }
        guard !stopped, !finishing, sessionReady, let connection else { return }
        let id = activeConnectionID
        if hasSentAudioOnConnection {
            scheduleReconnect(id: id, immediate: true, statusMessage: "正在切换播报模式…")
            return
        }
        awaitingModalityConfirmation = true
        scheduleModalityConfirmationWatchdog(expectedAudio: enabled, id: id)
        do {
            let payload = try LiveTranslateProtocol.encodeJSON(sessionUpdatePayload())
            try await connection.send(.text(payload))
        } catch { if id == activeConnectionID { await reconnectForModalityChange(expectedAudio: enabled, id: id) } }
    }
    private func sessionUpdatePayload() -> [String: Any] { LiveTranslateProtocol.sessionUpdatePayload(config: config) }

    func stop() async {
        guard !stopped else { return }
        finishing = true
        latestImageJPEG = nil; pendingImageJPEG = nil
        reconnectTask?.cancel(); heartbeatTask?.cancel(); watchdogTask?.cancel(); modalityConfirmTask?.cancel()
        flushTask?.cancel(); flushTask = nil
        if let conn = connection, let finish = try? LiveTranslateProtocol.encodeJSON(LiveTranslateProtocol.finishSessionPayload()) {
            try? await conn.send(.text(finish))
            await waitForSessionFinished(timeoutSeconds: finishTimeoutSeconds)
        }
        stopped = true; sessionReady = false; bufferedPCM.removeAll()
        unackedSentPCM.removeAll(); unackedBytes = 0
        activeConnectionID &+= 1
        connection?.close(code: .normalClosure); connection = nil
        receiveTask?.cancel(); receiveTask = nil
        for action in coordinator.flush() { onAction(action) }
    }
    private func scheduleModalityConfirmationWatchdog(expectedAudio: Bool, id: UInt64) {
        modalityConfirmTask?.cancel()
        modalityConfirmTask = Task { [weak self] in
            try? await Self.sleep(self?.modalityConfirmTimeoutSeconds ?? 0)
            guard !Task.isCancelled, let self else { return }
            await self.handleModalityConfirmationTimeout(expectedAudio: expectedAudio, id: id)
        }
    }
    private func handleModalityConfirmationTimeout(expectedAudio: Bool, id: UInt64) async {
        guard id == activeConnectionID, awaitingModalityConfirmation, !stopped, !finishing, config.audioEnabled == expectedAudio else { return }
        await reconnectForModalityChange(expectedAudio: expectedAudio, id: id)
    }
    private func reconnectForModalityChange(expectedAudio: Bool, id: UInt64) async {
        guard id == activeConnectionID, !stopped, !finishing else { return }
        scheduleReconnect(id: id, immediate: true, replayUnacked: false, statusMessage: "云端未能在线更新播报模式，正在重连以应用\(expectedAudio ? "语音" : "仅文本")模式…")
    }
    private func cleanupConnection(replayUnacked: Bool = true) {
        sessionReady = false; awaitingModalityConfirmation = false
        hasSentAudioOnConnection = false; sendingImage = false
        pendingImageJPEG = config.visionEnabled ? latestImageJPEG : nil
        if let pending = inFlightPCM {
            inFlightPCM = nil
            bufferedPCM.insert(contentsOf: pending, at: bufferedPCM.startIndex); trimBuffer()
        }
        if replayUnacked && !stopped && !finishing {
            var replay = Data()
            for entry in unackedSentPCM { replay.append(entry.pcm) }
            bufferedPCM.insert(contentsOf: replay, at: bufferedPCM.startIndex)
            trimBuffer()
        }
        unackedSentPCM.removeAll(); unackedBytes = 0
        receiveTask?.cancel(); receiveTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        watchdogTask?.cancel(); watchdogTask = nil
        flushTask?.cancel(); flushTask = nil
        modalityConfirmTask?.cancel(); modalityConfirmTask = nil
        connection?.close(code: .goingAway); connection = nil
        resetSpeechStall()
    }
    private func scheduleReconnect(id: UInt64, immediate: Bool = false, replayUnacked: Bool = true, statusMessage: String? = nil) {
        guard id == activeConnectionID, !stopped, !finishing, reconnectTask == nil else { return }
        cleanupConnection(replayUnacked: replayUnacked)
        // Invalidate callbacks immediately, before the backoff begins.
        activeConnectionID &+= 1
        let generation = activeConnectionID
        if statusMessage == nil { reconnectAttempt += 1 }
        let delay = immediate ? 0 : Self.reconnectDelay(attempt: reconnectAttempt)
        if let statusMessage { onAction(.status(statusMessage)) }
        else { onError("实时翻译连接中断，\(delay) 秒后自动重连（第 \(reconnectAttempt) 次）…", true) }
        reconnectTask = Task { [weak self] in
            guard let self else { return }
            try? await Self.sleep(Double(delay) * self.reconnectDelayScale)
            guard !Task.isCancelled else { return }
            await self.reconnect(generation: generation)
        }
    }
    private func reconnect(generation: UInt64) async {
        guard generation == activeConnectionID, !stopped, !finishing else { return }
        reconnectTask = nil
        do { try await openConnection() }
        catch {
            guard generation == activeConnectionID else { return }
            onError("实时翻译重连失败：\(Self.redactedMessage(error.localizedDescription))", true)
            scheduleReconnect(id: generation)
        }
    }
    private func openConnection() async throws {
        let request = try LiveTranslateProtocol.makeRequest(config: config, apiKey: apiKey)
        let generation = activeConnectionID
        let conn = try await dialer.connect(request: request)
        guard generation == activeConnectionID, !stopped, !finishing else { conn.close(code: .goingAway); return }
        activeConnectionID &+= 1
        let id = activeConnectionID
        connection = conn; sessionReady = false
        receiveTask = Task { [weak self] in await self?.receiveLoop(connection: conn, id: id) }
    }
    private func startMonitoring(conn: any WebSocketConnection, id: UInt64) {
        guard heartbeatTask == nil else { return }
        lastServerMessage = Date(); missedPongs = 0
        heartbeatTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Self.sleep(self.heartbeatIntervalSeconds)
                guard !Task.isCancelled else { return }
                let generation = await self.currentActivity()
                let race = PingRace()
                Task { do { try await conn.ping(); race.resolve(true) } catch { race.resolve(false) } }
                Task { try? await Self.sleep(self.pongTimeoutSeconds); race.resolve(false) }
                let success = await race.wait()
                guard !Task.isCancelled else { return }
                if await self.recordPing(success: success, activity: generation, id: id) { return }
            }
        }
        watchdogTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Self.sleep(min(0.25, max(0.01, self.speechStallTimeoutSeconds / 4)))
                guard !Task.isCancelled else { return }
                if await self.checkSpeechStall(id: id) { return }
            }
        }
    }
    private func currentActivity() -> UInt64 { activityGeneration }
    private func recordPing(success: Bool, activity: UInt64, id: UInt64) -> Bool {
        guard id == activeConnectionID, sessionReady else { return true }
        if success { missedPongs = 0; activityGeneration &+= 1 }
        else if activity == activityGeneration { missedPongs += 1 }
        if missedPongs >= maxMissedPongs { scheduleReconnect(id: id); return true }
        return false
    }
    private func checkSpeechStall(id: UInt64) -> Bool {
        guard id == activeConnectionID, sessionReady else { return true }
        let now = Date()
        if let start = unansweredSpeechStart, cumulativeSpeechSeconds >= minSpeechSecondsForStall,
           now.timeIntervalSince(max(start, lastServerMessage)) >= speechStallTimeoutSeconds {
            scheduleReconnect(id: id); return true
        }
        return false
    }
    private func receiveLoop(connection conn: any WebSocketConnection, id: UInt64) async {
        var sentInitialUpdate = false
        while !Task.isCancelled && !stopped {
            do {
                let frame = try await conn.receive()
                guard id == activeConnectionID, !Task.isCancelled else { return }
                let raw: String
                switch frame {
                case .text(let text): raw = text
                case .data(let data):
                    guard !data.isEmpty else { continue }
                    raw = String(data: data, encoding: .utf8) ?? " "
                }
                guard !raw.isEmpty else { continue }
                let event = LiveTranslateProtocol.parseServerEvent(raw)
                if case .ignored("invalid-json") = event { continue }
                lastServerMessage = Date(); missedPongs = 0; activityGeneration &+= 1
                resetSpeechStall()
                switch event {
                case .inputTranscriptionDelta, .inputTranscriptionCompleted, .responseTextDelta,
                     .responseTextDone, .responseAudioTranscriptDelta, .responseAudioTranscriptDone,
                     .responseAudioDelta, .responseAudioDone, .responseDone:
                    unackedSentPCM.removeAll(); unackedBytes = 0
                default: break
                }
                switch event {
                case .sessionCreated:
                    sentInitialUpdate = true
                    let payload = try LiveTranslateProtocol.encodeJSON(sessionUpdatePayload())
                    try await conn.send(.text(payload))
                case .sessionUpdated(let modalities):
                    guard sentInitialUpdate else { continue }
                    sessionReady = true; reconnectAttempt = 0
                    modalityConfirmTask?.cancel(); modalityConfirmTask = nil
                    let serverHasAudio = modalities.contains("audio"); let expectedAudio = config.audioEnabled
                    coordinator.setConfirmedAudioEnabled(modalities.isEmpty ? expectedAudio : serverHasAudio)
                    let wasAwaiting = awaitingModalityConfirmation; awaitingModalityConfirmation = false
                    if wasAwaiting && !modalities.isEmpty && serverHasAudio != expectedAudio {
                        await reconnectForModalityChange(expectedAudio: expectedAudio, id: id); return
                    }
                    startMonitoring(conn: conn, id: id); startFlush()
                case .sessionFinished:
                    for action in coordinator.flush() { onAction(action) }
                    finishContinuation?.resume(); finishContinuation = nil; return
                case .error(let code, let message):
                    if code == "invalid_value" && message.lowercased().contains("session already started") {
                        scheduleReconnect(id: id, immediate: true, statusMessage: "正在重新连接以应用当前设置…")
                        return
                    }
                    if awaitingModalityConfirmation { await reconnectForModalityChange(expectedAudio: config.audioEnabled, id: id); return }
                    let fatal = Self.isFatalError(code: code)
                    onError("阿里云实时翻译（\(code)）：\(Self.redactedMessage(message))", !fatal)
                    if fatal { stopped = true; cleanupConnection(); finishContinuation?.resume(); finishContinuation = nil; return }
                default:
                    for action in coordinator.handle(event) { onAction(action) }
                }
            } catch {
                guard id == activeConnectionID, !Task.isCancelled else { return }
                finishContinuation?.resume(); finishContinuation = nil
                guard !stopped, !finishing else { return }
                for action in coordinator.flush() { onAction(action) }
                scheduleReconnect(id: id); return
            }
        }
    }

    private func waitForSessionFinished(timeoutSeconds: Double) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await withCheckedContinuation { continuation in
                    Task { await self.setFinishContinuation(continuation) }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            }
            _ = await group.next()
            group.cancelAll()
            self.clearFinishContinuation()
        }
    }

    private func setFinishContinuation(_ continuation: CheckedContinuation<Void, Never>) {
        finishContinuation = continuation
    }

    private func clearFinishContinuation() {
        finishContinuation?.resume()
        finishContinuation = nil
    }

    private static func isFatalError(code: String) -> Bool {
        let lower = code.lowercased()
        return lower.contains("invalid_api_key") || lower.contains("authentication")
            || lower.contains("unauthorized") || lower.contains("forbidden")
            || lower.contains("invalid_parameter") || lower.contains("access_denied")
    }

    private static func redactedMessage(_ message: String) -> String {
        // Never leak Bearer tokens or sk- keys in UI notices or diagnostics.
        message.replacingOccurrences(of: #"sk-[A-Za-z0-9_-]{8,}"#, with: "sk-***", options: .regularExpression)
    }
}

// MARK: - Qwen-Audio 3.1 Streaming

struct CloudASRWord: Equatable, Sendable {
    var text: String
    var beginTimeMs: Int?
    var endTimeMs: Int?
    var punctuation: String
}

struct CloudASRSentence: Equatable, Sendable {
    var sentenceID: Int?
    var text: String
    var beginTimeMs: Int?
    var endTimeMs: Int?
    var sentenceEnd: Bool
    var words: [CloudASRWord]
}

enum CloudASRServerEvent: Equatable, Sendable {
    case taskStarted(taskID: String)
    case resultGenerated(CloudASRSentence)
    case taskFinished(taskID: String)
    case taskFailed(code: String, message: String)
    case ignored(String)
}

enum CloudASRProtocol {
    static let modelName = "qwen-audio-3.1-asr-flash-streaming"
    static let sampleRate = 16_000

    static func makeRequest(region: AliyunRegion, workspaceID: String, apiKey: String) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw BridgeError("请先在「翻译设置」填写并保存阿里云\(region.shortTitle) API Key。", retryable: false)
        }
        let url = try region.cloudASRURL(workspaceID: workspaceID)
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func runTaskPayload(taskID: String, language: String, mode: MeetingMode) -> [String: Any] {
        let hint = MeetingLanguage(rawValue: language)?.speechCode ?? String(language.prefix(2))
        return [
            "header": [
                "action": "run-task",
                "task_id": taskID,
                "streaming": "duplex"
            ],
            "payload": [
                "task_group": "audio",
                "task": "asr",
                "function": "recognition",
                "model": modelName,
                "parameters": [
                    "format": "pcm",
                    "sample_rate": sampleRate,
                    "language_hints": [hint],
                    "vad_model": mode == .inPerson ? "far_field_meeting_16k" : "near_meeting_16k",
                    "max_sentence_silence": 1200,
                    "multi_threshold_mode_enabled": true,
                    "heartbeat": true
                ],
                "input": [:]
            ]
        ]
    }

    static func finishTaskPayload(taskID: String) -> [String: Any] {
        [
            "header": [
                "action": "finish-task",
                "task_id": taskID,
                "streaming": "duplex"
            ],
            "payload": [
                "input": [:]
            ]
        ]
    }

    static func encodeJSON(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard let text = String(data: data, encoding: .utf8) else {
            throw BridgeError("无法编码 CloudASR 识别请求。")
        }
        return text
    }

    static func parseServerEvent(_ rawText: String) -> CloudASRServerEvent {
        guard let data = rawText.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let header = json["header"] as? [String: Any],
              let event = header["event"] as? String else {
            return .ignored("invalid-json")
        }
        let taskID = header["task_id"] as? String ?? ""
        switch event {
        case "task-started":
            return .taskStarted(taskID: taskID)
        case "task-finished":
            return .taskFinished(taskID: taskID)
        case "task-failed":
            let code = (header["error_code"] as? String) ?? "unknown"
            let message = (header["error_message"] as? String) ?? "语音识别任务失败"
            return .taskFailed(code: code, message: message)
        case "result-generated":
            guard let payload = json["payload"] as? [String: Any],
                  let output = payload["output"] as? [String: Any],
                  let sentence = output["sentence"] as? [String: Any] else {
                return .ignored("empty-result")
            }
            guard sentence["heartbeat"] as? Bool != true else { return .ignored("heartbeat") }
            let text = sentence["text"] as? String ?? ""
            let beginTime = intValue(sentence["begin_time"])
            let endTime = intValue(sentence["end_time"])
            let sentenceID = intValue(sentence["sentence_id"])
            let sentenceEnd = (sentence["sentence_end"] as? Bool) ?? false
            let rawWords = sentence["words"] as? [[String: Any]] ?? []
            let words = rawWords.map { item in
                CloudASRWord(
                    text: item["text"] as? String ?? "",
                    beginTimeMs: intValue(item["begin_time"]),
                    endTimeMs: intValue(item["end_time"]),
                    punctuation: item["punctuation"] as? String ?? ""
                )
            }
            return .resultGenerated(CloudASRSentence(
                sentenceID: sentenceID,
                text: text,
                beginTimeMs: beginTime,
                endTimeMs: endTime,
                sentenceEnd: sentenceEnd,
                words: words
            ))
        default:
            return .ignored(event)
        }
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? NSNumber { return value.intValue }
        return nil
    }
}

enum CloudASRAction: Equatable, Sendable {
    case draft(String)
    case commit(text: String, beginMs: Int64, endMs: Int64, sentenceKey: String? = nil)
    case refine(sentenceKey: String, text: String)
}

/// Maps CloudASR sentence/word millisecond timestamps onto a continuous global audio timeline,
/// handles missing timestamps and reconnect overlap deduplication, and holds incomplete clauses
/// (especially Korean verb-final clauses) with bounded timeouts so translation receives stable,
/// complete utterances without stalling indefinitely.
struct CloudASRUtteranceAssembler: Sendable {
    let language: String
    let holdIdleTimeout: TimeInterval
    let holdMaxWait: TimeInterval
    let silenceGapCommitMs: Int64
    let maxClauseDurationMs: Int64

    private(set) var taskOriginMs: Int64 = 0
    private(set) var lastCommittedEndMs: Int64 = 0
    private(set) var lastCommittedText: String = ""

    private var pendingText: String = ""
    private var pendingSentenceKey: String?
    private var pendingBeginMs: Int64?
    private var pendingEndMs: Int64?
    private var pendingFirstAt: Date?
    private var pendingLastAt: Date?
    private var interimText: String = ""
    private var segmentation: CloudASRSegmentation
    private var latestStreamClockMs: Int64 = 0

    init(language: String,
         holdIdleTimeout: TimeInterval = 1.6,
         holdMaxWait: TimeInterval = 3.5,
         silenceGapCommitMs: Int64 = 1500,
         maxClauseDurationMs: Int64 = 7000) {
        self.language = language
        self.holdIdleTimeout = holdIdleTimeout
        self.holdMaxWait = holdMaxWait
        self.silenceGapCommitMs = silenceGapCommitMs
        self.maxClauseDurationMs = maxClauseDurationMs
        self.segmentation = CloudASRSegmentation(language: language)
    }

    mutating func beginTask(originMs: Int64) {
        taskOriginMs = max(0, originMs)
        interimText = ""
        segmentation = CloudASRSegmentation(language: language)
    }

    mutating func handle(_ sentence: CloudASRSentence, streamClockMs: Int64, now: Date) -> [CloudASRAction] {
        latestStreamClockMs = streamClockMs
        let pieces = segmentation.ingest(sentence, now: now)
        return handle(pieces, now: now)
    }

    private mutating func handle(_ pieces: [CloudASRSegmentation.Piece], now: Date) -> [CloudASRAction] {
        var actions: [CloudASRAction] = []
        for piece in pieces {
            if !piece.sentence.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                actions += handlePiece(piece.sentence, localCut: piece.localCut, sentenceKey: piece.sentenceKey, streamClockMs: latestStreamClockMs, now: now)
            }
            if let fullText = piece.refinedFullText, let key = piece.sentenceKey {
                actions.append(.refine(sentenceKey: key, text: fullText))
            }
        }
        return actions
    }

    private mutating func handlePiece(_ sentence: CloudASRSentence, localCut: Bool, sentenceKey: String?, streamClockMs: Int64, now: Date) -> [CloudASRAction] {
        let rawText = sentence.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawText.isEmpty else { return [] }

        let localBegin = sentence.beginTimeMs ?? sentence.words.compactMap(\.beginTimeMs).min()
        let localEnd = sentence.endTimeMs ?? sentence.words.compactMap(\.endTimeMs).max()
        let globalBegin = localBegin.map { taskOriginMs + Int64($0) }
        let globalEnd = localEnd.map { taskOriginMs + Int64($0) } ?? max(streamClockMs, pendingEndMs ?? lastCommittedEndMs)

        if !sentence.sentenceEnd {
            let display = deduplicatedText(rawText, words: sentence.words, globalBegin: globalBegin, globalEnd: globalEnd)
            interimText = display
            pendingLastAt = now
            let combined = joinClauses(pendingText, interimText)
            return combined.isEmpty ? [] : [.draft(combined)]
        }

        interimText = ""
        let text = deduplicatedText(rawText, words: sentence.words, globalBegin: globalBegin, globalEnd: globalEnd)
        guard !text.isEmpty else {
            return pendingText.isEmpty ? [] : [.draft(pendingText)]
        }

        var actions: [CloudASRAction] = []

        // If there was a long silence gap before this new clause, commit the previous pending clause first.
        let exceedsWindow = pendingBeginMs.map { globalEnd - $0 > Int64(MeetingRules.maximumWindow * 1000) } ?? false
        let hasLongPause = globalBegin.flatMap { begin in pendingEndMs.map { begin - $0 >= silenceGapCommitMs } } ?? false
        if !pendingText.isEmpty && (hasLongPause || exceedsWindow) {
            actions.append(commitPending())
        }

        // Append this finalized clause to pendingText.
        if pendingText.isEmpty {
            pendingText = text
            pendingSentenceKey = sentenceKey
            pendingBeginMs = globalBegin ?? lastCommittedEndMs
            pendingEndMs = globalEnd
            pendingFirstAt = now
            pendingLastAt = now
        } else {
            pendingText = joinClauses(pendingText, text)
            if pendingSentenceKey == nil { pendingSentenceKey = sentenceKey }
            pendingEndMs = max(pendingEndMs ?? globalEnd, globalEnd)
            pendingLastAt = now
        }

        if localCut || shouldCommitPending(now: now) {
            actions.append(commitPending())
        } else {
            actions.append(.draft(pendingText))
        }
        return actions
    }

    mutating func tick(now: Date) -> [CloudASRAction] {
        let pieces = segmentation.tick(now: now)
        if !pieces.isEmpty { return handle(pieces, now: now) }
        guard !pendingText.isEmpty else { return [] }
        let idle = pendingLastAt.map { now.timeIntervalSince($0) } ?? 0
        let total = pendingFirstAt.map { now.timeIntervalSince($0) } ?? 0
        if (interimText.isEmpty && idle >= holdIdleTimeout) || total >= holdMaxWait {
            let commit = commitPending()
            return interimText.isEmpty ? [commit] : [commit, .draft(interimText)]
        }
        return []
    }

    /// Commits only confirmed (`sentence_end == true`) pending clauses; never sends unconfirmed interim hypotheses to translation.
    mutating func flush() -> [CloudASRAction] {
        interimText = ""
        guard !pendingText.isEmpty else { return [] }
        return [commitPending()]
    }

    private func shouldCommitPending(now: Date) -> Bool {
        let compact = language.hasPrefix("ko") || language.hasPrefix("zh") || language.hasPrefix("ja")
        let duration = (pendingEndMs ?? 0) - (pendingBeginMs ?? 0)
        if MeetingRules.looksComplete(pendingText, language: language) {
            let minChars = compact ? 8 : 15
            let isTailOfSplit = pendingBeginMs.map { lastCommittedEndMs > 0 && $0 <= lastCommittedEndMs + 100 } ?? false
            if isTailOfSplit || pendingText.count >= minChars || duration >= 2000 {
                return true
            }
        }
        if duration >= maxClauseDurationMs {
            return true
        }
        let charCap = compact ? 65 : 140
        if pendingText.count >= charCap {
            return true
        }
        if let first = pendingFirstAt, now.timeIntervalSince(first) >= holdMaxWait {
            return true
        }
        return false
    }

    private mutating func commitPending() -> CloudASRAction {
        let text = pendingText
        let key = pendingSentenceKey
        let begin = pendingBeginMs ?? lastCommittedEndMs
        let end = max(pendingEndMs ?? begin, begin)
        pendingText = ""
        pendingSentenceKey = nil
        pendingBeginMs = nil
        pendingEndMs = nil
        pendingFirstAt = nil
        pendingLastAt = nil
        lastCommittedEndMs = max(lastCommittedEndMs, end)
        lastCommittedText = text
        return .commit(text: text, beginMs: begin, endMs: end, sentenceKey: key)
    }

    private func deduplicatedText(_ text: String, words: [CloudASRWord], globalBegin: Int64?, globalEnd: Int64) -> String {
        guard lastCommittedEndMs > 0 else { return text }

        // Entirely before or within already-committed audio timeline (e.g., reconnect replay).
        if globalEnd <= lastCommittedEndMs + 80 {
            let prevNorm = CaptionText.comparisonText(lastCommittedText)
            let currNorm = CaptionText.comparisonText(text)
            if !currNorm.isEmpty && (prevNorm == currNorm || prevNorm.hasSuffix(currNorm) || prevNorm.contains(currNorm)) {
                return ""
            }
            if let gb = globalBegin, gb < lastCommittedEndMs {
                return ""
            }
        }

        // Partially overlaps the previously committed audio timeline: trim by word timestamps first.
        if let gb = globalBegin, gb < lastCommittedEndMs, globalEnd > lastCommittedEndMs {
            let timedWords = words.filter { $0.endTimeMs != nil || $0.beginTimeMs != nil }
            if !timedWords.isEmpty {
                let kept = words.filter { word in
                    let wEnd = word.endTimeMs ?? word.beginTimeMs ?? 0
                    return taskOriginMs + Int64(wEnd) > lastCommittedEndMs
                }
                let joined = kept.map { $0.text + $0.punctuation }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty {
                    return joined
                }
                return ""
            }
            let trimmed = CaptionText.removingOverlap(previous: lastCommittedText, current: text)
            return trimmed
        }

        return text
    }

    private func joinClauses(_ left: String, _ right: String) -> String {
        let a = left.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = right.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if language.hasPrefix("zh") || language.hasPrefix("ja") {
            return a + b
        }
        return a + " " + b
    }
}

actor CloudASRClient {
    private static let replayBufferLimitBytes = 16_000 * 2 * 12 / 10 // 1.2s replay window for reconnect
    private static let maxPendingSendBytes = 16_000 * 2 * 8          // 8s max queued PCM during reconnect

    private let region: AliyunRegion
    private let mode: MeetingMode
    private let workspaceID: String
    private let apiKey: String
    private let language: String
    private let dialer: any WebSocketDialing
    private let finishTimeoutSeconds: Double
    private let onAction: @Sendable (CloudASRAction) -> Void
    private let onError: @Sendable (String, Bool) -> Void

    private var connection: (any WebSocketConnection)?
    private var currentTaskID = ""
    private var taskStarted = false
    private var stopped = false
    private var finishing = false
    private var assembler: CloudASRUtteranceAssembler
    private var totalAudioBytesSent: Int64 = 0
    private var replayBuffer = Data()
    private var pendingSendChunks: [Data] = []
    private var pendingSendBytes = 0
    private var receiveTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var finishContinuation: CheckedContinuation<Void, Never>?
    private var taskEnded = false
    private var reconnectAttempt = 0

    init(region: AliyunRegion, workspaceID: String, apiKey: String, language: String, mode: MeetingMode,
         dialer: any WebSocketDialing = URLSessionWebSocketDialer(),
         finishTimeoutSeconds: Double = 3.5,
         onAction: @escaping @Sendable (CloudASRAction) -> Void,
         onError: @escaping @Sendable (String, Bool) -> Void) {
        self.region = region
        self.mode = mode
        self.workspaceID = workspaceID
        self.apiKey = apiKey
        self.language = language
        self.dialer = dialer
        self.finishTimeoutSeconds = finishTimeoutSeconds
        self.assembler = CloudASRUtteranceAssembler(language: language)
        self.onAction = onAction
        self.onError = onError
    }

    func start() async throws {
        stopped = false
        finishing = false
        startTicker()
        try await openTask(isReconnect: false)
    }

    func sendPCM16k(_ pcm: Data) async {
        guard !stopped, !finishing, !pcm.isEmpty else { return }
        if taskStarted, let connection {
            do {
                try await connection.send(.data(pcm))
                totalAudioBytesSent += Int64(pcm.count)
                appendToReplayBuffer(pcm)
                return
            } catch {
                // Fall through to bounded pending queue; receive loop will reconnect
            }
        }
        // Keep unsent chunks strictly in pendingSendChunks (never duplicated into replayBuffer).
        pendingSendChunks.append(pcm)
        pendingSendBytes += pcm.count
        while pendingSendBytes > Self.maxPendingSendBytes, !pendingSendChunks.isEmpty {
            pendingSendBytes -= pendingSendChunks.removeFirst().count
        }
    }

    func finish() async {
        guard !stopped else { return }
        finishing = true
        tickTask?.cancel()
        tickTask = nil

        if taskStarted, let conn = connection, !currentTaskID.isEmpty {
            await flushPendingSendChunks(on: conn)
            if let payload = try? CloudASRProtocol.encodeJSON(CloudASRProtocol.finishTaskPayload(taskID: currentTaskID)) {
                try? await conn.send(.text(payload))
                await waitForTaskFinished(timeoutSeconds: finishTimeoutSeconds)
            }
        }

        stopped = true
        taskStarted = false
        connection?.close(code: .normalClosure)
        connection = nil
        receiveTask?.cancel()
        receiveTask = nil
        pendingSendChunks.removeAll()
        pendingSendBytes = 0
        replayBuffer.removeAll()

        for action in assembler.flush() {
            onAction(action)
        }
    }

    private func startTicker() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, let self else { return }
                await self.performTick()
            }
        }
    }

    private func performTick() {
        guard !stopped else { return }
        for action in assembler.tick(now: Date()) {
            onAction(action)
        }
    }

    private func openTask(isReconnect: Bool) async throws {
        let request = try CloudASRProtocol.makeRequest(region: region, workspaceID: workspaceID, apiKey: apiKey)
        let conn = try await dialer.connect(request: request)
        connection = conn
        taskStarted = false
        let taskID = UUID().uuidString.lowercased()
        currentTaskID = taskID
        taskEnded = false

        let replayBytes = isReconnect ? Int64(replayBuffer.count) : 0
        let sentMs = totalAudioBytesSent * 1000 / Int64(CloudASRProtocol.sampleRate * 2)
        let replayMs = replayBytes * 1000 / Int64(CloudASRProtocol.sampleRate * 2)
        assembler.beginTask(originMs: max(0, sentMs - replayMs))

        let runTask = try CloudASRProtocol.encodeJSON(CloudASRProtocol.runTaskPayload(taskID: taskID, language: language, mode: mode))
        try await conn.send(.text(runTask))

        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            await self?.receiveLoop(connection: conn, replayOnStart: isReconnect)
        }
    }

    private func receiveLoop(connection conn: any WebSocketConnection, replayOnStart: Bool) async {
        while !Task.isCancelled && !stopped {
            do {
                let frame = try await conn.receive()
                guard case .text(let raw) = frame else { continue }
                let event = CloudASRProtocol.parseServerEvent(raw)
                switch event {
                case .taskStarted:
                    taskStarted = true
                    reconnectAttempt = 0
                    if replayOnStart && !replayBuffer.isEmpty {
                        try? await conn.send(.data(replayBuffer))
                    }
                    await flushPendingSendChunks(on: conn)
                case .resultGenerated(let sentence):
                    let clockMs = totalAudioBytesSent * 1000 / Int64(CloudASRProtocol.sampleRate * 2)
                    for action in assembler.handle(sentence, streamClockMs: clockMs, now: Date()) {
                        onAction(action)
                    }
                case .taskFinished:
                    completeTask()
                    return
                case .taskFailed(let code, let message):
                    let fatal = Self.isFatalError(code: code)
                    let safeMessage = message.replacingOccurrences(of: #"sk-[A-Za-z0-9_-]{8,}"#, with: "sk-***", options: .regularExpression)
                    onError("阿里云识别失败（\(code)）：\(safeMessage)", !fatal)
                    completeTask()
                    if fatal {
                        stopped = true
                        conn.close(code: .normalClosure)
                        return
                    }
                    if !finishing {
                        await scheduleReconnect(afterClosing: conn)
                    }
                    return
                case .ignored:
                    break
                }
            } catch is CancellationError {
                completeTask()
                return
            } catch {
                completeTask()
                guard !stopped, !finishing else { return }
                await scheduleReconnect(afterClosing: conn)
                return
            }
        }
    }

    private func scheduleReconnect(afterClosing conn: any WebSocketConnection) async {
        taskStarted = false
        conn.close(code: .goingAway)
        connection = nil
        reconnectAttempt += 1
        let delay = min(15, 1 + reconnectAttempt * 2)
        onError("阿里云识别连接中断，\(delay) 秒后自动重连（第 \(reconnectAttempt) 次）…", true)
        try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
        guard !stopped, !finishing, !Task.isCancelled else { return }
        do {
            try await openTask(isReconnect: true)
        } catch {
            let safe = error.localizedDescription.replacingOccurrences(of: #"sk-[A-Za-z0-9_-]{8,}"#, with: "sk-***", options: .regularExpression)
            onError("阿里云识别重连失败：\(safe)", true)
        }
    }

    private func flushPendingSendChunks(on conn: any WebSocketConnection) async {
        guard !pendingSendChunks.isEmpty else { return }
        let chunks = pendingSendChunks
        pendingSendChunks.removeAll(keepingCapacity: true)
        pendingSendBytes = 0
        for chunk in chunks {
            guard !stopped, taskStarted else { break }
            do {
                try await conn.send(.data(chunk))
                totalAudioBytesSent += Int64(chunk.count)
                appendToReplayBuffer(chunk)
            } catch {
                break
            }
        }
    }

    private func appendToReplayBuffer(_ pcm: Data) {
        replayBuffer.append(pcm)
        if replayBuffer.count > Self.replayBufferLimitBytes {
            replayBuffer.removeFirst(replayBuffer.count - Self.replayBufferLimitBytes)
        }
    }

    private func waitForTaskFinished(timeoutSeconds: Double) async {
        guard !taskEnded else { return }
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            if !Task.isCancelled { await self?.completeTask() }
        }
        await withCheckedContinuation { finishContinuation = $0 }
        timeout.cancel()
    }

    private func completeTask() {
        taskEnded = true
        finishContinuation?.resume()
        finishContinuation = nil
    }

    private static func isFatalError(code: String) -> Bool {
        let lower = code.lowercased()
        return lower.contains("invalid_api_key") || lower.contains("authentication")
            || lower.contains("unauthorized") || lower.contains("forbidden")
            || lower.contains("access_denied")
    }
}
