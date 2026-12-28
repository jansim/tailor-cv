import SwiftUI
import TailorCore

/// The cover letter, field by field in the order the letter reads, below the header it shares with the CV.
struct LetterView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let document = model.document {
            let tasks = document.translationTasks(letter: true)
            let language = document.languages[0]
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TranslationErrorBanner()
                    HStack(alignment: .bottom) {
                        let subject = (document.project.letter("subject") ?? .null).text(language, in: document.languages)
                        header("Cover letter", subject.isEmpty ? "No subject yet" : CVDocument.withoutMarkup(subject))
                        Spacer()
                        TranslateMissingButton(tasks: tasks)
                    }
                    SharedHeader(document: document)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                        ForEach(LetterField.all) { field in
                            LabeledRow(label: field.label) { editor(field, document, tasks) }
                        }
                    }
                    Divider()
                    Text(verbatim: "*bold*, _italic_")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder
    private func editor(_ field: LetterField, _ document: CVDocument, _ tasks: [TranslationTask]) -> some View {
        let perLanguage = document.project.letter(field.key)?.object != nil
        if field.key == "body" {
            BodyEditor(languages: perLanguage ? document.languages : [], tasks: tasks) { binding(field.key, $0) }
        } else if perLanguage {
            LanguageFields(languages: document.languages, multiline: field.multiline, prompt: field.prompt,
                           tasks: tasks, target: .letter(key: field.key)) { binding(field.key, $0) }
        } else if field.multiline {
            TextBox(text: binding(field.key, nil), prompt: field.prompt, height: 96)
        } else {
            TextField("", text: binding(field.key, nil), prompt: Text(field.prompt))
                .frame(maxWidth: field.key == "date" ? 220 : .infinity)
        }
    }

    /// A field in one language, or (nil) a field that is the same in every language.
    private func binding(_ key: String, _ language: String?) -> Binding<String> {
        Binding(get: {
            let value = model.document?.project.letter(key)
            return (language.flatMap { value?[$0] } ?? value)?.string ?? ""
        }, set: { text in
            model.change(undoKey: "letter \(key) \(language ?? "")") { $0.project.setLetter(key, language: language, text) }
        })
    }
}

/// The body, one language at a time in a large editor: a blank line starts a new paragraph.
private struct BodyEditor: View {
    @Environment(AppModel.self) private var model
    /// The languages, or none when the body is the same in all of them.
    let languages: [String]
    let tasks: [TranslationTask]
    let text: (String?) -> Binding<String>
    @State private var chosen = ""

    var body: some View {
        let language = languages.contains(chosen) ? chosen : languages.first
        let value = text(language)
        let source = language.flatMap { SameText.source(for: $0, in: languages) { text($0).wrappedValue } }
        let same = languages.count > 1 && SameText.isMark(value.wrappedValue)
        let shown = same ? source?.text ?? "" : value.wrappedValue
        let missing = value.wrappedValue.isEmpty && source != nil
        let words = shown.split(whereSeparator: \.isWhitespace).count
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if languages.count > 1 {
                    Picker("Language", selection: Binding(get: { language ?? "" }, set: { chosen = $0 })) {
                        ForEach(languages, id: \.self) { language in
                            let missing = text(language).wrappedValue.isEmpty
                                && SameText.source(for: language, in: languages) { text($0).wrappedValue } != nil
                            Text(PreviewPane.name(language) + (missing ? " – missing" : "")).tag(language)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
                if let language, same || missing {
                    SameTextToggle(text: value, other: source?.language ?? languages.first { $0 != language } ?? language)
                }
                Spacer()
                if let task = tasks.first(where: { $0.target == .letter(key: "body") && $0.to == language }), model.translator.isAvailable {
                    if model.translating.contains(task.target) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button { model.translate([task]) } label: {
                            Label("Translate from \(PreviewPane.name(task.from))", systemImage: "translate")
                        }
                        .controlSize(.small)
                        .help("Fill in this translation with Apple Intelligence, on this Mac")
                    }
                }
                Text(words == 1 ? "1 word" : "\(words) words").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            TextBox(text: same ? .constant(shown) : value,
                    prompt: missing ? "Translation missing" : "Write the letter here. A blank line starts a new paragraph.",
                    missing: missing, height: 340)
                .disabled(same)
        }
    }
}

/// A plain multi-line editor that looks like the text fields around it.
struct TextBox: View {
    @Binding var text: String
    var prompt = ""
    var missing = false
    var height: CGFloat

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .lineSpacing(2)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 3)
            .padding(.vertical, 5)
            .frame(height: height)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt).foregroundStyle(.tertiary).padding(.horizontal, 8).padding(.vertical, 5).allowsHitTesting(false)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(missing ? AnyShapeStyle(.orange) : AnyShapeStyle(.separator), lineWidth: missing ? 1.5 : 1))
    }
}

/// The header the letter shares with the CV; Header & contact in the sidebar edits it.
private struct SharedHeader: View {
    @Environment(AppModel.self) private var model
    let document: CVDocument

    var body: some View {
        let language = document.languages[0]
        let values = document.project.profile.filter { document.project.isProfileShown($0.key) }
        let name = values.filter { $0.key.contains("name") }.map { $0.value.text(language, in: document.languages) }.joined(separator: " ")
        let position = values.first { $0.key == "position" }.map { $0.value.text(language, in: document.languages) } ?? ""
        HStack(spacing: 12) {
            Image(systemName: "person.crop.rectangle")
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(name.isEmpty ? "Header & contact" : name).fontWeight(.semibold)
                Text([position, "same header as the CV"].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Edit Header") { model.selection = .profile }
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Shown in place of the letter when the project has none yet.
struct NoLetter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let hasTemplate = model.folder.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("letter.typ").path) } ?? false
        VStack(spacing: 14) {
            Image(systemName: "envelope.open").font(.system(size: 48)).foregroundStyle(.secondary)
            Text("No cover letter yet").font(.title2.bold())
            Button(hasTemplate ? "Write a Cover Letter" : "Choose Letter Template…") { model.addLetter() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if !hasTemplate {
                Text("This project has no letter.typ. Choose the Typst file that renders the letter.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
