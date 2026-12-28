import Foundation

/// Where a translation goes: a translated field of an entry, a highlight, a section's intro, a profile
/// value or a field of the cover letter.
public enum TranslationTarget: Hashable, Sendable {
    case field(EntryRef, key: String)
    case highlight(EntryRef, index: Int)
    case intro(section: String)
    case profile(key: String)
    case letter(key: String)
}

/// A text to translate from a language that has it into one that doesn't, with what it is, so a
/// language model knows e.g. that it translates a job title rather than a sentence.
public struct TranslationTask: Hashable, Sendable {
    public var target: TranslationTarget
    public var from: String
    public var to: String
    public var text: String
    /// What the text is, e.g. "Position in Work Experience".
    public var context: String
    /// Whether the text is Typst markup (bold, italic, line breaks) that must be kept.
    public var markup: Bool

    public init(target: TranslationTarget, from: String, to: String, text: String, context: String, markup: Bool) {
        self.target = target
        self.from = from
        self.to = to
        self.text = text
        self.context = context
        self.markup = markup
    }

    /// Instructions for a language model, the same for every text.
    public static let instructions = """
        You translate parts of a CV (résumé) or cover letter for a job application. Reply with the translation only: \
        no quotes, notes, explanations or alternatives. Keep the meaning, tone and length; use the usual \
        wording of CVs and letters in the target language. Keep names of people, organisations, products, \
        technologies and places as they are unless they have a common translation. Keep Typst markup \
        exactly: *bold*, _italic_, backslash escapes, line breaks and #-commands.
        """

    /// The request for this text.
    public var prompt: String {
        """
        Translate this \(context) from \(Self.languageName(from)) into \(Self.languageName(to)).\
        \(markup ? " It is Typst markup." : "")

        \(text)
        """
    }

    /// "de" → "German", in English since the instructions are in English.
    public static func languageName(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }

    /// A model's reply as text to store: without surrounding whitespace, quotes the source didn't have,
    /// and a label such as "German:" before it.
    public func cleaned(_ reply: String) -> String {
        var out = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Self.languageName(to)
        for label in ["\(name):", "Translation:", "\(name) translation:"] where out.lowercased().hasPrefix(label.lowercased()) {
            out = String(out.dropFirst(label.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (open, close) in [("\"", "\""), ("“", "”"), ("„", "“"), ("'", "'"), ("«", "»")]
        where out.count >= 2 && out.hasPrefix(open) && out.hasSuffix(close) && !text.hasPrefix(open) {
            out = String(out.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // A single line stays a single line: a model sometimes adds a note on the next one.
        if !text.contains("\n"), let first = out.split(separator: "\n", omittingEmptySubsequences: true).first {
            out = String(first).trimmingCharacters(in: .whitespaces)
        }
        return out
    }
}

extension CVDocument {
    /// The texts that are missing in a language and can be translated from another one, for one entry,
    /// the profile, the cover letter, or (none of them) everything. Hidden entries count too: they may
    /// be switched on later. Each is translated from the first of the project's languages that has text.
    public func translationTasks(into language: String, entry: EntryRef? = nil, profile: Bool = false,
                                 letter: Bool = false) -> [TranslationTask] {
        let others = languages.filter { $0 != language }
        func source(_ value: (String) -> String?) -> (String, String)? {
            for other in others { if let text = value(other), !text.isEmpty { return (other, text) } }
            return nil
        }
        func empty(_ value: String?) -> Bool { (value ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

        var tasks: [TranslationTask] = []
        let everything = entry == nil && !profile && !letter
        if everything || profile {
            for (key, value) in project.profile where value.object != nil && empty(value[language]?.string) {
                guard let (from, text) = source({ value[$0]?.string }) else { continue }
                tasks.append(TranslationTask(target: .profile(key: key), from: from, to: language, text: text,
                                             context: "CV header field “\(key)”", markup: false))
            }
        }
        if everything || letter {
            for field in LetterField.all {
                guard let value = project.letter(field.key), value.object != nil, empty(value[language]?.string),
                      let (from, text) = source({ value[$0]?.string }) else { continue }
                tasks.append(TranslationTask(target: .letter(key: field.key), from: from, to: language, text: text,
                                             context: field.key == "body" ? "body of a cover letter" : "\(field.label.lowercased()) of a cover letter",
                                             markup: true))
            }
        }
        guard everything || entry != nil else { return tasks }
        for section in sections where entry == nil || entry?.section == section.id {
            let heading = section.title(languages[0])
            if everything, let task = introTask(section, into: language) { tasks.append(task) }
            guard section.isTabular else { continue }
            for row in rows(section) where entry == nil || row["id"] == entry?.id {
                let ref = EntryRef(section: section.id, id: row["id"] ?? "")
                for field in section.fields where field.translate && empty(row[field.column(language)]) {
                    guard let (from, text) = source({ row[field.column($0)] }) else { continue }
                    tasks.append(TranslationTask(target: .field(ref, key: field.key), from: from, to: language, text: text,
                                                 context: "\(field.label.lowercased()) in the CV section “\(heading)”",
                                                 markup: field.type == "markup"))
                }
                for (index, h) in highlights(ref) where empty(h["text_\(language)"]) {
                    guard let (from, text) = source({ h["text_\($0)"] }) else { continue }
                    tasks.append(TranslationTask(target: .highlight(ref, index: index), from: from, to: language, text: text,
                                                 context: "bullet point of an entry in the CV section “\(heading)”", markup: true))
                }
            }
        }
        return tasks
    }

    /// The intro of a section, if it is missing in a language and can be translated from another one.
    public func introTask(_ section: CVSection, into language: String) -> TranslationTask? {
        guard section.intro(language).trimmingCharacters(in: .whitespaces).isEmpty,
              let from = languages.first(where: { $0 != language && !section.intro($0).isEmpty }) else { return nil }
        return TranslationTask(target: .intro(section: section.id), from: from, to: language, text: section.intro(from),
                               context: "introduction to the CV section “\(section.title(languages[0]))”", markup: true)
    }

    /// The texts missing in any language, language by language.
    public func translationTasks(entry: EntryRef? = nil, profile: Bool = false, letter: Bool = false) -> [TranslationTask] {
        languages.flatMap { translationTasks(into: $0, entry: entry, profile: profile, letter: letter) }
    }

    /// The fields of the cover letter that have text in another language but none in this one.
    public func missingLetterTranslations(_ language: String) -> [LetterField] {
        LetterField.all.filter { field in
            guard let value = project.letter(field.key)?.object else { return false }
            let text = { (l: String) in (value.first { $0.key == l }?.value.string ?? "").trimmingCharacters(in: .whitespaces) }
            return text(language).isEmpty && languages.contains { $0 != language && !text($0).isEmpty }
        }
    }

    /// Puts a translation in place, unless the text was written meanwhile or its source changed:
    /// then it is left as it is. Returns whether it was put in place.
    @discardableResult
    public mutating func apply(_ task: TranslationTask, _ translation: String) -> Bool {
        let translation = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translation.isEmpty else { return false }
        func unchanged(_ value: (String) -> String?) -> Bool {
            (value(task.to) ?? "").trimmingCharacters(in: .whitespaces).isEmpty && value(task.from) == task.text
        }
        switch task.target {
        case let .field(ref, key):
            guard let field = section(ref.section)?.fields.first(where: { $0.key == key }), let row = row(ref),
                  unchanged({ row[field.column($0)] }) else { return false }
            set(ref, field.column(task.to), translation)
        case let .highlight(ref, index):
            guard let h = highlights(ref).first(where: { $0.index == index })?.row, h["entry"] == ref.id,
                  unchanged({ h["text_\($0)"] }) else { return false }
            setHighlight(ref, index: index, "text_\(task.to)", translation)
        case let .intro(id):
            guard let section = section(id), section.hasIntro, !section.isIntroPlain, unchanged(section.intro) else { return false }
            updateSection(id) { $0.setIntro(translation, for: task.to) }
        case let .profile(key):
            var profile = project.profile
            guard let i = profile.firstIndex(where: { $0.key == key }), profile[i].value.object != nil,
                  unchanged({ profile[i].value[$0]?.string }) else { return false }
            profile[i].value[task.to] = .string(translation)
            project.profile = profile
        case let .letter(key):
            guard let value = project.letter(key), value.object != nil, unchanged({ value[$0]?.string }) else { return false }
            project.setLetter(key, language: task.to, translation)
        }
        return true
    }
}
