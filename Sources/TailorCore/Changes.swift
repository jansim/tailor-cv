import Foundation

/// One edit between two versions, in the words of the app: where, which field, before and after.
public struct Change: Hashable, Sendable {
    public var place: String
    public var what: String
    public var old: String
    public var new: String
}

extension CVDocument {
    /// What changed from `old` (nil for the first version) to this document, field by field.
    public func changes(since old: CVDocument?) -> [Change] {
        var out: [Change] = []
        let language = languages[0]
        func shown(_ text: String) -> String { SameText.isMark(text) ? "(same as the other language)" : text }
        func add(_ place: String, _ what: String, _ a: String, _ b: String) {
            if a != b { out.append(Change(place: place, what: what, old: shown(a), new: shown(b))) }
        }
        func describe(_ value: JSON?) -> String {
            switch value {
            case let .string(s)?: shown(s)
            case let .bool(b)?: b ? "on" : "off"
            case let .number(n)?: String(n)
            case let .object(o)?: o.map { "\($0.key.uppercased()): \(describe($0.value))" }.joined(separator: " · ")
            default: ""
            }
        }
        func compare(_ place: String, _ a: [(key: String, value: JSON)], _ b: [(key: String, value: JSON)]) {
            for key in b.map(\.key) + a.map(\.key).filter({ k in !b.contains { $0.key == k } }) {
                let x = a.first { $0.key == key }?.value, y = b.first { $0.key == key }?.value
                if x != y { add(place, key, describe(x), describe(y)) }
            }
        }
        compare("Template", old?.project.options ?? [], project.options)
        compare("Header & contact", old?.project.profile ?? [], project.profile)
        for (key, _) in project.profile {
            let before = old.map { $0.project.isProfileShown(key) } ?? true
            add("Header & contact", "\(key) · In CV", before ? "yes" : "no", project.isProfileShown(key) ? "yes" : "no")
        }
        compare("Cover letter", old?.project.json["letter"]?.object ?? [], project.json["letter"]?.object ?? [])

        for section in project.sections {
            let title = section.title(language)
            guard let before = old?.section(section.id) else {
                add(title, "Section", "", "added")
                continue
            }
            for l in languages { add(title, "Heading · \(l.uppercased())", before.ownTitle(l), section.ownTitle(l)) }
            for l in languages {
                add(title, "Heading of a selection · \(l.uppercased())", before.selectedTitle(l) ?? "", section.selectedTitle(l) ?? "")
            }
            for l in languages { add(title, "Intro · \(l.uppercased())", before.intro(l), section.intro(l)) }
            add(title, "In CV", before.show ? "yes" : "no", section.show ? "yes" : "no")
            if section.layout == .bibliography {
                // Groups and papers ticked off, with the paper's title from the .bib file as it is now.
                func compare(_ place: (String) -> String, _ was: [String], _ now: [String]) {
                    for item in was.filter({ !now.contains($0) }) + now.filter({ !was.contains($0) }) {
                        add(place(item), "In CV", now.contains(item) ? "yes" : "no", now.contains(item) ? "no" : "yes")
                    }
                }
                let entries = bibliographies[section.source] ?? []
                compare({ "\(title) › \(Bibliography.title(of: $0, language: language))" }, before.hiddenGroups, section.hiddenGroups)
                compare({ key in "\(title) › \(entries.first { $0.key == key }?.title ?? key)" }, old!.hiddenPublications(before), hiddenPublications(section))
            }
            guard section.isTabular else { continue }

            let oldRows = old?.rows(before) ?? []
            func label(_ column: String) -> String {
                if column == "show" { return "In CV" }
                for field in section.fields {
                    if !field.translate, field.key == column { return field.label }
                    if let l = languages.first(where: { field.column($0) == column }) { return "\(field.label) · \(l.uppercased())" }
                }
                return column
            }
            for row in rows(section) {
                let ref = EntryRef(section: section.id, id: row["id"] ?? "")
                let place = "\(title) › \(self.label(ref))"
                guard let oldRow = oldRows.first(where: { $0["id"] == ref.id }) else {
                    add(place, "Entry", "", "added")
                    continue
                }
                for column in Set(row.keys).union(oldRow.keys).subtracting(["id"]).sorted() {
                    add(place, label(column), oldRow[column] ?? "", row[column] ?? "")
                }
                let a = old?.highlights(ref).map(\.row) ?? [], b = highlights(ref).map(\.row)
                for change in b.difference(from: a) {
                    if case let .insert(_, h, _) = change { add(place, "Highlight", "", h["text_\(language)"] ?? "") }
                    if case let .remove(_, h, _) = change { add(place, "Highlight", h["text_\(language)"] ?? "", "") }
                }
            }
            for oldRow in oldRows where !rows(section).contains(where: { $0["id"] == oldRow["id"] }) {
                add("\(title) › \(old!.label(EntryRef(section: section.id, id: oldRow["id"] ?? "")))", "Entry", "existed", "")
            }
        }
        for section in old?.project.sections ?? [] where self.section(section.id) == nil {
            add(section.title(language), "Section", "existed", "")
        }
        return out
    }
}

/// Words of a text, marked as kept, removed or inserted relative to an older text.
public enum WordDiff {
    public enum Kind: Sendable { case same, removed, inserted }

    public static func diff(_ old: String, _ new: String) -> [(text: String, kind: Kind)] {
        let a = old.split(separator: " ").map(String.init), b = new.split(separator: " ").map(String.init)
        let changes = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in changes {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): inserted.insert(offset)
            }
        }
        // Walk both texts, emitting removed words of the old one before the new one's words at that point.
        var out: [(String, Kind)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) { out.append((a[i], .removed)); i += 1 }
            else if j < b.count, inserted.contains(j) { out.append((b[j], .inserted)); j += 1 }
            else { if j < b.count { out.append((b[j], .same)) }; i += 1; j += 1 }
        }
        return out
    }
}
