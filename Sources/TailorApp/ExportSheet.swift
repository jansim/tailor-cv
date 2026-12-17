import AppKit
import SwiftUI
import TailorCore

/// Exports the CV and the cover letter in the chosen languages as PDFs, remembered per project for next time.
struct ExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var export = AppSettings.Export()
    @State private var message = ""
    @State private var error: String?
    @State private var isExporting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(hasLetter ? "Export CV & Cover Letter" : "Export CV").font(.title2.bold())
                Text("Every language uses the same template and the same parts you switched on.")
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 14) {
                ForEach(model.languages, id: \.self) { language in
                    languageCard(language)
                }
            }
            if let problems = problemSummary {
                Label(problems, systemImage: "xmark.octagon")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            if let missing = missingSummary {
                HStack(alignment: .firstTextBaseline) {
                    Label(missing, systemImage: "exclamationmark.triangle")
                    Spacer()
                    if model.translator.isAvailable, let document = model.document {
                        let tasks = export.languages.flatMap { document.translationTasks(into: $0) }
                        if model.translationProgress != nil {
                            ProgressView().controlSize(.small)
                        } else if !tasks.isEmpty {
                            Button("Translate") { model.translate(tasks) }
                                .help("Fill in the missing translations with Apple Intelligence, on this Mac. Check them before you send the CV.")
                        }
                    }
                }
                .foregroundStyle(.orange)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Save to").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    HStack {
                        Text(export.folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "No folder chosen")
                            .lineLimit(1).truncationMode(.head)
                        Spacer()
                        Button("Choose…", action: chooseFolder)
                    }
                }
                if hasLetter {
                    GridRow {
                        Text("Cover letter").foregroundStyle(.secondary)
                        Toggle("Export the cover letter too", isOn: $export.includesLetter)
                    }
                }
                GridRow {
                    Text("Keep updated").foregroundStyle(.secondary)
                    Toggle("Rebuild these PDFs automatically whenever the CV changes", isOn: $export.keepUpdated)
                }
                if model.gitPrefix != nil {
                    GridRow {
                        Text("History").foregroundStyle(.secondary)
                        Toggle("Save this version to history, so I can see later what I sent", isOn: $export.commit)
                    }
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        TextField("", text: $message, prompt: Text("e.g. Sent to Max Planck, \(Date().formatted(.dateTime.month().year()))"))
                            .disabled(!export.commit)
                    }
                }
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled)
            }
            HStack {
                Text("Remembered for next time").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                let count = export.languages.count * (hasLetter && export.includesLetter ? 2 : 1)
                Button(count == 1 ? "Export PDF" : "Export \(count) PDFs", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(export.languages.isEmpty || export.folder == nil || isExporting)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(24)
        .frame(width: hasLetter ? 720 : 640)
        .onAppear { export = model.exportSettings }
        .onChange(of: export) { model.exportSettings = export }
    }

    private func languageCard(_ language: String) -> some View {
        let on = Binding(get: { export.languages.contains(language) }, set: { include in
            export.languages = model.languages.filter { $0 == language ? include : export.languages.contains($0) }
        })
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: on) {
                HStack {
                    Text(PreviewPane.name(language)).fontWeight(.semibold)
                    Spacer()
                    if !hasLetter, let pages = model.previews[.cv]?[language]?.pdf.pageCount {
                        Text(pages == 1 ? "1 page" : "\(pages) pages").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            let kinds = hasLetter ? DocumentKind.allCases : [.cv]
            HStack(alignment: .top, spacing: 10) {
                ForEach(kinds, id: \.self) { kind in
                    let pdf = model.previews[kind]?[language]?.pdf
                    VStack(spacing: 4) {
                        if let page = pdf?.page(at: 0) {
                            Image(nsImage: page.thumbnail(of: NSSize(width: 260, height: 368), for: .mediaBox))
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(height: 180)
                                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                        }
                        if hasLetter, let pages = pdf?.pageCount {
                            Text("\(kind == .cv ? "CV" : "Letter") · \(pages == 1 ? "1 page" : "\(pages) pages")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(kind == .letter && !export.includesLetter ? 0.4 : 1)
                }
            }
            ForEach(kinds, id: \.self) { kind in
                let name = kind == .cv ? language : "letter-" + language
                TextField(kind == .cv ? "File name" : "Letter file name",
                          text: Binding(get: { export.names[name] ?? "" }, set: { export.names[name] = $0 }))
                    .font(.callout.monospaced())
                    .disabled(kind == .letter && !export.includesLetter)
            }
        }
        .padding(12)
        .opacity(on.wrappedValue ? 1 : 0.6)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private var hasLetter: Bool { model.document?.project.hasLetter ?? false }

    /// Problems in the project's files, one per line, e.g. "data/work.csv: rows 2 and 3 have the same id “acme”".
    private var problemSummary: String? {
        guard let problems = model.document?.problems, !problems.isEmpty else { return nil }
        return problems.map(\.description).joined(separator: "\n")
    }

    /// "1 German translation is missing in Internships (Institute for Applied Things)."
    private var missingSummary: String? {
        guard let document = model.document else { return nil }
        let lines = export.languages.compactMap { language -> String? in
            let missing = document.missingTranslations(language)
            let inLetter = hasLetter && export.includesLetter ? document.missingLetterTranslations(language).map(\.label) : []
            guard !missing.isEmpty || !inLetter.isEmpty else { return nil }
            let places = Set(missing.map(\.entry)).map { ref in
                "\(document.section(ref.section)?.title(document.languages[0]) ?? ref.section) (\(document.label(ref)))"
            }.sorted() + (inLetter.isEmpty ? [] : ["the cover letter (\(inLetter.joined(separator: ", ")))"])
            let name = Locale.current.localizedString(forLanguageCode: language) ?? language.uppercased()
            let total = missing.count + inLetter.count
            let count = total == 1 ? "1 \(name) translation is" : "\(total) \(name) translations are"
            return "\(count) missing in \(places.joined(separator: ", ")). They stay empty in that PDF."
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { export.folder = url.path }
    }

    private func run() {
        model.exportSettings = export
        isExporting = true
        Task {
            do {
                let note = message.isEmpty ? "Export " + export.languages.map { $0.uppercased() }.joined(separator: " + ") + " PDFs" : message
                try await model.export(commitMessage: export.commit && model.gitPrefix != nil ? note : nil)
                dismiss()
            } catch {
                self.error = "\(error)"
            }
            isExporting = false
        }
    }
}
