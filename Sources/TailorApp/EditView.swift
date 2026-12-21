import AppKit
import SwiftUI
import TailorCore

/// Edit mode, and the template and profile forms in either mode.
struct EditView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TranslationErrorBanner()
                switch model.selection {
                case .template?: TemplateForm()
                case .profile?: ProfileForm()
                case let .entry(ref)?: EntryForm(ref: ref)
                case nil, .letter?, .letterVersion?:
                    Text("Select an entry in the sidebar, or click it in the preview.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textFieldStyle(.roundedBorder)
    }
}

/// Why the last translation failed, until it is dismissed.
struct TranslationErrorBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let error = model.translationError {
            HStack(alignment: .firstTextBaseline) {
                Label(error, systemImage: "exclamationmark.triangle").textSelection(.enabled)
                Spacer()
                Button { model.dismissTranslationError() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
            }
            .foregroundStyle(.orange)
            .padding(10)
            .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// A form title: where it is, then what.
func header(_ context: String, _ title: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(context).font(.caption).foregroundStyle(.secondary)
        Text(title).font(.title2.bold()).lineLimit(1)
    }
}

/// A grid row: a label on the right of a narrow column, the controls next to it.
struct LabeledRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).font(.callout).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            VStack(alignment: .leading, spacing: 4) { content }
        }
    }
}

/// A button that fills the missing texts of an entry or the profile with translations, when the
/// on-device model can translate.
struct TranslateMissingButton: View {
    @Environment(AppModel.self) private var model
    let tasks: [TranslationTask]

    var body: some View {
        if !tasks.isEmpty, model.translator.isAvailable {
            let busy = tasks.allSatisfy { model.translating.contains($0.target) }
            Button { model.translate(tasks) } label: {
                Label(tasks.count == 1 ? "Translate Missing" : "Translate \(tasks.count) Missing", systemImage: "translate")
            }
            .disabled(busy)
            .help("Fill in the missing translations with Apple Intelligence, on this Mac")
        }
    }
}

/// A text field per language, each marked with its language and orange where a translation is missing.
/// Where a translation can be made, a button next to the field asks the on-device model for it.
struct LanguageFields: View {
    @Environment(AppModel.self) private var model
    let languages: [String]
    let multiline: Bool
    /// A hint in an empty field whose translation isn't missing.
    var prompt = ""
    /// The missing texts of the form, of which those for this field get a button.
    var tasks: [TranslationTask] = []
    var target: TranslationTarget?
    let text: (String) -> Binding<String>

    var body: some View {
        let values = languages.map { text($0).wrappedValue }
        ForEach(languages, id: \.self) { language in
            let missing = text(language).wrappedValue.isEmpty && values.contains { !$0.isEmpty }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if languages.count > 1 {
                    Text(language.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary).frame(width: 20)
                }
                TextField("", text: text(language), prompt: Text(missing ? "Translation missing" : prompt), axis: multiline ? .vertical : .horizontal)
                    .lineLimit(multiline ? 1...8 : 1...1)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.orange, lineWidth: missing ? 1.5 : 0))
                if let task = tasks.first(where: { $0.target == target && $0.to == language }), model.translator.isAvailable {
                    if model.translating.contains(task.target) {
                        ProgressView().controlSize(.small).frame(width: 20)
                            .help("Translating from \(PreviewPane.name(task.from))…")
                    } else {
                        Button { model.translate([task]) } label: { Image(systemName: "translate") }
                            .buttonStyle(.borderless)
                            .frame(width: 20)
                            .help("Translate from \(PreviewPane.name(task.from)) with Apple Intelligence")
                    }
                }
            }
        }
    }
}

// MARK: - Entry

private struct EntryForm: View {
    @Environment(AppModel.self) private var model
    let ref: EntryRef

    var body: some View {
        if let document = model.document, let section = document.section(ref.section), document.row(ref) != nil {
            let tasks = document.translationTasks(entry: ref)
            HStack(alignment: .bottom) {
                header(document.languages.map(section.title).joined(separator: " · ") + (section.show ? "" : " — section hidden in this CV"),
                       document.label(ref))
                Spacer()
                TranslateMissingButton(tasks: tasks)
                Toggle("In CV", isOn: model.shownBinding(ref))
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(section.fields) { field in
                    LabeledRow(label: field.label) {
                        if field.translate {
                            LanguageFields(languages: document.languages, multiline: field.type == "markup",
                                           tasks: tasks, target: .field(ref, key: field.key)) {
                                model.binding(ref, field.column($0))
                            }
                        } else {
                            TextField("", text: model.binding(ref, field.key),
                                      prompt: Text(field.type == "date" ? "2024 or 2024-01" : ""),
                                      axis: field.type == "markup" ? .vertical : .horizontal)
                                .frame(maxWidth: field.type == "date" ? 140 : .infinity)
                        }
                    }
                }
                LabeledRow(label: "ID") {
                    Text(ref.id).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if section.highlights != nil { highlights(document, tasks) }
            Divider()
            HStack {
                Text("**⌘N** new entry")
                Spacer()
                Text("Saved automatically")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func highlights(_ document: CVDocument, _ tasks: [TranslationTask]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Highlights").fontWeight(.semibold)
                Text("Each one can be switched on or off; *bold* and _italic_ work").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 6)
            ForEach(document.highlights(ref), id: \.index) { highlight in
                HStack(alignment: .top, spacing: 10) {
                    Toggle("", isOn: model.highlightBinding(ref, highlight.index, "show").shown)
                        .labelsHidden()
                        .padding(.top, 4)
                    VStack(alignment: .leading, spacing: 4) {
                        LanguageFields(languages: document.languages, multiline: true,
                                       tasks: tasks, target: .highlight(ref, index: highlight.index)) {
                            model.highlightBinding(ref, highlight.index, "text_\($0)")
                        }
                    }
                    Button { model.change { $0.removeHighlight(ref, index: highlight.index) } } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Delete highlight")
                    .padding(.top, 4)
                }
                .padding(8)
                .background(CVDocument.isShown(highlight.row) ? Color(nsColor: .textBackgroundColor) : Color(nsColor: .windowBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            }
            Button("+ Add highlight") { model.change { $0.addHighlight(ref) } }
                .buttonStyle(.link)
        }
    }
}

// MARK: - Profile

struct ProfileForm: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let document = model.document {
            let tasks = document.translationTasks(profile: true)
            HStack(alignment: .bottom) {
                header("Profile", "Header & contact")
                Spacer()
                TranslateMissingButton(tasks: tasks)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(document.project.profile, id: \.key) { key, value in
                    let shown = document.project.isProfileShown(key)
                    LabeledRow(label: keyLabel(key)) {
                        HStack(alignment: .firstTextBaseline) {
                            Group {
                                if value.object != nil {
                                    LanguageFields(languages: document.languages, multiline: false,
                                                   tasks: tasks, target: .profile(key: key)) { binding(key, language: $0) }
                                } else {
                                    TextField("", text: binding(key, language: nil))
                                }
                            }
                            .opacity(shown ? 1 : 0.6)
                            Toggle("In CV", isOn: model.profileShownBinding(key))
                                .help("Untick to leave this field out of this CV, without leaving a gap")
                        }
                    }
                }
            }
            Text("Fields come from the profile in \(document.fileName); add others there. Untick “In CV” here or in Toggle mode to leave one out of this CV; the choice applies to every language.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func binding(_ key: String, language: String?) -> Binding<String> {
        Binding(get: {
            let value = model.document?.project.profile.first { $0.key == key }?.value
            return (language.flatMap { value?[$0] } ?? value)?.string ?? ""
        }, set: { text in
            model.change(undoKey: "profile \(key) \(language ?? "")") { document in
                var profile = document.project.profile
                guard let i = profile.firstIndex(where: { $0.key == key }) else { return }
                if let language { profile[i].value[language] = .string(text) } else { profile[i].value = .string(text) }
                document.project.profile = profile
            }
        })
    }
}

/// "first-name" → "First name"
func keyLabel(_ key: String) -> String {
    let words = key.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
    return words.prefix(1).uppercased() + words.dropFirst()
}

// MARK: - Template

private struct TemplateForm: View {
    @Environment(AppModel.self) private var model
    private static let swatches = ["#DC3522", "#2B5C8A", "#2E7D4F", "#3A3A3C"]

    var body: some View {
        if let document = model.document {
            header("Document", "Template")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                LabeledRow(label: "Typst file") {
                    HStack {
                        Text(document.project.templateFile).font(.callout.monospaced())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                        Button("Choose…") {
                            if let file = model.chooseTypstFile() { model.change { $0.project.templateFile = file } }
                        }
                    }
                    Text("Paper size, margins and fonts come from the template.").font(.caption).foregroundStyle(.secondary)
                }
                if document.project.hasLetter {
                    LabeledRow(label: "Cover letter") {
                        HStack {
                            Text(document.project.letterFile).font(.callout.monospaced())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                            Button("Choose…") {
                                if let file = model.chooseTypstFile() { model.change { $0.project.letterFile = file } }
                            }
                        }
                        Text("Renders the letter with the CV's header and the options below.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            Text("Options this template offers").fontWeight(.semibold)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach(document.project.options, id: \.key) { key, value in
                    LabeledRow(label: keyLabel(key)) { editor(key, value) }
                }
            }
            Text("Options are stored in \(document.fileName) and read by the template. Another template can offer different ones: add them under \"options\" there.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func editor(_ key: String, _ value: JSON) -> some View {
        switch value {
        case let .bool(on):
            Toggle(on ? "On" : "Off", isOn: Binding(get: { on }, set: { set(key, .bool($0)) }))
        case let .string(s) where s.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil:
            HStack(spacing: 10) {
                ForEach(Self.swatches, id: \.self) { hex in
                    Button { set(key, .string(hex)) } label: {
                        Circle().fill(Color(hex: hex)).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: hex.lowercased() == s.lowercased() ? 2 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .help(hex)
                }
                // Dragging in the colour panel is one step.
                ColorPicker("", selection: Binding(get: { Color(hex: s) }, set: { set(key, .string($0.hex), typing: true) }), supportsOpacity: false)
                    .labelsHidden()
                Text(s).font(.callout.monospaced()).foregroundStyle(.secondary).fixedSize()
            }
        case let .number(n):
            TextField("", value: Binding(get: { n }, set: { set(key, .number($0), typing: true) }), format: .number).frame(width: 100)
        case let .string(s):
            TextField("", text: Binding(get: { s }, set: { set(key, .string($0), typing: true) }))
        default:
            Text("Edit in \(model.document?.fileName ?? "the project file")").foregroundStyle(.secondary)
        }
    }

    /// Sets an option; `typing` makes quick successive changes one undo step.
    private func set(_ key: String, _ value: JSON, typing: Bool = false) {
        model.change(undoKey: typing ? "option \(key)" : nil) { document in
            var options = document.project.options
            if let i = options.firstIndex(where: { $0.key == key }) { options[i].value = value }
            document.project.options = options
        }
    }
}

extension Color {
    init(hex: String) {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}
