import AppKit
import Combine
import SwiftUI

struct MeetingCaptionList: NSViewRepresentable {
    let captions: [Caption]
    let showOriginal: Bool
    let fontSize: Double
    let reading: SpokenReadingState
    @Binding var followsLatest: Bool
    var floatingOpacity: Double? = nil
    var captionMode: FloatingCaptionMode? = nil
    var hasMoreHistory: Bool = false
    var onLoadMore: (() -> Void)? = nil
    let onDelete: ((UUID) -> Void)?

    func makeNSView(context: Context) -> MeetingCaptionScrollView {
        MeetingCaptionScrollView(reading: reading, isFloating: floatingOpacity != nil || captionMode != nil)
    }

    func updateNSView(_ view: MeetingCaptionScrollView, context: Context) {
        let follow = $followsLatest
        view.update(captions: captions, style: .init(showOriginal: showOriginal, fontSize: fontSize, floatingOpacity: floatingOpacity, captionMode: captionMode),
                    followsLatest: followsLatest, hasMoreHistory: hasMoreHistory,
                    onFollowChanged: { value in
                        if follow.wrappedValue != value { follow.wrappedValue = value }
                    }, onLoadMore: onLoadMore, onDelete: onDelete)
    }
}

@MainActor
final class MeetingCaptionScrollView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    struct Style: Equatable {
        var showOriginal = true
        var fontSize = 24.0
        var floatingOpacity: Double? = nil
        var captionMode: FloatingCaptionMode? = nil
    }

    private let table = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Caption"))
    private let scrollObserver = CaptionScrollObserver.Probe(frame: .zero)
    private var readingObserver: AnyCancellable?
    private var updateScheduled = false
    private var following = true
    private var hasMoreHistory = false
    private var lastLoadMoreAt: TimeInterval = 0
    private var boundsObserver: NSObjectProtocol?
    private var onFollowChanged: (Bool) -> Void = { _ in }
    private var onLoadMore: (() -> Void)?
    private var onDelete: ((UUID) -> Void)?
    private var nextCaptions: [Caption] = []
    private var captions: [Caption] = []
    private var nextStyle = Style()
    private var style = Style()
    private var nextReading: SpokenReadingState.Position?
    private var reading: SpokenReadingState.Position?
    private var rowWidth: CGFloat = 0
    private var heights: [UUID: CGFloat] = [:]
    private var measurement: NSHostingController<Row>?

    init(reading: SpokenReadingState, isFloating: Bool = false) {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        table.headerView = nil
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.intercellSpacing = NSSize(width: 0, height: isFloating ? 10 : 15)
        table.rowHeight = isFloating ? 64 : 100
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.style = .plain
        column.maxWidth = .greatestFiniteMagnitude
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        documentView = table
        table.addSubview(scrollObserver)
        contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkTopLoadMore() }
        }
        readingObserver = reading.$position.sink { [weak self] position in
            self?.nextReading = position
            self?.scheduleUpdate()
        }
    }

    deinit {
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
    }

    private func checkTopLoadMore() {
        guard !following, hasMoreHistory, let onLoadMore else { return }
        guard documentVisibleRect.minY <= 80 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLoadMoreAt >= 0.3 else { return }
        lastLoadMoreAt = now
        onLoadMore()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        if contentView.bounds.width.rounded(.down) != rowWidth { scheduleUpdate() }
    }

    func update(captions: [Caption], style: Style, followsLatest: Bool, hasMoreHistory: Bool = false,
                onFollowChanged: @escaping (Bool) -> Void, onLoadMore: (() -> Void)? = nil, onDelete: ((UUID) -> Void)? = nil) {
        self.onFollowChanged = onFollowChanged
        self.onLoadMore = onLoadMore
        self.onDelete = onDelete
        self.hasMoreHistory = hasMoreHistory
        guard captions != nextCaptions || style != nextStyle || followsLatest != following else { return }
        nextCaptions = captions
        nextStyle = style
        following = followsLatest
        scheduleUpdate()
    }

    private func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in self?.applyUpdate() }
    }

    private func applyUpdate() {
        updateScheduled = false
        let width = contentView.bounds.width.rounded(.down)
        guard width > 0 else { return }
        let previousByID = Dictionary(uniqueKeysWithValues: captions.map { ($0.id, $0) })
        let changedSizes = width != rowWidth || nextStyle != style
        let changedStructure = !captions.map(\.id).elementsEqual(nextCaptions.lazy.map(\.id))
        let visibleRow = table.rows(in: documentVisibleRect)
        let anchor = !following && visibleRow.length > 0 && captions.indices.contains(visibleRow.location)
            ? (captions[visibleRow.location].id, documentVisibleRect.minY - table.rect(ofRow: visibleRow.location).minY)
            : nil
        let oldReading = reading

        captions = nextCaptions
        style = nextStyle
        reading = nextReading
        let changedRows = IndexSet(captions.indices.filter { previousByID[captions[$0].id] != captions[$0] })
        let reflow = changedSizes ? IndexSet(captions.indices) : changedRows
        if changedSizes {
            heights.removeAll(keepingCapacity: true)
        } else {
            if changedStructure {
                let currentIDs = Set(captions.map(\.id))
                heights = heights.filter { currentIDs.contains($0.key) }
            }
            for index in changedRows { heights.removeValue(forKey: captions[index].id) }
        }
        if width != rowWidth {
            rowWidth = width
            column.width = width
        }

        if changedStructure {
            table.reloadData()
        } else {
            let readingRows = oldReading == reading ? IndexSet() : IndexSet(captions.indices.filter {
                captions[$0].id == oldReading?.id || captions[$0].id == reading?.id
            })
            if !reflow.isEmpty {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    table.noteHeightOfRows(withIndexesChanged: reflow)
                }
            }
            for index in reflow.union(readingRows) {
                if let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? Cell {
                    cell.host.rootView = row(at: index)
                }
            }
        }
        if let anchor,
           let index = captions.firstIndex(where: { $0.id == anchor.0 }) {
            let rect = table.rect(ofRow: index)
            contentView.scroll(to: NSPoint(x: 0, y: rect.minY + min(anchor.1, rect.height)))
            reflectScrolledClipView(contentView)
        }
        scrollObserver.configure(follow: following, captions: captions, forceFollow: changedStructure || !reflow.isEmpty) { [weak self] value in
            self?.onFollowChanged(value)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { captions.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, heightOfRow index: Int) -> CGFloat {
        let caption = captions[index]
        if let height = heights[caption.id] { return height }
        guard rowWidth > 0 else { return table.rowHeight }
        let row = Row(caption: caption, style: style, width: rowWidth)
        let host = measurement ?? NSHostingController(rootView: row)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.rootView = row
        measurement = host
        let height = ceil(host.sizeThatFits(in: NSSize(width: rowWidth, height: 0)).height)
        heights[caption.id] = max(1, height)
        return max(1, height)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        let row = row(at: index)
        if let cell = tableView.makeView(withIdentifier: Cell.reuseID, owner: nil) as? Cell {
            cell.host.rootView = row
            return cell
        }
        return Cell(row: row)
    }

    private func row(at index: Int) -> Row {
        let caption = captions[index]
        let deleteHandler: (() -> Void)? = onDelete.map { handler in { handler(caption.id) } }
        return Row(caption: caption, style: style, width: rowWidth,
                   reading: reading?.id == caption.id ? reading : nil,
                   onDelete: deleteHandler)
    }

    private struct Row: View {
        let caption: Caption
        let style: Style
        let width: CGFloat
        var reading: SpokenReadingState.Position?
        var onDelete: (() -> Void)?

        var body: some View {
            if style.floatingOpacity != nil || style.captionMode != nil {
                floatingCard(opacity: style.floatingOpacity ?? 1)
                    .padding(.horizontal, 10)
                    .frame(width: width, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                CaptionCard(caption: caption, showOriginal: style.showOriginal, fontSize: style.fontSize,
                            spokenRange: reading?.range)
                    .overlay {
                        if reading != nil {
                            RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.accent.opacity(0.60), lineWidth: 1.5)
                        }
                    }
                    .frame(width: width, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contextMenu {
                        if let onDelete { Button("删除这条记录", action: onDelete) }
                    }
            }
        }

        @ViewBuilder
        private func floatingCard(opacity: Double) -> some View {
            let showsOriginal = style.captionMode == .bilingual || (style.captionMode == nil &&
                (style.showOriginal || caption.isDraft == true || caption.translated.isEmpty))
            let card = VStack(alignment: .leading, spacing: 4) {
                if showsOriginal && !caption.original.isEmpty {
                    Text(caption.original).font(.system(size: max(11, style.fontSize * 0.62))).foregroundStyle(Palette.muted)
                }
                Text(primaryText)
                    .font(.system(size: style.fontSize, weight: .medium)).foregroundStyle(Palette.ink)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7)
                .background(.white.opacity(0.78 * opacity), in: RoundedRectangle(cornerRadius: 10))
            if caption.isDraft == true || caption.isProvisional == true {
                card
            } else {
                card.textSelection(.enabled)
            }
        }
        private var primaryText: String {
            switch style.captionMode {
            case .originalOnly:
                return caption.original.isEmpty ? "正在识别…" : caption.original
            case .translationOnly:
                return caption.translated.isEmpty ? (caption.original.isEmpty ? caption.displayText : caption.original) : caption.translated
            case .bilingual, nil:
                return caption.displayText
            }
        }
    }

    private final class Cell: NSTableCellView {
        static var reuseID: NSUserInterfaceItemIdentifier { NSUserInterfaceItemIdentifier("CaptionCell") }
        let host: NSHostingController<Row>

        init(row: Row) {
            host = NSHostingController(rootView: row)
            super.init(frame: .zero)
            identifier = Self.reuseID
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.view.frame = bounds
            host.view.autoresizingMask = [.width, .height]
            addSubview(host.view)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }
}
