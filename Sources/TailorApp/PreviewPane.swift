import SwiftUI
import TailorCore

/// The live preview of the CV or the cover letter: every language side by side, rendered by Typst after
/// each change.
struct PreviewPane: View {
    @Environment(AppModel.self) private var model
    /// The one language to show, or "" for all of them.
    @AppStorage("previewLanguage") private var only = ""
    @State private var zoom = PreviewZoom()

    private var languages: [String] { model.languages.contains(only) ? [only] : model.languages }

    var body: some View {
        VStack(spacing: 8) {
            toolbar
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

    private var toolbar: some View {
        HStack(spacing: 12) {
            ForEach(languages, id: \.self) { language in
                HStack(spacing: 6) {
                    Text(Self.name(language)).fontWeight(.semibold)
                    if let pages = model.preview(language)?.pdf.pageCount {
                        Text(pages == 1 ? "1 page" : "\(pages) pages").foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom.zoomOut() }
                    .help("Zoom out")
                    .disabled(!zoom.canZoomOut)
                Button("Reset Zoom", systemImage: "1.magnifyingglass") { zoom.reset() }
                    .help("Reset zoom")
                    .disabled(zoom.magnification == 1)
                Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom.zoomIn() }
                    .help("Zoom in")
                    .disabled(!zoom.canZoomIn)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .fixedSize()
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
    }

    private var pages: some View {
        PreviewPages(columns: languages.map { .init(language: $0, pdf: model.preview($0)?.pdf) }, zoom: zoom) { line, language in
            model.select(lineText: line, language: language)
        }
        .overlay {
            if model.isRendering && languages.allSatisfy({ model.preview($0) == nil }) { ProgressView() }
        }
    }

    private var status: some View {
        HStack(spacing: 8) {
            Circle().fill(model.isRendering ? .orange : model.renderError != nil ? .red : .green).frame(width: 7, height: 7)
            if model.isRendering {
                Text("Rendering…").fontWeight(.semibold)
            } else if model.renderError != nil {
                Text("Typst reported an error").fontWeight(.semibold)
            } else if let at = model.renderedAt, let time = model.renderTime {
                Text("Up to date").fontWeight(.semibold)
                Text("Rendered in \(time.formatted(.units(allowed: [.milliseconds]))) · \(at.formatted(date: .omitted, time: .standard))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.previews[model.kind] != nil {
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
