import Foundation

/// A row of a section, identified by its `id` column.
public struct EntryRef: Hashable, Sendable {
    public var section: String
    public var id: String

    public init(section: String, id: String) {
        self.section = section
        self.id = id
    }
}

/// A missing translation, for warnings.
public struct MissingTranslation: Hashable, Sendable {
    public var entry: EntryRef
    public var what: String
}

/// Something wrong in a project's files that makes the CV come out differently than its data reads,
/// e.g. a data file that doesn't exist or two rows with the same id.
public struct Problem: Hashable, Sendable, CustomStringConvertible {
    /// The file the problem is in, relative to the project folder.
    public var file: String
    public var message: String

    public init(file: String, message: String) {
        self.file = file
        self.message = message
    }

    public var description: String { "\(file): \(message)" }
}

/// A project with its data: the project file and the CSV files of its sections. Edits mark
/// files as changed; `save()` writes just those.
public struct CVDocument: Equatable, Sendable {
    /// The project file's name, the key of the project file in `changed`.
    public let fileName: String
    public var project: Project { didSet { if project != oldValue { changed.insert(fileName) } } }
    /// Tables by path relative to the project folder.
    public private(set) var tables: [String: Table]
    /// The entries of the bibliography sections' .bib files by path, read only: Tailor doesn't write them.
    public private(set) var bibliographies: [String: [BibEntry]] = [:]
    public private(set) var changed: Set<String> = []
    /// Data files that didn't exist when the document was loaded and haven't been saved since.
    public private(set) var missingFiles: Set<String> = []

    /// Loads a project with `read`, which returns a file's contents by path relative to the project
    /// folder (nil if missing): from disk, or from a git revision.
    public init(fileName: String, read: (String) throws -> Data?) throws {
        self.fileName = fileName
        guard let data = try read(fileName) else { throw JSONError(description: "\(fileName) is missing") }
        project = Project(json: try JSON(parsing: data))
        tables = [:]
        for section in project.sections where section.isTabular {
            for path in [section.source, section.highlights].compactMap({ $0 }) where tables[path] == nil {
                if let data = try read(path) {
                    tables[path] = Table(csv: String(decoding: data, as: UTF8.self))
                } else {
                    tables[path] = Table()
                    missingFiles.insert(path)
                }
            }
            ensureColumns(section)
        }
        for section in project.sections where section.layout == .bibliography && !section.source.isEmpty {
            guard bibliographies[section.source] == nil else { continue }
            if let data = try read(section.source) {
                bibliographies[section.source] = Bibliography.parse(String(decoding: data, as: UTF8.self))
            } else {
                bibliographies[section.source] = []
                missingFiles.insert(section.source)
            }
        }
        for section in project.sections {
            guard let path = section.selection, tables[path] == nil else { continue }
            if let data = try read(path) {
                tables[path] = Table(csv: String(decoding: data, as: UTF8.self))
            } else {
                tables[path] = Table()
                missingFiles.insert(path)
            }
            tables[path]!.ensureColumns(["id", "show"])
        }
        changed = []
    }

    public init(url: URL) throws {
        var disk = DiskState()
        try self.init(url: url, disk: &disk)
    }

    /// Loads a project from disk, recording in `disk` what each file held.
    public init(url: URL, disk: inout DiskState) throws {
        let folder = url.deletingLastPathComponent()
        try self.init(fileName: url.lastPathComponent) { try disk.read($0, in: folder) }
    }

    /// Writes the changed files into `folder`, but those in `skipping`, and forgets that they changed.
    /// Returns what was written, by path.
    @discardableResult
    public mutating func save(to folder: URL, skipping: Set<String> = []) throws -> [String: Data] {
        var written: [String: Data] = [:]
        for path in changed.sorted() where !skipping.contains(path) {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let text = path == fileName ? project.json.formatted() : tables[path]?.csv ?? ""
            let data = Data(text.utf8)
            try data.write(to: file, options: .atomic)
            written[path] = data
            changed.remove(path)
            missingFiles.remove(path)
        }
        return written
    }

    /// The name exported PDFs start with: the project file's name without `.cv.json` or `.json`,
    /// e.g. "jane-doe" for `jane-doe.cv.json`.
    public static func baseName(_ fileName: String) -> String {
        for suffix in [".cv.json", ".json"] where fileName.hasSuffix(suffix) && fileName.count > suffix.count {
            return String(fileName.dropLast(suffix.count))
        }
        return fileName
    }

    /// The paths of all files the document reads, relative to the project folder.
    public var paths: [String] { [fileName] + (Array(tables.keys) + bibliographies.keys).sorted() }

    public var languages: [String] { project.languages }
    public var sections: [CVSection] { project.sections.filter(\.enabled) }

    public func section(_ id: String) -> CVSection? { project.sections.first { $0.id == id } }

    // MARK: Rows

    public func rows(_ section: CVSection) -> [[String: String]] { tables[section.source]?.rows ?? [] }

    public func row(_ ref: EntryRef) -> [String: String]? {
        section(ref.section).flatMap { s in rows(s).first { $0["id"] == ref.id } }
    }

    public static func isShown(_ row: [String: String]) -> Bool {
        !["false", "0", "no"].contains(row["show"]?.trimmingCharacters(in: .whitespaces).lowercased() ?? "true")
    }

    /// What a row is called in lists: its first field with a value, without bold and italic marks.
    public func label(_ ref: EntryRef, language: String? = nil) -> String {
        guard let section = section(ref.section), let row = row(ref) else { return ref.id }
        let language = language ?? languages[0]
        let text = section.fields.lazy.compactMap { f in row[f.column(language)].flatMap { $0.isEmpty ? nil : $0 } }.first
        return text.map(Self.withoutMarkup) ?? ref.id
    }

    /// Typst markup for bold and italic (`*bold*`, `_italic_`) taken out, for showing text in lists.
    public static func withoutMarkup(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<!\\)[*_]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\\([*_#$@])"#, with: "$1", options: .regularExpression)
    }

    public mutating func set(_ ref: EntryRef, _ column: String, _ value: String) {
        edit(ref.section) { table in
            if let i = table.rows.firstIndex(where: { $0["id"] == ref.id }) { table.rows[i][column] = value }
        }
    }

    public mutating func setShown(_ ref: EntryRef, _ shown: Bool) {
        set(ref, "show", shown ? "true" : "false")
    }

    /// Whether a section lists its rows newest first, as CVs usually do: its first row's date is later
    /// than its last row's. A section with a date and fewer than two dated rows counts as newest first.
    public func isNewestFirst(_ section: CVSection) -> Bool {
        guard let field = section.fields.first(where: { $0.type == "date" })
                ?? section.fields.first(where: { ["date", "year", "start"].contains($0.key.lowercased()) }) else { return false }
        let dates = rows(section).compactMap { row -> String? in
            let value = (row[field.column(languages[0])] ?? "").trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        guard let first = dates.first, let last = dates.last, dates.count > 1 else { return true }
        return first >= last
    }

    /// Adds an empty row to a section and returns it: at the top when `atTop`, by default when the
    /// section is newest first, otherwise at the end.
    @discardableResult
    public mutating func addRow(to sectionID: String, atTop: Bool? = nil) -> EntryRef {
        // Ids of highlights without a row count too, so a new row doesn't take over stray highlights.
        let ids = Set(section(sectionID).map { s in
            rows(s).compactMap { $0["id"] } + (s.highlights.flatMap { tables[$0] }?.rows.compactMap { $0["entry"] } ?? [])
        } ?? [])
        let id = (1...).lazy.map { "new-\($0)" }.first { !ids.contains($0) }!
        let top = atTop ?? section(sectionID).map(isNewestFirst) ?? false
        edit(sectionID) { $0.rows.insert(["id": id, "show": "true"], at: top ? 0 : $0.rows.count) }
        return EntryRef(section: sectionID, id: id)
    }

    public mutating func removeRow(_ ref: EntryRef) {
        edit(ref.section) { $0.rows.removeAll { $0["id"] == ref.id } }
        edit(ref.section, highlights: true) { $0.rows.removeAll { $0["entry"] == ref.id } }
    }

    /// Moves a row up (-1) or down (+1) in its file, which is its order in the CV.
    public mutating func moveRow(_ ref: EntryRef, by offset: Int) {
        edit(ref.section) { table in
            guard let i = table.rows.firstIndex(where: { $0["id"] == ref.id }), table.rows.indices.contains(i + offset) else { return }
            table.rows.swapAt(i, i + offset)
        }
    }

    /// Moves a row to the place of another one of its section: after it when it comes from above,
    /// before it when it comes from below.
    public mutating func moveRow(_ ref: EntryRef, to other: EntryRef) {
        guard ref.section == other.section else { return }
        edit(ref.section) { table in
            guard let from = table.rows.firstIndex(where: { $0["id"] == ref.id }),
                  let to = table.rows.firstIndex(where: { $0["id"] == other.id }) else { return }
            table.rows.insert(table.rows.remove(at: from), at: to)
        }
    }

    // MARK: Highlights

    /// The highlights of an entry, with their index in the section's highlights file.
    public func highlights(_ ref: EntryRef) -> [(index: Int, row: [String: String])] {
        guard let path = section(ref.section)?.highlights, let table = tables[path] else { return [] }
        return table.rows.enumerated().filter { $0.element["entry"] == ref.id }.map { ($0.offset, $0.element) }
    }

    public mutating func setHighlight(_ ref: EntryRef, index: Int, _ column: String, _ value: String) {
        edit(ref.section, highlights: true) { table in
            if table.rows.indices.contains(index) { table.rows[index][column] = value }
        }
    }

    /// Adds an empty highlight after the entry's last one.
    public mutating func addHighlight(_ ref: EntryRef) {
        let after = highlights(ref).last?.index
        edit(ref.section, highlights: true) { table in
            table.rows.insert(["entry": ref.id, "show": "true"], at: after.map { $0 + 1 } ?? table.rows.count)
        }
    }

    public mutating func removeHighlight(_ ref: EntryRef, index: Int) {
        edit(ref.section, highlights: true) { table in
            if table.rows.indices.contains(index) { table.rows.remove(at: index) }
        }
    }

    // MARK: Publications

    /// The papers of a bibliography section that its .bib file includes in some language, by group in
    /// the template's order, newest first.
    public func publications(_ section: CVSection) -> [(group: String, entries: [BibEntry])] {
        let entries = (bibliographies[section.source] ?? []).filter { e in languages.contains { e.isIncluded($0) } }
        let sorted = entries.enumerated().sorted { a, b in
            a.element.year != b.element.year ? a.element.year > b.element.year : a.offset < b.offset
        }.map(\.element)
        let known = Bibliography.groups
        let others = sorted.map(\.group).filter { !known.contains($0) }
        return (known + others.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }).compactMap { group in
            let items = sorted.filter { $0.group == group }
            return items.isEmpty ? nil : (group, items)
        }
    }

    /// The keys of the papers ticked off one by one: `show` is false in the section's selection file, or
    /// they are in its `entries-hidden`. Papers without a row in the file are shown.
    public func hiddenPublications(_ section: CVSection) -> [String] {
        let rows = section.selection.flatMap { tables[$0]?.rows } ?? []
        let keys = section.hiddenEntries + rows.filter { !Self.isShown($0) }.map(Self.selectionKey)
        return keys.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Whether a paper is ticked in its section, whether or not the section is in the CV.
    public func isPublicationShown(_ section: CVSection, _ entry: BibEntry) -> Bool {
        !section.hiddenGroups.contains(entry.group) && !hiddenPublications(section).contains(entry.key)
    }

    /// Whether a group is ticked. With a selection file it is when any of its papers is.
    public func isGroupShown(_ section: CVSection, _ group: String) -> Bool {
        guard !section.hiddenGroups.contains(group) else { return false }
        guard section.selection != nil else { return true }
        return publications(section).first { $0.group == group }?.entries.contains { isPublicationShown(section, $0) } ?? false
    }

    /// A section's heading as the template writes it: the one for a selection, if it has one and leaves
    /// out some of the papers the .bib file includes in this language.
    public func heading(_ section: CVSection, _ language: String) -> String {
        guard section.layout == .bibliography, let title = section.selectedTitle(language) else { return section.title(language) }
        let entries = (bibliographies[section.source] ?? []).filter { $0.isIncluded(language) }
        return entries.allSatisfy { isPublicationShown(section, $0) } ? section.title(language) : title
    }

    /// Ticks papers of a section with a selection file. The file gets a row for every paper, and takes
    /// over what the project file hid before.
    private mutating func select(_ section: CVSection, _ shown: Bool, where matches: (BibEntry) -> Bool) {
        guard let path = section.selection else { return }
        var table = tables[path] ?? Table()
        table.ensureColumns(["id", "show"])
        for entry in bibliographies[section.source] ?? [] {
            let was = isPublicationShown(section, entry), now = matches(entry) ? shown : was
            let rows = table.rows.indices.filter { Self.selectionKey(table.rows[$0]) == entry.key }
            if rows.isEmpty { table.rows.append(["id": entry.key, "show": now ? "true" : "false"]) }
            for i in rows where Self.isShown(table.rows[i]) != now { table.rows[i]["show"] = now ? "true" : "false" }
        }
        if table != tables[path] {
            tables[path] = table
            changed.insert(path)
        }
        updateSection(section.id) { $0.hiddenGroups = []; $0.hiddenEntries = [] }
    }

    private static func selectionKey(_ row: [String: String]) -> String {
        (row["id"] ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Shows or hides a publication group of a bibliography section in this CV: all of its papers when
    /// the section has a selection file.
    public mutating func setGroupShown(_ sectionID: String, _ group: String, _ shown: Bool) {
        if let section = section(sectionID), section.selection != nil {
            return select(section, shown) { $0.group == group }
        }
        updateSection(sectionID) { section in
            var hidden = section.hiddenGroups.filter { $0 != group }
            if !shown { hidden.append(group) }
            section.hiddenGroups = hidden
        }
    }

    /// Shows or hides a paper of a bibliography section in this CV, by its BibTeX key.
    public mutating func setPublicationShown(_ sectionID: String, _ key: String, _ shown: Bool) {
        if let section = section(sectionID), section.selection != nil {
            return select(section, shown) { $0.key == key }
        }
        updateSection(sectionID) { section in
            var hidden = section.hiddenEntries.filter { $0 != key }
            if !shown { hidden.append(key) }
            section.hiddenEntries = hidden
        }
    }

    // MARK: Undo

    /// Whether the project and its data are the same, whatever has been saved since.
    public func hasSameContent(as other: CVDocument) -> Bool {
        project == other.project && tables == other.tables
    }

    /// Puts the project and its data back as they are in `other`, an earlier state of this document,
    /// marking the files that differ from now as changed so that saving writes them.
    public mutating func restore(_ other: CVDocument) {
        for (path, table) in other.tables where tables[path] != table { changed.insert(path) }
        // A file saved since `other` exists now, even if it was missing then.
        missingFiles = other.missingFiles.filter { missingFiles.contains($0) || tables[$0] == nil }
        tables = other.tables
        project = other.project
    }

    // MARK: Sections

    /// Moves a section to the place of another one: after it when it comes from above, before it when
    /// it comes from below.
    public mutating func moveSection(_ id: String, to other: String) {
        var sections = project.sections
        guard let from = sections.firstIndex(where: { $0.id == id }), let to = sections.firstIndex(where: { $0.id == other }) else { return }
        sections.insert(sections.remove(at: from), at: to)
        project.sections = sections
    }

    /// Switches every header field, section, row and highlight on. Used by "Show all".
    public mutating func showAll() {
        project.hiddenProfile = []
        project.sections = project.sections.map { var s = $0; s.show = true; s.hiddenGroups = []; s.hiddenEntries = []; return s }
        for path in tables.keys where tables[path]!.rows.contains(where: { !Self.isShown($0) }) {
            tables[path]!.rows = tables[path]!.rows.map { var r = $0; r["show"] = "true"; return r }
            changed.insert(path)
        }
    }

    public mutating func updateSection(_ id: String, _ change: (inout CVSection) -> Void) {
        guard let i = project.sections.firstIndex(where: { $0.id == id }) else { return }
        let old = project.sections[i]
        change(&project.sections[i])
        let new = project.sections[i]
        // A field switched to or from translated moves its values to the matching columns.
        for field in new.fields {
            guard let before = old.fields.first(where: { $0.key == field.key }), before.translate != field.translate else { continue }
            let from = before.columns(languages), to = field.columns(languages)
            edit(id) { table in
                table.ensureColumns(to)
                for r in table.rows.indices { table.rows[r][to[0]] = table.rows[r][from[0]] ?? "" }
                table.columns.removeAll { from.contains($0) && !to.contains($0) }
                for r in table.rows.indices { for c in from where !to.contains(c) { table.rows[r][c] = nil } }
            }
        }
        if new.enabled, new.layout == .bibliography, !new.source.isEmpty, bibliographies[new.source] == nil {
            bibliographies[new.source] = []
            missingFiles.insert(new.source)
        }
        if new.enabled, let path = new.selection, tables[path] == nil {
            tables[path] = Table(columns: ["id", "show"])
            changed.insert(path)
        }
        if new.enabled, new.isTabular {
            for path in [new.source, new.highlights].compactMap({ $0 }) where tables[path] == nil {
                tables[path] = Table()
                changed.insert(path)
            }
            ensureColumns(new)
        }
    }

    public mutating func addSection(_ section: CVSection) {
        project.sections.append(section)
        updateSection(section.id) { _ in }
    }

    // MARK: Translations

    /// Translations that are missing in `language` for what is shown: a translated field or highlight
    /// with text in another language but none in this one.
    public func missingTranslations(_ language: String) -> [MissingTranslation] {
        var out: [MissingTranslation] = []
        let others = languages.filter { $0 != language }
        func missing(_ row: [String: String], _ column: (String) -> String) -> Bool {
            (row[column(language)] ?? "").isEmpty && others.contains { !(row[column($0)] ?? "").isEmpty }
        }
        for section in sections where section.show && section.isTabular {
            for row in rows(section) where Self.isShown(row) {
                let ref = EntryRef(section: section.id, id: row["id"] ?? "")
                for field in section.fields where field.translate && missing(row, field.column) {
                    out.append(MissingTranslation(entry: ref, what: field.label))
                }
                for (_, h) in highlights(ref) where Self.isShown(h) && missing(h, { "text_\($0)" }) {
                    out.append(MissingTranslation(entry: ref, what: "Highlight"))
                }
            }
        }
        return out
    }

    // MARK: Problems

    /// What is wrong in the project's files: missing data files, rows without an id or with the id of
    /// another row in the same file (edits would change only the first), highlights of entries that
    /// don't exist (they never show), and sections with the same id.
    public var problems: [Problem] {
        var out: [Problem] = []
        var sectionIDs: Set<String> = []
        for section in project.sections {
            if section.id.isEmpty {
                out.append(Problem(file: fileName, message: "a section has no id"))
            } else if !sectionIDs.insert(section.id).inserted {
                out.append(Problem(file: fileName, message: "more than one section has the id “\(section.id)”"))
            }
        }
        var checked: Set<String> = []
        for section in sections where section.layout == .bibliography && missingFiles.contains(section.source) && checked.insert(section.source).inserted {
            out.append(Problem(file: section.source, message: "the file doesn't exist; section “\(section.id)” is empty"))
        }
        for section in sections {
            guard let path = section.selection, missingFiles.contains(path), checked.insert(path).inserted else { continue }
            out.append(Problem(file: path, message: "the file doesn't exist; section “\(section.id)” has no selection"))
        }
        for section in sections where section.isTabular && checked.insert(section.source).inserted {
            if section.source.isEmpty {
                out.append(Problem(file: fileName, message: "section “\(section.id)” has no source file"))
                continue
            }
            if missingFiles.contains(section.source) {
                out.append(Problem(file: section.source, message: "the file doesn't exist; section “\(section.id)” is empty"))
            }
            var seen: [String: Int] = [:]
            for (line, row) in rows(section).enumerated() {
                let id = row["id"]?.trimmingCharacters(in: .whitespaces) ?? ""
                if id.isEmpty {
                    out.append(Problem(file: section.source, message: "row \(line + 1) has no id"))
                } else if seen[id] != nil {
                    out.append(Problem(file: section.source, message: "rows \(seen[id]! + 1) and \(line + 1) have the same id “\(id)”"))
                } else {
                    seen[id] = line
                }
            }
            guard let path = section.highlights, checked.insert(path).inserted else { continue }
            if missingFiles.contains(path) {
                out.append(Problem(file: path, message: "the file doesn't exist; section “\(section.id)” has no highlights"))
            }
            let strays = (tables[path]?.rows ?? []).compactMap { $0["entry"] }.filter { seen[$0] == nil }
            for entry in strays.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } } {
                let count = strays.filter { $0 == entry }.count
                out.append(Problem(file: path, message: count == 1
                    ? "a highlight belongs to “\(entry)”, which isn't in \(section.source)"
                    : "\(count) highlights belong to “\(entry)”, which isn't in \(section.source)"))
            }
        }
        return out
    }

    /// How many sections, rows and highlights are shown, of how many.
    public var shownCount: (shown: Int, total: Int) {
        var shown = 0, total = 0
        for section in sections {
            total += 1
            if section.show { shown += 1 }
            for (group, entries) in publications(section) {
                total += 1 + entries.count
                if section.show && isGroupShown(section, group) {
                    shown += 1 + entries.filter { isPublicationShown(section, $0) }.count
                }
            }
            for row in rows(section) {
                let ref = EntryRef(section: section.id, id: row["id"] ?? "")
                let on = section.show && Self.isShown(row)
                total += 1
                if on { shown += 1 }
                for (_, h) in highlights(ref) {
                    total += 1
                    if on && Self.isShown(h) { shown += 1 }
                }
            }
        }
        return (shown, total)
    }

    // MARK: Private

    /// Changes a section's data file, or its highlights file.
    private mutating func edit(_ sectionID: String, highlights: Bool = false, _ change: (inout Table) -> Void) {
        guard let section = section(sectionID), let path = highlights ? section.highlights : section.source else { return }
        var table = tables[path] ?? Table()
        change(&table)
        if table != tables[path] {
            tables[path] = table
            changed.insert(path)
        }
    }

    /// New files get the columns of their section's fields; existing ones keep theirs plus missing ones.
    private mutating func ensureColumns(_ section: CVSection) {
        let wanted = ["id"] + section.fields.flatMap { $0.columns(languages) } + ["show"]
        if var table = tables[section.source] {
            table.ensureColumns(wanted)
            tables[section.source] = table
        }
        if let path = section.highlights, var table = tables[path] {
            table.ensureColumns(["entry"] + languages.map { "text_\($0)" } + ["show"])
            tables[path] = table
        }
    }
}
