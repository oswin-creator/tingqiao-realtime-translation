import AppKit
import SwiftUI

final class DeferredResizeContainer<Content: View>: NSView {
    let hostingView: NSHostingView<Content>
    private let clampToScreen: Bool
    private var didClampToScreen = false
    private var resizing = false
    override var isFlipped: Bool { true }

    init(rootView: Content, background: NSColor = .clear, clampToScreen: Bool = false) {
        hostingView = NSHostingView(rootView: rootView)
        self.clampToScreen = clampToScreen
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = background.cgColor
        layer?.masksToBounds = true
        hostingView.sizingOptions = []
        hostingView.safeAreaRegions = []
        hostingView.autoresizingMask = []
        addSubview(hostingView)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard clampToScreen, !didClampToScreen, let window else { return }
        didClampToScreen = true
        DispatchQueue.main.async { [weak window] in
            guard let window, let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
            let frame = window.frame
            let maxWidth = max(window.minSize.width, visible.width - 20)
            let maxHeight = max(window.minSize.height, visible.height - 20)
            guard frame.width > visible.width || frame.height > visible.height else { return }
            let width = min(frame.width, maxWidth)
            let height = min(frame.height, maxHeight)
            let origin = NSPoint(x: visible.midX - width / 2, y: visible.midY - height / 2)
            window.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resizeContent()
    }
    override func layout() {
        super.layout()
        resizeContent()
    }
    override func viewWillStartLiveResize() {
        resizing = true
        super.viewWillStartLiveResize()
    }
    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        resizing = false
        resizeContent()
    }
    private func resizeContent() {
        guard !resizing, bounds.width > 0, bounds.height > 0 else { return }
        let frame = NSRect(origin: .zero, size: bounds.size)
        if hostingView.frame != frame { hostingView.frame = frame }
    }
}

struct DeferredWindowLayout<Content: View>: NSViewRepresentable {
    var background: NSColor = .clear
    var clampToScreen: Bool = false
    @ViewBuilder var content: Content

    func makeNSView(context: Context) -> DeferredResizeContainer<Content> {
        DeferredResizeContainer(rootView: content, background: background, clampToScreen: clampToScreen)
    }
    func updateNSView(_ view: DeferredResizeContainer<Content>, context: Context) {
        view.hostingView.rootView = content
    }
}
