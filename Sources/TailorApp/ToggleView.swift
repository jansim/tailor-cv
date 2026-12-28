import SwiftUI
import TailorCore

/// Toggle mode: tick the sections, entries and highlights an application needs.
struct ToggleView: View {
    @Environment(AppModel.self) private var model
    let document: CVDocument

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                list
            }
            // Brings an entry chosen in the sidebar or clicked in the preview into view.
            .onChange(of: model.selection) {
                if case let .entry(ref)? = model.selection { withAnimation { proxy.scrollTo(ref, anchor: .center) } }
            }
        }
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(document.sections) { section in
                sectionView(section)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 24)
    }

    private func sectionView(_ section: CVSection) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Toggle(isOn: model.sectionShownBinding(section.id)) {
                    HStack {
                        Image(systemName: section.icon).foregroundStyle(Color(hex: section.color))
                        Text(document.languages.map { document.heading(section, $0) }.joined(separator: " · "))
                        Spacer()
                        if !section.show { Text("Hidden in this CV").fontWeight(.regular) }
                    }
                    .font(.caption.weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(section.show ? .secondary : .tertiary)
                }
                if section.isTabular {
                    Button { model.newEntry(in: section.id) } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("New entry in this section")
                }
                DragHandle(item: .section(section.id), title: section.title(document.languages[0]))
            }
            .padding(.top, 14)
            .padding(.bottom, 4)
            .dropTarget(.section(section.id))
            Divider()
            if section.isTabular {
                ForEach(document.rows(section), id: \.["id"]) { row in
                    entryView(section, row)
                }
            } else if section.layout == .bibliography {
                publicationsView(section)
            }
        }
        .dropLine(.section(section.id), spacing: 2)
    }

    /// A bibliography's groups (journal articles, preprints, …), each with its papers below it.
    private func publicationsView(_ section: CVSection) -> some View {
        ForEach(document.publications(section), id: \.group) { group, entries in
            let groupOn = section.show && document.isGroupShown(section, group)
            let shown = entries.filter { document.isPublicationShown(section, $0) }.count
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: model.groupShownBinding(section.id, group)) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(document.languages.map { Bibliography.title(of: group, language: $0) }.uniqued().joined(separator: " · "))
                            .fontWeight(.semibold)
                        Spacer()
                        Text((shown < entries.count ? "\(shown) of " : "") + (entries.count == 1 ? "1 paper" : "\(entries.count) papers"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!section.show)
                ForEach(entries) { entry in
                    Toggle(isOn: model.publicationShownBinding(section.id, entry.key)) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(entry.title).font(.callout)
                                Spacer()
                                Text(entry.year).font(.caption).foregroundStyle(.secondary)
                            }
                            if !entry.venue.isEmpty { Text(entry.venue).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                    // With a selection file, a paper can be ticked while the rest of its group is off.
                    .disabled(!section.show || section.hiddenGroups.contains(group))
                    .opacity(!groupOn || document.isPublicationShown(section, entry) ? 1 : 0.6)
                    .padding(.leading, 22)
                }
            }
            .opacity(groupOn ? 1 : 0.6)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .dropTarget(.section(section.id))
        }
    }

    private func entryView(_ section: CVSection, _ row: [String: String]) -> some View {
        let ref = EntryRef(section: section.id, id: row["id"] ?? "")
        let on = section.show && CVDocument.isShown(row)
        let selected = model.selection == .entry(ref)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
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
                Button { model.edit(ref) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Edit this entry")
                DragHandle(item: .entry(ref), title: document.label(ref))
            }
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
        .dropTarget(.entry(ref))
        .dropLine(.entry(ref), spacing: 2)
        .id(ref)
    }

    /// The first language's text, then the others below it in grey, or a note where one is missing.
    private func translations(_ texts: [String]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(texts.enumerated()), id: \.offset) { i, text in
                let missing = text.isEmpty && texts.contains { !$0.isEmpty }
                Text(missing ? "Translation missing" : CVDocument.withoutMarkup(text))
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

private extension Array where Element == String {
    /// One value for a plain field, rather than the same text once per language.
    func uniqued() -> [String] { Set(self).count == 1 ? [self[0]] : self }
}
