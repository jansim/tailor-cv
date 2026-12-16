import SwiftUI
import TailorCore

/// Toggle mode: tick the sections, entries and highlights an application needs.
struct ToggleView: View {
    @Environment(AppModel.self) private var model
    let document: CVDocument

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(document.sections) { section in
                        sectionView(section)
                    }
                } header: {
                    HStack {
                        Text("Tick what this application needs. Applies to all languages. Double-click an entry to edit it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Show all") { model.change { $0.showAll() } }
                    }
                    .padding(.vertical, 10)
                    .background(.background)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private func sectionView(_ section: CVSection) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: model.sectionShownBinding(section.id)) {
                HStack {
                    Text(document.languages.map(section.title).joined(separator: " · "))
                    Spacer()
                    if !section.show { Text("Hidden in this CV").fontWeight(.regular) }
                }
                .font(.caption.weight(.bold))
                .textCase(.uppercase)
                .foregroundStyle(section.show ? .secondary : .tertiary)
            }
            .padding(.top, 14)
            .padding(.bottom, 4)
            Divider()
            if section.isTabular {
                ForEach(document.rows(section), id: \.["id"]) { row in
                    entryView(section, row)
                }
            }
        }
    }

    private func entryView(_ section: CVSection, _ row: [String: String]) -> some View {
        let ref = EntryRef(section: section.id, id: row["id"] ?? "")
        let on = section.show && CVDocument.isShown(row)
        let selected = model.selection == .entry(ref)
        return VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: model.shownBinding(ref)) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(document.label(ref)).fontWeight(.semibold)
                        Spacer()
                        Text(dates(section, row)).font(.caption).foregroundStyle(.secondary)
                    }
                    if let field = section.fields.dropFirst().first(where: \.translate) {
                        translations(document.languages.map { row[field.column($0)] ?? "" })
                    }
                }
            }
            .disabled(!section.show)
            ForEach(document.highlights(ref), id: \.index) { highlight in
                Toggle(isOn: model.highlightBinding(ref, highlight.index, "show").shown) {
                    translations(document.languages.map { highlight.row["text_\($0)"] ?? "" })
                }
                .disabled(!on)
                .opacity(CVDocument.isShown(highlight.row) ? 1 : 0.6)
                .padding(.leading, 22)
            }
        }
        .opacity(on ? 1 : 0.6)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(selected ? Color.accentColor.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.edit(ref) }
        .onTapGesture { model.selection = .entry(ref) }
    }

    /// The first language's text, then the others below it in grey, or a note where one is missing.
    private func translations(_ texts: [String]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(texts.enumerated()), id: \.offset) { i, text in
                let missing = text.isEmpty && texts.contains { !$0.isEmpty }
                Text(missing ? "Translation missing" : text)
                    .font(i == 0 ? .callout : .caption)
                    .foregroundStyle(missing ? AnyShapeStyle(.orange) : i == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
        }
    }

    private func dates(_ section: CVSection, _ row: [String: String]) -> String {
        let values = section.fields.filter { $0.type == "date" }.map { row[$0.key] ?? "" }
        guard let start = values.first else { return "" }
        if values.count == 1 || start.isEmpty { return values.joined() }
        let end = values[1]
        return end.isEmpty ? "\(start) – present" : start == end ? start : "\(start) – \(end)"
    }
}

extension Binding<String> {
    /// A `show` column as a checkbox.
    var shown: Binding<Bool> {
        Binding<Bool>(get: { CVDocument.isShown(["show": wrappedValue]) }, set: { wrappedValue = $0 ? "true" : "false" })
    }
}
