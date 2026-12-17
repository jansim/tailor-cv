import AppKit
import Observation
import PDFKit
import SwiftUI
import TailorCore

@Observable
@MainActor
final class AppModel {
    static let shared = AppModel()

    let settings = AppSettings()

    enum Mode: Hashable { case toggle, edit }

    enum Selection: Hashable {
        case template, profile
        case entry(EntryRef)
    }

    // MARK: State

    private(set) var url: URL?
    private(set) var document: CVDocument?
    private(set) var loadError: String?
    var mode: Mode = .toggle
    var selection: Selection?

    private(set) var typst: Tool?
    private(set) var git: Tool?
    private(set) var typstVersion: String?
    private(set) var gitVersion: String?

    struct Preview {
        var pdf: PDFDocument
        var data: Data
    }

    private(set) var previews: [String: Preview] = [:]
    private(set) var renderError: String?
    private(set) var isRendering = false
    private(set) var renderedAt: Date?
    private(set) var renderTime: Duration?

    /// The project folder's path in its git repository, nil when it isn't in one.
    private(set) var gitPrefix: String?
    private(set) var uncommitted: [String] = []
    private(set) var versions: [Version] = []
    private(set) var upstream: String?
    private(set) var unpushed: Int?
    /// Versions on the remote not pulled yet, as of the last fetch.
    private(set) var unpulled: Int?
    /// Fetching, pulling or pushing.
    private(set) var isSyncing = false
    private(set) var gitError: String?
    var showCommit = false
    var showExport = false

    /// Texts being translated, and how far a run got: done of total.
    private(set) var translating: Set<TranslationTarget> = []
    private(set) var translationProgress: (done: Int, total: Int)?
    private(set) var translationError: String?
    /// Whether the on-device model can translate, checked when the app becomes active.
    private(set) var translator = Translator.status

    private var history = UndoHistory<CVDocument>()
    private var saveTask: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    /// Counts up when translating stops, so runs that started before end without changing anything.
    private var translationRun = 0
    private var renderTask: Task<Void, Never>?
    private var loadedAt = Date.distantPast

    var folder: URL? { url?.deletingLastPathComponent() }
    var languages: [String] { document?.languages ?? [] }

    init() {
        locateTools()
        if settings.reopenLastProject, let last = settings.lastProject, FileManager.default.fileExists(atPath: last.path) {
            open(last)
        }
    }

    // MARK: Opening

    func openPanel() {
        let panel = NSOpenPanel()
        panel.message = "Choose a CV project file (name.cv.json)"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        stopTranslating()
        flushSave()
        self.url = url
        settings.lastProject = url
        selection = nil
        previews = [:]
        reload()
        loadExportSettings()
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    private func reload() {
        guard let url else { return }
        do {
            document = try CVDocument(url: url)
            loadError = nil
        } catch {
            document = nil
            loadError = "\(url.lastPathComponent): \(error)"
        }
        loadedAt = Date()
        // Undoing would write the files as they were before, over what was loaded now.
        history.clear()
        if case let .entry(ref)? = selection, document?.row(ref) == nil { selection = nil }
        render()
        refreshGit()
    }

    /// Reloads when a file was changed in another app, e.g. the project file in a text editor.
    func reloadIfChangedOnDisk() {
        guard let document, let folder, saveTask == nil, document.changed.isEmpty else { return }
        let modified = document.paths.compactMap {
            try? folder.appendingPathComponent($0).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        if modified.contains(where: { $0 > loadedAt }) { reload() } else { refreshGit() }
    }

    func locateTools() {
        typst = Tool.locate("typst", custom: settings.typstPath)
        git = Tool.locate("git", custom: settings.gitPath)
        Task {
            typstVersion = await typst?.version()
            gitVersion = await git?.version()
        }
    }

    // MARK: Editing

    /// Changes the document; it is saved and rendered once changes stop for a moment. Changes with the
    /// same `undoKey` in quick succession, like typing in one field, are undone in one step.
    func change(undoKey: String? = nil, _ edit: (inout CVDocument) -> Void) {
        guard let before = document else { return }
        var document = before
        edit(&document)
        guard document != before else { return }
        history.record(before, key: undoKey)
        apply(document)
    }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    func undo() { step { $0.undo($1) } }
    func redo() { step { $0.redo($1) } }

    /// Goes back or forward in the history, past steps that changed nothing in the end (typing
    /// something and deleting it again).
    private func step(_ move: (inout UndoHistory<CVDocument>, CVDocument) -> CVDocument?) {
        guard var document else { return }
        while let target = move(&history, document) {
            let same = target.hasSameContent(as: document)
            document.restore(target)
            if !same { break }
        }
        apply(document)
        if case let .entry(ref)? = selection, document.row(ref) == nil { selection = nil }
    }

    /// Makes `document` the current one, to be saved and rendered once changes stop for a moment.
    private func apply(_ document: CVDocument) {
        guard document != self.document else { return }
        self.document = document
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(settings.renderDelay))
            guard !Task.isCancelled else { return }
            saveTask = nil
            save()
            render()
        }
    }

    /// A binding to a cell of a row, saved as it is edited.
    func binding(_ ref: EntryRef, _ column: String) -> Binding<String> {
        Binding(get: { self.document?.row(ref)?[column] ?? "" },
                set: { value in self.change(undoKey: "row \(ref.section) \(ref.id) \(column)") { $0.set(ref, column, value) } })
    }

    func highlightBinding(_ ref: EntryRef, _ index: Int, _ column: String) -> Binding<String> {
        Binding(get: { self.document?.highlights(ref).first { $0.index == index }?.row[column] ?? "" },
                set: { value in
                    // Typing in a field is one step; ticking a checkbox twice is two.
                    let key = column == "show" ? nil : "highlight \(ref.section) \(index) \(column)"
                    self.change(undoKey: key) { $0.setHighlight(ref, index: index, column, value) }
                })
    }

    func shownBinding(_ ref: EntryRef) -> Binding<Bool> {
        Binding(get: { self.document?.row(ref).map(CVDocument.isShown) ?? false },
                set: { value in self.change { $0.setShown(ref, value) } })
    }

    func profileShownBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { self.document?.project.isProfileShown(key) ?? false },
                set: { value in self.change { $0.project.setProfileShown(key, value) } })
    }

    func sectionShownBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { self.document?.section(id)?.show ?? false },
                set: { value in self.change { $0.updateSection(id) { $0.show = value } } })
    }

    func newEntry() {
        let sectionID: String? = switch selection {
        case let .entry(ref)?: ref.section
        default: document?.sections.first { $0.isTabular && $0.layout != .text }?.id
        }
        guard let sectionID else { return }
        var ref: EntryRef?
        change { ref = $0.addRow(to: sectionID) }
        if let ref {
            selection = .entry(ref)
            mode = .edit
        }
    }

    func edit(_ ref: EntryRef) {
        selection = .entry(ref)
        mode = .edit
    }

    /// Selects the entry whose text is on a line of a preview page, in either mode: clicking a page
    /// shows that entry's checkboxes in Toggle mode and its form in Edit mode.
    func select(lineText: String, language: String) {
        guard let document else { return }
        let line = Self.plain(lineText)
        guard line.count >= 3 else { return }
        func matches(_ value: String?) -> Bool {
            let value = Self.plain(value ?? "")
            return value.count >= 3 && (line.contains(value) || value.contains(line))
        }
        for section in document.sections where section.show && section.isTabular {
            for row in document.rows(section) where CVDocument.isShown(row) {
                let ref = EntryRef(section: section.id, id: row["id"] ?? "")
                let cells = section.fields.map { row[$0.column(language)] }
                    + document.highlights(ref).map { $0.row["text_\(language)"] }
                if cells.contains(where: matches) { selection = .entry(ref); return }
            }
        }
        if document.project.profile.contains(where: { matches(Self.text($0.value, language)) }) {
            selection = .profile
        }
    }

    /// Text without Typst markup characters and with single spaces, for comparing with PDF text.
    private static func plain(_ s: String) -> String {
        s.filter { !"*_\\".contains($0) }.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    static func text(_ value: JSON, _ language: String) -> String {
        value.string ?? value[language]?.string ?? ""
    }

    // MARK: Translating

    func checkTranslator() {
        translator = Translator.status
    }

    /// Translates texts one after another with the on-device model, putting each in place as soon as
    /// it is done, so the preview fills in. Texts already being translated are skipped; a run that is
    /// still going gets the others added.
    func translate(_ tasks: [TranslationTask]) {
        let tasks = tasks.filter { !translating.contains($0.target) }
        guard !tasks.isEmpty else { return }
        checkTranslator()
        guard translator.isAvailable else {
            if case let .unavailable(reason) = translator { translationError = reason }
            return
        }
        translating.formUnion(tasks.map(\.target))
        translationError = nil
        let previous = translationTask, run = translationRun
        let progress = translationProgress ?? (0, 0)
        translationProgress = (progress.done, progress.total + tasks.count)
        translationTask = Task {
            await previous?.value
            for task in tasks {
                guard run == translationRun else { return }
                do {
                    let text = try await Translator.translate(task)
                    guard run == translationRun else { return }
                    change { $0.apply(task, text) }
                } catch {
                    guard run == translationRun else { return }
                    translationError = "\(error)"
                }
                translating.remove(task.target)
                translationProgress?.done += 1
            }
            if translating.isEmpty { translationProgress = nil }
        }
    }

    /// Stops translating; what was translated so far stays.
    func stopTranslating() {
        translationRun += 1
        translationTask?.cancel()
        translationTask = nil
        translating = []
        translationProgress = nil
    }

    func dismissTranslationError() {
        translationError = nil
    }

    /// The missing texts of an entry, of the profile, or (both nil) of the whole CV, in every language.
    func translationTasks(entry: EntryRef? = nil, profile: Bool = false) -> [TranslationTask] {
        document?.translationTasks(entry: entry, profile: profile) ?? []
    }

    // MARK: Saving and rendering

    private func save() {
        guard var document, let folder, !document.changed.isEmpty else { return }
        do {
            try document.save(to: folder)
            self.document = document
            loadedAt = Date()
            refreshGit()
        } catch {
            renderError = "Could not save: \(error.localizedDescription)"
        }
    }

    /// Saves pending changes now, e.g. before committing or quitting.
    func flushSave() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        save()
    }

    /// Renders every language, replacing an older render that is still running.
    @discardableResult
    func render() -> Task<Void, Never>? {
        renderTask?.cancel()
        guard let document, let folder else { return nil }
        guard let typst else {
            renderError = "Typst not found. \(Typst.installHint)"
            return nil
        }
        isRendering = true
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("tailor-\(UUID().uuidString)")
        let task = Task {
            let start = ContinuousClock.now
            defer { try? FileManager.default.removeItem(at: output) }
            do {
                let pdfs = try await Typst(tool: typst).compileAll(
                    project: document.project, fileName: document.fileName, folder: folder,
                    languages: document.languages, into: output, name: { "\($0).pdf" })
                guard !Task.isCancelled else { return }
                var previews: [String: Preview] = [:]
                for (language, url) in pdfs {
                    let data = try Data(contentsOf: url)
                    if let pdf = PDFDocument(data: data) { previews[language] = Preview(pdf: pdf, data: data) }
                }
                self.previews = previews
                renderError = nil
                renderTime = ContinuousClock.now - start
                renderedAt = Date()
                autoExport()
            } catch {
                guard !Task.isCancelled else { return }
                renderError = "\(error)"
            }
            isRendering = false
        }
        renderTask = task
        return task
    }

    // MARK: Export

    /// Where and how the open project is exported, remembered per project.
    var exportSettings = AppSettings.Export() {
        didSet { if let url, exportSettings != oldValue { settings.setExport(exportSettings, for: url) } }
    }

    private func loadExportSettings() {
        guard let url else { return }
        var export = settings.export(for: url)
        if export.languages.isEmpty { export.languages = languages }
        for language in languages where export.names[language] == nil {
            export.names[language] = "\(CVDocument.baseName(url.lastPathComponent))-\(language).pdf"
        }
        exportSettings = export
    }

    /// Writes the PDFs of the chosen languages into the export folder, and commits if asked to.
    func export(commitMessage: String?) async throws {
        let export = exportSettings
        guard let folder = export.folder.map({ URL(fileURLWithPath: $0, isDirectory: true) }) else { return }
        flushSave()
        await render()?.value
        if let renderError { throw Tool.Failure(description: renderError) }
        var written: [URL] = []
        for language in export.languages {
            guard let data = previews[language]?.data, let name = export.names[language] else { continue }
            let file = folder.appendingPathComponent(name)
            try data.write(to: file, options: .atomic)
            written.append(file)
        }
        if let commitMessage { await commit(commitMessage) }
        NSWorkspace.shared.activateFileViewerSelecting(written)
    }

    /// Keeps exported PDFs up to date after each render, when the export asks for it.
    private func autoExport() {
        let export = exportSettings
        guard export.keepUpdated, let folder = export.folder else { return }
        for language in export.languages {
            if let data = previews[language]?.data, let name = export.names[language] {
                try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name), options: .atomic)
            }
        }
    }

    // MARK: Git

    private var gitRepository: Git? {
        guard let git, let folder else { return nil }
        return Git(tool: git, folder: folder)
    }

    func refreshGit() {
        guard let repo = gitRepository else { gitPrefix = nil; upstream = nil; return }
        Task {
            gitPrefix = await repo.prefix()
            guard gitPrefix != nil else {
                versions = []; uncommitted = []; upstream = nil; unpushed = nil; unpulled = nil
                return
            }
            uncommitted = (try? await repo.changedFiles()) ?? []
            versions = (try? await repo.log()) ?? []
            upstream = await repo.upstream()
            unpushed = await repo.unpushed()
            unpulled = await repo.unpulled()
        }
    }

    func startTracking() async {
        guard let repo = gitRepository else { return }
        await run { try await repo.initRepository() }
        await commit("Start tracking versions")
    }

    /// A summary of what changed, for a commit without a message.
    var defaultCommitMessage: String {
        guard let document else { return "Update CV" }
        let titles = document.sections.filter { s in
            uncommitted.contains { $0.hasSuffix(s.source) || s.highlights.map($0.hasSuffix) == true }
        }.map { $0.title(languages.first ?? "en") }
        return titles.isEmpty ? "Update CV" : "Update " + titles.joined(separator: ", ")
    }

    func commit(_ message: String) async {
        flushSave()
        guard let repo = gitRepository else { return }
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        await run { _ = try await repo.commit(message.isEmpty ? self.defaultCommitMessage : message) }
        refreshGit()
        if settings.pushAfterCommit { await push() }
    }

    func push() async {
        guard let repo = gitRepository, await repo.upstream() != nil else { return }
        await sync { try await repo.push() }
        refreshGit()
    }

    /// Brings in versions committed elsewhere, e.g. on another Mac, and reloads the CV.
    func pull() async {
        flushSave()
        guard let repo = gitRepository, await repo.upstream() != nil else { return }
        await sync { try await repo.pull() }
        reload()
    }

    /// Checks the remote for new versions and the folder for files changed in another app.
    func refresh() async {
        guard let repo = gitRepository else { return }
        if await repo.upstream() != nil {
            await sync { try await repo.fetch() }
        }
        reloadIfChangedOnDisk()
        refreshGit()
    }

    /// Runs one remote operation at a time.
    private func sync(_ action: () async throws -> Void) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        await run(action)
    }

    /// Puts the project back as it was in a version, as a new version on top: history is kept.
    func restore(_ version: Version) async {
        flushSave()
        guard let repo = gitRepository else { return }
        await run {
            _ = try await repo.commit("Changes before restoring “\(version.subject)”")
            try await repo.restore(version.hash)
            _ = try await repo.commit("Restore “\(version.subject)”")
        }
        reload()
        if settings.pushAfterCommit { await push() }
    }

    /// The changes a version made, or the uncommitted ones for nil.
    func changes(in version: Version?) async -> [Change] {
        guard let repo = gitRepository, let prefix = gitPrefix, let document else { return [] }
        if let version {
            guard let new = await repo.snapshot(document.fileName, at: version.hash, prefix: prefix) else { return [] }
            return new.changes(since: await repo.snapshot(document.fileName, at: version.hash + "^", prefix: prefix))
        }
        return document.changes(since: await repo.snapshot(document.fileName, at: "HEAD", prefix: prefix))
    }

    private func run(_ action: () async throws -> Void) async {
        do {
            try await action()
            gitError = nil
        } catch {
            gitError = "\(error)"
        }
    }

    // MARK: Files

    func revealProject() {
        if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func openProjectInEditor() {
        flushSave()
        if let url { NSWorkspace.shared.open(url) }
    }
}
