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
                        let subject = AppModel.text(document.project.letter("subject") ?? .null, language)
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
                    HStack {
                        Text("*bold* and _italic_ work · signed with the name in the header")
                        Spacer()
                        Text("Saved automatically")
                    }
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
        let missing = value.wrappedValue.isEmpty && languages.contains { !text($0).wrappedValue.isEmpty }
        let words = value.wrappedValue.split(whereSeparator: \.isWhitespace).count
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if languages.count > 1 {
                    Picker("Language", selection: Binding(get: { language ?? "" }, set: { chosen = $0 })) {
                        ForEach(languages, id: \.self) { language in
                            let missing = text(language).wrappedValue.isEmpty && languages.contains { !text($0).wrappedValue.isEmpty }
                            Text(PreviewPane.name(language) + (missing ? " – missing" : "")).tag(language)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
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
            TextBox(text: value,
                    prompt: missing ? "Translation missing" : "Write the letter here. A blank line starts a new paragraph.",
                    missing: missing, height: 340)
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

/// The header the letter shares with the CV, edited in place.
private struct SharedHeader: View {
    let document: CVDocument
    @State private var editing = false

    var body: some View {
        let language = document.languages[0]
        let values = document.project.profile.filter { document.project.isProfileShown($0.key) }
        let name = values.filter { $0.key.contains("name") }.map { AppModel.text($0.value, language) }.joined(separator: " ")
        let position = values.first { $0.key == "position" }.map { AppModel.text($0.value, language) } ?? ""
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
            Button("Edit Header…") { editing = true }
                .popover(isPresented: $editing, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 14) { ProfileForm() }
                        .textFieldStyle(.roundedBorder)
                        .padding(20)
                        .frame(width: 480)
                }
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
            Text("A cover letter shares the CV's header, template options and languages. Tailor keeps it in \(model.document?.fileName ?? "the project file"), next to the CV.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
            Button(hasTemplate ? "Write a Cover Letter" : "Choose Letter Template…") { model.addLetter() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if !hasTemplate {
                Text("This project has no letter.typ. Choose the Typst file that renders the letter, such as letter.typ in jansim/cv.")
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
