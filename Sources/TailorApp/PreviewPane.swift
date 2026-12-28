import PDFKit
import SwiftUI
import TailorCore

/// The live preview of the CV or the cover letter: every language side by side, rendered by Typst after
/// each change.
struct PreviewPane: View {
    @Environment(AppModel.self) private var model
    /// The one language to show, or "" for all of them.
    @AppStorage("previewLanguage") private var only = ""

    private var languages: [String] { model.languages.contains(only) ? [only] : model.languages }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                if model.kind == .cv {
                    Text("Click a part of a page to find it")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.languages.count > 1 {
                    Picker("Languages", selection: $only) {
                        ForEach(model.languages, id: \.self) { Text($0.uppercased()).tag($0) }
                        Text(model.languages.count == 2 ? "Both" : "All").tag("")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
            }
            HStack(spacing: 12) {
                ForEach(languages, id: \.self) { language in
                    HStack {
                        Text(Self.name(language)).fontWeight(.semibold)
                        Spacer()
                        if let pages = model.preview(language)?.pdf.pageCount {
                            Text(pages == 1 ? "1 page" : "\(pages) pages").foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                }
            }
            // The CV's pages and the letter's fade over when switching.
            pages
                .id(model.kind)
                .transition(.opacity)
                .overlay(alignment: .bottom) {
                    if let error = model.renderError {
                        ScrollView {
                            Text(error).font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 180)
                        .padding(10)
                        .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            Divider()
            status
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// The languages' pages side by side in one scroll view, each page whole and a scroll away from the next.
    private var pages: some View {
        GeometryReader { geometry in
            let pdfs = languages.map { model.preview($0)?.pdf }
            let first = pdfs.lazy.compactMap { $0?.page(at: 0) }.first
            let size = first?.bounds(for: .cropBox).size ?? CGSize(width: 595, height: 842)
            let column = (geometry.size.width - CGFloat(languages.count - 1) * 12) / CGFloat(languages.count)
            let width = max(min(column, (geometry.size.height - 8) * size.width / size.height), 50)
            let count = max(pdfs.map { $0?.pageCount ?? 0 }.max() ?? 0, 1)
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(0..<count, id: \.self) { index in
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(languages, id: \.self) { language in
                                let pdf = model.preview(language)?.pdf
                                Group {
                                    if let pdf, index < pdf.pageCount, let page = pdf.page(at: index) {
                                        PDFPageView(page: page) { model.select(lineText: $0, language: language) }
                                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                                    } else if pdf == nil, index == 0 {
                                        Rectangle().fill(.background).overlay { if model.isRendering { ProgressView() } }
                                    } else {
                                        Color.clear
                                    }
                                }
                                .frame(width: width, height: width * size.height / size.width)
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var status: some View {
        HStack(spacing: 8) {
            Circle().fill(model.isRendering ? .orange : model.renderError != nil ? .red : .green).frame(width: 7, height: 7)
            if model.isRendering {
                Text("Rendering…").fontWeight(.semibold)
                Text("Typst is compiling \(model.languages.count == 1 ? "the documents" : "every language")").foregroundStyle(.secondary)
            } else if model.renderError != nil {
                Text("Typst reported an error").fontWeight(.semibold)
            } else if let at = model.renderedAt, let time = model.renderTime {
                Text("Up to date").fontWeight(.semibold)
                Text("Rendered in \(time.formatted(.units(allowed: [.milliseconds]))) · \(at.formatted(date: .omitted, time: .standard))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.previews[model.kind] != nil {
                Text("PDF size").foregroundStyle(.secondary)
                Text(model.languages.compactMap { language in
                    model.preview(language).map { "\(language.uppercased()) \(ByteCountFormatter.string(fromByteCount: Int64($0.data.count), countStyle: .file))" }
                }.joined(separator: " · "))
                Button("Show in Finder", systemImage: "folder") { model.revealPreviews() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Show the latest PDFs in the Finder")
            }
        }
        .font(.caption)
        .monospacedDigit()
    }

    /// A language's name in itself: "English", "Deutsch".
    static func name(_ language: String) -> String {
        Locale(identifier: language).localizedString(forLanguageCode: language)?.capitalized ?? language.uppercased()
    }
}

/// A PDF page drawn to fit the view, that reports the text of the line clicked.
struct PDFPageView: NSViewRepresentable {
    let page: PDFPage
    let onClick: (String) -> Void

    final class View: NSView {
        var page: PDFPage? { didSet { needsDisplay = true } }
        var onClick: ((String) -> Void)?

        private var box: CGRect { page?.bounds(for: .cropBox) ?? .zero }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.setFill()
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

    func makeNSView(context: Context) -> View { View() }

    func updateNSView(_ view: View, context: Context) {
        view.onClick = onClick
        if view.page !== page { view.page = page }
    }
}
