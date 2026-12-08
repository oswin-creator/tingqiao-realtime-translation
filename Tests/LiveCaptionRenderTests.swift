import AppKit
import SwiftUI

@main struct LiveCaptionRenderTests {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tingqiao-live-caption-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        let playback = SpokenPlayback(settings: SpokenSettings(), availableOutputs: { [] }, monitorsOutputs: false)
        let model = AppModel(store: store, settings: AppSettings(), spoken: playback, startBackgroundWork: false)
        model.isRunning = true
        let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 1150, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: MainView(model: model))
        window.orderFront(nil)

        DispatchQueue.global().asyncAfter(deadline: .now() + 24) {
            fputs("Live caption window stopped responding.\n", stderr)
            exit(1)
        }
        func render(_ seconds: Double = 0.04) {
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        func captionList(in view: NSView) -> MeetingCaptionScrollView? {
            if let list = view as? MeetingCaptionScrollView { return list }
            for child in view.subviews {
                if let list = captionList(in: child) { return list }
            }
            return nil
        }
        render()
        for i in 1...18 {
            let id = UUID()
            let audio = store.audio.appendingPathComponent("\(id).wav")
            let date = Date()
            let spoken = "오늘 회의 자료의 통계 결과를 확인합니다. \(i)"
            let translated = "正在核对今天的会议资料和统计结果。\(i)"
            let draft = SpeechWindow(id: id, url: audio, date: date, overlap: false, isFinal: false, duration: 4)
            precondition(model.commitPreview(spoken, window: draft, epoch: model.currentCaptureEpoch))
            render()
            var final = draft
            final.isFinal = true
            model.acceptWindow(final, epoch: model.currentCaptureEpoch, settings: model.settings)
            precondition(model.commitRecognition(spoken, for: id))
            render()
            precondition(model.commitTranslation(translated, for: id))
            render()
            precondition(model.captions.last?.translated == translated)
            if i > 9 {
                model.spoken.reading.show(id)
                render()
                model.spoken.reading.show(nil)
                render()
            }
            if i == 9 {
                model.mainFollowsLatest = false
                window.setContentSize(NSSize(width: 1000, height: 640))
                render()
                precondition(!model.mainFollowsLatest)
                model.mainFollowsLatest = true
            }
        }

        model.settings.language = "ko-KR"
        model.settings.recognitionEngine = .qwenAudioStreaming
        let epoch = model.currentCaptureEpoch
        func addResult(_ index: Int) -> UUID {
            let text = "발표자는 수업에서 연구 방법과 관련된 통계 분석을 자세히 설명합니다. \(index)"
            model.handleCloudASRAction(.commit(text: text, beginMs: 0, endMs: 1000),
                                        epoch: epoch, settings: model.settings)
            let id = model.captions.last!.id
            precondition(model.commitTranslation("老师正在详细解释课堂上的统计分析。\(index)", for: id))
            return id
        }
        for i in 19...194 { _ = addResult(i) }
        model.mainFollowsLatest = true
        render(0.35)
        let list = captionList(in: window.contentView!)!
        let table = list.documentView as! NSTableView
        let lastShortHeight = table.rect(ofRow: 193).height
        precondition(table.numberOfRows == 194 && lastShortHeight >= 57, "caption rows are present and measured")
        precondition(abs(list.documentVisibleRect.maxY - table.bounds.maxY) < 3, "following reaches the bottom")

        let longDraft = String(repeating: "발표자는 통계 분석을 진행하기 전에 연구 설계와 표본을 확인해야 한다고 설명했습니다. ", count: 9)
        let playingID = model.captions[192].id
        model.mainFollowsLatest = false
        render()
        let anchorRow = 130
        let anchorY = table.rect(ofRow: anchorRow).minY + 8
        list.contentView.scroll(to: NSPoint(x: 0, y: anchorY))
        list.reflectScrolledClipView(list.contentView)
        for i in 195...216 {
            model.handleCloudASRAction(.draft(longDraft + "\(i)"), epoch: epoch, settings: model.settings)
            model.spoken.reading.show(playingID, range: NSRange(location: 0, length: 6))
            render()
            let id = addResult(i)
            model.spoken.reading.show(id, range: NSRange(location: 2, length: 10))
            model.spoken.reading.show(nil)
            if i.isMultiple(of: 6) { window.setContentSize(NSSize(width: i.isMultiple(of: 12) ? 1000 : 1150, height: 700)) }
            render()
        }
        precondition(table.numberOfRows == 200 && !model.mainFollowsLatest, "new captions and resizing keep scrolling paused")
        let newAnchor = anchorRow - (216 - 200)
        precondition(abs(list.documentVisibleRect.minY - table.rect(ofRow: newAnchor).minY - 8) < 3,
                     "reading position stays on the same caption as the list rolls forward")

        model.mainFollowsLatest = true
        model.handleCloudASRAction(.draft(longDraft), epoch: epoch, settings: model.settings)
        render(0.35)
        precondition(table.rect(ofRow: 199).height > lastShortHeight, "a multi-line draft expands its own row")
        precondition(abs(list.documentVisibleRect.maxY - table.bounds.maxY) < 3, "following reaches the end of a long draft")

        for engine in [SpokenEngine.qwen, .system, .melo] {
            model.setSpokenEnabled(true)
            playback.reading.show(model.captions[198].id, range: NSRange(location: 0, length: 5))
            model.section = "语音播报"
            render()
            var settings = playback.settings
            settings.engine = engine
            playback.update(settings)
            model.section = "会议翻译"
            render()
            model.setSpokenEnabled(false)
            model.handleCloudASRAction(.draft(longDraft + engine.rawValue), epoch: epoch, settings: model.settings)
            render()
            precondition(!playback.enabled && playback.reading.id == nil, "turning off playback clears the current highlight")
        }
        model.stop()
        render(0.2)
        precondition(!model.isRunning && !model.isStopping, "stopping the meeting leaves the window responsive")
        model.section = "翻译设置"
        for engine in [RecognitionEngine.whisperTurbo, .qwenAudioStreaming, .apple] {
            model.settings.recognitionEngine = engine
            render()
        }
        model.section = "会议翻译"
        render(0.2)
        precondition(captionList(in: window.contentView!) != nil, "captions stay available after switching recognition engines")
        window.orderOut(nil)
        print("PASS: Live caption window stays responsive through 216 captions, long Korean previews, highlighting, history scrolling, resizing, playback and recognition engine changes.")
    }
}
