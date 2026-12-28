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
            Switch(selection: Binding(get: { model.kind }, set: { model.show($0) }), options: [
                (.cv, "CV", "doc.text", "The CV (⌘1, ⌘2)"),
                (.letter, "Cover Letter", "envelope", "The cover letter, with the CV's header (⌘3)"),
            ])
            .accessibilityLabel("Document")
        }
        ToolbarItem(placement: .principal) {
            if model.kind == .cv {
                Switch(selection: $model.mode, options: [
                    (.toggle, "Toggle", "checklist", "Quickly switch parts on and off (⌘1)"),
                    (.edit, "Edit", "pencil", "Add and rewrite entries (⌘2)"),
                ])
                .accessibilityLabel("Mode")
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

/// A switch between a few choices, each with an icon and a title, like a segmented control: the
/// system's shows either an icon or a title in each segment, never both.
struct Switch<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(value: Value, title: String, symbol: String, help: String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i], selected = option.value == selection
                Button { selection = option.value } label: {
                    Label(option.title, systemImage: option.symbol)
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(selected ? .primary : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(selected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(option.help)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .fixedSize()
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let document: CVDocument
    @FocusState private var searchFocused: Bool

    private var query: String { model.search }
    private var words: [String] { Search.words(query) }

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            if words.isEmpty || Search.matches(words, in: ["Document", "Cover letter", "Template", "Header & contact"]) {
                // Template and header first, where they stay when switching between the documents.
                Section("Document") {
                    Label("Template", systemImage: "paintpalette").tag(AppModel.Selection.template)
                    Label("Header & contact", systemImage: "person.text.rectangle").tag(AppModel.Selection.profile)
                    if model.kind == .letter {
                        Label("Cover letter", systemImage: "envelope").tag(AppModel.Selection.letter)
                    }
                }
            }
            if model.kind == .cv {
                sections
            } else {
                letterHistory
            }
            if !words.isEmpty && nothingFound {
                Text(model.kind == .cv ? "No entry contains “\(query)”." : "No earlier version contains “\(query)”.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
        }
        .searchable(text: $model.search, placement: .sidebar,
                    prompt: model.kind == .cv ? "Find an entry" : "Find a version")
        .modifier(SearchFocus(focused: $searchFocused))
        .onChange(of: model.findRequest) { searchFocused = true }
        .safeAreaInset(edge: .bottom) {
            HStack {
                if model.kind == .cv {
                    Spacer()
                    Button("Sections…") { openWindow(id: "sections") }
                        .buttonStyle(.link)
                } else {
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

    /// The sections with entries that match the search, and those entries. Without a search, every
    /// section, also a hidden one, with its entries that are in the CV.
    private var found: [(section: CVSection, entries: [EntryRef])] {
        document.sections.compactMap { section in
            let entries = document.listedEntries(section, matching: query)
            let headingMatches = Search.matches(words, in: document.languages.map(section.title))
            return entries.isEmpty && !headingMatches ? nil : (section, entries)
        }
    }

    private var nothingFound: Bool {
        model.kind == .cv ? found.isEmpty : !model.letterVersions.isEmpty && foundVersions.isEmpty
    }

    /// The CV's sections with their entries.
    @ViewBuilder
    private var sections: some View {
        ForEach(found, id: \.section.id) { found in
            let section = found.section
            Section {
                ForEach(found.entries, id: \.self) { ref in
                    entry(ref, shown: document.isInCV(ref))
                        .dropLine(.section(section.id), spacing: 8, edges: ref == found.entries.last ? .bottom : [])
                }
                .onMove { from, to in
                    // Goes by the entries listed, as hidden ones between them are not.
                    guard let from = from.first, from != to, from + 1 != to else { return }
                    let target = found.entries[from < to ? to - 1 : to]
                    model.change { $0.moveRow(found.entries[from], to: target) }
                }
            } header: {
                HStack {
                    Group {
                        Image(systemName: section.icon).foregroundStyle(Color(hex: section.color))
                        Text(section.title(document.languages[0])).lineLimit(1)
                    }
                    .opacity(section.show ? 1 : 0.6)
                    .dragSource(.section(section.id), title: section.title(document.languages[0]))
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
                .dropTarget(.section(section.id))
                // Below the section means below its last entry.
                .dropLine(.section(section.id), spacing: 2, edges: found.entries.isEmpty ? .all : .top)
            }
        }
    }

    /// The versions of the letter whose subject or text has every word of the search.
    private var foundVersions: [LetterVersion] {
        guard !words.isEmpty else { return model.letterVersions }
        return model.letterVersions.filter {
            Search.matches(words, in: [$0.version.subject] + Search.strings(in: $0.letter))
        }
    }

    /// The committed versions of the cover letter, newest first, to read and copy from.
    private var letterHistory: some View {
        Section("Earlier versions") {
            if model.letterVersions.isEmpty {
                Text(model.gitPrefix == nil ? "The project isn't in a git repository."
                     : "None yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
            ForEach(foundVersions) { version in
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

/// Puts the keyboard focus in a search field when asked; only macOS 15 can.
private struct SearchFocus: ViewModifier {
    var focused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.searchFocused(focused)
        } else {
            content
        }
    }
}

// MARK: - Commit

struct CommitPopover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var message = ""
    @State private var files: [FileChange] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.uncommitted.isEmpty ? "No changes since the last version" : changedFiles(model.uncommitted.count))
                    .font(.headline)
                Spacer()
                if !model.uncommitted.isEmpty {
                    Button("Show Changes…") {
                        model.showCommit = false
                        openWindow(id: "history")
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("What changed, field by field, in the History window")
                }
            }
            if !files.isEmpty {
                fileList
            }
            TextField(model.defaultCommitMessage, text: $message, prompt: Text("Describe this version"))
                .frame(width: 360)
                .onSubmit(commit)
            HStack {
                Spacer()
                Button("Commit", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.uncommitted.isEmpty)
            }
        }
        .padding()
        // Again when a file changes while the popover is open.
        .task(id: FilesKey(uncommitted: model.uncommitted, document: model.document)) {
            files = await model.fileChanges().sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
    }

    private struct FilesKey: Equatable {
        var uncommitted: [String]
        var document: CVDocument?
    }

    /// The changed files, each with what happened to it and its lines added and removed.
    @ViewBuilder
    private var fileList: some View {
        let list = VStack(alignment: .leading, spacing: 4) {
            ForEach(files, id: \.path) { file in
                HStack(spacing: 6) {
                    Image(systemName: Self.symbol(file.kind))
                        .foregroundStyle(Self.color(file.kind))
                        .help(Self.word(file.kind))
                    Text(file.path).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    lineCounts(added: file.added, removed: file.removed)
                }
            }
        }
        .font(.callout)
        .frame(width: 344, alignment: .leading)
        Group {
            if files.count > 8 {
                ScrollView { list }.frame(height: 8 * 21)
            } else {
                list
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        let added = files.compactMap(\.added).reduce(0, +)
        let removed = files.compactMap(\.removed).reduce(0, +)
        if files.count > 1 && added + removed > 0 {
            HStack(spacing: 4) {
                Text("In all").foregroundStyle(.secondary)
                lineCounts(added: added, removed: removed)
            }
            .font(.caption)
        }
    }

    /// "+3 −1", in green and red; nothing for a binary file.
    private func lineCounts(added: Int?, removed: Int?) -> some View {
        HStack(spacing: 4) {
            if let added, added > 0 { Text("+\(added)").foregroundStyle(.green) }
            if let removed, removed > 0 { Text("−\(removed)").foregroundStyle(.red) }
        }
        .monospacedDigit()
        .help([added.map { $0 == 1 ? "1 line added" : "\($0) lines added" },
               removed.map { $0 == 1 ? "1 line removed" : "\($0) lines removed" }].compactMap { $0 }.joined(separator: ", "))
    }

    private static func symbol(_ kind: FileChange.Kind) -> String {
        switch kind {
        case .added: "plus.circle.fill"
        case .modified: "pencil.circle.fill"
        case .deleted: "minus.circle.fill"
        }
    }

    private static func color(_ kind: FileChange.Kind) -> Color {
        switch kind {
        case .added: .green
        case .modified: .orange
        case .deleted: .red
        }
    }

    private static func word(_ kind: FileChange.Kind) -> String {
        switch kind {
        case .added: "New"
        case .modified: "Changed"
        case .deleted: "Deleted"
        }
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
            Text("Choose a project file (name.cv.json).")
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
