import Foundation
import Testing
@testable import TailorCore

/// The example project in the repository, copied to a temporary folder so tests can change it.
func exampleCopy() throws -> URL {
    let source = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Example")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tailor-\(UUID().uuidString)")
    try FileManager.default.copyItem(at: source, to: folder)
    return folder
}

@Suite struct JSONTests {
    @Test func keepsOrderAndFormatting() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Example/example.cv.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        let json = try JSON(parsing: Data(text.utf8))
        #expect(json.formatted() == text)
        #expect(json.object?.map(\.key) == ["template", "languages", "profile", "letter", "sections"])
    }

    @Test func escapesAndUnicode() throws {
        let json = try JSON(parsing: Data(#"{"a": "„Zitat“ \"q\" \n 😀", "b": [1, 2.5, -3], "c": null}"#.utf8))
        #expect(json["a"]?.string == "„Zitat“ \"q\" \n 😀")
        #expect(try JSON(parsing: Data(json.formatted().utf8)) == json)
        #expect(json.formatted() == #"{\#n  "a": "„Zitat“ \"q\" \n 😀",\#n  "b": [1, 2.5, -3],\#n  "c": null\#n}\#n"#)
        #expect(JSON.object([("a", .bool(true)), ("b", .null)]).formatted() == "{ \"a\": true, \"b\": null }\n")
    }

    @Test func setsAndRemovesKeys() {
        var json = JSON.object([("a", .bool(true))])
        json["b"] = .string("x")
        json["a"] = nil
        #expect(json == .object([("b", .string("x"))]))
    }

    @Test func reportsErrorLine() {
        #expect(throws: JSONError.self) { try JSON(parsing: Data("{\n\"a\": tru }".utf8)) }
    }
}

@Suite struct TableTests {
    @Test func parsesQuotedFields() {
        let table = Table(csv: "id,text,show\r\na,\"one, \"\"two\"\"\nthree\",true\nb,,false\n")
        #expect(table.columns == ["id", "text", "show"])
        #expect(table.rows.count == 2)
        #expect(table.rows[0]["text"] == "one, \"two\"\nthree")
        #expect(table.rows[1]["text"] == "")
    }

    @Test func roundTrips() {
        let text = "id,text_en,show\na,\"Munich, Germany\",true\nb,\"say \"\"hi\"\"\",false\n"
        #expect(Table(csv: text).csv == text)
    }

    @Test func ignoresByteOrderMark() {
        let table = Table(csv: "\u{FEFF}id,text_en,show\na,Hello,true\n")
        #expect(table.columns == ["id", "text_en", "show"])
        #expect(table.rows[0]["id"] == "a")
        #expect(table.csv == "id,text_en,show\na,Hello,true\n")
    }

    @Test func addsColumnsBeforeShow() {
        var table = Table(csv: "id,show\n")
        table.ensureColumns(["id", "title_en", "title_de", "show"])
        #expect(table.columns == ["id", "title_en", "title_de", "show"])
    }
}

@Suite struct DocumentTests {
    @Test func loadsExample() throws {
        let folder = try exampleCopy()
        let document = try CVDocument(url: folder.appendingPathComponent("example.cv.json"))
        #expect(document.languages == ["en", "de"])
        #expect(document.sections.map(\.id) == ["summary", "work", "skills"])
        let acme = EntryRef(section: "work", id: "acme")
        #expect(document.label(acme) == "Acme Corp.")
        #expect(document.highlights(acme).count == 2)
        #expect(document.shownCount == (shown: 9, total: 10))
        #expect(document.changed.isEmpty)
        #expect(document.label(EntryRef(section: "summary", id: "summary")) == "Engineer who likes small tools.")
        #expect(CVDocument.withoutMarkup(##"*bold*, _it_ and 5\* \#x"##) == "bold, it and 5* #x")
    }

    @Test func editsAndSavesOnlyChangedFiles() throws {
        let folder = try exampleCopy()
        let url = folder.appendingPathComponent("example.cv.json")
        var document = try CVDocument(url: url)
        let acme = EntryRef(section: "work", id: "acme")
        document.setShown(acme, false)
        document.set(acme, "title_de", "Entwickler")
        #expect(document.changed == ["data/work.csv"])
        try document.save(to: folder)
        #expect(document.changed.isEmpty)

        let reloaded = try CVDocument(url: url)
        #expect(reloaded.row(acme)?["show"] == "false")
        #expect(reloaded.row(acme)?["title_de"] == "Entwickler")
        let summary = try String(contentsOf: folder.appendingPathComponent("data/summary.csv"), encoding: .utf8)
        #expect(summary.hasPrefix("id,text_en,text_de,show\n"))
    }

    @Test func addsAndRemovesRowsAndHighlights() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        let new = document.addRow(to: "work")
        #expect(new.id == "new-1")
        // Work is listed newest first, so a new job goes on top.
        #expect(document.rows(document.section("work")!).map { $0["id"] } == ["new-1", "acme", "startup"])
        document.addHighlight(new)
        document.setHighlight(new, index: document.highlights(new)[0].index, "text_en", "Did things")
        #expect(document.highlights(new).map { $0.row["text_en"] } == ["Did things"])
        document.addHighlight(EntryRef(section: "work", id: "acme"))
        #expect(document.highlights(EntryRef(section: "work", id: "acme")).count == 3)
        document.moveRow(new, by: 1)
        #expect(document.rows(document.section("work")!).map { $0["id"] } == ["acme", "new-1", "startup"])
        document.removeRow(new)
        #expect(document.row(new) == nil)
        #expect(document.highlights(new).isEmpty)
    }

    @Test func addsRowsWhereTheSectionsOrderPutsThem() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        let work = document.section("work")!
        #expect(document.isNewestFirst(work))
        // Oldest first: a new row goes last.
        document.moveRow(EntryRef(section: "work", id: "acme"), by: 1)
        #expect(!document.isNewestFirst(work))
        let last = document.addRow(to: "work")
        #expect(document.rows(work).last?["id"] == last.id)
        // Sections without dates add at the end; asking for the top puts it there.
        #expect(!document.isNewestFirst(document.section("skills")!))
        let top = document.addRow(to: "skills", atTop: true)
        #expect(document.rows(document.section("skills")!).first?["id"] == top.id)
    }

    @Test func findsMissingTranslations() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        let acme = EntryRef(section: "work", id: "acme")
        document.set(acme, "title_de", "")
        document.setHighlight(acme, index: 0, "text_de", "")
        #expect(document.missingTranslations("de").map(\.what) == ["Position", "Highlight"])
        #expect(document.missingTranslations("en").isEmpty)
        document.setShown(acme, false)
        #expect(document.missingTranslations("de").isEmpty)
    }

    @Test func editsIntros() throws {
        let url = try exampleCopy().appendingPathComponent("example.cv.json")
        let old = try CVDocument(url: url)
        var document = old
        #expect(document.section("skills")?.intro("de") == "Was ich _jeden Tag_ benutze.")
        #expect(document.section("work")?.hasIntro == false)

        // A new intro goes next to the title, and stays while it is empty.
        document.updateSection("work") { $0.addIntro(languages: ["en", "de"]) }
        let keys = document.section("work")?.json.object?.map(\.key) ?? []
        #expect(keys.prefix(3) == ["id", "title", "intro"])
        #expect(document.missingTranslations("de").isEmpty)
        document.updateSection("work") { $0.setIntro("My *jobs*.", for: "en") }
        #expect(document.changed == ["example.cv.json"])
        #expect(document.changes(since: old) == [Change(place: "Work Experience", what: "Intro · EN", old: "", new: "My *jobs*.")])

        // Missing in German until it is translated, unless the section is hidden.
        #expect(document.missingTranslations("de") == [MissingTranslation(section: "work", entry: nil, what: "Intro")])
        let tasks = document.translationTasks()
        #expect(tasks.map(\.target) == [.intro(section: "work")])
        #expect(document.translationTasks(entry: EntryRef(section: "work", id: "acme")).isEmpty)
        let task = try #require(tasks.first)
        let applied = document.apply(task, "Meine *Stellen*."), again = document.apply(task, "Jobs")
        #expect(applied && !again)
        #expect(document.section("work")?.intro("de") == "Meine *Stellen*.")
        #expect(document.missingTranslations("de").isEmpty)

        // "=" is the same as the other language: neither missing nor a text to translate.
        document.updateSection("work") { $0.setIntro(SameText.mark, for: "de") }
        #expect(document.missingTranslations("de").isEmpty && document.translationTasks().isEmpty)
        document.updateSection("work") { $0.setIntro("", for: "en") }
        #expect(document.missingTranslations("en").isEmpty && document.translationTasks().isEmpty)

        document.updateSection("work") { $0.removeIntro() }
        #expect(document.hasSameContent(as: old))
    }

    @Test func keepsPlainIntros() {
        var section = CVSection(json: .object([("id", .string("work")), ("intro", .string("Jobs"))]))
        #expect(section.intro("en") == "Jobs" && section.intro("de") == "Jobs")
        section.setIntro("Work", for: "en")
        #expect(section.json["intro"] == .string("Work"))
    }

    @Test func togglesSectionsInProjectFile() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        document.updateSection("skills") { $0.show = false }
        #expect(document.changed == ["example.cv.json"])
        #expect(document.project.json.formatted().contains(#""show": false"#))
        document.showAll()
        #expect(document.section("skills")?.show == true)
    }

    @Test func togglesProfileFields() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        let old = document
        document.project.setProfileShown("email", false)
        document.project.setProfileShown("position", false)
        #expect(document.project.hiddenProfile == ["position", "email"])
        #expect(!document.project.isProfileShown("email") && document.project.isProfileShown("name"))
        #expect(document.changed == ["example.cv.json"])
        #expect(document.project.json.object?.map(\.key) == ["template", "languages", "profile", "profile-hidden", "letter", "sections"])
        #expect(document.changes(since: old).contains(Change(place: "Header & contact", what: "email · In CV", old: "yes", new: "no")))
        document.project.setProfileShown("position", true)
        #expect(document.project.hiddenProfile == ["email"])
        document.showAll()
        #expect(document.project.json["profile-hidden"] == nil)
        #expect(document.project == old.project)
    }

    @Test func guessesAndStoresSectionStyle() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        #expect(document.section("work")?.icon == "briefcase")
        #expect(document.changed.isEmpty)
        document.updateSection("work") { $0.icon = "hammer"; $0.color = "#123456" }
        #expect(document.section("work")?.icon == "hammer")
        #expect(document.project.json.formatted().contains(##""color": "#123456""##))
    }

    @Test func movesValuesWhenTranslationIsSwitched() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        document.updateSection("work") { s in s.fields = s.fields.map { var f = $0; if f.key == "org" { f.translate = true }; return f } }
        let table = document.tables["data/work.csv"]!
        #expect(table.columns == ["id", "start", "end", "title_en", "title_de", "location_en", "location_de", "org_en", "org_de", "show"])
        #expect(table.rows[0]["org_en"] == "Acme Corp.")
        #expect(table.rows[0]["org"] == nil)
    }

    @Test func keepsDataOfDisabledSections() throws {
        let folder = try exampleCopy()
        let url = folder.appendingPathComponent("example.cv.json")
        var document = try CVDocument(url: url)
        document.updateSection("skills") { $0.enabled = false }
        try document.save(to: folder)
        document = try CVDocument(url: url)
        #expect(!document.sections.contains { $0.id == "skills" })
        document.updateSection("skills") { $0.enabled = true }
        #expect(document.changed == ["example.cv.json"])
        #expect(document.rows(document.section("skills")!).count == 1)
    }

    @Test func addsSectionWithFiles() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        document.addSection(CVSection(id: "teaching", title: ["en": "Teaching", "de": "Lehre"], layout: .entries, languages: document.languages))
        #expect(document.changed == ["example.cv.json", "data/teaching.csv", "data/teaching-highlights.csv"])
        #expect(document.section("teaching")?.title("de") == "Lehre")
        #expect(document.tables["data/teaching.csv"]?.columns.first == "id")
    }

    @Test func findsNoProblemsInExample() throws {
        let document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        #expect(document.problems.isEmpty)
        #expect(document.missingFiles.isEmpty)
    }

    @Test func findsProblemsInFiles() throws {
        let folder = try exampleCopy()
        let data = folder.appendingPathComponent("data")
        try Data("id,org,start,end,title_en,title_de,location_en,location_de,show\nacme,A,,,,,,,true\nacme,B,,,,,,,true\n,C,,,,,,,true\n".utf8)
            .write(to: data.appendingPathComponent("work.csv"))
        try Data("entry,text_en,text_de,show\nacme,x,y,true\ngone,x,y,true\ngone,z,w,true\nnew-1,x,y,true\n".utf8)
            .write(to: data.appendingPathComponent("work-highlights.csv"))
        try FileManager.default.removeItem(at: data.appendingPathComponent("skills.csv"))
        let url = folder.appendingPathComponent("example.cv.json")
        var document = try CVDocument(url: url)
        #expect(document.missingFiles == ["data/skills.csv"])
        #expect(document.problems.map(\.description) == [
            "data/work.csv: rows 1 and 2 have the same id “acme”",
            "data/work.csv: row 3 has no id",
            "data/work-highlights.csv: 2 highlights belong to “gone”, which isn't in data/work.csv",
            "data/work-highlights.csv: a highlight belongs to “new-1”, which isn't in data/work.csv",
            "data/skills.csv: the file doesn't exist; section “skills” is empty",
        ])
        // A new row doesn't take the id of stray highlights.
        #expect(document.addRow(to: "work").id == "new-2")

        // Saving the missing file creates it.
        document.addRow(to: "skills")
        try document.save(to: folder)
        #expect(document.missingFiles.isEmpty)
        #expect(try CVDocument(url: url).missingFiles.isEmpty)
    }

    @Test func findsDuplicateSections() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        document.project.sections += [document.section("skills")!]
        #expect(document.problems.map(\.description) == ["example.cv.json: more than one section has the id “skills”"])
    }

    @Test func namesExportsAfterProjectFile() {
        #expect(CVDocument.baseName("jane-doe.cv.json") == "jane-doe")
        #expect(CVDocument.baseName("cv.json") == "cv")
        #expect(CVDocument.baseName("my.json.notes.cv.json") == "my.json.notes")
        #expect(CVDocument.baseName("project") == "project")
    }

    @Test func describesChanges() throws {
        let url = try exampleCopy().appendingPathComponent("example.cv.json")
        let old = try CVDocument(url: url)
        var new = old
        let acme = EntryRef(section: "work", id: "acme")
        new.set(acme, "title_de", "Entwickler")
        new.setHighlight(acme, index: 0, "text_en", "Built the new billing service")
        new.project.options = [("accent", .string("#DC3522")), ("footer", .bool(true))]
        let changes = new.changes(since: old)
        #expect(changes.contains(Change(place: "Template", what: "accent", old: "#2B5C8A", new: "#DC3522")))
        #expect(changes.contains(Change(place: "Work Experience › Acme Corp.", what: "Position · DE", old: "Softwareentwickler", new: "Entwickler")))
        #expect(changes.contains(Change(place: "Work Experience › Acme Corp.", what: "Highlight", old: "", new: "Built the new billing service")))
        #expect(new.changes(since: new).isEmpty)
    }

    @Test func diffsWords() {
        let diff = WordDiff.diff("Lead a team of three", "Lead a team of four people")
        #expect(diff.map(\.text) == ["Lead", "a", "team", "of", "three", "four", "people"])
        #expect(diff.filter { $0.kind == .removed }.map(\.text) == ["three"])
        #expect(diff.filter { $0.kind == .inserted }.map(\.text) == ["four", "people"])
    }
}

@Suite struct BibliographyTests {
    static let bib = """
    % A comment with @article{fake, in it}
    @string{jmlr = "Journal of Machine Learning Research"}
    @article{doe2024fair,
      author  = {Doe, Jane and M{\\"u}ller, Hans},
      title   = {Fairness Under {Distribution} Shift},
      journal = jmlr,
      year    = {2024},
    }
    @inproceedings{doe2022best, title = "Robust {P}rediction", booktitle = {FAccT}, year = 2022}
    @misc{doe2025preprint,
      title = {Large-Scale Evaluation of {\\c{C}}ats and Caf{\\'e}s},
      year = {2025}, eprint = {2501.00001}, archiveprefix = {arXiv},
    }
    @phdthesis{doe2023thesis, title = {A Thesis}, school = {Somewhere}, year = {2023}}
    @article{doe2018old, title = {Old}, journal = {Student Journal}, year = {2018}, include = {0}}
    @article{doe2019de, title = {Nur Englisch}, journal = {J}, year = {2019}, include_de = {0}, cvgroup = {Other}}
    """

    @Test func parsesEntriesAndGroups() {
        let entries = Bibliography.parse(Self.bib)
        #expect(entries.map(\.key) == ["doe2024fair", "doe2022best", "doe2025preprint", "doe2023thesis", "doe2018old", "doe2019de"])
        #expect(entries.map(\.group) == ["journal", "conference", "preprint", "thesis", "journal", "other"])
        #expect(entries[0].title == "Fairness Under Distribution Shift")
        #expect(entries[0].fields["author"] == #"Doe, Jane and M{\"u}ller, Hans"#)
        #expect(entries[1].title == "Robust Prediction")
        #expect(entries[1].year == "2022")
        #expect(entries[1].venue == "FAccT")
        #expect(entries[2].venue == "arXiv:2501.00001")
        #expect(entries[2].title == "Large-Scale Evaluation of Çats and Cafés")
        #expect(!entries[4].isIncluded("en"))
        #expect(entries[5].isIncluded("en") && !entries[5].isIncluded("de"))
    }

    @Test func selectsPapersInACSVFile() throws {
        let folder = try exampleCopy()
        try Data(Self.bib.utf8).write(to: folder.appendingPathComponent("data/publications.bib"))
        let url = folder.appendingPathComponent("example.cv.json")
        let file = folder.appendingPathComponent("data/publications-selection.csv")
        var document = try CVDocument(url: url)
        var added = CVSection(id: "publications", title: ["en": "Publications", "de": "Publikationen"],
                              layout: .bibliography, languages: document.languages)
        added.setSelectedTitle("Selected Publications", for: "en")
        added.setSelectedTitle("Ausgewählte Publikationen", for: "de")
        document.addSection(added)
        try document.save(to: folder)
        #expect(try String(contentsOf: file, encoding: .utf8) == "id,show\n")

        document = try CVDocument(url: url)
        #expect(document.paths.contains("data/publications-selection.csv"))
        #expect(document.problems.isEmpty)
        func section() -> CVSection { document.section("publications")! }
        // Papers without a row are shown; one that the .bib file leaves out doesn't make it a selection.
        #expect(document.heading(section(), "en") == "Publications")

        // Only the CSV file changes.
        let before = document
        document.setPublicationShown("publications", "doe2019de", false)
        #expect(document.changed == ["data/publications-selection.csv"])
        #expect(document.heading(section(), "en") == "Selected Publications")
        // The German CV never had this paper, so it still shows all of its own.
        #expect(document.heading(section(), "de") == "Publikationen")
        #expect(document.changes(since: before) == [Change(place: "Publications › Nur Englisch", what: "In CV", old: "yes", new: "no")])
        try document.save(to: folder)
        #expect(try String(contentsOf: file, encoding: .utf8) == """
        id,show
        doe2024fair,true
        doe2022best,true
        doe2025preprint,true
        doe2023thesis,true
        doe2018old,true
        doe2019de,false

        """)

        // A group's tick is its papers' ticks.
        #expect(!document.isGroupShown(section(), "other"))
        document.setGroupShown("publications", "preprint", false)
        #expect(document.hiddenPublications(section()) == ["doe2025preprint", "doe2019de"])
        #expect(document.heading(section(), "de") == "Ausgewählte Publikationen")
        document.setPublicationShown("publications", "doe2025preprint", true)
        #expect(document.isGroupShown(section(), "preprint"))
        document.showAll()
        #expect(document.heading(section(), "en") == "Publications")

        // What the project file hid moves to the CSV file with the first tick.
        document.updateSection("publications") { $0.hiddenGroups = ["thesis"]; $0.hiddenEntries = ["doe2022best"] }
        document.setPublicationShown("publications", "doe2024fair", false)
        #expect(document.hiddenPublications(section()) == ["doe2024fair", "doe2022best", "doe2023thesis"])
        #expect(section().hiddenGroups.isEmpty && section().hiddenEntries.isEmpty)

        try FileManager.default.removeItem(at: file)
        #expect(try CVDocument(url: url).problems.map(\.description)
                == ["data/publications-selection.csv: the file doesn't exist; section “publications” has no selection"])
    }

    /// Without a selection file, the project file has what is ticked off.
    @Test func togglesGroupsAndPapers() throws {
        let folder = try exampleCopy()
        try Data(Self.bib.utf8).write(to: folder.appendingPathComponent("data/publications.bib"))
        let url = folder.appendingPathComponent("example.cv.json")
        var document = try CVDocument(url: url)
        var added = CVSection(id: "publications", title: ["en": "Publications"], layout: .bibliography, languages: document.languages)
        added.json["selection"] = nil
        document.addSection(added)
        try document.save(to: folder)
        document = try CVDocument(url: url)
        #expect(document.paths.contains("data/publications.bib"))
        let section = document.section("publications")!
        // Newest first within a group; papers left out of every language aren't listed.
        #expect(document.publications(section).map(\.group) == ["journal", "conference", "preprint", "thesis", "other"])
        #expect(document.publications(section).flatMap(\.entries).map(\.key)
                == ["doe2024fair", "doe2022best", "doe2025preprint", "doe2023thesis", "doe2019de"])
        let before = document
        let total = document.shownCount
        document.setGroupShown("publications", "preprint", false)
        document.setPublicationShown("publications", "doe2024fair", false)
        #expect(document.section("publications")!.hiddenGroups == ["preprint"])
        #expect(document.section("publications")!.hiddenEntries == ["doe2024fair"])
        #expect(document.shownCount.shown == total.shown - 3)
        #expect(document.shownCount.total == total.total)
        let changes = document.changes(since: before)
        #expect(changes.contains(Change(place: "Publications › Preprints", what: "In CV", old: "yes", new: "no")))
        #expect(changes.contains(Change(place: "Publications › Fairness Under Distribution Shift", what: "In CV", old: "yes", new: "no")))
        try document.save(to: folder)
        let json = try String(contentsOf: url, encoding: .utf8)
        #expect(json.contains(#""groups-hidden": ["preprint"]"#))
        #expect(json.contains(#""entries-hidden": ["doe2024fair"]"#))
        document.setGroupShown("publications", "preprint", true)
        document.showAll()
        #expect(document.section("publications")!.hiddenGroups.isEmpty)
        #expect(document.section("publications")!.hiddenEntries.isEmpty)
        #expect(document.section("publications")!.json["groups-hidden"] == nil)
    }

    @Test func reportsAMissingBibFile() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        document.addSection(CVSection(id: "papers", title: ["en": "Papers"], layout: .bibliography, languages: document.languages))
        #expect(document.problems.map(\.description) == ["data/papers.bib: the file doesn't exist; section “papers” is empty"])
    }
}

@Suite struct ToolTests {
    @Test func compilesExampleWithTypst() async throws {
        guard let tool = Tool.locate("typst") else { return }
        let folder = try exampleCopy()
        let document = try CVDocument(url: folder.appendingPathComponent("example.cv.json"))
        let pdfs = try await Typst(tool: tool).compileAll(
            project: document.project, fileName: document.fileName, folder: folder, languages: document.languages,
            into: folder.appendingPathComponent("out"), name: { "cv-\($0).pdf" })
        for language in ["en", "de"] {
            let data = try Data(contentsOf: try #require(pdfs[language]))
            #expect(data.starts(with: Data("%PDF".utf8)))
        }
        #expect(document.project.documents == [.cv, .letter])
        let letter = folder.appendingPathComponent("out/letter.pdf")
        try await Typst(tool: tool).compile(project: document.project, fileName: document.fileName, folder: folder,
                                            kind: .letter, language: "de", to: letter)
        #expect(try Data(contentsOf: letter).starts(with: Data("%PDF".utf8)))
    }

    @Test func reportsTypstErrors() async throws {
        guard let tool = Tool.locate("typst") else { return }
        let folder = try exampleCopy()
        try Data("#let x = ".utf8).write(to: folder.appendingPathComponent("template.typ"))
        let document = try CVDocument(url: folder.appendingPathComponent("example.cv.json"))
        await #expect(throws: Tool.Failure.self) {
            try await Typst(tool: tool).compile(project: document.project, fileName: document.fileName, folder: folder,
                                                language: "en", to: folder.appendingPathComponent("x.pdf"))
        }
    }

    @Test func commitsAndReadsHistory() async throws {
        guard let tool = Tool.locate("git") else { return }
        let folder = try exampleCopy()
        let git = Git(tool: tool, folder: folder)
        try await git.initRepository()
        try await tool.output(["config", "user.email", "test@example.com"], in: folder)
        try await tool.output(["config", "user.name", "Test"], in: folder)
        #expect(await git.prefix() == "")
        #expect(try await git.commit("First"))
        #expect(try await !git.commit("Nothing"))

        let url = folder.appendingPathComponent("example.cv.json")
        var document = try CVDocument(url: url)
        document.set(EntryRef(section: "work", id: "acme"), "org", "Acme Inc.")
        try document.save(to: folder)
        #expect(try await git.changedFiles() == ["data/work.csv"])
        try await git.commit("Rename Acme")

        let log = try await git.log()
        #expect(log.map(\.subject) == ["Rename Acme", "First"])
        let old = await git.file("data/work.csv", at: log[1].hash, prefix: "")
        #expect(old.map { String(decoding: $0, as: UTF8.self) }?.contains("Acme Corp.") == true)

        let first = try #require(await git.snapshot("example.cv.json", at: log[1].hash, prefix: ""))
        #expect(document.changes(since: first).map(\.what) == ["Organisation"])
        #expect(await git.snapshot("example.cv.json", at: log[1].hash + "^", prefix: "") == nil)

        try await git.restore(log[1].hash)
        #expect(try CVDocument(url: url).row(EntryRef(section: "work", id: "acme"))?["org"] == "Acme Corp.")
    }

    @Test func keepsPreviewsOutOfVersions() async throws {
        let folder = try exampleCopy()
        let cache = PreviewCache(projectFolder: folder, fileName: "example.cv.json")
        #expect(cache.file(.letter, "de").lastPathComponent == "example-letter-de.pdf")
        try cache.prepare()
        try cache.write(Data("old".utf8), .cv, "en")
        try cache.prepare()
        try cache.write(Data("new".utf8), .cv, "en")
        #expect(try Data(contentsOf: folder.appendingPathComponent("cache/example-en.pdf")) == Data("new".utf8))

        if let tool = Tool.locate("git") {
            let git = Git(tool: tool, folder: folder)
            try await git.initRepository()
            #expect(try await !git.changedFiles().contains { $0.hasPrefix("cache") })
        }

        cache.remove(.cv, "en")
        #expect(!FileManager.default.fileExists(atPath: cache.file(.cv, "en").path))
    }

    @Test func readsLetterHistory() async throws {
        guard let tool = Tool.locate("git") else { return }
        let folder = try exampleCopy()
        let git = Git(tool: tool, folder: folder)
        try await git.initRepository()
        try await tool.output(["config", "user.email", "test@example.com"], in: folder)
        try await tool.output(["config", "user.name", "Test"], in: folder)
        try await git.commit("First")

        let url = folder.appendingPathComponent("example.cv.json")
        var document = try CVDocument(url: url)
        document.set(EntryRef(section: "work", id: "acme"), "org", "Acme Inc.")
        try document.save(to: folder)
        try await git.commit("Rename Acme")
        document.project.setLetter("body", language: "en", "A new letter.")
        try document.save(to: folder)
        try await git.commit("Rewrite letter")
        document.project.setProfileShown("email", false)
        try document.save(to: folder)
        try await git.commit("Hide email")

        let (versions, letters) = await git.letterVersions("example.cv.json", prefix: "")
        #expect(versions.map(\.version.subject) == ["Rewrite letter", "First"])
        #expect(versions[0].text("body", "en", in: ["en", "de"]) == "A new letter.")
        #expect(versions[1].text("body", "en", in: ["en", "de"]) != "A new letter.")
        #expect(letters.count == 3)
        // Read again, nothing new is read from git.
        #expect(await git.letterVersions("example.cv.json", prefix: "", known: letters).versions == versions)
    }

    @Test func findsLetterChanges() {
        func version(_ name: String) -> Version { Version(hash: name, author: "", date: Date(), subject: name) }
        let a = JSON.object([("body", .string("a"))]), b = JSON.object([("body", .string("b"))])
        let changes = LetterVersion.changes([(version("5"), nil), (version("4"), b), (version("3"), b),
                                             (version("2"), a), (version("1"), nil)])
        #expect(changes.map(\.version.hash) == ["5", "3", "2"])
    }

    @Test func pullsAndPushes() async throws {
        guard let tool = Tool.locate("git") else { return }
        let remote = FileManager.default.temporaryDirectory.appendingPathComponent("tailor-remote-\(UUID().uuidString)")
        try await tool.output(["init", "-q", "--bare", "-b", "main", remote.path])
        func configure(_ folder: URL) async throws {
            try await tool.output(["config", "user.email", "test@example.com"], in: folder)
            try await tool.output(["config", "user.name", "Test"], in: folder)
        }

        // One Mac starts the history and pushes it.
        let mine = Git(tool: tool, folder: try exampleCopy())
        try await mine.initRepository()
        try await configure(mine.folder)
        try await tool.output(["remote", "add", "origin", remote.path], in: mine.folder)
        try await mine.commit("First")
        try await tool.output(["push", "-q", "-u", "origin", "HEAD:main"], in: mine.folder)
        #expect(await mine.upstream() == "origin/main")
        #expect(await mine.unpushed() == 0)
        #expect(await mine.unpulled() == 0)

        // Another one gets it and commits a change.
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("tailor-other-\(UUID().uuidString)")
        try await tool.output(["clone", "-q", remote.path, other.path])
        try await configure(other)
        let theirs = Git(tool: tool, folder: other)
        var document = try CVDocument(url: other.appendingPathComponent("example.cv.json"))
        document.set(EntryRef(section: "work", id: "acme"), "org", "Acme Inc.")
        try document.save(to: other)
        try await theirs.commit("Rename Acme")
        #expect(await theirs.unpushed() == 1)
        try await theirs.push()
        #expect(await theirs.unpushed() == 0)

        // The first sees it after fetching, and pulls it under an uncommitted change of its own.
        #expect(await mine.unpulled() == 0)
        try await mine.fetch()
        #expect(await mine.unpulled() == 1)
        let url = mine.folder.appendingPathComponent("example.cv.json")
        document = try CVDocument(url: url)
        document.set(EntryRef(section: "skills", id: "languages"), "value_en", "Swift, Typst, Go")
        try document.save(to: mine.folder)
        try await mine.pull()
        #expect(await mine.unpulled() == 0)
        #expect(try await mine.log().map(\.subject) == ["Rename Acme", "First"])
        #expect(try await mine.changedFiles() == ["data/skills.csv"])
        #expect(try CVDocument(url: url).row(EntryRef(section: "work", id: "acme"))?["org"] == "Acme Inc.")
    }
}

@Suite struct UndoTests {
    @Test func undoesAndRedoes() {
        var history = UndoHistory<Int>()
        history.record(0)
        history.record(1)
        #expect(history.undo(2) == 1)
        #expect(history.undo(1) == 0)
        #expect(history.undo(0) == nil)
        #expect(history.redo(0) == 1)
        #expect(history.redo(1) == 2)
        #expect(history.redo(2) == nil)
        #expect(history.undo(2) == 1)
        history.record(1)
        #expect(!history.canRedo)
    }

    @Test func joinsTypingInOneField() {
        var history = UndoHistory<String>(coalescing: 2)
        let start = Date()
        history.record("", key: "a", at: start)
        history.record("H", key: "a", at: start + 1)
        history.record("Hi", key: "a", at: start + 2)
        history.record("Hi!", key: "b", at: start + 2.5)
        history.record("Hi!?", key: "b", at: start + 10)
        history.record("Hi!?.", at: start + 10.1)
        history.record("Hi!?..", at: start + 10.2)
        #expect(history.undoStack == ["", "Hi!", "Hi!?", "Hi!?.", "Hi!?.."])
        // After undoing, typing in the same field starts a new step.
        _ = history.undo("x")
        history.record("Hi!?.", key: "c", at: start + 11)
        history.record("Hi!?.y", key: "c", at: start + 11.5)
        _ = history.undo("Hi!?.yz")
        history.record("Hi!?.", key: "c", at: start + 12)
        #expect(history.undoStack == ["", "Hi!", "Hi!?", "Hi!?.", "Hi!?."])
    }

    @Test func keepsTheLatestSteps() {
        var history = UndoHistory<Int>(limit: 3)
        for i in 0..<5 { history.record(i) }
        #expect(history.undoStack == [2, 3, 4])
    }

    @Test func restoresDocumentAndMarksFilesToSave() throws {
        let folder = try exampleCopy()
        let url = folder.appendingPathComponent("example.cv.json")
        let original = try CVDocument(url: url)
        var document = original
        let acme = EntryRef(section: "work", id: "acme")
        document.set(acme, "title_en", "Boss")
        document.updateSection("work") { $0.show = false }
        try document.save(to: folder)

        document.restore(original)
        #expect(document.hasSameContent(as: original))
        #expect(document.changed == ["example.cv.json", "data/work.csv"])
        try document.save(to: folder)
        #expect(try CVDocument(url: url).hasSameContent(as: original))
    }

    @Test func undoesNewSection() throws {
        let folder = try exampleCopy()
        let url = folder.appendingPathComponent("example.cv.json")
        let before = try CVDocument(url: url)
        var document = before
        document.addSection(CVSection(id: "talks", title: ["en": "Talks", "de": "Vorträge"], layout: .entries, languages: document.languages))
        try document.save(to: folder)
        let after = document

        document.restore(before)
        #expect(document.section("talks") == nil)
        #expect(document.problems.isEmpty)
        try document.save(to: folder)
        document.restore(after)
        #expect(document.section("talks") != nil)
        #expect(document.problems.isEmpty)
    }
}

@Suite struct LetterTests {
    @Test func addsAndEditsALetter() throws {
        var document = try CVDocument(url: exampleCopy().appendingPathComponent("example.cv.json"))
        let before = document
        document.project.json["letter"] = nil
        #expect(!document.project.hasLetter && document.project.documents == [.cv])
        document.project.addLetter(file: "letter.typ")
        #expect(document.project.letterFile == "letter.typ" && document.project.templateFile(.letter) == "letter.typ")
        #expect(document.project.letter("closing")?["de"]?.string == "Mit freundlichen Grüßen")
        #expect(document.project.letter("recipient")?.string == "")
        // Plain fields are set for all languages, translated ones per language.
        document.project.setLetter("recipient", language: "de", "ACME")
        document.project.setLetter("subject", language: "en", "Hello")
        #expect(document.project.letter("recipient") == .string("ACME"))
        #expect(document.project.letter("subject")?["en"]?.string == "Hello" && document.project.letter("subject")?["de"]?.string == "")
        #expect(document.changes(since: before).contains { $0.place == "Cover letter" && $0.what == "recipient" && $0.new == "ACME" })
    }
}

@Suite struct TranslationTests {
    private func document() throws -> CVDocument {
        try CVDocument(url: exampleCopy().appendingPathComponent("example.cv.json"))
    }

    @Test func nothingMissingInTheExample() throws {
        #expect(try document().translationTasks().isEmpty)
    }

    @Test func findsAndAppliesMissingTexts() throws {
        var document = try document()
        let acme = EntryRef(section: "work", id: "acme")
        document.set(acme, "title_de", "")
        let highlight = document.highlights(acme)[1].index
        document.setHighlight(acme, index: highlight, "text_en", "")
        var profile = document.project.profile
        profile[1].value["de"] = .string("")
        document.project.profile = profile

        let tasks = document.translationTasks()
        #expect(tasks.map(\.target) == [.highlight(acme, index: highlight), .profile(key: "position"), .field(acme, key: "title")])
        #expect(document.translationTasks(into: "de", entry: acme).map(\.target) == [.field(acme, key: "title")])
        #expect(document.translationTasks(into: "de", profile: true).map(\.target) == [.profile(key: "position")])

        let title = tasks[2]
        #expect(title.from == "en" && title.to == "de" && title.text == "Software Engineer" && !title.markup)
        #expect(title.prompt.contains("from English into German"))
        #expect(title.prompt.contains("“Work Experience”"))
        #expect(tasks[0].from == "de" && tasks[0].text == "Zwei Junior-Entwickler betreut" && tasks[0].markup)

        let applied = [document.apply(title, "Softwareingenieur"), document.apply(tasks[0], "Mentored two junior developers"),
                       document.apply(tasks[1], "Softwareentwickler")]
        #expect(applied == [true, true, true])
        #expect(document.row(acme)?["title_de"] == "Softwareingenieur")
        #expect(document.highlights(acme)[1].row["text_en"] == "Mentored two junior developers")
        #expect(document.project.profile[1].value["de"]?.string == "Softwareentwickler")
        #expect(document.translationTasks().isEmpty)
    }

    @Test func keepsWhatWasWrittenMeanwhile() throws {
        var document = try document()
        let acme = EntryRef(section: "work", id: "acme")
        document.set(acme, "title_de", "")
        let task = try #require(document.translationTasks().first)
        document.set(acme, "title_de", "Entwicklerin")
        let overwritten = document.apply(task, "Softwareingenieur")
        document.set(acme, "title_de", "")
        document.set(acme, "title_en", "Engineer")
        let stale = document.apply(task, "Softwareingenieur")
        #expect(!overwritten && !stale)
        #expect(document.row(acme)?["title_de"] == "")
    }

    @Test func followsTheOtherLanguageWhereMarkedAsSame() throws {
        var document = try document()
        let acme = EntryRef(section: "work", id: "acme")
        let work = try #require(document.section("work"))
        let title = try #require(work.fields.first { $0.key == "title" })
        document.set(acme, "title_de", SameText.mark)
        document.setHighlight(acme, index: 0, "text_de", SameText.mark)
        document.project.setLetter("body", language: "de", SameText.mark)
        #expect(document.missingTranslations("de").isEmpty && document.missingLetterTranslations("de").isEmpty)
        #expect(document.translationTasks().isEmpty)
        document.set(acme, "title_en", "Engineer")
        #expect(document.text(document.row(acme)!, title, "de") == "Engineer")
        #expect(document.project.letter("body")?.text("de", in: document.languages).hasPrefix("I would like") == true)
        // The mark isn't a text to translate from, or to miss a translation of.
        document.set(acme, "title_en", "")
        #expect(document.text(document.row(acme)!, title, "de") == "")
        #expect(document.missingTranslations("en").isEmpty && document.translationTasks().isEmpty)

        document.updateSection("work") { $0.setTitle(SameText.mark, for: "de") }
        #expect(document.section("work")?.title("de") == "Work Experience")
        #expect(document.section("work")?.ownTitle("de") == SameText.mark)

        var papers = CVSection(id: "papers", title: ["en": "Papers", "de": "Artikel"], layout: .bibliography, languages: document.languages)
        papers.setSelectedTitle("Selected Papers", for: "en")
        papers.setSelectedTitle(SameText.mark, for: "de")
        #expect(SameText.resolve("de", in: document.languages, papers.selectedTitle) == "Selected Papers")
    }

    @Test func translatesTheLetter() throws {
        var document = try document()
        document.project.setLetter("body", language: "de", "")
        #expect(document.missingLetterTranslations("de").map(\.key) == ["body"])
        let tasks = document.translationTasks(letter: true)
        #expect(tasks.map(\.target) == [.letter(key: "body")])
        #expect(tasks[0].from == "en" && tasks[0].markup && tasks[0].text.contains("\n\n"))
        let applied = document.apply(tasks[0], "Hiermit bewerbe ich mich.")
        #expect(applied)
        #expect(document.project.letter("body")?["de"]?.string == "Hiermit bewerbe ich mich.")
        #expect(document.project.letter("body")?["en"]?.string?.hasPrefix("I would like") == true)
        #expect(document.missingLetterTranslations("de").isEmpty)
    }

    @Test func cleansReplies() {
        let task = TranslationTask(target: .profile(key: "position"), from: "en", to: "de", text: "Software Engineer",
                                   context: "position", markup: false)
        #expect(task.cleaned("  „Softwareentwickler“\n") == "Softwareentwickler")
        #expect(task.cleaned("German: \"Softwareentwickler\"") == "Softwareentwickler")
        #expect(task.cleaned("Softwareentwickler\n\n(Note: or Softwareingenieur)") == "Softwareentwickler")
        let markup = TranslationTask(target: .profile(key: "x"), from: "en", to: "de", text: "*Small*\ntools",
                                     context: "text", markup: true)
        #expect(markup.cleaned("*Kleine*\nWerkzeuge") == "*Kleine*\nWerkzeuge")
    }
}

@Suite struct DiskStateTests {
    @Test func tellsOtherAppsChangesFromOwnSaves() throws {
        let folder = try exampleCopy()
        var disk = DiskState()
        var document = try CVDocument(url: folder.appendingPathComponent("example.cv.json"), disk: &disk)
        #expect(Set(disk.files.keys) == Set(document.paths))
        #expect(disk.changed(document.paths, in: folder).isEmpty)

        // Tailor's own save: recorded, so its file system events change nothing.
        let acme = EntryRef(section: "work", id: "acme")
        document.set(acme, "org", "Acme Inc.")
        let written = try document.save(to: folder)
        #expect(Array(written.keys) == ["data/work.csv"])
        #expect(disk.changed(document.paths, in: folder) == ["data/work.csv"])
        for (path, data) in written { disk.record(path, data) }
        #expect(disk.changed(document.paths, in: folder).isEmpty)

        // Another app writes a file, and removes one.
        try Data("id,text_en,text_de,show\n".utf8).write(to: folder.appendingPathComponent("data/summary.csv"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("data/skills.csv"))
        #expect(disk.changed(document.paths, in: folder) == ["data/summary.csv", "data/skills.csv"])
        // Writing back what was there counts as unchanged.
        try disk.files["data/skills.csv"]!.write(to: folder.appendingPathComponent("data/skills.csv"))
        #expect(disk.changed(document.paths, in: folder) == ["data/summary.csv"])
    }

    @Test func recordsMissingFilesAndSavesAroundChangedOnes() throws {
        let folder = try exampleCopy()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("data/skills.csv"))
        var disk = DiskState()
        var document = try CVDocument(url: folder.appendingPathComponent("example.cv.json"), disk: &disk)
        #expect(disk.files["data/skills.csv"] == nil)
        #expect(disk.changed(["data/skills.csv"], in: folder).isEmpty)
        try Data("id,label,value,show\n".utf8).write(to: folder.appendingPathComponent("data/skills.csv"))
        #expect(disk.changed(["data/skills.csv"], in: folder) == ["data/skills.csv"])

        // A file changed on disk is skipped, and stays changed in the document.
        document.set(EntryRef(section: "work", id: "acme"), "org", "Acme Inc.")
        document.project.setProfileShown("email", false)
        let written = try document.save(to: folder, skipping: ["data/work.csv"])
        #expect(Array(written.keys) == ["example.cv.json"])
        #expect(document.changed == ["data/work.csv"])
    }

    @Test func choosesWatchedPaths() {
        #expect(WatchedPath.affectsRendering("template.typ"))
        #expect(WatchedPath.affectsRendering("data/work.csv"))
        #expect(WatchedPath.affectsRendering("fonts/Roboto.ttf"))
        #expect(!WatchedPath.affectsRendering(".git/HEAD"))
        #expect(!WatchedPath.affectsRendering(".DS_Store"))
        #expect(!WatchedPath.affectsRendering("data/.work.csv.swp"))
        #expect(!WatchedPath.affectsRendering("template.typ~"))
        // What Tailor writes after a render must not start the next one.
        #expect(!WatchedPath.affectsRendering("cache"))
        #expect(!WatchedPath.affectsRendering("cache/example-en.pdf"))
        #expect(!WatchedPath.affectsRendering("cache/example-en.pdf.sb-6930a8c8-74RMlX"))
        #expect(!WatchedPath.affectsRendering("exported/example-en.pdf.sb-6930a8c8-KvKd5W"))
        #expect(WatchedPath.affectsRendering("pictures/cache/photo.png"))
        #expect(WatchedPath.affectsRendering("figure.pdf"))
        #expect(WatchedPath.isGitState("HEAD"))
        #expect(WatchedPath.isGitState("refs/heads/main"))
        #expect(WatchedPath.isGitState("logs/HEAD"))
        #expect(!WatchedPath.isGitState("refs/heads/main.lock"))
        #expect(!WatchedPath.isGitState("index"))
        #expect(!WatchedPath.isGitState("objects/ab/cdef"))
    }

    @Test func findsGitDirectories() async throws {
        guard let tool = Tool.locate("git") else { return }
        let folder = try exampleCopy()
        let git = Git(tool: tool, folder: folder.appendingPathComponent("data"))
        #expect(await git.directories().isEmpty)
        try await Git(tool: tool, folder: folder).initRepository()
        let directories = await git.directories()
        #expect(directories.count == 1)
        #expect(directories.first?.lastPathComponent == ".git")
        #expect(directories.first.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("HEAD").path) } == true)
    }
}

@Suite struct SearchTests {
    @Test func listsHiddenEntriesOnlyWhenSearching() throws {
        var document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        func ids(_ query: String = "") throws -> [String] {
            document.listedEntries(try #require(document.section("work")), matching: query).map(\.id)
        }
        let acme = EntryRef(section: "work", id: "acme")
        #expect(try ids() == ["acme", "startup"])
        document.setShown(acme, false)
        #expect(try ids() == ["startup"])
        #expect(try ids("acme") == ["acme"])
        #expect(!document.isInCV(acme))
        // A hidden section hides its entries, which keep their own choice.
        document.updateSection("work") { $0.show = false }
        #expect(try ids().isEmpty)
        #expect(try ids("startup") == ["startup"])
        document.updateSection("work") { $0.show = true }
        #expect(try ids() == ["startup"])
    }

    @Test func findsEntriesByAnyText() throws {
        let document = try CVDocument(url: try exampleCopy().appendingPathComponent("example.cv.json"))
        let work = try #require(document.section("work"))
        func ids(_ query: String) -> [String]? { document.entries(work, matching: query)?.map(\.id) }
        #expect(ids("") == nil)
        #expect(ids("  ") == nil)
        #expect(ids("acme") == ["acme"])
        // Any language, highlights too, every word somewhere in the entry, without case or accents.
        #expect(ids("entwickler") == ["acme", "startup"])
        #expect(ids("billing") == ["acme"])
        #expect(ids("junior berlin") == ["acme"])
        #expect(ids("junior hamburg") == [])
        #expect(ids("ACMÉ") == ["acme"])
        // The section's heading finds all of its entries; the id column and show don't count.
        #expect(ids("berufserfahrung") == ["acme", "startup"])
        #expect(ids("true") == [])
    }

    @Test func collectsStrings() {
        let letter = JSON.object([("subject", .object([("en", .string("Hello")), ("de", .string("Hallo"))])),
                                  ("date", .string("")), ("n", .number(1))])
        #expect(Search.strings(in: letter) == ["Hello", "Hallo", ""])
        #expect(Search.matches(Search.words("hallo"), in: Search.strings(in: letter)))
        #expect(!Search.matches(Search.words("hallo welt"), in: Search.strings(in: letter)))
    }
}

@Suite struct RemoteTests {
    @Test func findsWebPages() {
        func web(_ remote: String) -> String? { Git.webURL(remote: remote)?.absoluteString }
        #expect(web("git@github.com:jane/cv.git") == "https://github.com/jane/cv")
        #expect(web("github.com:jane/cv") == "https://github.com/jane/cv")
        #expect(web("ssh://git@gitlab.example.com:2222/group/sub/cv.git") == "https://gitlab.example.com/group/sub/cv")
        #expect(web("https://jane:secret@github.com/jane/cv.git/") == "https://github.com/jane/cv")
        #expect(web("http://git.local:8080/jane/cv") == "http://git.local:8080/jane/cv")
        #expect(web("git://example.org/cv.git") == "https://example.org/cv")
        #expect(web("/Users/jane/remote.git") == nil)
        #expect(web("../remote") == nil)
        #expect(web("file:///Users/jane/remote.git") == nil)
        #expect(web("https://github.com/") == nil)
        #expect(web("origin") == nil)
    }

    @Test func readsRemoteAndFileChanges() async throws {
        guard let tool = Tool.locate("git") else { return }
        let root = try exampleCopy()
        try await tool.output(["init", "-q"], in: root)
        try await tool.output(["config", "user.email", "test@example.com"], in: root)
        try await tool.output(["config", "user.name", "Test"], in: root)
        // The project in a subfolder of its repository.
        let folder = root.appendingPathComponent("cv")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["example.cv.json", "data", "template.typ"] {
            try FileManager.default.moveItem(at: root.appendingPathComponent(name), to: folder.appendingPathComponent(name))
        }
        let git = Git(tool: tool, folder: folder)
        #expect(await git.remoteURL() == nil)
        let prefix = try #require(await git.prefix())
        #expect(prefix == "cv/")
        #expect(try await git.fileChanges(prefix: prefix).contains(FileChange(path: "data/work.csv", kind: .added, added: 3, removed: 0)))
        try await git.commit("First")
        #expect(try await git.fileChanges(prefix: prefix).isEmpty)

        var document = try CVDocument(url: folder.appendingPathComponent("example.cv.json"))
        document.set(EntryRef(section: "work", id: "acme"), "org", "Acme Inc.")
        try document.save(to: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("template.typ"))
        try Data("a\nb".utf8).write(to: folder.appendingPathComponent("notes ä.txt"))
        let changes = try await git.fileChanges(prefix: prefix).sorted { $0.path < $1.path }
        #expect(changes == [FileChange(path: "data/work.csv", kind: .modified, added: 1, removed: 1),
                            FileChange(path: "notes ä.txt", kind: .added, added: 2, removed: 0),
                            FileChange(path: "template.typ", kind: .deleted, removed: changes.last?.removed)])
        #expect((changes.last?.removed ?? 0) > 0)

        try await tool.output(["remote", "add", "origin", "git@git.example.com:jane/cv.git"], in: root)
        #expect(await git.remoteURL() == "git@git.example.com:jane/cv.git")
    }
}
