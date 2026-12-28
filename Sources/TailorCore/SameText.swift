import Foundation

/// A translated text that is the same in another language, e.g. a company's name, is written as `=`
/// instead of a copy. An empty text stays empty, so a text can still be left out of one language.
public enum SameText {
    public static let mark = "="

    public static func isMark(_ text: String?) -> Bool {
        text?.trimmingCharacters(in: .whitespacesAndNewlines) == mark
    }

    /// The first of the languages, other than `language`, that has a text of its own, and that text.
    public static func source(for language: String, in languages: [String],
                              _ value: (String) -> String?) -> (language: String, text: String)? {
        for other in languages where other != language {
            if let text = value(other), !isMark(text), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (other, text)
            }
        }
        return nil
    }

    /// The text as the CV shows it: a language's own, or for `=` the one it is the same as.
    public static func resolve(_ language: String, in languages: [String], _ value: (String) -> String?) -> String {
        let text = value(language) ?? ""
        return isMark(text) ? source(for: language, in: languages, value)?.text ?? "" : text
    }
}

extension JSON {
    /// A plain string, or an object's text in a language, where `=` stands for another language's.
    public func text(_ language: String, in languages: [String]) -> String {
        string ?? SameText.resolve(language, in: languages) { self[$0]?.string }
    }
}

extension CVDocument {
    /// What the CV shows for a field of a row in a language.
    public func text(_ row: [String: String], _ field: Field, _ language: String) -> String {
        SameText.resolve(language, in: languages) { row[field.column($0)] }
    }

    /// What the CV shows for a highlight in a language.
    public func highlightText(_ row: [String: String], _ language: String) -> String {
        SameText.resolve(language, in: languages) { row["text_\($0)"] }
    }
}
