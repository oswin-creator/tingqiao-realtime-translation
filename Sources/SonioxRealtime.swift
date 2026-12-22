import Foundation

protocol LiveTranslationStreaming: AnyObject, Sendable {
    func start() async throws
    func sendPCM16k(_ pcm: Data) async
    func stop() async
}

extension LiveTranslateClient: LiveTranslationStreaming {}

struct SonioxRealtimeConfig: Sendable {
    var targetLanguage: MeetingLanguage
    var terms: [String] = []
}

enum SonioxRealtimeProtocol {
    static let endpoint = URL(string: "wss://stt-rt.soniox.com/transcribe-websocket")!
    static let sampleRate = 16_000

    static func makeRequest(apiKey: String, url: URL = endpoint) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw BridgeError("请先在「翻译设置」填写并保存 Soniox API Key。", retryable: false)
        }
        guard url.scheme == "wss", url.host == endpoint.host, url.path == endpoint.path,
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else {
            throw BridgeError("Soniox 续连地址无效。", retryable: false)
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func configuration(_ config: SonioxRealtimeConfig) throws -> String {
        var payload: [String: Any] = [
            "model": "stt-rt-v6",
            "audio_format": "pcm_s16le",
            "sample_rate": sampleRate,
            "num_channels": 1,
            "enable_endpoint_detection": true,
            "enable_reconnect": true,
            "translation": ["type": "one_way", "target_language": config.targetLanguage.speechCode]
        ]
        var terms: [String] = []
        var seen = Set<String>()
        for candidate in config.terms {
            let term = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, seen.insert(term.lowercased()).inserted else { continue }
            let next = terms + [term]
            guard try JSONSerialization.data(withJSONObject: ["terms": next]).count <= 4096 else { continue }
            terms = next
            if terms.count == 100 { break }
        }
        if !terms.isEmpty { payload["context"] = ["terms": terms] }
        return try LiveTranslateProtocol.encodeJSON(payload)
    }
}

struct SonioxToken: Decodable, Sendable {
    var text: String
    var isFinal: Bool
    var translationStatus: String? = nil

    var isTranslation: Bool { translationStatus == "translation" }
    var needsTranslation: Bool { translationStatus == "original" }
    var isBoundary: Bool { text == "<end>" || text == "<fin>" }

    enum CodingKeys: String, CodingKey {
        case text, isFinal = "is_final", translationStatus = "translation_status"
    }
}

private struct SonioxResponse: Decodable {
    var type: String?
    var id: Int?
    var seq: Int?
    var tokens: [SonioxToken]?
    var finished: Bool?
    var reconnectToken: String?
    var reconnectURL: URL?
    var lastRequest: Int?
    var errorCode: Int?
    var errorType: String?

    enum CodingKeys: String, CodingKey {
        case type, id, seq, tokens, finished
        case reconnectToken = "reconnect_token", reconnectURL = "reconnect_url", lastRequest = "last_request"
        case errorCode = "error_code", errorType = "error_type"
    }
}

struct SonioxTurnAssembler: Sendable {
    private struct Turn: Sendable {
        var id = UUID()
        var date: Date
        var original = ""
        var translated = ""
        var needsTranslation = false
        var sourceEnded = false
        var ambiguous = false
    }

    let targetLanguage: MeetingLanguage
    var softSplitMinChars: Int = 30
    private(set) var translationProgressCount: Int = 0
    private var turn: Turn?
    private var followingSameLanguage: Turn?
    private var previousTranslatedTurn: Turn?
    private var draft: LiveTranslateAction?
    private var originalTail = ""
    private var translationTail = ""

    var pendingUntranslatedOriginalCount: Int {
        guard let turn, turn.needsTranslation,
              turn.translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              translationTail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }
        return turn.original.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    var canSettleAmbiguity: Bool {
        guard let turn else { return false }
        return turn.ambiguous && canCommit(turn) && originalTail.isEmpty && followingSameLanguage == nil
    }

    mutating func consume(_ tokens: [SonioxToken], finished: Bool = false, now: Date = Date()) -> [LiveTranslateAction] {
        var actions: [LiveTranslateAction] = []
        originalTail = ""
        translationTail = ""
        var translationEnded = false
        var updatedPrevious: Turn?

        for token in tokens {
            if token.isBoundary {
                guard token.isFinal else { continue }
                if token.isTranslation {
                    translationEnded = true
                    translationTail = ""
                    if turn?.sourceEnded == true {
                        if let turn, canCommit(turn), let commit = commitTurn() {
                            actions.append(commit)
                        }
                        continue
                    }
                }
                originalTail = ""
                if let followingSameLanguage {
                    actions.append(action(for: followingSameLanguage, isDraft: false))
                    self.followingSameLanguage = nil
                } else {
                    turn?.sourceEnded = true
                    if turn?.needsTranslation == false, let commit = commitTurn() {
                        actions.append(commit)
                    }
                }
            } else if token.isTranslation {
                if !token.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    translationProgressCount += 1
                }
                if token.isFinal {
                    translationTail = ""
                    if turn?.original.isEmpty != false, var previous = previousTranslatedTurn, originalTail.isEmpty {
                        previous.translated += token.text
                        previousTranslatedTurn = previous
                        updatedPrevious = previous
                    } else {
                        if turn == nil { turn = Turn(date: now) }
                        turn?.translated += token.text
                    }
                } else {
                    translationTail += token.text
                }
            } else if token.isFinal {
                originalTail = ""
                if let turn, !turn.ambiguous, canCommit(turn), let commit = commitTurn() {
                    actions.append(commit)
                }
                if turn?.sourceEnded == true, !token.needsTranslation {
                    var following = followingSameLanguage ?? Turn(date: now)
                    following.original += token.text
                    followingSameLanguage = following
                    continue
                }
                var active = turn ?? Turn(date: now)
                if active.sourceEnded {
                    active.original = active.original.trimmingCharacters(in: .whitespacesAndNewlines) + " "
                    if let followingSameLanguage {
                        active.original += followingSameLanguage.original
                        self.followingSameLanguage = nil
                    }
                    active.ambiguous = true
                }
                active.sourceEnded = false
                active.original += token.text
                active.needsTranslation = active.needsTranslation || token.needsTranslation
                turn = active
                previousTranslatedTurn = nil
                translationEnded = false
            } else {
                originalTail += token.text
            }
        }
        if let updatedPrevious { actions.insert(action(for: updatedPrevious, isDraft: false), at: 0) }

        if finished {
            actions += flush()
            return actions
        }
        if let turn, canCommit(turn), !turn.ambiguous || translationEnded {
            if let commit = commitTurn() { actions.append(commit) }
        }
        if let split = softSplit() { actions.append(split) }
        if turn == nil && !originalTail.isEmpty { turn = Turn(date: now) }
        if var preview = turn {
            if let followingSameLanguage {
                preview.original += " " + followingSameLanguage.original
            } else if preview.sourceEnded && !originalTail.isEmpty {
                preview.original += " "
            }
            preview.original += originalTail
            preview.translated += translationTail
            let next = action(for: preview, isDraft: true)
            if !preview.original.isEmpty, next != draft {
                draft = next
                actions.append(next)
            } else if preview.original.isEmpty, let clear = clearDraft() {
                actions.append(clear)
            }
        }
        return actions
    }

    mutating func settleAmbiguity() -> LiveTranslateAction? {
        guard canSettleAmbiguity else { return nil }
        return commitTurn()
    }

    mutating func flush() -> [LiveTranslateAction] {
        defer { originalTail = ""; translationTail = ""; previousTranslatedTurn = nil }
        let following = followingSameLanguage
        followingSameLanguage = nil
        var actions = (commitTurn() ?? clearDraft()).map { [$0] } ?? []
        if let following { actions.append(action(for: following, isDraft: false)) }
        return actions
    }

    mutating func flushSplittingUntranslated(maxChars: Int = 120) -> [LiveTranslateAction] {
        guard let active = turn, active.needsTranslation,
              active.translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return flush()
        }
        let cleaned = active.original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > maxChars else { return flush() }
        let pieces = splitUntranslatedText(cleaned, maxChars: maxChars)
        guard pieces.count > 1 else { return flush() }
        let following = followingSameLanguage
        self.turn = nil
        self.followingSameLanguage = nil
        self.draft = nil
        self.originalTail = ""
        self.translationTail = ""
        self.previousTranslatedTurn = nil
        var actions: [LiveTranslateAction] = []
        for (index, piece) in pieces.enumerated() {
            let chunkID = index == 0 ? active.id : UUID()
            actions.append(.commit(id: chunkID, date: active.date, original: piece, translated: ""))
        }
        if let following { actions.append(action(for: following, isDraft: false)) }
        return actions
    }

    private func splitUntranslatedText(_ text: String, maxChars: Int) -> [String] {
        let ends = sentenceEnds(text)
        guard !ends.isEmpty else { return [text] }
        var chunks: [String] = []
        var start = text.startIndex
        var lastBoundary: String.Index?
        for end in ends {
            let currentLen = text.distance(from: start, to: end)
            if currentLen >= maxChars, let boundary = lastBoundary, boundary > start {
                let segment = String(text[start..<boundary]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !segment.isEmpty { chunks.append(segment) }
                start = boundary
            }
            if text.distance(from: start, to: end) >= maxChars {
                let segment = String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !segment.isEmpty { chunks.append(segment) }
                start = end
                lastBoundary = nil
            } else {
                lastBoundary = end
            }
        }
        if start < text.endIndex {
            let tail = String(text[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { chunks.append(tail) }
        }
        return chunks.isEmpty ? [text] : chunks
    }

    private mutating func clearDraft() -> LiveTranslateAction? {
        guard case .draft(let id, let date, _, _) = draft else { return nil }
        draft = nil
        return .draft(id: id, date: date, original: "", translated: "")
    }

    private func canCommit(_ turn: Turn) -> Bool {
        turn.sourceEnded && !turn.original.isEmpty && !turn.translated.isEmpty && translationTail.isEmpty
    }

    private func sentenceEnds(_ text: String) -> [String.Index] {
        var ends: [String.Index] = []
        for index in text.indices {
            let next = text.index(after: index)
            let character = text[index]
            if "。！？!?".contains(character) ||
                (character == "." && (next == text.endIndex || text[next].isWhitespace)) {
                ends.append(next)
            }
        }
        return ends
    }

    private mutating func softSplit() -> LiveTranslateAction? {
        guard let current = turn, !current.ambiguous, !current.sourceEnded,
              followingSameLanguage == nil else { return nil }
        let originalEnds = sentenceEnds(current.original)
        let translatedEnds = sentenceEnds(current.translated)
        let measured = current.needsTranslation ? current.translated : current.original
        let ends = current.needsTranslation ? translatedEnds : originalEnds
        guard measured.count > softSplitMinChars,
              let ordinal = ends.indices.last(where: { measured[..<ends[$0]].count > softSplitMinChars }),
              ordinal < originalEnds.count,
              (!current.needsTranslation || originalEnds.count == translatedEnds.count) else { return nil }
        let sourceEnd = originalEnds[ordinal]
        let translationEnd = current.needsTranslation ? translatedEnds[ordinal] : current.translated.startIndex
        var completed = current
        completed.original = String(current.original[..<sourceEnd])
        completed.translated = String(current.translated[..<translationEnd])
        var remainder = Turn(date: current.date)
        remainder.original = String(current.original[sourceEnd...])
        remainder.translated = String(current.translated[translationEnd...])
        remainder.needsTranslation = current.needsTranslation
        turn = remainder
        draft = nil
        previousTranslatedTurn = nil
        return action(for: completed, isDraft: false)
    }

    private mutating func commitTurn() -> LiveTranslateAction? {
        guard let turn else { return nil }
        self.turn = followingSameLanguage
        followingSameLanguage = nil
        guard !turn.original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        draft = nil
        previousTranslatedTurn = turn.needsTranslation ? turn : nil
        return action(for: turn, isDraft: false)
    }

    private func converted(_ text: String) -> String {
        guard targetLanguage == .traditionalChinese else { return text }
        return text.applyingTransform(StringTransform("Simplified-Traditional"), reverse: false) ?? text
    }

    private func action(for turn: Turn, isDraft: Bool) -> LiveTranslateAction {
        var original = turn.original.trimmingCharacters(in: .whitespacesAndNewlines)
        let translated = turn.translated.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isDraft && !turn.needsTranslation && translated.isEmpty { original = converted(original) }
        return isDraft
            ? .draft(id: turn.id, date: turn.date, original: original, translated: converted(translated))
            : .commit(id: turn.id, date: turn.date, original: original, translated: converted(translated))
    }
}

actor SonioxRealtimeClient: LiveTranslationStreaming {
    static let maxBufferedAudioBytes = SonioxRealtimeProtocol.sampleRate * 2 * 15
    private static let chunkBytes = 3200

    private struct ResumeInfo {
        var url: URL
        var token: String
    }

    private struct SentRequest {
        var number: Int
        var frame: WebSocketFrame
        var audioBytes: Int {
            if case .data(let pcm) = frame { return pcm.count }
            return 0
        }
    }

    private struct Ping {
        var id: Int
        var sentThrough: Int
    }

    private let config: SonioxRealtimeConfig
    private let apiKey: String
    private let dialer: any WebSocketDialing
    private let heartbeatInterval: Double
    private let finishTimeout: Double
    private let catchUpDelay: Double
    private let reconnectDelayScale: Double
    private let translationNudgeSeconds: Double
    private let translationReconnectSeconds: Double
    private let translationCheckInterval: Double
    private let onAction: @Sendable (LiveTranslateAction) -> Void
    private let onError: @Sendable (String, Bool) -> Void
    private var assembler: SonioxTurnAssembler
    private var connection: (any WebSocketConnection)?
    private var connectionID: UInt64 = 0
    private var ready = false
    private var stopped = true
    private var finishing = false
    private var finishRequest: Int?
    private var finishSendStarted = false
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []
    private var receiveTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var finishTimer: Task<Void, Never>?
    private var ambiguityTimer: Task<Void, Never>?
    private var translationWatchdogTask: Task<Void, Never>?
    private var untranslatedSince: Date?
    private var nudgeSentAt: Date?
    private var lastTranslationProgressCount = 0
    private var pendingPCM = Data()
    private var sent: [SentRequest] = []
    private var sentAudioBytes = 0
    private var lastRequest = 0
    private var sentThrough = 0
    private var lastSequence = 0
    private var resumeInfo: ResumeInfo?
    private var reconnectAttempt = 0
    private var pingID = 0
    private var pendingPing: Ping?
    private var missedPongs = 0

    init(config: SonioxRealtimeConfig, apiKey: String, dialer: any WebSocketDialing = URLSessionWebSocketDialer(),
         heartbeatInterval: Double = 5, finishTimeout: Double = 3.5, catchUpDelay: Double = 0.045,
         reconnectDelayScale: Double = 1,
         translationNudgeSeconds: Double = 8, translationReconnectSeconds: Double = 6,
         translationCheckInterval: Double = 1,
         onAction: @escaping @Sendable (LiveTranslateAction) -> Void,
         onError: @escaping @Sendable (String, Bool) -> Void) {
        self.config = config
        self.apiKey = apiKey
        self.dialer = dialer
        self.heartbeatInterval = heartbeatInterval
        self.finishTimeout = finishTimeout
        self.catchUpDelay = catchUpDelay
        self.reconnectDelayScale = reconnectDelayScale
        self.translationNudgeSeconds = translationNudgeSeconds
        self.translationReconnectSeconds = translationReconnectSeconds
        self.translationCheckInterval = translationCheckInterval
        self.onAction = onAction
        self.onError = onError
        assembler = SonioxTurnAssembler(targetLanguage: config.targetLanguage)
    }

    func start() async throws {
        guard stopped else { return }
        _ = try SonioxRealtimeProtocol.makeRequest(apiKey: apiKey)
        stopped = false
        let id = connectionID
        do { try await openConnection(id: id) }
        catch { scheduleReconnect(id: id) }
    }

    func sendPCM16k(_ pcm: Data) {
        guard !stopped, !finishing, !pcm.isEmpty else { return }
        pendingPCM.append(pcm)
        trimBuffer()
        startFlush()
    }

    func stop() async {
        guard !stopped else { return }
        if !finishing {
            finishing = true
            let replayBytes = !ready || sentThrough < lastRequest ? sentAudioBytes : 0
            let queuedBytes = pendingPCM.count + replayBytes
            let drainTime = (Double(queuedBytes) / Double(Self.chunkBytes)).rounded(.up) * catchUpDelay
            armFinishTimeout(after: drainTime + finishTimeout)
            startFlush()
        }
        await withCheckedContinuation { finishWaiters.append($0) }
    }

    private func armFinishTimeout(after seconds: Double) {
        finishTimer?.cancel()
        finishTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await self?.complete()
        }
    }

    private func openConnection(id: UInt64) async throws {
        let resume = resumeInfo
        let request = try SonioxRealtimeProtocol.makeRequest(apiKey: apiKey, url: resume?.url ?? SonioxRealtimeProtocol.endpoint)
        let firstMessage: String
        if let resume {
            firstMessage = try LiveTranslateProtocol.encodeJSON([
                "type": "reconnect", "reconnect_token": resume.token, "last_seq": lastSequence
            ])
        } else {
            firstMessage = try SonioxRealtimeProtocol.configuration(config)
        }
        let conn = try await dialer.connect(request: request)
        guard id == connectionID, !stopped else { conn.close(code: .goingAway); return }
        connection = conn
        startHeartbeat(on: conn, id: id)
        try await conn.send(.text(firstMessage))
        guard id == connectionID, !stopped else { return }
        ready = resume == nil
        receiveTask = Task { [weak self] in await self?.receiveLoop(on: conn, id: id) }
        startFlush()
    }

    private func nextRequest() -> SentRequest? {
        if sentThrough < lastRequest {
            return sent.first { $0.number == sentThrough + 1 }
        }
        let frame: WebSocketFrame
        if !pendingPCM.isEmpty {
            let count = min(Self.chunkBytes, pendingPCM.count)
            frame = .data(Data(pendingPCM.prefix(count)))
            pendingPCM.removeFirst(count)
        } else if finishing && finishRequest == nil {
            frame = .text("")
            finishRequest = lastRequest + 1
        } else { return nil }
        lastRequest += 1
        let request = SentRequest(number: lastRequest, frame: frame)
        sent.append(request)
        sentAudioBytes += request.audioBytes
        return request
    }

    private func startFlush() {
        guard !stopped, ready, flushTask == nil, let conn = connection else { return }
        guard sentThrough < lastRequest || !pendingPCM.isEmpty || (finishing && finishRequest == nil) else { return }
        let id = connectionID
        flushTask = Task { [weak self] in await self?.flush(on: conn, id: id) }
    }

    private func flush(on conn: any WebSocketConnection, id: UInt64) async {
        while id == connectionID && !Task.isCancelled, let request = nextRequest() {
            if request.number == finishRequest && !finishSendStarted {
                finishSendStarted = true
                armFinishTimeout(after: finishTimeout)
            }
            do { try await conn.send(request.frame) }
            catch { scheduleReconnect(id: id); return }
            guard id == connectionID else { return }
            sentThrough = request.number
            if !pendingPCM.isEmpty || sentThrough < lastRequest {
                try? await Task.sleep(for: .seconds(catchUpDelay))
            }
        }
        guard id == connectionID else { return }
        flushTask = nil
        // The 15-second buffer may have dropped requests before they could be replayed.
        if sentThrough < lastRequest { scheduleReconnect(id: id, newStream: true) }
    }

    private func trimBuffer() {
        while sentAudioBytes + pendingPCM.count > Self.maxBufferedAudioBytes,
              let oldest = sent.first, oldest.audioBytes > 0 {
            sentAudioBytes -= sent.removeFirst().audioBytes
        }
        if pendingPCM.count > Self.maxBufferedAudioBytes {
            pendingPCM.removeFirst(pendingPCM.count - Self.maxBufferedAudioBytes)
        }
    }

    private func acknowledge(through number: Int) {
        while let first = sent.first, first.number <= number {
            sentAudioBytes -= sent.removeFirst().audioBytes
        }
    }

    private func startHeartbeat(on conn: any WebSocketConnection, id: UInt64) {
        let interval = heartbeatInterval
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { return }
                await self?.heartbeat(on: conn, id: id)
            }
        }
    }

    private func heartbeat(on conn: any WebSocketConnection, id: UInt64) {
        guard id == connectionID else { return }
        guard ready else { scheduleReconnect(id: id); return }
        if pendingPing != nil { missedPongs += 1 }
        if missedPongs >= 2 { scheduleReconnect(id: id); return }
        pingID += 1
        let ping = Ping(id: pingID, sentThrough: sentThrough)
        pendingPing = ping
        Task { [weak self] in
            do { try await conn.send(.text("{\"type\":\"ping\",\"id\":\(ping.id)}")) }
            catch { await self?.scheduleReconnect(id: id) }
        }
    }

    private func receiveLoop(on conn: any WebSocketConnection, id: UInt64) async {
        while id == connectionID && !Task.isCancelled {
            do {
                let frame = try await conn.receive()
                guard id == connectionID && !Task.isCancelled else { return }
                let data: Data
                switch frame {
                case .text(let text): data = Data(text.utf8)
                case .data(let bytes): data = bytes
                }
                guard let response = try? JSONDecoder().decode(SonioxResponse.self, from: data) else { continue }
                handle(response, id: id)
            } catch {
                scheduleReconnect(id: id)
                return
            }
        }
    }

    private func handle(_ response: SonioxResponse, id: UInt64) {
        if let code = response.errorCode {
            switch response.errorType {
            case "reconnect_failed":
                scheduleReconnect(id: id, newStream: true)
            case "connection_replaced":
                onError("Soniox 连接已被替换。", false)
                complete(code: .goingAway)
            default:
                let retryable = code == 408 || code == 429 || code >= 500
                onError("Soniox 实时翻译错误（\(code)）。", retryable)
                if retryable { scheduleReconnect(id: id, newStream: ready) }
                else { complete() }
            }
            return
        }
        switch response.type {
        case "reconnect":
            if let token = response.reconnectToken, let url = response.reconnectURL,
               (try? SonioxRealtimeProtocol.makeRequest(apiKey: apiKey, url: url)) != nil {
                resumeInfo = ResumeInfo(url: url, token: token)
            }
            recovered()
        case "reconnected":
            guard let token = response.reconnectToken, let acknowledged = response.lastRequest,
                  acknowledged >= 0 && acknowledged <= lastRequest else {
                scheduleReconnect(id: id, newStream: true)
                return
            }
            resumeInfo?.token = token
            acknowledge(through: acknowledged)
            sentThrough = acknowledged
            guard sentThrough == lastRequest || sent.first?.number == sentThrough + 1 else {
                scheduleReconnect(id: id, newStream: true)
                return
            }
            ready = true
            recovered()
            startFlush()
        case "pong":
            guard let ping = pendingPing, response.id == ping.id else { return }
            acknowledge(through: ping.sentThrough)
            pendingPing = nil
            missedPongs = 0
            recovered()
        default:
            guard ready else { return }
            if let seq = response.seq {
                guard seq > lastSequence else { return }
                lastSequence = seq
            }
            if let tokens = response.tokens, response.finished != true {
                let actions = assembler.consume(tokens)
                actions.forEach(onAction)
                scheduleAmbiguousCommit(changed: !actions.isEmpty, id: id)
                updateTranslationWatchdog(id: id)
                recovered()
            }
            if response.finished == true {
                assembler.consume(response.tokens ?? [], finished: true).forEach(onAction)
                if !finishing { onError("Soniox 实时翻译已结束。", false) }
                complete()
            }
        }
    }

    private func scheduleAmbiguousCommit(changed: Bool, id: UInt64) {
        if changed || !assembler.canSettleAmbiguity {
            ambiguityTimer?.cancel()
            ambiguityTimer = nil
        }
        guard assembler.canSettleAmbiguity, ambiguityTimer == nil else { return }
        ambiguityTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self?.settleAmbiguity(id: id)
        }
    }

    private func settleAmbiguity(id: UInt64) {
        guard id == connectionID else { return }
        ambiguityTimer = nil
        if let action = assembler.settleAmbiguity() { onAction(action) }
    }

    private func recovered() {
        guard reconnectAttempt > 0 else { return }
        reconnectAttempt = 0
        onAction(.status("Soniox 连接已恢复。"))
    }

    private func updateTranslationWatchdog(id: UInt64) {
        guard id == connectionID, !stopped, !finishing else { return }
        if assembler.translationProgressCount != lastTranslationProgressCount || assembler.pendingUntranslatedOriginalCount < 12 {
            lastTranslationProgressCount = assembler.translationProgressCount
            untranslatedSince = nil
            nudgeSentAt = nil
            translationWatchdogTask?.cancel()
            translationWatchdogTask = nil
            return
        }
        if untranslatedSince == nil {
            untranslatedSince = Date()
        }
        guard translationWatchdogTask == nil else { return }
        let checkInterval = max(0.05, translationCheckInterval)
        translationWatchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(checkInterval))
                guard !Task.isCancelled else { return }
                await self?.checkTranslationStall(id: id)
            }
        }
    }

    private func checkTranslationStall(id: UInt64) async {
        guard id == connectionID, !stopped, !finishing, ready else {
            translationWatchdogTask?.cancel(); translationWatchdogTask = nil
            return
        }
        guard assembler.pendingUntranslatedOriginalCount >= 12, let since = untranslatedSince else {
            untranslatedSince = nil; nudgeSentAt = nil
            translationWatchdogTask?.cancel(); translationWatchdogTask = nil
            return
        }
        let now = Date()
        if let nudged = nudgeSentAt {
            if now.timeIntervalSince(nudged) >= translationReconnectSeconds {
                onAction(.status("Soniox 译文暂时停滞，正在重建连接并补翻刚才内容…"))
                scheduleReconnect(id: id, newStream: true, splitUntranslated: true)
            }
        } else if now.timeIntervalSince(since) >= translationNudgeSeconds {
            nudgeSentAt = now
            guard let conn = connection else {
                scheduleReconnect(id: id, newStream: true, splitUntranslated: true)
                return
            }
            do {
                try await conn.send(.text("{\"type\":\"finalize\"}"))
            } catch {
                scheduleReconnect(id: id, newStream: true, splitUntranslated: true)
            }
        }
    }

    private func scheduleReconnect(id: UInt64, newStream: Bool = false, splitUntranslated: Bool = false) {
        guard id == connectionID, !stopped else { return }
        disconnect(code: .goingAway)
        if newStream || resumeInfo == nil {
            let flushed = splitUntranslated ? assembler.flushSplittingUntranslated() : assembler.flush()
            flushed.forEach(onAction)
            let offlinePCM = pendingPCM
            pendingPCM = Data()
            for request in sent {
                if case .data(let pcm) = request.frame { pendingPCM.append(pcm) }
            }
            pendingPCM.append(offlinePCM)
            resetStream()
        }
        reconnectAttempt += 1
        let delay = LiveTranslateClient.reconnectDelay(attempt: reconnectAttempt)
        onError("Soniox 连接中断，\(delay) 秒后重连…", true)
        let nextID = connectionID
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(delay) * (self?.reconnectDelayScale ?? 1)))
            guard !Task.isCancelled else { return }
            await self?.reconnect(id: nextID)
        }
    }

    private func reconnect(id: UInt64) async {
        guard id == connectionID, !stopped else { return }
        reconnectTask = nil
        do { try await openConnection(id: id) }
        catch { scheduleReconnect(id: id) }
    }

    private func disconnect(code: URLSessionWebSocketTask.CloseCode) {
        connectionID &+= 1
        ready = false
        pendingPing = nil
        missedPongs = 0
        receiveTask?.cancel(); receiveTask = nil
        flushTask?.cancel(); flushTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        ambiguityTimer?.cancel(); ambiguityTimer = nil
        translationWatchdogTask?.cancel(); translationWatchdogTask = nil
        untranslatedSince = nil
        nudgeSentAt = nil
        reconnectTask?.cancel(); reconnectTask = nil
        connection?.close(code: code); connection = nil
    }

    private func resetStream() {
        resumeInfo = nil
        lastRequest = 0
        sentThrough = 0
        lastSequence = 0
        sent.removeAll()
        sentAudioBytes = 0
        finishRequest = nil
    }

    private func complete(code: URLSessionWebSocketTask.CloseCode = .normalClosure) {
        guard !stopped else { return }
        stopped = true
        finishing = false
        finishSendStarted = false
        disconnect(code: code)
        finishTimer?.cancel(); finishTimer = nil
        assembler.flush().forEach(onAction)
        pendingPCM.removeAll()
        resetStream()
        reconnectAttempt = 0
        finishWaiters.forEach { $0.resume() }
        finishWaiters.removeAll()
    }
}
