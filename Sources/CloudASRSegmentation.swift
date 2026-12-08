import Foundation

struct CloudASRSegmentation: Sendable {
    struct Piece: Sendable {
        let sentence: CloudASRSentence
        var localCut = false
        var sentenceKey: String? = nil
        var refinedFullText: String? = nil
    }

    private struct WordBoundary: Sendable {
        let offset: Int
        let begin: Int
        let end: Int
        let complete: Bool
    }

    private struct Snapshot: Sendable {
        let sentence: CloudASRSentence
        let boundaries: [WordBoundary]

        init(_ sentence: CloudASRSentence, language: String) {
            self.sentence = sentence
            let text = sentence.text
            var result: [WordBoundary] = []
            var cursor = text.startIndex
            var offset = 0
            for word in sentence.words {
                let token = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty, let begin = word.beginTimeMs, let end = word.endTimeMs,
                      begin >= 0, end > begin, end > (result.last?.end ?? -1),
                      let match = text.range(of: token, range: cursor..<text.endIndex),
                      text[cursor..<match.lowerBound].allSatisfy({ $0.isWhitespace || $0.isPunctuation }) else {
                    boundaries = []
                    return
                }
                var next = match.upperBound
                while next < text.endIndex, text[next].isPunctuation, !"-'/([{“‘「『".contains(text[next]) {
                    if text[next] == ".", text[text.index(before: next)].isNumber,
                       text.index(after: next) < text.endIndex, text[text.index(after: next)].isNumber { break }
                    next = text.index(after: next)
                }
                offset += text.distance(from: cursor, to: next)
                let endText = text[match.lowerBound..<next]
                let marks = endText.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’）)]}」』"))
                let punctuated = marks.last.map { ".!?。！？؟۔।".contains($0) } ?? false
                let abbreviation = language.hasPrefix("en") && marks.hasSuffix(".") &&
                    (marks.count <= 2 || ["mr.", "mrs.", "ms.", "dr.", "prof.", "st.", "vs.", "etc."].contains(marks.lowercased()))
                let complete = !abbreviation && !marks.hasSuffix("...") && (punctuated || next == text.endIndex) &&
                    MeetingRules.looksComplete(String(endText), language: language)
                result.append(WordBoundary(offset: offset, begin: begin, end: end, complete: complete))
                cursor = next
            }
            boundaries = text[cursor...].allSatisfy(\.isWhitespace) ? result : []
        }
    }

    private let language: String
    private var snapshot: Snapshot?
    private var consumedEnd: Int?
    private var consumedText = ""
    private var currentSentenceKey = UUID().uuidString
    private var localCutCount = 0
    private var refinedEmitted = false
    private var stable: (text: String, since: Date)?

    init(language: String) { self.language = language }

    mutating func ingest(_ sentence: CloudASRSentence, now: Date) -> [Piece] {
        guard !sentence.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        if let previous = snapshot?.sentence,
           previous.sentenceID != sentence.sentenceID || (sentence.sentenceID == nil && previous.beginTimeMs != sentence.beginTimeMs) {
            consumedEnd = nil
            consumedText = ""
            currentSentenceKey = UUID().uuidString
            localCutCount = 0
            refinedEmitted = false
            stable = nil
        }
        let next = Snapshot(sentence, language: language)
        if next.boundaries.isEmpty || sentence.sentenceEnd { stable = nil }
        snapshot = next
        return pieces(now: now, includePreview: true)
    }

    mutating func tick(now: Date) -> [Piece] {
        guard snapshot?.sentence.sentenceEnd == false else { return [] }
        return pieces(now: now, includePreview: false)
    }

    private mutating func pieces(now: Date, includePreview: Bool) -> [Piece] {
        guard let snapshot else { return [] }
        let sentence = snapshot.sentence
        let text = sentence.text
        let boundaries = snapshot.boundaries
        var offset = 0
        var begin = boundaries.first?.begin ?? sentence.beginTimeMs
        if let consumedEnd {
            let exactPrefix = text.hasPrefix(consumedText)
            if exactPrefix && (boundaries.isEmpty || boundaries.contains(where: { $0.offset == consumedText.count })) {
                offset = consumedText.count
            } else if !boundaries.isEmpty {
                offset = boundaries.last { $0.begin + ($0.end - $0.begin) / 2 <= consumedEnd }?.offset ?? 0
            } else {
                return []
            }
            begin = consumedEnd
        }

        var output: [Piece] = []
        while let start = begin {
            let remaining = boundaries.drop(while: { $0.offset <= offset })
            guard let first = remaining.first, let last = remaining.last else { break }
            let limit = start + Int(MeetingRules.maximumWindow * 1000)
            let searchStart = start + Int(MeetingRules.naturalCutSearchStart * 1000)
            let available = remaining.prefix(while: { $0.end <= limit })
            let natural = available.first { boundary in
                boundary.complete && boundary.end >= start + 1500
            }
            var pause: WordBoundary?
            for (boundary, next) in zip(remaining, remaining.dropFirst()) {
                if (searchStart...limit).contains(boundary.end) && next.begin - boundary.end >= 230 {
                    pause = boundary
                }
            }
            let cut: WordBoundary
            if last.end >= limit {
                cut = natural ?? pause ?? available.last ?? first
            } else if sentence.sentenceEnd {
                break
            } else if let candidate = natural ?? pause {
                let prefix = String(text.dropFirst(offset).prefix(candidate.offset - offset))
                if stable?.text != prefix { stable = (prefix, now) }
                guard let stable, now.timeIntervalSince(stable.since) >= 1 else { break }
                cut = candidate
            } else {
                stable = nil
                break
            }
            let segment = String(text.dropFirst(offset).prefix(cut.offset - offset)).trimmingCharacters(in: .whitespacesAndNewlines)
            output.append(Piece(sentence: CloudASRSentence(sentenceID: sentence.sentenceID, text: segment,
                               beginTimeMs: start, endTimeMs: cut.end, sentenceEnd: true, words: []), localCut: true, sentenceKey: currentSentenceKey))
            offset = cut.offset
            begin = cut.end
            consumedEnd = cut.end
            consumedText = String(text.prefix(offset))
            localCutCount += 1
            stable = nil
        }

        if includePreview || !output.isEmpty {
            var tail = sentence
            if consumedEnd != nil {
                tail.beginTimeMs = begin
                tail.text = String(text.dropFirst(offset)).trimmingCharacters(in: .whitespacesAndNewlines)
                tail.words.removeAll()
            }
            let fullTrimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let shouldRefine = sentence.sentenceEnd && localCutCount > 0 && localCutCount <= 2 && !refinedEmitted && !fullTrimmed.isEmpty && fullTrimmed.count <= 450
            if !tail.text.isEmpty {
                var piece = Piece(sentence: tail, sentenceKey: currentSentenceKey)
                if shouldRefine {
                    piece.refinedFullText = fullTrimmed
                    refinedEmitted = true
                }
                output.append(piece)
            } else if shouldRefine {
                var emptyTail = tail
                emptyTail.text = ""
                output.append(Piece(sentence: emptyTail, localCut: false, sentenceKey: currentSentenceKey, refinedFullText: fullTrimmed))
                refinedEmitted = true
            }
        }
        return output
    }
}
