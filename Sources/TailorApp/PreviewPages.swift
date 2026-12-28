import PDFKit
import SwiftUI

/// How far the preview is zoomed in, and the buttons' way to change it. 1 shows whole pages.
@MainActor
@Observable
final class PreviewZoom {
    fileprivate(set) var magnification: CGFloat = 1
    @ObservationIgnored fileprivate weak var view: PreviewScrollView?

    var canZoomIn: Bool { magnification < PreviewScrollView.levels.last! }
    var canZoomOut: Bool { magnification > PreviewScrollView.levels.first! }

    func zoomIn() { view?.zoomIn() }
    func zoomOut() { view?.zoomOut() }
    func reset() { view?.zoom(to: 1) }
}

/// The languages' pages side by side in one scroll view, each page whole and a scroll away from the next.
/// Pinch to zoom around the pointer, double-tap with two fingers to zoom in there and back out.
struct PreviewPages: NSViewRepresentable {
    struct Column {
        var language: String
        /// Nil until the language is rendered: a blank page is shown.
        var pdf: PDFDocument?
    }

    var columns: [Column]
    var zoom: PreviewZoom
    /// Reports the text of the line clicked and the language of its page.
    var onClick: (_ line: String, _ language: String) -> Void

    func makeNSView(context: Context) -> PreviewScrollView {
        let view = PreviewScrollView()
        zoom.view = view
        view.onZoom = { [weak view, zoom] in
            // The CV's preview is still around while it fades over to the letter's.
            if zoom.view === view { zoom.magnification = $0 }
        }
        // A new preview shows whole pages; views must not be updated while they are being made.
        Task { @MainActor [weak view, zoom] in
            if let view, zoom.view === view { zoom.magnification = view.magnification }
        }
        return view
    }

    func updateNSView(_ view: PreviewScrollView, context: Context) {
        view.onClick = onClick
        view.columns = columns
    }
}

/// Lays the pages out to fit its size; zooming magnifies that layout, so new renders and resizing keep
/// the zoom and the place.
final class PreviewScrollView: NSScrollView {
    /// The steps of the zoom buttons.
    static let levels: [CGFloat] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 2.5, 3, 4, 5]

    var onClick: ((String, String) -> Void)?
    /// Reports the magnification whenever it changes, by whatever means.
    var onZoom: ((CGFloat) -> Void)?
    private var reported: CGFloat = 1
    var columns: [PreviewPages.Column] = [] {
        didSet {
            let old = oldValue, same = old.count == columns.count
                && zip(old, columns).allSatisfy { $0.language == $1.language && $0.pdf === $1.pdf }
            if !same { updatePages() }
        }
    }

    private static let spacing: CGFloat = 12, margin: CGFloat = 4
    private let pages = FlippedView()
    /// The page views with their place in the grid.
    private var pageViews: [(view: PDFPageView, row: Int, column: Int)] = []

    init() {
        super.init(frame: .zero)
        contentView = CenteringClipView()
        documentView = pages
        drawsBackground = false
        borderType = .noBorder
        automaticallyAdjustsContentInsets = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        // Scrollers that take up room would change the size the pages are fitted to.
        scrollerStyle = .overlay
        horizontalScrollElasticity = .none
        // Pan a zoomed page in any direction.
        usesPredominantAxisScrolling = false
        allowsMagnification = true
        minMagnification = Self.levels.first!
        maxMagnification = Self.levels.last!
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(zoomEnded),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Stays the same when the system's scroll bar setting changes.
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size != frame.size
        super.setFrameSize(size)
        if changed { layOutPages() }
    }

    // MARK: Zooming

    override func smartMagnify(with event: NSEvent) {
        toggleZoom(at: contentView.convert(event.locationInWindow, from: nil))
    }

    /// Zooms in around a point of the clip view, or back to fitting the pages if they are zoomed.
    func toggleZoom(at point: NSPoint) {
        animator().setMagnification(magnification == 1 ? 2 : 1, centeredAt: point)
    }

    /// Pinching back to about the original size gets exactly there.
    @objc private func zoomEnded() {
        if magnification != 1, abs(magnification - 1) < 0.05 { zoom(to: 1) } else { keepInPlace() }
    }

    func zoomIn() {
        if let level = Self.levels.first(where: { $0 > magnification * 1.01 }) { zoom(to: level) }
    }

    func zoomOut() {
        if let level = Self.levels.last(where: { $0 < magnification * 0.99 }) { zoom(to: level) }
    }

    /// Zooms around the middle of what is in view.
    func zoom(to level: CGFloat) {
        setMagnification(level, centeredAt: NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY))
        keepInPlace()
    }

    @objc private func boundsChanged() {
        guard magnification != reported else { return }
        reported = magnification
        onZoom?(magnification)
    }

    /// Centres pages smaller than the view, and keeps larger ones from being scrolled past their edges.
    private func keepInPlace() { scrollPages(to: contentView.bounds.origin) }

    private func scrollPages(to origin: NSPoint) {
        contentView.scroll(to: contentView.constrainBoundsRect(NSRect(origin: origin, size: contentView.bounds.size)).origin)
        reflectScrolledClipView(contentView)
    }

    // MARK: Pages

    private func updatePages() {
        var old = pageViews.map(\.view)
        pageViews = []
        for (column, content) in columns.enumerated() {
            for row in 0..<(content.pdf?.pageCount ?? 1) {
                // Views are used again, so a new render replaces the pages without flickering.
                let view = old.isEmpty ? PDFPageView() : old.removeFirst()
                if view.superview == nil { pages.addSubview(view) }
                view.page = content.pdf?.page(at: row)
                view.onClick = { [weak self] in self?.onClick?($0, content.language) }
                pageViews.append((view, row, column))
            }
        }
        old.forEach { $0.removeFromSuperview() }
        layOutPages()
    }

    private func layOutPages() {
        guard !columns.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        let first = columns.lazy.compactMap { $0.pdf?.page(at: 0) }.first
        var size = first?.bounds(for: .cropBox).size ?? .zero
        if size.width <= 0 || size.height <= 0 { size = CGSize(width: 595, height: 842) }
        let count = CGFloat(columns.count)
        let column = (bounds.width - 2 * Self.margin - (count - 1) * Self.spacing) / count
        let width = max(min(column, (bounds.height - 2 * Self.margin) * size.width / size.height), 50)
        let height = width * size.height / size.width
        let rows = CGFloat((pageViews.map(\.row).max() ?? 0) + 1)

        let before = pages.frame.size, visible = contentView.bounds
        // Only as wide as the pages, so that they scroll sideways only once they are wider than the view.
        let after = CGSize(width: 2 * Self.margin + count * width + (count - 1) * Self.spacing,
                           height: 2 * Self.margin + rows * height + (rows - 1) * Self.spacing)
        let oldHeight = pageViews.first?.view.frame.height ?? 0
        pages.setFrameSize(after)
        for (view, row, index) in pageViews {
            view.frame = CGRect(x: Self.margin + CGFloat(index) * (width + Self.spacing),
                                y: Self.margin + CGFloat(row) * (height + Self.spacing), width: width, height: height)
        }
        // The same part of the pages stays in view when they change size.
        let middle = before.width > 0 ? visible.midX / before.width : 0.5
        scrollPages(to: NSPoint(x: middle * after.width - visible.width / 2,
                                y: oldHeight > 0 ? visible.minY * height / oldHeight : 0))
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    /// Keeps the pages in the middle, in each direction in which they are smaller than the view.
    private final class CenteringClipView: NSClipView {
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var rect = super.constrainBoundsRect(proposed)
            guard let size = documentView?.frame.size else { return rect }
            if size.width <= rect.width { rect.origin.x = (size.width - rect.width) / 2 }
            if size.height <= rect.height { rect.origin.y = (size.height - rect.height) / 2 }
            return rect
        }
    }
}

/// A PDF page drawn to fit the view, that reports the text of the line clicked.
final class PDFPageView: NSView {
    var page: PDFPage? { didSet { if page !== oldValue { needsDisplay = true } } }
    var onClick: ((String) -> Void)?

    private var box: CGRect { page?.bounds(for: .cropBox) ?? .zero }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = 3
        self.shadow = shadow
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        (page == nil ? NSColor.textBackgroundColor : .white).setFill()
        bounds.fill()
        guard let page, let context = NSGraphicsContext.current?.cgContext, box.width > 0, box.height > 0 else { return }
        context.saveGState()
        context.scaleBy(x: bounds.width / box.width, y: bounds.height / box.height)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        guard let page, bounds.width > 0, bounds.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let onPage = CGPoint(x: box.minX + point.x * box.width / bounds.width, y: box.minY + point.y * box.height / bounds.height)
        if let line = page.selectionForLine(at: onPage)?.string { onClick?(line) }
    }
}
