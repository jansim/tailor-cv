import SwiftUI
import TailorCore

/// The project's structure: which sections exist, their order, headings and fields.
struct SectionsView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: String?

    var body: some View {
        if let document = model.document {
            NavigationSplitView {
                list(document).navigationSplitViewColumnWidth(min: 220, ideal: 260)
            } detail: {
                if let section = document.section(selected ?? "") {
                    SectionForm(document: document, section: section)
                } else {
                    Text("Select a section").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Sections")
            .navigationSubtitle(document.fileName)
            .onAppear { if selected == nil { selected = document.project.sections.first?.id } }
        } else {
            Text("Open a project first.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(_ document: CVDocument) -> some View {
        List(selection: $selected) {
            ForEach(document.project.sections) { section in
                HStack {
                    Toggle("", isOn: Binding(get: { section.enabled }, set: { on in
                        model.change { $0.updateSection(section.id) { $0.enabled = on } }
                    }))
                    .labelsHidden()
                    Image(systemName: section.icon).foregroundStyle(Color(hex: section.color)).frame(width: 18)
                    VStack(alignment: .leading) {
                        Text(section.title(document.languages[0])).lineLimit(1)
                        Text(section.enabled ? section.layout.title : "Disabled").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tag(section.id)
            }
            .onMove { from, to in model.change { $0.project.sections.move(fromOffsets: from, toOffset: to) } }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Menu("New Section") {
                    ForEach(SectionLayout.allCases, id: \.self) { layout in
                        Button(layout.title) { add(layout, document) }
                    }
                }
                Text("Drag to reorder. Unticked sections are left out of the app and the CV.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
        }
    }

    private func add(_ layout: SectionLayout, _ document: CVDocument) {
        let ids = Set(document.project.sections.map(\.id))
        let id = (1...).lazy.map { "section-\($0)" }.first { !ids.contains($0) }!
        let title = Dictionary(uniqueKeysWithValues: document.languages.map { ($0, "New section") })
        model.change { $0.addSection(CVSection(id: id, title: title, layout: layout, languages: $0.languages)) }
        selected = id
    }
}

private struct SectionForm: View {
    @Environment(AppModel.self) private var model
    let document: CVDocument
    let section: CVSection

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Heading").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        HStack {
                            ForEach(document.languages, id: \.self) { language in
                                HStack(spacing: 6) {
                                    Text(language.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
                                    TextField("", text: Binding(get: { section.title(language) }, set: { text in
                                        model.change(undoKey: "title \(section.id) \(language)") { $0.updateSection(section.id) { $0.setTitle(text, for: language) } }
                                    }))
                                }
                            }
                        }
                    }
                    GridRow {
                        Text("Icon").foregroundStyle(.secondary)
                        HStack {
                            Picker("Icon", selection: style(\.icon)) {
                                ForEach(Self.icons.contains(section.icon) ? Self.icons : [section.icon] + Self.icons, id: \.self) {
                                    Image(systemName: $0).tag($0)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                            ColorPicker("Colour", selection: Binding(get: { Color(hex: section.color) }, set: { style(\.color).wrappedValue = $0.hex }),
                                        supportsOpacity: false)
                                .labelsHidden()
                            Text("Marks the section in Tailor, not in the CV").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        Text("Layout").foregroundStyle(.secondary)
                        Text(section.layout.title)
                    }
                    GridRow {
                        Text("Data file").foregroundStyle(.secondary)
                        Text(section.source).font(.callout.monospaced()).textSelection(.enabled)
                    }
                    if let highlights = section.highlights {
                        GridRow {
                            Text("Highlights").foregroundStyle(.secondary)
                            Text("\(highlights), one per row").font(.callout.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                if section.isTabular { fields }
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sections are saved to **\(document.fileName)**, the project file. Edit it in a text editor instead if you prefer, e.g. to rename data files or add fields: Tailor reloads it when you come back.")
                        Button("Open in Editor") { model.openProjectInEditor() }
                    }
                }
                .font(.callout)
                .padding(12)
                .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textFieldStyle(.roundedBorder)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Fields").fontWeight(.semibold)
                Text("These become the form in Edit mode. Translated fields get one CSV column per language.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Label"); Text("Type"); Text("Translated"); Text("CSV columns")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                ForEach(section.fields) { field in
                    GridRow {
                        TextField("", text: Binding(get: { field.label }, set: { label in
                            update(field.key, typing: true) { $0.label = label }
                        }))
                        .frame(width: 160)
                        Text(field.type).foregroundStyle(.secondary)
                        Toggle("", isOn: Binding(get: { field.translate }, set: { on in
                            update(field.key) { $0.translate = on }
                        }))
                        .labelsHidden()
                        .gridColumnAlignment(.center)
                        Text(field.columns(document.languages).joined(separator: ", "))
                            .font(.callout.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private static let icons = ["briefcase", "graduationcap", "trophy", "wrench.and.screwdriver", "book", "text.alignleft",
                                "person", "globe", "star", "heart", "lightbulb", "flag", "hammer", "paintbrush", "music.note"]

    private func style(_ key: WritableKeyPath<CVSection, String>) -> Binding<String> {
        // A colour dragged in the colour panel is one step.
        Binding(get: { section[keyPath: key] }, set: { value in
            model.change(undoKey: "style \(section.id) \(key.hashValue)") { $0.updateSection(section.id) { $0[keyPath: key] = value } }
        })
    }

    /// Changes a field; `typing` makes quick successive changes one undo step.
    private func update(_ key: String, typing: Bool = false, _ change: @escaping (inout Field) -> Void) {
        model.change(undoKey: typing ? "field \(section.id) \(key)" : nil) { document in
            document.updateSection(section.id) { section in
                section.fields = section.fields.map { var f = $0; if f.key == key { change(&f) }; return f }
            }
        }
    }
}
