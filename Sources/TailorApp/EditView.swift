import AppKit
import SwiftUI
import TailorCore

/// Edit mode: every section's entries as forms in one long list, like Toggle mode, with the header and
/// contact form at the top. The template's form, and the header's in Toggle mode and next to the cover
/// letter, are shown on their own.
struct EditView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch (model.selection, model.mode) {
        case (.template?, _): page { TemplateForm() }
        case (.profile?, let mode) where mode == .toggle || model.kind == .letter: page { ProfileForm() }
        default: EditList()
        }
    }

    private func page(@ViewBuilder _ form: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TranslationErrorBanner()
                form()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textFieldStyle(.roundedBorder)
    }
}

/// The long list of Edit mode. Its rows are flat, one per entry, so that an entry chosen in the sidebar,
/// clicked in the preview or just added can be scrolled to even before the list has drawn it.
private struct EditList: View {
    @Environment(AppModel.self) private var model

    enum Row: Hashable {
        case profile
        case section(String)
        case entry(EntryRef)
        case empty(String)
        case publications(String)
    }

    var body: some View {
        if let document = model.document {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        TranslationErrorBanner()
                        ForEach(rows(document), id: \.self) { row in
                            view(row, document)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .textFieldStyle(.roundedBorder)
                .onChange(of: model.selection, initial: true) { scroll(proxy) }
            }
        }
    }

    private func rows(_ document: CVDocument) -> [Row] {
        var rows: [Row] = [.profile]
        for section in document.sections {
            rows.append(.section(section.id))
            if section.isTabular {
                let entries = document.rows(section).map { Row.entry(EntryRef(section: section.id, id: $0["id"] ?? "")) }
                rows += entries.isEmpty ? [.empty(section.id)] : entries
            } else {
                rows.append(.publications(section.id))
            }
        }
        return rows
    }

    @ViewBuilder
    private func view(_ row: Row, _ document: CVDocument) -> some View {
        switch row {
        case .profile: Card(selected: model.selection == .profile) { ProfileForm() }
        case let .section(id): if let section = document.section(id) { SectionHeading(document: document, section: section) }
        case let .entry(ref): EntryCard(ref: ref)
        case .empty:
            Text("No entries yet.").foregroundStyle(.secondary).padding(.horizontal, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let .publications(id): if let section = document.section(id) { PublicationsCard(document: document, section: section) }
        }
    }

    /// Brings the selected entry, or the header, into view; a new entry's top shows, with its first field.
    private func scroll(_ proxy: ScrollViewProxy) {
        let target: Row? = switch model.selection {
        case let .entry(ref)?: .entry(ref)
        case .profile?: .profile
        default: nil
        }
        guard let target else { return }
        // After the list has taken in a new entry.
        DispatchQueue.main.async { withAnimation { proxy.scrollTo(target, anchor: .top) } }
    }
}

/// A rounded box around a form in the long list, outlined when it is the selected one.
private struct Card<Content: View>: View {
    var selected = false
    var dimmed = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(dimmed ? 0.015 : 0.035), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
    }
}

/// A section's title above its entries, with its switch and a button that adds an entry, and the intro
/// that goes between the two.
private struct SectionHeading: View {
    @Environment(AppModel.self) private var model
    let document: CVDocument
    let section: CVSection
    @FocusState private var introFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: section.icon).foregroundStyle(Color(hex: section.color))
                Text(document.languages.map(section.title).joined(separator: " · "))
                    .font(.caption.weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                    .opacity(section.show ? 1 : 0.6)
                Spacer()
                Toggle("In CV", isOn: model.sectionShownBinding(section.id))
                    .help("Whether this section is in this CV")
                if section.isTabular {
                    Button { model.newEntry(in: section.id) } label: { Label("New Entry", systemImage: "plus") }
                        .controlSize(.small)
                        .help(document.isNewestFirst(section) ? "Add an entry at the top of this section" : "Add an entry at the end of this section")
                }
            }
            Divider()
            if section.hasIntro {
                intro.padding(.top, 6)
            } else {
                Button("+ Add intro") {
                    model.change { $0.updateSection(section.id) { $0.addIntro(languages: document.languages) } }
                    // Once the field is there.
                    DispatchQueue.main.async { introFocused = true }
                }
                .buttonStyle(.link)
                .help("Add a paragraph under this section's heading")
            }
        }
        .padding(.top, 14)
    }

    private var intro: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                // An intro that is the same in every language has one field.
                LanguageFields(languages: section.isIntroPlain ? [document.languages[0]] : document.languages,
                               multiline: true, prompt: "Intro",
                               tasks: document.languages.compactMap { document.introTask(section, into: $0) },
                               target: .intro(section: section.id), focus: $introFocused) {
                    model.introBinding(section.id, $0)
                }
            }
            Button { model.change { $0.updateSection(section.id) { $0.removeIntro() } } } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Delete intro")
            .padding(.top, 4)
        }
        .opacity(section.show ? 1 : 0.6)
    }
}

/// An entry's fields and highlights, with its switch, a menu to move or delete it, and translation.
private struct EntryCard: View {
    @Environment(AppModel.self) private var model
    let ref: EntryRef
    @FocusState private var focused: Bool

    var body: some View {
        if let document = model.document, let section = document.section(ref.section), let row = document.row(ref) {
            let tasks = document.translationTasks(entry: ref)
            let shown = section.show && CVDocument.isShown(row)
            Card(selected: model.selection == .entry(ref), dimmed: !shown) {
                HStack(alignment: .firstTextBaseline) {
                    Text(document.label(ref)).font(.headline).lineLimit(1)
                    Spacer()
                    TranslateMissingButton(tasks: tasks)
                    Toggle("In CV", isOn: model.shownBinding(ref))
                    menu(document, section)
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    ForEach(Array(section.fields.enumerated()), id: \.element.id) { i, field in
                        LabeledRow(label: field.label) {
                            if field.translate {
                                LanguageFields(languages: document.languages, multiline: field.type == "markup",
                                               tasks: tasks, target: .field(ref, key: field.key),
                                               focus: i == 0 ? $focused : nil) {
                                    model.binding(ref, field.column($0))
                                }
                            } else {
                                TextField("", text: model.binding(ref, field.key),
                                          prompt: Text(field.type == "date" ? "2024 or 2024-01" : ""),
                                          axis: field.type == "markup" ? .vertical : .horizontal)
                                    .frame(maxWidth: field.type == "date" ? 140 : .infinity)
                                    .focused(ifAny: i == 0 ? $focused : nil)
                            }
                        }
                    }
                }
                if section.highlights != nil { highlights(document, tasks) }
            }
            .onAppear(perform: takeFocus)
            .onChange(of: model.focusRequest) { takeFocus() }
        }
    }

    /// Puts the cursor in the first field of a new entry.
    private func takeFocus() {
        guard model.focusRequest == ref else { return }
        model.focusRequest = nil
        DispatchQueue.main.async { focused = true }
    }

    private func menu(_ document: CVDocument, _ section: CVSection) -> some View {
        let ids = document.rows(section).map { $0["id"] ?? "" }
        let index = ids.firstIndex(of: ref.id) ?? 0
        return Menu {
            Button("Move Up") { model.change { $0.moveRow(ref, by: -1) } }.disabled(index == 0)
            Button("Move Down") { model.change { $0.moveRow(ref, by: 1) } }.disabled(index == ids.count - 1)
            Divider()
            Text("ID: \(ref.id)")
            Divider()
            Button("Delete Entry", role: .destructive) {
                if model.selection == .entry(ref) { model.selection = nil }
                model.change { $0.removeRow(ref) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Move or delete this entry")
    }

    private func highlights(_ document: CVDocument, _ tasks: [TranslationTask]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Highlights").fontWeight(.semibold)
                Text(verbatim: "*bold*, _italic_").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 2)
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

/// A bibliography's papers by group, read from its .bib file, which is edited in another app.
private struct PublicationsCard: View {
    @Environment(AppModel.self) private var model
    let document: CVDocument
    let section: CVSection

    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text(section.source).font(.callout.monospaced())
                Spacer()
                Button("Open in Editor") { model.openFile(section.source) }
                    .disabled(document.missingFiles.contains(section.source))
            }
            let groups = document.publications(section)
            if groups.isEmpty {
                Text(document.missingFiles.contains(section.source) ? "The file doesn't exist yet." : "No papers in the file yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.group) { group, entries in
                VStack(alignment: .leading, spacing: 4) {
                    Text(Bibliography.title(of: group, language: document.languages[0])).fontWeight(.semibold)
                    ForEach(entries) { entry in
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.title).lineLimit(1)
                            Spacer()
                            Text(entry.year).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.leading, 12)
                    }
                }
            }
        }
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
/// Where a translation can be made, a button next to the field asks the on-device model for it. An
/// empty field with a text in another language also gets a checkbox to use that text here too.
struct LanguageFields: View {
    @Environment(AppModel.self) private var model
    let languages: [String]
    let multiline: Bool
    /// A hint in an empty field whose translation isn't missing.
    var prompt = ""
    /// The missing texts of the form, of which those for this field get a button.
    var tasks: [TranslationTask] = []
    var target: TranslationTarget?
    /// Focus for the first language's field, to put the cursor in a new entry.
    var focus: FocusState<Bool>.Binding?
    let text: (String) -> Binding<String>

    var body: some View {
        ForEach(languages, id: \.self) { language in
            let value = text(language)
            let source = SameText.source(for: language, in: languages) { text($0).wrappedValue }
            // Stays ticked, with nothing to show, while the other text is emptied to write a new one.
            let same = languages.count > 1 && SameText.isMark(value.wrappedValue)
            let missing = source != nil && value.wrappedValue.isEmpty
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if languages.count > 1 {
                    Text(language.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary).frame(width: 20)
                }
                TextField("", text: same ? .constant(source?.text ?? "") : value,
                          prompt: Text(missing ? "Translation missing" : prompt), axis: multiline ? .vertical : .horizontal)
                    .lineLimit(multiline ? 1...8 : 1...1)
                    .disabled(same)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.orange, lineWidth: missing ? 1.5 : 0))
                    .focused(ifAny: language == languages.first ? focus : nil)
                if same || missing {
                    SameTextToggle(text: value, other: source?.language ?? languages.first { $0 != language } ?? language)
                }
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

/// A checkbox that makes a text the same as another language's, or empty again.
struct SameTextToggle: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    /// The language whose text is used.
    let other: String

    var body: some View {
        let name = PreviewPane.name(other)
        Toggle("Same as \(name)", isOn: Binding(get: { SameText.isMark(text) }, set: { same in
            // A step of its own for Undo, apart from typing in the field before or after.
            model.endUndoStep()
            text = same ? SameText.mark : ""
            model.endUndoStep()
        }))
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .fixedSize()
        .help("Use the \(name) text here too, and follow it when it changes")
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
                                .labelsHidden()
                                .help("Show in this CV")
                        }
                    }
                }
            }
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
                    }
                }
            }
            Divider()
            Text("Options").fontWeight(.semibold)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach(document.project.options, id: \.key) { key, value in
                    LabeledRow(label: keyLabel(key)) { editor(key, value) }
                }
            }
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

extension View {
    /// Ties the view to a focus state when there is one.
    @ViewBuilder
    func focused(ifAny focus: FocusState<Bool>.Binding?) -> some View {
        if let focus { focused(focus) } else { self }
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
