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

    private var pages: some View {
        PreviewPages(columns: languages.map { .init(language: $0, pdf: model.preview($0)?.pdf) }) { line, language in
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
