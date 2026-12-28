import Foundation

/// Finding entries and texts by what they say, for the sidebar's search field.
public enum Search {
    /// The words of a query: a text matches when it contains every one of them.
    public static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Whether the texts together contain every word, ignoring case, accents and bold and italic marks.
    /// No words match everything.
    public static func matches(_ words: [String], in texts: [String]) -> Bool {
        let text = texts.map(CVDocument.withoutMarkup).joined(separator: "\n")
        return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Every string in a JSON value, e.g. a letter in all its languages.
    public static func strings(in value: JSON?) -> [String] {
        switch value {
        case let .string(s)?: [s]
        case let .array(a)?: a.flatMap { strings(in: $0) }
        case let .object(o)?: o.flatMap { strings(in: $0.value) }
        default: []
        }
    }
}

extension CVDocument {
    /// The entries of a section that contain every word of a query in any language, in their fields or
    /// highlights; all of them when the section's heading does. Nil for no query: nothing is filtered.
    public func entries(_ section: CVSection, matching query: String) -> [EntryRef]? {
        let words = Search.words(query)
        guard !words.isEmpty else { return nil }
        let refs = rows(section).map { EntryRef(section: section.id, id: $0["id"] ?? "") }
        if Search.matches(words, in: languages.map(section.title)) { return refs }
        return refs.filter { ref in
            let row = row(ref) ?? [:]
            let cells = row.filter { $0.key != "id" && $0.key != "show" }.map(\.value)
            let highlights = highlights(ref).flatMap { h in h.row.filter { $0.key.hasPrefix("text") }.map(\.value) }
            return Search.matches(words, in: cells + highlights)
        }
    }

    /// Whether an entry is in this CV: neither it nor its section is hidden.
    public func isInCV(_ ref: EntryRef) -> Bool {
        section(ref.section)?.show == true && row(ref).map(Self.isShown) == true
    }

    /// The entries the sidebar lists below a section: the ones in this CV, or, with a query, every
    /// matching one, so that hidden entries can still be found.
    public func listedEntries(_ section: CVSection, matching query: String) -> [EntryRef] {
        guard section.isTabular else { return [] }
        return entries(section, matching: query)
            ?? rows(section).map { EntryRef(section: section.id, id: $0["id"] ?? "") }.filter(isInCV)
    }
}
