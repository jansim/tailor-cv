import AppKit
import Observation
import PDFKit
import SwiftUI
import TailorCore
import UniformTypeIdentifiers

@Observable
@MainActor
final class AppModel {
    static let shared = AppModel()

    let settings = AppSettings()

    enum Mode: Hashable { case toggle, edit }

    enum Selection: Hashable {
        case template, profile
        case entry(EntryRef)
        /// The cover letter's editor.
        case letter
        /// An earlier version of the cover letter, by commit, to read and copy from.
        case letterVersion(String)
    }

    // MARK: State

    private(set) var url: URL?
    private(set) var document: CVDocument?
    private(set) var loadError: String?
    /// Why the last change couldn't be written to disk; it is tried again with the next change.
    private(set) var saveError: String?
    /// The document being worked on: the CV, or the cover letter. The template and the header stay
    /// selected when switching, as both documents share them; the rest goes to what the other one has.
    var kind: DocumentKind = .cv {
        didSet {
            guard kind != oldValue else { return }
            switch (kind, selection) {
            case (_, .template?), (_, .profile?): break
            case (.letter, _): selection = .letter
            case (.cv, _): selection = nil
            }
        }
    }
    var mode: Mode = .toggle
    var selection: Selection?
    /// What the sidebar's search field holds: only the entries, or versions of the letter, with all of
    /// its words are listed.
    var search = ""
    /// A new entry whose first field should take the keyboard focus once it is on screen.
    var focusRequest: EntryRef?

    private(set) var typst: Tool?
    private(set) var git: Tool?
    private(set) var typstVersion: String?
    private(set) var gitVersion: String?

    struct Preview {
        var pdf: PDFDocument
        var data: Data
    }

    /// The rendered PDFs of each document, by language.
    private(set) var previews: [DocumentKind: [String: Preview]] = [:]
    /// What went wrong rendering each document; one can fail while the other renders.
    private(set) var renderErrors: [DocumentKind: String] = [:]
    private(set) var isRendering = false
    private(set) var renderedAt: Date?
    private(set) var renderTime: Duration?

    /// The project folder's path in its git repository, nil when it isn't in one.
    private(set) var gitPrefix: String?
    private(set) var uncommitted: [String] = []
    private(set) var versions: [Version] = []
    /// The commits that changed the cover letter, newest first, with the letter as it was then.
    private(set) var letterVersions: [LetterVersion] = []
    /// Letters read from git, by commit, so a refresh only reads new commits.
    private var knownLetters: [String: JSON?] = [:]
    private(set) var upstream: String?
    /// The web page of the repository's remote, e.g. on GitHub, nil without one.
    private(set) var remoteWebURL: URL?
    private(set) var unpushed: Int?
    /// Versions on the remote not pulled yet, as of the last fetch.
    private(set) var unpulled: Int?
    /// Fetching, pulling or pushing.
    private(set) var isSyncing = false
    private(set) var gitError: String?
    var showCommit = false
    /// Counts up to put the keyboard focus in the sidebar's search field.
    var findRequest = 0
    var showExport = false

    /// Texts being translated, and how far a run got: done of total.
    private(set) var translating: Set<TranslationTarget> = []
    private(set) var translationProgress: (done: Int, total: Int)?
    private(set) var translationError: String?
    /// Whether the on-device model can translate, checked when the app becomes active.
    private(set) var translator = Translator.status

    private var history = UndoHistory<CVDocument>()
    /// A render waiting for changes to stop for a moment.
    private var scheduledRender: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    /// Counts up when translating stops, so runs that started before end without changing anything.
    private var translationRun = 0
    private var renderTask: Task<Void, Never>?

    /// What the project's files held when they were last read or written, to tell changes made in
    /// another app from Tailor's own.
    private var disk = DiskState()
    private var watcher: FolderWatcher?
    /// The git directories watched besides the project folder.
    private var watchedGitDirectories: [URL] = []
    /// Changed files collected for a moment, so a checkout of many files is taken in at once.
    private var pendingChanges: (files: Set<String>, git: Bool, rescan: Bool) = ([], false, false)
    private var pendingChangesTask: Task<Void, Never>?
    private var scheduledGitRefresh: Task<Void, Never>?
    /// The real paths of PDFs exported or cached in the project folder, which mustn't render it again.
    private var exportedPaths: Set<String> = []

    var folder: URL? { url?.deletingLastPathComponent() }
    var languages: [String] { document?.languages ?? [] }

    /// The preview of the document being worked on, in a language.
    func preview(_ language: String) -> Preview? { previews[kind]?[language] }
    var renderError: String? { saveError ?? renderErrors[kind] }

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
        search = ""
        previews = [:]
        letterVersions = []
        knownLetters = [:]
        watchedGitDirectories = []
        exportedPaths = []
        reload()
        watch()
        loadExportSettings()
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    /// Reads the project from disk, which always wins over what is in the app: changes not written yet
    /// (because writing failed) are dropped.
    private func reload() {
        guard let url else { return }
        var disk = DiskState()
        do {
            document = try CVDocument(url: url, disk: &disk)
            loadError = nil
        } catch {
            document = nil
            loadError = "\(url.lastPathComponent): \(error)"
        }
        self.disk = disk
        saveError = nil
        // Undoing would write the files as they were before, over what was loaded now.
        history.clear()
        // A project file that doesn't load for now, e.g. while it is edited, keeps the selection.
        if case let .entry(ref)? = selection, let document, document.row(ref) == nil { selection = nil }
        if kind == .letter, selection == nil { selection = .letter }
        scheduledRender?.cancel()
        scheduledRender = nil
        render()
        refreshGit()
    }

    /// Reloads when a file of the project was changed in another app, e.g. the project file in a text
    /// editor; changes are normally noticed as they happen, see `watch()`.
    func reloadIfChangedOnDisk() {
        guard let folder else { return }
        guard let document else { if url != nil { reload() }; return }
        if disk.changed(document.paths, in: folder).isEmpty { refreshGit() } else { reload() }
    }

    /// Reads the project again if it changed on disk and renders it now, even if nothing changed.
    func refreshPreview() {
        locateTools()
        flushSave()
        guard let folder, let document, disk.changed(document.paths, in: folder).isEmpty else {
            if url != nil { reload() }
            return
        }
        scheduledRender?.cancel()
        scheduledRender = nil
        render()
    }

    // MARK: Watching

    /// Watches the project folder and its git directories for changes made by any app: the project's
    /// files are reloaded, other files (templates, fonts, pictures) rendered again, and the versions
    /// refreshed after commits and checkouts.
    private func watch() {
        watcher?.stop()
        watcher = nil
        guard let folder else { return }
        watcher = FolderWatcher([folder] + watchedGitDirectories) { [weak self] paths, rescan in
            MainActor.assumeIsolated { self?.filesChanged(paths, rescan: rescan) }
        }
    }

    private func filesChanged(_ paths: Set<String>, rescan: Bool) {
        guard let folder else { return }
        let root = FolderWatcher.realPath(folder)
        let gitRoots = watchedGitDirectories.map(FolderWatcher.realPath)
        var files: Set<String> = [], git = false
        for path in paths {
            if let gitRoot = gitRoots.first(where: { path.hasPrefix($0 + "/") }) {
                if WatchedPath.isGitState(String(path.dropFirst(gitRoot.count + 1))) { git = true }
            } else if path.hasPrefix(root + "/") {
                let relative = String(path.dropFirst(root.count + 1))
                if WatchedPath.affectsRendering(relative), !exportedPaths.contains(path) { files.insert(relative) }
            }
        }
        guard rescan || git || !files.isEmpty else { return }
        pendingChanges.files.formUnion(files)
        pendingChanges.git = pendingChanges.git || git
        pendingChanges.rescan = pendingChanges.rescan || rescan
        pendingChangesTask?.cancel()
        pendingChangesTask = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            let changes = pendingChanges
            pendingChanges = ([], false, false)
            pendingChangesTask = nil
            takeIn(changes)
        }
    }

    /// Brings the app up to date with files changed on disk. Tailor's own saves change nothing: the
    /// files hold what it wrote.
    private func takeIn(_ changes: (files: Set<String>, git: Bool, rescan: Bool)) {
        guard let folder, url != nil else { return }
        let changed = !changes.files.isEmpty || changes.rescan
        guard let document else {
            if changed { reload() }
            return
        }
        let paths = Set(document.paths)
        if !disk.changed(changes.rescan ? paths : paths.intersection(changes.files), in: folder).isEmpty {
            reload()
            return
        }
        // A template, an imported file, a font or a picture.
        if changes.rescan || !changes.files.subtracting(paths).isEmpty { render() }
        if changed || changes.git { scheduleGitRefresh() }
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

    /// Makes the next change a step of its own for Undo, even in the field changed last.
    func endUndoStep() { history.endStep() }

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

    /// Makes `document` the current one, writes it to disk at once and renders it once changes stop for
    /// a moment.
    private func apply(_ document: CVDocument) {
        guard document != self.document else { return }
        self.document = document
        save()
        scheduleRender()
    }

    private func scheduleRender() {
        scheduledRender?.cancel()
        scheduledRender = Task {
            try? await Task.sleep(for: .milliseconds(settings.renderDelay))
            guard !Task.isCancelled else { return }
            scheduledRender = nil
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

    /// A section's intro in a language, saved as it is edited.
    func introBinding(_ id: String, _ language: String) -> Binding<String> {
        Binding(get: { self.document?.section(id)?.intro(language) ?? "" },
                set: { value in
                    self.change(undoKey: "intro \(id) \(language)") { $0.updateSection(id) { $0.setIntro(value, for: language) } }
                })
    }

    func groupShownBinding(_ sectionID: String, _ group: String) -> Binding<Bool> {
        Binding(get: { self.document?.section(sectionID).map { self.document!.isGroupShown($0, group) } ?? false },
                set: { value in self.change { $0.setGroupShown(sectionID, group, value) } })
    }

    func publicationShownBinding(_ sectionID: String, _ key: String) -> Binding<Bool> {
        Binding(get: { self.document?.section(sectionID).map { !self.document!.hiddenPublications($0).contains(key) } ?? false },
                set: { value in self.change { $0.setPublicationShown(sectionID, key, value) } })
    }

    /// Adds an entry to the section of the selected entry, or to the first section with entries.
    func newEntry() {
        let sectionID: String? = switch selection {
        case let .entry(ref)?: ref.section
        default: document?.sections.first { $0.isTabular && $0.layout != .text }?.id
        }
        if let sectionID { newEntry(in: sectionID) }
    }

    /// Adds an entry to a section, at the top when the section is newest first, and shows its form in
    /// Edit mode with the cursor in its first field.
    func newEntry(in sectionID: String) {
        var ref: EntryRef?
        change { ref = $0.addRow(to: sectionID) }
        guard let ref else { return }
        edit(ref)
        focusRequest = ref
    }

    /// Switches between the CV and the cover letter, the sidebar folding the CV's entries away or back.
    func show(_ kind: DocumentKind) {
        withAnimation(.smooth(duration: 0.3)) { self.kind = kind }
    }

    func edit(_ ref: EntryRef) {
        kind = .cv
        selection = .entry(ref)
        mode = .edit
    }

    /// Adds a cover letter rendered by letter.typ, or by a Typst file the user chooses when the project
    /// has none.
    func addLetter() {
        guard let folder else { return }
        var file: String? = "letter.typ"
        if !FileManager.default.fileExists(atPath: folder.appendingPathComponent("letter.typ").path) { file = chooseTypstFile() }
        guard let file else { return }
        change { $0.project.addLetter(file: file) }
        kind = .letter
        selection = .letter
    }

    /// Asks for a Typst file in the project folder and returns its path relative to the folder.
    func chooseTypstFile() -> String? {
        guard let folder else { return nil }
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.allowedContentTypes = [UTType(filenameExtension: "typ") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let base = folder.standardizedFileURL.path + "/"
        // Typst can only read files inside the project folder, its root.
        guard url.standardizedFileURL.path.hasPrefix(base) else { NSSound.beep(); return nil }
        return String(url.standardizedFileURL.path.dropFirst(base.count))
    }

    /// Selects the entry whose text is on a line of a preview page, in either mode: clicking a page
    /// shows that entry's checkboxes in Toggle mode and its form in Edit mode.
    func select(lineText: String, language: String) {
        guard let document, kind == .cv else { return }
        let line = Self.plain(lineText)
        guard line.count >= 3 else { return }
        func matches(_ value: String?) -> Bool {
            let value = Self.plain(value ?? "")
            return value.count >= 3 && (line.contains(value) || value.contains(line))
        }
        for section in document.sections where section.show && section.isTabular {
            for row in document.rows(section) where CVDocument.isShown(row) {
                let ref = EntryRef(section: section.id, id: row["id"] ?? "")
                let cells = section.fields.map { document.text(row, $0, language) }
                    + document.highlights(ref).map { document.highlightText($0.row, language) }
                if cells.contains(where: matches) { selection = .entry(ref); return }
            }
        }
        if document.project.profile.contains(where: { matches($0.value.text(language, in: document.languages)) }) {
            selection = .profile
        }
    }

    /// Text without Typst markup characters and with single spaces, for comparing with PDF text.
    private static func plain(_ s: String) -> String {
        s.filter { !"*_\\".contains($0) }.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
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

    /// The missing texts of an entry, of the profile, of the letter or (none of them) of everything, in
    /// every language.
    func translationTasks(entry: EntryRef? = nil, profile: Bool = false, letter: Bool = false) -> [TranslationTask] {
        document?.translationTasks(entry: entry, profile: profile, letter: letter) ?? []
    }

    // MARK: Saving and rendering

    /// Writes the changed files. One that another app changed since it was read is not written over:
    /// the project is reloaded from disk instead, dropping the change made here.
    private func save() {
        guard var document, let folder, !document.changed.isEmpty else { return }
        let changedOnDisk = disk.changed(document.changed, in: folder)
        do {
            let written = try document.save(to: folder, skipping: changedOnDisk)
            for (path, data) in written { disk.record(path, data) }
            self.document = document
            saveError = nil
        } catch {
            // Files written before the failure are recorded; the others are tried again with the next change.
            for path in (self.document?.changed ?? []).subtracting(document.changed) { _ = try? disk.read(path, in: folder) }
            self.document = document
            saveError = "Could not save: \(error.localizedDescription)"
        }
        if !changedOnDisk.isEmpty { reload() } else { scheduleGitRefresh() }
    }

    /// Writes changes that couldn't be written yet, e.g. before committing or quitting. Changes are
    /// normally written as they are made.
    func flushSave() {
        save()
    }

    /// Renders every document in every language, replacing an older render that is still running.
    @discardableResult
    func render() -> Task<Void, Never>? {
        renderTask?.cancel()
        guard let document, let folder else { return nil }
        guard let typst else {
            renderErrors = [.cv: "Typst not found. \(Typst.installHint)"]
            renderErrors[.letter] = renderErrors[.cv]
            return nil
        }
        isRendering = true
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("tailor-\(UUID().uuidString)")
        let task = Task {
            let start = ContinuousClock.now
            defer { try? FileManager.default.removeItem(at: output) }
            // The documents render at the same time; one failing leaves the other's preview up to date.
            let results = await withTaskGroup(of: (DocumentKind, Result<[String: URL], Error>).self) { group in
                for kind in document.project.documents {
                    group.addTask {
                        do {
                            return (kind, .success(try await Typst(tool: typst).compileAll(
                                project: document.project, fileName: document.fileName, folder: folder, kind: kind,
                                languages: document.languages, into: output, name: { "\(kind.rawValue)-\($0).pdf" })))
                        } catch {
                            return (kind, .failure(error))
                        }
                    }
                }
                return await group.reduce(into: [DocumentKind: Result<[String: URL], Error>]()) { $0[$1.0] = $1.1 }
            }
            guard !Task.isCancelled else { return }
            var previews: [DocumentKind: [String: Preview]] = [:]
            var errors: [DocumentKind: String] = [:]
            for (kind, result) in results {
                switch result {
                case let .success(pdfs):
                    for (language, url) in pdfs {
                        if let data = try? Data(contentsOf: url), let pdf = PDFDocument(data: data) {
                            previews[kind, default: [:]][language] = Preview(pdf: pdf, data: data)
                        }
                    }
                case let .failure(error):
                    errors[kind] = "\(error)"
                    previews[kind] = self.previews[kind]
                }
            }
            cachePreviews(previews, replacing: self.previews)
            self.previews = previews
            renderErrors = errors
            renderTime = ContinuousClock.now - start
            renderedAt = Date()
            autoExport()
            isRendering = false
        }
        renderTask = task
        return task
    }

    // MARK: Preview files

    private var previewCache: PreviewCache? {
        guard let url, let folder else { return nil }
        return PreviewCache(projectFolder: folder, fileName: url.lastPathComponent)
    }

    /// Keeps the PDFs in the project's cache folder the same as the previews. A document that failed to
    /// render keeps its last PDF; those of a removed language or letter are deleted. A project folder
    /// that can't be written to just has no cache.
    private func cachePreviews(_ previews: [DocumentKind: [String: Preview]], replacing old: [DocumentKind: [String: Preview]]) {
        guard let cache = previewCache, (try? cache.prepare()) != nil else { return }
        // A new folder is reported as a change too.
        exportedPaths.insert(FolderWatcher.realPath(cache.folder))
        for (kind, languages) in previews {
            for (language, preview) in languages {
                try? cache.write(preview.data, kind, language)
                exportedPaths.insert(FolderWatcher.realPath(cache.file(kind, language)))
            }
        }
        for (kind, languages) in old {
            for language in languages.keys where previews[kind]?[language] == nil {
                // Resolved while the file still exists.
                exportedPaths.insert(FolderWatcher.realPath(cache.file(kind, language)))
                cache.remove(kind, language)
            }
        }
    }

    /// Selects the latest PDFs of the document being worked on in the Finder.
    func revealPreviews() {
        guard let cache = previewCache else { return }
        let files = languages.map { cache.file(kind, $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        if files.isEmpty { NSSound.beep() } else { NSWorkspace.shared.activateFileViewerSelecting(files) }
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
        let base = CVDocument.baseName(url.lastPathComponent)
        for language in languages {
            if export.names[language] == nil { export.names[language] = "\(base)-\(language).pdf" }
            if export.names["letter-" + language] == nil { export.names["letter-" + language] = "\(base)-letter-\(language).pdf" }
        }
        exportSettings = export
    }

    /// The PDFs to export, by file name: the CV and, if asked for, the cover letter in each chosen language.
    private func exportedFiles(_ export: AppSettings.Export) -> [(name: String, data: Data)] {
        let kinds = (document?.project.documents ?? [.cv]).filter { $0 == .cv || export.includesLetter }
        return export.languages.flatMap { language in
            kinds.compactMap { kind in
                guard let data = previews[kind]?[language]?.data,
                      let name = export.names[kind == .cv ? language : "letter-" + language] else { return nil }
                return (name, data)
            }
        }
    }

    /// Writes the PDFs of the chosen languages into the export folder, and commits if asked to.
    func export(commitMessage: String?) async throws {
        let export = exportSettings
        guard let folder = export.folder.map({ URL(fileURLWithPath: $0, isDirectory: true) }) else { return }
        flushSave()
        await render()?.value
        if let error = renderErrors[.cv] ?? (export.includesLetter ? renderErrors[.letter] : nil) {
            throw Tool.Failure(description: error)
        }
        var written: [URL] = []
        for (name, data) in exportedFiles(export) {
            let file = folder.appendingPathComponent(name)
            try data.write(to: file, options: .atomic)
            exportedPaths.insert(FolderWatcher.realPath(file))
            written.append(file)
        }
        if let commitMessage { await commit(commitMessage) }
        NSWorkspace.shared.activateFileViewerSelecting(written)
    }

    /// Keeps exported PDFs up to date after each render, when the export asks for it.
    private func autoExport() {
        let export = exportSettings
        guard export.keepUpdated, let folder = export.folder else { return }
        for (name, data) in exportedFiles(export) {
            let file = URL(fileURLWithPath: folder).appendingPathComponent(name)
            try? data.write(to: file, options: .atomic)
            exportedPaths.insert(FolderWatcher.realPath(file))
        }
    }

    // MARK: Git

    private var gitRepository: Git? {
        guard let git, let folder else { return nil }
        return Git(tool: git, folder: folder)
    }

    func refreshGit() {
        scheduledGitRefresh?.cancel()
        scheduledGitRefresh = nil
        guard let repo = gitRepository else { gitPrefix = nil; upstream = nil; remoteWebURL = nil; return }
        Task {
            // The repository may have been made, or the project moved into one, since the last time.
            let directories = await repo.directories()
            if directories != watchedGitDirectories, repo.folder == folder {
                watchedGitDirectories = directories
                watch()
            }
            gitPrefix = await repo.prefix()
            guard let prefix = gitPrefix else {
                versions = []; letterVersions = []; uncommitted = []; upstream = nil; unpushed = nil; unpulled = nil
                remoteWebURL = nil
                return
            }
            uncommitted = (try? await repo.changedFiles()) ?? []
            versions = (try? await repo.log()) ?? []
            if let fileName = document?.fileName {
                let history = await repo.letterVersions(fileName, prefix: prefix, known: knownLetters)
                if repo.folder == folder {
                    knownLetters = history.letters
                    if history.versions != letterVersions { letterVersions = history.versions }
                    if case let .letterVersion(hash)? = selection, !letterVersions.contains(where: { $0.id == hash }) {
                        selection = .letter
                    }
                }
            }
            upstream = await repo.upstream()
            remoteWebURL = await repo.remoteURL().flatMap(Git.webURL)
            unpushed = await repo.unpushed()
            unpulled = await repo.unpulled()
        }
    }

    /// Refreshes the versions once files stop changing for a moment, e.g. while typing.
    private func scheduleGitRefresh() {
        scheduledGitRefresh?.cancel()
        scheduledGitRefresh = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            refreshGit()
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
            uncommitted.contains { file in
                [s.source, s.highlights, s.selection].compactMap { $0 }.contains { file.hasSuffix($0) }
            }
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

    /// Opens the remote repository's web page in the default browser.
    func openRemote() {
        if let remoteWebURL { NSWorkspace.shared.open(remoteWebURL) }
    }

    /// The files changed since the last version, with the lines each gained and lost.
    func fileChanges() async -> [FileChange] {
        guard let repo = gitRepository, let prefix = gitPrefix else { return [] }
        return (try? await repo.fileChanges(prefix: prefix)) ?? []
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

    /// Opens a file of the project, by path relative to its folder, in the app that edits it, e.g. a
    /// .bib file, which Tailor only reads.
    func openFile(_ path: String) {
        if let folder { NSWorkspace.shared.open(folder.appendingPathComponent(path)) }
    }

    func openProjectInEditor() {
        flushSave()
        if let url { NSWorkspace.shared.open(url) }
    }
}
