import AppKit
import SwiftUI
import TailorCore

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    /// The preview's share of the width, set by dragging the divider.
    @AppStorage("previewFraction") private var previewFraction = 0.58

    var body: some View {
        @Bindable var model = model
        Group {
            if let document = model.document {
                // One window for both documents: switching folds the CV's entries in the sidebar away
                // and the letter's versions in, while the editor and the preview fade over.
                NavigationSplitView {
                    Sidebar(document: document)
                        .navigationSplitViewColumnWidth(min: 200, ideal: 230)
                } detail: {
                    workspace {
                        editor(document)
                            .id(model.kind)
                            .transition(.opacity)
                    }
                }
                .toolbar { toolbar(document) }
                .sheet(isPresented: $model.showExport) { ExportSheet() }
            } else {
                Welcome()
            }
        }
        .navigationTitle(model.url?.lastPathComponent ?? "Tailor")
        .navigationSubtitle(subtitle)
    }

    /// What the selection shows: the template and the header are the same for both documents.
    @ViewBuilder
    private func editor(_ document: CVDocument) -> some View {
        switch (model.kind, model.selection) {
        case (_, .template?), (_, .profile?):
            EditView()
        case let (.letter, .letterVersion(hash)?):
            if let version = model.letterVersions.first(where: { $0.id == hash }) {
                LetterVersionView(version: version)
            } else {
                LetterView()
            }
        case (.letter, _):
            if document.project.hasLetter { LetterView() } else { NoLetter() }
        case (.cv, _) where model.mode == .edit:
            EditView()
        default:
            ToggleView(document: document)
        }
    }

    /// An editor and the preview next to it. The preview keeps its width when the editor changes; drag
    /// the divider to resize.
    private func workspace(@ViewBuilder editor: () -> some View) -> some View {
        let editor = editor()
        return GeometryReader { geometry in
            let total = geometry.size.width
            HStack(spacing: 0) {
                editor
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                    .overlay {
                        Color.clear
                            .frame(width: 9)
                            .contentShape(Rectangle())
                            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                            .gesture(DragGesture(coordinateSpace: .named("split")).onChanged {
                                previewFraction = 1 - $0.location.x / total
                            })
                    }
                PreviewPane()
                    .frame(width: max(min(total * previewFraction, total - 320), min(340, total - 320)))
            }
            .coordinateSpace(name: "split")
        }
    }

    /// How long the letter is.
    private var subtitle: String {
        guard let document = model.document, model.kind == .letter else { return "" }
        guard document.project.hasLetter else { return "No cover letter" }
        let body = AppModel.text(document.project.letter("body") ?? .null, document.languages[0])
        let words = body.split(whereSeparator: \.isWhitespace).count
        return "Cover letter · \(words == 1 ? "1 word" : "\(words) words")"
    }

    @ToolbarContentBuilder
    private func toolbar(_ document: CVDocument) -> some ToolbarContent {
        @Bindable var model = model
        // Which document, at the leading edge where it stays put; how to work on the CV in the middle.
        ToolbarItem(placement: .navigation) {
            Picker("Document", selection: Binding(get: { model.kind }, set: { model.show($0) })) {
                Text("CV").tag(DocumentKind.cv).help("The CV (⌘1, ⌘2)")
                Text("Cover Letter").tag(DocumentKind.letter).help("The cover letter, with the CV's header (⌘3)")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        ToolbarItem(placement: .principal) {
            if model.kind == .cv {
                Picker("Mode", selection: $model.mode) {
                    Text("Toggle").tag(AppModel.Mode.toggle).help("Quickly switch parts on and off (⌘1)")
                    Text("Edit").tag(AppModel.Mode.edit).help("Add and rewrite entries (⌘2)")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if let progress = model.translationProgress {
                HStack(spacing: 6) {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                    Text("Translating \(min(progress.done + 1, progress.total)) of \(progress.total)").font(.caption)
                    Button { model.stopTranslating() } label: { Image(systemName: "stop.circle") }
                        .buttonStyle(.borderless)
                        .help("Stop translating; what is translated stays")
                }
            }
            Button { openWindow(id: "history") } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                .help("History (⌘Y)")
            Button("Commit") { model.showCommit = true }
                .help("Save a version (⌘S)")
                .disabled(model.gitPrefix == nil)
                .popover(isPresented: $model.showCommit) { CommitPopover() }
            if model.exportSettings.keepUpdated {
                Label("Auto-export on", systemImage: "arrow.triangle.2.circlepath")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .foregroundStyle(.green)
                    .help("Exported PDFs are rebuilt on every change")
            }
            Button { model.showExport = true } label: {
                Label("Export", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .help("Export PDFs (⌘E)")
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let document: CVDocument

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section("Document") {
                if model.kind == .letter {
                    Label("Cover letter", systemImage: "envelope").tag(AppModel.Selection.letter)
                }
                Label("Template", systemImage: "paintpalette").tag(AppModel.Selection.template)
                Label("Header & contact", systemImage: "person.text.rectangle").tag(AppModel.Selection.profile)
            }
            if model.kind == .cv {
                sections
            } else {
                letterHistory
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                if model.kind == .cv {
                    Text("+ or ⌘N new entry")
                    Spacer()
                    Button("Sections…") { openWindow(id: "sections") }
                        .buttonStyle(.link)
                } else {
                    Text("Commit (⌘S) to keep a version")
                    Spacer()
                    Button("History…") { openWindow(id: "history") }
                        .buttonStyle(.link)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    /// The CV's sections with their entries.
    @ViewBuilder
    private var sections: some View {
        ForEach(document.sections) { section in
            Section {
                if section.isTabular {
                    ForEach(document.rows(section), id: \.["id"]) { row in
                        entry(EntryRef(section: section.id, id: row["id"] ?? ""), shown: CVDocument.isShown(row))
                    }
                }
            } header: {
                HStack {
                    Image(systemName: section.icon).foregroundStyle(Color(hex: section.color))
                    Text(section.title(document.languages[0])).lineLimit(1)
                    Spacer(minLength: 4)
                    if !section.show { Text("hidden").fontWeight(.regular) }
                    if section.isTabular {
                        Button { model.newEntry(in: section.id) } label: { Image(systemName: "plus") }
                            .buttonStyle(.borderless)
                            .help("New entry in \(section.title(document.languages[0]))")
                    }
                    ForEach(missingLanguages(section), id: \.self) { language in
                        Text("\(language.uppercased()) missing")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .background(.orange.opacity(0.35), in: Capsule())
                            .help("Translations are missing in this section")
                    }
                }
            }
        }
    }

    /// The committed versions of the cover letter, newest first, to read and copy from.
    private var letterHistory: some View {
        Section("Earlier versions") {
            if model.letterVersions.isEmpty {
                Text(model.gitPrefix == nil ? "Versions are kept once the project is in a git repository."
                     : "None yet. Each commit that changes the letter shows up here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
            ForEach(model.letterVersions) { version in
                VStack(alignment: .leading, spacing: 1) {
                    Text(version.version.subject).lineLimit(1).truncationMode(.tail)
                    Text(version.letter == nil ? "Letter removed" : version.version.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .help(version.version.subject)
                .tag(AppModel.Selection.letterVersion(version.id))
            }
        }
    }

    private func entry(_ ref: EntryRef, shown: Bool) -> some View {
        Text(document.label(ref))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .badge(shown ? nil : Text("hidden"))
            .foregroundStyle(shown ? .primary : .secondary)
            .tag(AppModel.Selection.entry(ref))
            .contextMenu {
                Button("Edit") { model.edit(ref) }
                Button("Move Up") { model.change { $0.moveRow(ref, by: -1) } }
                Button("Move Down") { model.change { $0.moveRow(ref, by: 1) } }
                Divider()
                Button("Delete", role: .destructive) {
                    if model.selection == .entry(ref) { model.selection = nil }
                    model.change { $0.removeRow(ref) }
                }
            }
    }

    private func missingLanguages(_ section: CVSection) -> [String] {
        document.languages.filter { language in
            document.missingTranslations(language).contains { $0.entry.section == section.id }
        }
    }
}

// MARK: - Commit

struct CommitPopover: View {
    @Environment(AppModel.self) private var model
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.uncommitted.isEmpty ? "No changes since the last version" : changedFiles(model.uncommitted.count))
                .font(.headline)
            TextField(model.defaultCommitMessage, text: $message, prompt: Text("Describe this version"))
                .frame(width: 360)
                .onSubmit(commit)
            HStack {
                Text("Includes on/off choices").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Commit", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.uncommitted.isEmpty)
            }
        }
        .padding()
    }

    private func commit() {
        guard !model.uncommitted.isEmpty else { return }
        Task { await model.commit(message) }
        model.showCommit = false
    }
}

// MARK: - Welcome

struct Welcome: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text").font(.system(size: 48)).foregroundStyle(.secondary)
            Text("Open a CV project").font(.title2.bold())
            Text("A project file (name.cv.json) lists the Typst template, its options and the sections of your CV with their data files.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            if let error = model.loadError {
                Text(error).foregroundStyle(.red).textSelection(.enabled).frame(maxWidth: 520)
            }
            Button("Open…") { model.openPanel() }
                .keyboardShortcut(.defaultAction)
            if model.typst == nil {
                Text("Typst not found. \(Typst.installHint)").font(.callout).foregroundStyle(.orange)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "1 changed file", "3 changed files"
func changedFiles(_ count: Int) -> String {
    count == 1 ? "1 changed file" : "\(count) changed files"
}
