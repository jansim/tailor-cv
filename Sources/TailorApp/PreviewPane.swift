import PDFKit
import SwiftUI
import TailorCore

/// The live preview: every language side by side, rendered by Typst after each change.
struct PreviewPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            Text("Click any part of a page to edit it")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                ForEach(model.languages, id: \.self) { language in
                    VStack(spacing: 5) {
                        HStack {
                            Text(Self.name(language)).fontWeight(.semibold)
                            Spacer()
                            if let pages = model.previews[language]?.pdf.pageCount {
                                Text(pages == 1 ? "1 page" : "\(pages) pages").foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption)
                        if let preview = model.previews[language] {
                            PDFPreview(pdf: preview.pdf) { model.edit(lineText: $0, language: language) }
                        } else {
                            Rectangle().fill(.background).overlay { if model.isRendering { ProgressView() } }
                        }
                    }
                }
            }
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

    private var status: some View {
        HStack(spacing: 8) {
            Circle().fill(model.isRendering ? .orange : model.renderError != nil ? .red : .green).frame(width: 7, height: 7)
            if model.isRendering {
                Text("Rendering…").fontWeight(.semibold)
                Text("Typst is compiling \(model.languages.count == 1 ? "the CV" : "every language")").foregroundStyle(.secondary)
            } else if model.renderError != nil {
                Text("Typst reported an error").fontWeight(.semibold)
            } else if let at = model.renderedAt, let time = model.renderTime {
                Text("Up to date").fontWeight(.semibold)
                Text("Rendered in \(time.formatted(.units(allowed: [.milliseconds]))) · \(at.formatted(date: .omitted, time: .standard))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !model.previews.isEmpty {
                Text("PDF size").foregroundStyle(.secondary)
                Text(model.languages.compactMap { language in
                    model.previews[language].map { "\(language.uppercased()) \(ByteCountFormatter.string(fromByteCount: Int64($0.data.count), countStyle: .file))" }
                }.joined(separator: " · "))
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

/// A PDF shown page after page, scaled to fit the width, that reports the text of the line clicked.
struct PDFPreview: NSViewRepresentable {
    let pdf: PDFDocument
    let onClick: (String) -> Void

    final class View: PDFView {
        var onClick: ((String) -> Void)?

        /// Shows a whole page, the next one a scroll away.
        override func layout() {
            super.layout()
            guard let page = document?.page(at: 0) else { return }
            let size = page.bounds(for: displayBox).size
            let scale = min((bounds.width - 12) / size.width, (bounds.height - 12) / size.height)
            if scale > 0.05, abs(scaleFactor - scale) > 0.001 { scaleFactor = scale }
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if let page = page(for: point, nearest: false),
               let line = page.selectionForLine(at: convert(point, to: page))?.string {
                onClick?(line)
            }
            super.mouseDown(with: event)
        }
    }

    func makeNSView(context: Context) -> View {
        let view = View()
        view.autoScales = false
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        view.pageShadowsEnabled = true
        return view
    }

    func updateNSView(_ view: View, context: Context) {
        view.onClick = onClick
        guard view.document !== pdf else { return }
        // Stay on the same page when a new render replaces the document.
        let index = view.currentPage.flatMap { view.document?.index(for: $0) }
        view.document = pdf
        view.needsLayout = true
        if let index, let page = pdf.page(at: min(index, pdf.pageCount - 1)) { view.go(to: page) }
    }
}
