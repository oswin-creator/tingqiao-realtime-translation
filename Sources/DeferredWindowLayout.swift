import AppKit
import SwiftUI

final class DeferredResizeContainer<Content: View>: NSView {
    let hostingView: NSHostingView<Content>
    private let background: NSColor
    private let showResizeOutline: Bool
    private let clampToScreen: Bool
    private var didClampToScreen = false
    private var resizing = false
    override var isFlipped: Bool { true }

    init(rootView: Content, background: NSColor = .clear, clampToScreen: Bool = false, showResizeOutline: Bool = false) {
        self.background = background
        self.showResizeOutline = showResizeOutline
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
        if showResizeOutline {
            layer?.cornerRadius = 12
            layer?.borderWidth = 1.5
            layer?.borderColor = NSColor(calibratedRed: 0.39, green: 0.37, blue: 0.88, alpha: 0.55).cgColor
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        }
        super.viewWillStartLiveResize()
    }
    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        resizing = false
        if showResizeOutline {
            layer?.borderWidth = 0
            layer?.borderColor = nil
            layer?.backgroundColor = background.cgColor
            layer?.cornerRadius = 0
        }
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
