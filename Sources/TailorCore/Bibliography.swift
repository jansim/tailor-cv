import Foundation

/// An entry of a BibTeX file, read so that papers and their groups can be ticked on and off. The .bib
/// file itself is edited elsewhere; Tailor never writes it.
public struct BibEntry: Hashable, Sendable, Identifiable {
    /// The entry type in lower case: "article", "inproceedings", …
    public var type: String
    public var key: String
    /// Field values by lower-case name, as written (LaTeX and inner braces kept).
    public var fields: [String: String]

    public init(type: String, key: String, fields: [String: String]) {
        self.type = type
        self.key = key
        self.fields = fields
    }

    public var id: String { key }

    /// The title without LaTeX: braces taken out and accents put on their letters.
    public var title: String { Bibliography.plain(fields["title"] ?? key) }

    /// Where it appeared, for a second line in lists: the journal, proceedings, school or publisher.
    public var venue: String {
        for field in ["journal", "booktitle", "school", "institution", "publisher", "howpublished"] {
            if let value = fields[field], !value.isEmpty { return Bibliography.plain(value) }
        }
        if let eprint = fields["eprint"] { return "\(fields["archiveprefix"].map(Bibliography.plain) ?? "arXiv"):\(eprint)" }
        return ""
    }

    public var year: String { fields["year"]?.trimmingCharacters(in: .whitespaces) ?? "" }

    /// Whether the .bib file includes the entry in a language: `include = {0}` leaves it out of every
    /// one, `include_de = {0}` out of one.
    public func isIncluded(_ language: String) -> Bool {
        let value = (fields["include_\(language)"] ?? fields["include"] ?? "1").trimmingCharacters(in: .whitespaces).lowercased()
        return !["0", "false", "no", "n", ""].contains(value)
    }

    /// The group the template lists the entry under (journal, conference, …): `cvgroup` if set, otherwise
    /// guessed from its type as the template does.
    public var group: String {
        if let group = fields["cvgroup"] { return group.trimmingCharacters(in: .whitespaces).lowercased() }
        func has(_ field: String, _ word: String) -> Bool { (fields[field] ?? "").lowercased().contains(word) }
        switch type {
        case "article":
            return ["arxiv", "biorxiv", "psyarxiv", "osf", "ssrn"].contains { has("journal", $0) } ? "preprint" : "journal"
        case "inproceedings", "conference", "proceedings": return "conference"
        case "incollection", "inbook": return "chapter"
        case "book": return "book"
        case "phdthesis", "mastersthesis", "bachelorsthesis", "thesis": return "thesis"
        case "unpublished": return "preprint"
        case "misc", "online", "techreport", "report":
            let eprint = fields["eprint"] != nil || fields["archiveprefix"] != nil || has("url", "arxiv") || has("howpublished", "arxiv")
            return eprint ? "preprint" : "other"
        default: return "other"
        }
    }
}

public enum Bibliography {
    /// The groups in the order the template lists them.
    public static let groups = ["journal", "conference", "chapter", "book", "preprint", "thesis", "other"]

    /// A group's heading, as the template writes it in English and German.
    public static func title(of group: String, language: String) -> String {
        let titles: [String: [String: String]] = [
            "journal": ["en": "Journal Articles", "de": "Zeitschriftenartikel"],
            "conference": ["en": "Conference Papers", "de": "Konferenzbeiträge"],
            "chapter": ["en": "Book Chapters", "de": "Buchkapitel"],
            "book": ["en": "Books", "de": "Bücher"],
            "preprint": ["en": "Preprints", "de": "Preprints"],
            "thesis": ["en": "Theses", "de": "Abschlussarbeiten"],
            "other": ["en": "Other", "de": "Sonstiges"],
        ]
        guard let title = titles[group] else { return group.prefix(1).uppercased() + group.dropFirst() }
        return title[language] ?? title["en"]!
    }

    /// Reads the entries of a BibTeX file: `@type{key, field = {value}, field = "value", field = 1234}`
    /// with nested braces and `#` concatenation. `@comment`, `@preamble` and `@string` are skipped, and
    /// so are lines starting with `%` between entries.
    public static func parse(_ text: String) -> [BibEntry] {
        let chars = Array(text)
        var i = 0
        var entries: [BibEntry] = []

        func skipSpace() { while i < chars.count, chars[i].isWhitespace { i += 1 } }
        func word() -> String {
            let start = i
            while i < chars.count, !chars[i].isWhitespace, !"{}(),=#\"".contains(chars[i]) { i += 1 }
            return String(chars[start..<i])
        }
        /// A `{…}` or `"…"` value at `i`, without its delimiters; `i` ends after it.
        func delimited() -> String {
            let open = chars[i]
            var depth = 0
            i += 1
            let start = i
            while i < chars.count {
                let c = chars[i]
                if c == "\\" { i += 2; continue }
                if c == "{" { depth += 1 } else if c == "}" {
                    if depth == 0, open == "{" { break }
                    depth -= 1
                } else if c == "\"", open == "\"", depth == 0 { break }
                i += 1
            }
            let value = String(chars[start..<min(i, chars.count)])
            i += 1
            return value
        }
        /// Skips a balanced `{…}` or `(…)` block at `i`.
        func skipBlock() {
            var depth = 0
            repeat {
                if chars[i] == "{" || chars[i] == "(" { depth += 1 } else if chars[i] == "}" || chars[i] == ")" { depth -= 1 }
                i += 1
            } while i < chars.count && depth > 0
        }

        var lineStart = true
        while i < chars.count {
            let c = chars[i]
            if lineStart, c == "%" {
                while i < chars.count, !chars[i].isNewline { i += 1 }
                continue
            }
            lineStart = c.isNewline || (lineStart && c.isWhitespace)
            guard c == "@" else { i += 1; continue }
            i += 1
            let type = word().lowercased()
            skipSpace()
            guard i < chars.count, chars[i] == "{" || chars[i] == "(" else { continue }
            if ["comment", "preamble", "string"].contains(type) { skipBlock(); continue }
            let close: Character = chars[i] == "{" ? "}" : ")"
            i += 1
            skipSpace()
            let key = word()
            var fields: [String: String] = [:]
            while i < chars.count {
                skipSpace()
                guard i < chars.count else { break }
                if chars[i] == "," { i += 1; continue }
                if chars[i] == close { i += 1; break }
                let name = word().lowercased()
                skipSpace()
                guard !name.isEmpty, i < chars.count, chars[i] == "=" else { i += 1; continue }
                i += 1
                var value = ""
                while i < chars.count {
                    skipSpace()
                    guard i < chars.count else { break }
                    if chars[i] == "{" || chars[i] == "\"" { value += delimited() } else { value += word() }
                    skipSpace()
                    guard i < chars.count, chars[i] == "#" else { break }
                    i += 1
                }
                fields[name] = value
            }
            if !key.isEmpty { entries.append(BibEntry(type: type, key: key, fields: fields)) }
            lineStart = false
        }
        return entries
    }

    /// LaTeX text as plain text, for lists: accent commands put on their letters, a few named letters
    /// replaced, braces and other commands taken out.
    public static func plain(_ latex: String) -> String {
        var s = latex
        let accents: [String: String] = ["\"": "\u{308}", "'": "\u{301}", "`": "\u{300}", "^": "\u{302}",
                                         "~": "\u{303}", "=": "\u{304}", ".": "\u{307}", "c": "\u{327}", "v": "\u{30C}", "u": "\u{306}"]
        // \"{u}, {\"u}, \"u and \c{c}; \i is a dotless i, which takes accents in LaTeX.
        s = s.replacingOccurrences(of: #"\\i\b"#, with: "i", options: .regularExpression)
        for (command, mark) in accents {
            let escaped = NSRegularExpression.escapedPattern(for: command)
            // \c needs a brace or a space after it, or it would eat the start of \cite.
            let pattern = #"\\"# + escaped + (command.first!.isLetter ? #"(?:\s+|\{)"# : #"\s*\{?"#) + #"([A-Za-z])\}?"#
            // The mark would join "$1" into one character, so it goes in after the replacement.
            s = s.replacingOccurrences(of: pattern, with: "$1\u{1}", options: .regularExpression)
                .replacingOccurrences(of: "\u{1}", with: mark)
        }
        let letters = ["\\ss": "ß", "\\O": "Ø", "\\o": "ø", "\\AE": "Æ", "\\ae": "æ", "\\OE": "Œ", "\\oe": "œ",
                       "\\AA": "Å", "\\aa": "å", "\\L": "Ł", "\\l": "ł", "\\&": "&", "\\%": "%", "\\$": "$", "\\_": "_", "--": "–", "~": "\u{a0}"]
        for (command, letter) in letters.sorted(by: { $0.key.count > $1.key.count }) {
            let pattern = NSRegularExpression.escapedPattern(for: command) + (command.last!.isLetter ? #"(?![A-Za-z])\s?"# : "")
            s = s.replacingOccurrences(of: pattern, with: letter, options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"\\[A-Za-z]+\s*"#, with: "", options: .regularExpression)
        s = s.filter { $0 != "{" && $0 != "}" }
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ").precomposedStringWithCanonicalMapping
    }
}
