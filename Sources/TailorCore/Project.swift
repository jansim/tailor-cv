import Foundation

/// A project file (`name.cv.json`): the template and its options, the languages, the profile and the
/// sections with their data files. Typed accessors read and write the JSON in place, so keys Tailor
/// doesn't know are kept.
public struct Project: Equatable, Sendable {
    public var json: JSON

    public init(json: JSON) {
        self.json = json
    }

    public var languages: [String] {
        let list = json["languages"]?.array?.compactMap(\.string) ?? []
        return list.isEmpty ? ["en"] : list
    }

    /// The Typst file to compile, relative to the project folder.
    public var templateFile: String {
        get { json["template"]?["file"]?.string ?? "cv.typ" }
        set { json["template", default: .object([])]["file"] = .string(newValue) }
    }

    /// Font folders passed to Typst with `--font-path`, relative to the project folder.
    public var fontPaths: [String] {
        switch json["template"]?["fonts"] {
        case let .string(s)?: [s]
        case let .array(a)?: a.compactMap(\.string)
        default: []
        }
    }

    /// The template's options, in file order. The template decides which exist.
    public var options: [(key: String, value: JSON)] {
        get { json["template"]?["options"]?.object ?? [] }
        set { json["template", default: .object([])]["options"] = .object(newValue) }
    }

    /// Name, contact and the like: plain strings or one string per language.
    public var profile: [(key: String, value: JSON)] {
        get { json["profile"]?.object ?? [] }
        set { json["profile"] = .object(newValue) }
    }

    /// Profile keys left out of this CV (`"profile-hidden": ["quote"]`), toggled per application like
    /// sections. Their values are kept; the template treats them as empty.
    public var hiddenProfile: [String] {
        get { json["profile-hidden"]?.array?.compactMap(\.string) ?? [] }
        set {
            guard case var .object(members) = json else { return }
            let value = JSON.array(newValue.map(JSON.string))
            if let i = members.firstIndex(where: { $0.key == "profile-hidden" }) {
                if newValue.isEmpty { members.remove(at: i) } else { members[i].value = value }
            } else if !newValue.isEmpty {
                // Next to the profile, where someone reading the file looks for it.
                let at = members.firstIndex { $0.key == "profile" }.map { $0 + 1 } ?? members.count
                members.insert(("profile-hidden", value), at: at)
            }
            json = .object(members)
        }
    }

    public func isProfileShown(_ key: String) -> Bool { !hiddenProfile.contains(key) }

    /// Shows or hides a profile key, keeping the hidden keys in profile order.
    public mutating func setProfileShown(_ key: String, _ shown: Bool) {
        var hidden = Set(hiddenProfile)
        if shown { hidden.remove(key) } else { hidden.insert(key) }
        let order = profile.map(\.key)
        hiddenProfile = order.filter(hidden.contains) + hiddenProfile.filter { hidden.contains($0) && !order.contains($0) }
    }

    public var sections: [CVSection] {
        get { json["sections"]?.array?.map(CVSection.init) ?? [] }
        set { json["sections"] = .array(newValue.map(\.json)) }
    }

    public static func == (a: Project, b: Project) -> Bool { a.json == b.json }
}

/// How a section is laid out by the template; it decides which field keys the template reads.
public enum SectionLayout: String, CaseIterable, Sendable {
    case entries, list, pairs, text, bibliography

    public var title: String {
        switch self {
        case .entries: "Entries with highlights"
        case .list: "Dated list"
        case .pairs: "Label – value pairs"
        case .text: "Paragraph"
        case .bibliography: "Bibliography (BibTeX)"
        }
    }

    /// The fields a new section with this layout starts with.
    public var defaultFields: [Field] {
        switch self {
        case .entries:
            [Field(key: "org", label: "Organisation"), Field(key: "start", label: "Start", type: "date"),
             Field(key: "end", label: "End", type: "date"), Field(key: "title", label: "Position", translate: true),
             Field(key: "location", label: "Location", translate: true)]
        case .list:
            [Field(key: "title", label: "Title", translate: true), Field(key: "date", label: "Date", type: "date"),
             Field(key: "issuer", label: "Issuer", translate: true), Field(key: "location", label: "Location", translate: true)]
        case .pairs:
            [Field(key: "label", label: "Label", translate: true), Field(key: "value", label: "Value", type: "markup", translate: true)]
        case .text: [Field(key: "text", label: "Text", type: "markup", translate: true)]
        case .bibliography: []
        }
    }
}

public struct CVSection: Equatable, Sendable, Identifiable {
    public var json: JSON

    public init(json: JSON) {
        self.json = json
    }

    public init(id: String, title: [String: String], layout: SectionLayout, languages: [String]) {
        json = .object([("id", .string(id))])
        for language in languages { setTitle(title[language] ?? "", for: language) }
        json["layout"] = .string(layout.rawValue)
        json["source"] = .string("data/\(id)\(layout == .bibliography ? ".bib" : ".csv")")
        if layout == .entries { json["highlights"] = .string("data/\(id)-highlights.csv") }
        if layout != .bibliography { fields = layout.defaultFields }
    }

    public var id: String { json["id"]?.string ?? "" }

    /// The heading in a language: `"title"` is either one string or one per language.
    public func title(_ language: String) -> String {
        json["title"]?.string ?? json["title"]?[language]?.string ?? json["title"]?.object?.first?.value.string ?? id
    }

    public mutating func setTitle(_ value: String, for language: String) {
        var title = json["title"]?.object != nil ? json["title"]! : JSON.object([])
        title[language] = .string(value)
        json["title"] = title
    }

    public var layout: SectionLayout { SectionLayout(rawValue: json["layout"]?.string ?? "") ?? .entries }
    public var source: String { json["source"]?.string ?? "" }
    public var highlights: String? { json["highlights"]?.string }

    public var fields: [Field] {
        get { json["fields"]?.array?.map(Field.init) ?? [] }
        set { json["fields"] = .array(newValue.map(\.json)) }
    }

    /// Whether the section is in the CV (toggled per application).
    public var show: Bool {
        get { json["show"]?.bool ?? true }
        set { json["show"] = newValue ? nil : .bool(false) }
    }

    /// Whether the section is part of the project at all; disabled sections are left out everywhere.
    public var enabled: Bool {
        get { json["enabled"]?.bool ?? true }
        set { json["enabled"] = newValue ? nil : .bool(false) }
    }

    /// Whether the section's rows are edited in Tailor (a bibliography is edited in its .bib file).
    public var isTabular: Bool { layout != .bibliography }

    /// The SF Symbol that marks the section in Tailor, guessed from its id unless set.
    public var icon: String {
        get { json["icon"]?.string ?? Self.guessStyle(id).icon }
        set { json["icon"] = .string(newValue) }
    }

    /// The colour of the section's icon in Tailor, `#RRGGBB`, guessed from its id unless set.
    public var color: String {
        get { json["color"]?.string ?? Self.guessStyle(id).color }
        set { json["color"] = .string(newValue) }
    }

    private static func guessStyle(_ id: String) -> (icon: String, color: String) {
        let id = id.lowercased()
        let styles: [(words: [String], icon: String, color: String)] = [
            (["work", "job", "experience", "employ"], "briefcase", "#2B5C8A"),
            (["edu", "school", "stud", "degree"], "graduationcap", "#2E7D4F"),
            (["award", "honor", "honour", "prize"], "trophy", "#C77C02"),
            (["skill"], "wrench.and.screwdriver", "#7A4FB5"),
            (["publication", "paper", "talk"], "book", "#A63D40"),
        ]
        let style = styles.first { $0.words.contains(where: id.contains) }
        return (style?.icon ?? "text.alignleft", style?.color ?? "#8E8E93")
    }
}

public struct Field: Equatable, Sendable, Identifiable {
    public var json: JSON

    public init(json: JSON) {
        self.json = json
    }

    public init(key: String, label: String, type: String? = nil, translate: Bool = false) {
        json = .object([("key", .string(key)), ("label", .string(label))])
        if let type { json["type"] = .string(type) }
        self.translate = translate
    }

    public var id: String { key }
    public var key: String { json["key"]?.string ?? "" }

    public var label: String {
        get { json["label"]?.string ?? key }
        set { json["label"] = .string(newValue) }
    }

    /// "text" (default), "markup" (several lines, Typst markup) or "date" (2023 or 2023-01).
    public var type: String { json["type"]?.string ?? "text" }

    /// Translated fields have a column per language, `key_en`, `key_de`; others a column `key`.
    public var translate: Bool {
        get { json["translate"]?.bool ?? false }
        set { json["translate"] = newValue ? .bool(true) : nil }
    }

    public func column(_ language: String) -> String { translate ? "\(key)_\(language)" : key }

    public func columns(_ languages: [String]) -> [String] { translate ? languages.map(column) : [key] }
}

extension JSON {
    public subscript(key: String, default value: JSON) -> JSON {
        get { self[key] ?? value }
        set { self[key] = newValue }
    }
}
