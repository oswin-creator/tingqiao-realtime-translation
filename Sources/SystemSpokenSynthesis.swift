import Foundation
import AVFoundation

enum SystemSpeechVoices {
    static func allVoices() -> [SpokenEngine.Voice] {
        filteredVoices()
            .sorted(by: voiceOrder)
            .map(makeVoice)
    }

    static func voices(for language: MeetingLanguage) -> [SpokenEngine.Voice] {
        let code = language.speechCode.lowercased()
        let preferredLocale = language.rawValue.lowercased()
        let matched = filteredVoices().filter { voice in
            let lang = voice.language.lowercased()
            return lang == preferredLocale || lang.hasPrefix(code + "-") || lang == code
        }
        return matched.sorted { lhs, rhs in
            let leftExact = lhs.language.lowercased() == preferredLocale
            let rightExact = rhs.language.lowercased() == preferredLocale
            if leftExact != rightExact { return leftExact }
            return voiceOrder(lhs, rhs)
        }.map(makeVoice)
    }

    static func resolveVoice(id: String, for language: MeetingLanguage) -> AVSpeechSynthesisVoice? {
        if !id.isEmpty, let direct = AVSpeechSynthesisVoice(identifier: id) {
            return direct
        }
        if let first = voices(for: language).first, let voice = AVSpeechSynthesisVoice(identifier: first.id) {
            return voice
        }
        return AVSpeechSynthesisVoice(language: language.rawValue)
            ?? AVSpeechSynthesisVoice(language: language.speechCode)
    }

    static func availabilitySummary(for language: MeetingLanguage) -> String {
        let matched = voices(for: language)
        if matched.isEmpty {
            return "当前 macOS 未安装\(language.title)系统语音。请到「系统设置 → 辅助功能 → 朗读内容 → 系统声音」管理语音。"
        }
        let zhCount = voices(for: .simplifiedChinese).count
        let enCount = voices(for: .english).count
        let koCount = voices(for: .korean).count
        return "当前\(language.title)可用 \(matched.count) 个系统音色（中文 \(zhCount) · 英语 \(enCount) · 韩语 \(koCount)）。"
    }

    private static func filteredVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { voice in
            !voice.voiceTraits.contains(.isNoveltyVoice)
        }
    }

    private static func voiceOrder(_ lhs: AVSpeechSynthesisVoice, _ rhs: AVSpeechSynthesisVoice) -> Bool {
        let leftRank = qualityRank(lhs.quality)
        let rightRank = qualityRank(rhs.quality)
        if leftRank != rightRank { return leftRank > rightRank }
        if lhs.language != rhs.language { return lhs.language < rhs.language }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    private static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        default: return 1
        }
    }

    private static func makeVoice(_ voice: AVSpeechSynthesisVoice) -> SpokenEngine.Voice {
        let qualityLabel: String
        switch voice.quality {
        case .premium: qualityLabel = " · 优质"
        case .enhanced: qualityLabel = " · 增强"
        default: qualityLabel = ""
        }
        let langCode = String(voice.language.prefix(2)).lowercased()
        let localeSuffix = voice.language.isEmpty ? "" : "（\(voice.language)）"
        return SpokenEngine.Voice(
            id: voice.identifier,
            title: "\(voice.name)\(localeSuffix)\(qualityLabel)",
            language: langCode
        )
    }
}

enum SystemSpeechText {
    static func prepare(_ text: String, language: MeetingLanguage) -> String {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        if language.speechCode == "zh" {
            cleaned = SpokenSynthesis.mandarinSpeechText(cleaned)
            // Light spacing around embedded Latin/number runs improves intelligibility in mixed zh-en speech.
            cleaned = cleaned.replacingOccurrences(of: #"(?<=\p{Han})(?=[A-Za-z0-9])"#, with: " ", options: .regularExpression)
            cleaned = cleaned.replacingOccurrences(of: #"(?<=[A-Za-z0-9])(?=\p{Han})"#, with: " ", options: .regularExpression)
        } else {
            cleaned = cleaned
                .replacingOccurrences(of: #"[！!]*[？?][？！!?]+|[！!]+[？?]"#, with: "?", options: .regularExpression)
                .replacingOccurrences(of: #"[！!]{2,}"#, with: ".", options: .regularExpression)
        }
        return cleaned
    }

    static func isPurelyLatin(_ text: String) -> Bool {
        var hasLatin = false
        for scalar in text.unicodeScalars {
            if (0x3400...0x9FFF).contains(scalar.value)
                || (0xAC00...0xD7A3).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
                || (0x0400...0x04FF).contains(scalar.value)
                || (0x0600...0x06FF).contains(scalar.value) {
                return false
            }
            if (0x0041...0x005A).contains(scalar.value) || (0x0061...0x007A).contains(scalar.value) {
                hasLatin = true
            }
        }
        return hasLatin
    }
}

final class SystemSpokenSynthesis: NSObject, SpokenSynthesizing, @unchecked Sendable {
    static let outputSampleRate = 24_000
    private static let targetFormat = AVAudioFormat(standardFormatWithSampleRate: Double(outputSampleRate), channels: 1)!

    private let diagnostics: Diagnostics?
    private let queue = DispatchQueue(label: "cn.tingqiao.system-speech", qos: .userInitiated)
    private let lock = NSLock()
    private var synthesizer: AVSpeechSynthesizer?
    private var closed = false

    init(diagnostics: Diagnostics? = nil) {
        self.diagnostics = diagnostics
        super.init()
    }

    deinit { stop() }

    func stop() {
        lock.lock()
        closed = true
        let synth = synthesizer
        synthesizer = nil
        lock.unlock()
        synth?.stopSpeaking(at: .immediate)
    }

    func stream(_ text: String, voice: String, language: MeetingLanguage, id: UUID? = nil) -> AsyncThrowingStream<SpokenClip, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(text, voice: voice, language: language, id: id) { clip in
                        continuation.yield(clip)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { [weak self] state in
                if case .cancelled = state {
                    task.cancel()
                    self?.stop()
                }
            }
        }
    }

    private func run(_ text: String, voice: String, language: MeetingLanguage, id: UUID?,
                     emit: @escaping @Sendable (SpokenClip) -> Void) async throws {
        let clauses = SpokenSynthesis.speechParts(text, melo: false)
        var offset = 0
        for (index, clause) in clauses.enumerated() {
            try Task.checkCancellation()
            try ensureOpen()
            let prepared = SystemSpeechText.prepare(clause, language: language)
            let range = NSRange(location: offset, length: clause.utf16.count)
            offset += clause.utf16.count
            guard !prepared.isEmpty else { continue }
            do {
                let pcm = try await synthesizeClause(prepared, voiceID: voice, language: language)
                try Task.checkCancellation()
                try ensureOpen()
                guard !pcm.isEmpty else { continue }
                diagnostics?.record(.spokenPart, id: id, value: pcm.count / 2 * 1000 / Self.outputSampleRate, code: 0)
                emit(SpokenClip(pcm: pcm, sampleRate: Self.outputSampleRate, textRange: range))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let remaining = clauses[index...].joined()
                throw SpokenGenerationError(remainingText: remaining, cause: error)
            }
        }
    }

    private func synthesizeClause(_ text: String, voiceID: String, language: MeetingLanguage) async throws -> Data {
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [weak self] in
                    guard let self else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        try self.ensureOpen()
                    } catch {
                        continuation.resume(throwing: error)
                        return
                    }

                    let resolvedVoice: AVSpeechSynthesisVoice?
                    if language.speechCode != "en" && SystemSpeechText.isPurelyLatin(text) {
                        resolvedVoice = SystemSpeechVoices.resolveVoice(id: "", for: .english)
                            ?? SystemSpeechVoices.resolveVoice(id: voiceID, for: language)
                    } else {
                        resolvedVoice = SystemSpeechVoices.resolveVoice(id: voiceID, for: language)
                    }
                    guard let speechVoice = resolvedVoice else {
                        continuation.resume(throwing: BridgeError("系统缺少\(language.title)朗读音色，请在系统设置中下载。", retryable: false))
                        return
                    }

                    let utterance = AVSpeechUtterance(string: text)
                    utterance.voice = speechVoice
                    utterance.rate = AVSpeechUtteranceDefaultSpeechRate
                    utterance.pitchMultiplier = 1.0
                    utterance.volume = 1.0
                    utterance.preUtteranceDelay = 0
                    utterance.postUtteranceDelay = 0

                    let synth = AVSpeechSynthesizer()
                    self.lock.lock()
                    if self.closed {
                        self.lock.unlock()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    self.synthesizer = synth
                    self.lock.unlock()

                    let collector = BufferCollector(
                        targetFormat: Self.targetFormat,
                        sampleRate: Self.outputSampleRate,
                        isCancelled: { [weak self] in
                            guard let self else { return true }
                            self.lock.lock()
                            defer { self.lock.unlock() }
                            return self.closed
                        }
                    ) { result in
                        self.lock.lock()
                        if self.synthesizer === synth { self.synthesizer = nil }
                        self.lock.unlock()
                        continuation.resume(with: result)
                    }
                    synth.delegate = collector
                    collector.startTimeout(seconds: 25, synthesizer: synth)

                    synth.write(utterance) { buffer in
                        collector.receive(buffer)
                    }
                }
            }
        } onCancel: { [weak self] in
            self?.stop()
        }
    }

    private func ensureOpen() throws {
        lock.lock()
        defer { lock.unlock() }
        if closed { throw CancellationError() }
    }
}

private final class BufferCollector: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let targetFormat: AVAudioFormat
    private let sampleRate: Int
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var trimmer: SpokenPauseTrimmer
    private var pcm = Data()
    private var finished = false
    private var timeoutWork: DispatchWorkItem?
    private let isCancelled: () -> Bool
    private let completion: (Result<Data, Error>) -> Void

    init(targetFormat: AVAudioFormat, sampleRate: Int,
         isCancelled: @escaping () -> Bool,
         completion: @escaping (Result<Data, Error>) -> Void) {
        self.targetFormat = targetFormat
        self.sampleRate = sampleRate
        self.trimmer = SpokenPauseTrimmer(sampleRate: sampleRate)
        self.isCancelled = isCancelled
        self.completion = completion
        super.init()
    }

    func startTimeout(seconds: Double, synthesizer: AVSpeechSynthesizer) {
        let item = DispatchWorkItem { [weak self, weak synthesizer] in
            synthesizer?.stopSpeaking(at: .immediate)
            self?.complete(.failure(BridgeError("系统朗读合成超时，请重试。")))
        }
        lock.lock()
        timeoutWork = item
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds, execute: item)
    }

    func receive(_ buffer: AVAudioBuffer) {
        guard let pcmBuffer = buffer as? AVAudioPCMBuffer else { return }
        if pcmBuffer.frameLength == 0 {
            finishSuccessfully()
            return
        }
        let converted = convertToMonoInt16(pcmBuffer)
        guard !converted.isEmpty else { return }
        lock.lock()
        guard !finished else { lock.unlock(); return }
        pcm.append(trimmer.consume(converted))
        lock.unlock()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finishSuccessfully()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        lock.lock()
        let hasAudio = !pcm.isEmpty
        lock.unlock()
        if !isCancelled() && hasAudio {
            finishSuccessfully()
        } else if isCancelled() {
            complete(.failure(CancellationError()))
        } else {
            complete(.failure(BridgeError("macOS 系统朗读未能生成音频，请检查系统语音资源或尝试切换音色。")))
        }
    }

    private func finishSuccessfully() {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil
        pcm.append(trimmer.finish())
        let data = pcm
        lock.unlock()
        if data.isEmpty {
            completion(.failure(SpokenSynthesisFailure.invalidAudio))
        } else {
            completion(.success(data))
        }
    }

    private func complete(_ result: Result<Data, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil
        lock.unlock()
        completion(result)
    }

    private func convertToMonoInt16(_ buffer: AVAudioPCMBuffer) -> Data {
        let sourceFormat = buffer.format
        if sourceFormat.sampleRate == targetFormat.sampleRate,
           sourceFormat.channelCount == 1,
           sourceFormat.commonFormat == .pcmFormatInt16,
           let channel = buffer.int16ChannelData?[0] {
            return Data(bytes: channel, count: Int(buffer.frameLength) * MemoryLayout<Int16>.size)
        }

        lock.lock()
        if inputFormat != sourceFormat {
            converter = AVAudioConverter(from: sourceFormat, to: targetFormat)
            inputFormat = sourceFormat
        }
        let activeConverter = converter
        lock.unlock()

        guard let activeConverter else { return Data() }
        let ratio = targetFormat.sampleRate / max(1, sourceFormat.sampleRate)
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return Data() }

        var supplied = false
        var error: NSError?
        let status = activeConverter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0, let floats = output.floatChannelData?[0] else {
            return Data()
        }
        let count = Int(output.frameLength)
        var samples = [Int16]()
        samples.reserveCapacity(count)
        for i in 0..<count {
            let value = floats[i]
            let clamped = value.isFinite ? min(1, max(-1, value)) : 0
            samples.append(Int16((clamped * 32767).rounded()).littleEndian)
        }
        return samples.withUnsafeBytes { Data($0) }
    }
}
