import AppKit
import SwiftUI
import TailorCore

/// An earlier version of the cover letter, read only: its text can be selected and copied, field by
/// field, into the current letter.
struct LetterVersionView: View {
    @Environment(AppModel.self) private var model
    let version: LetterVersion
    @State private var chosen = ""

    var body: some View {
        let languages = model.languages
        let language = languages.contains(chosen) ? chosen : languages.first ?? ""
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom) {
                    header("Earlier version · read only", version.version.subject)
                    Spacer()
                    if languages.count > 1 {
                        Picker("Language", selection: Binding(get: { language }, set: { chosen = $0 })) {
                            ForEach(languages, id: \.self) { Text(PreviewPane.name($0)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                Text("\(version.version.author) · \(version.version.date.formatted(date: .complete, time: .shortened)) · \(version.version.shortHash)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if version.letter == nil {
                    Text("This version removed the cover letter.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                        ForEach(LetterField.all) { field in
                            LabeledRow(label: field.label) {
                                ReadOnlyField(text: version.text(field.key, language), multiline: field.multiline,
                                              current: current(field.key, language))
                            }
                        }
                    }
                }
                Divider()
                HStack {
                    Text("Select text to copy it, or copy a whole field. The preview shows the current letter.")
                    Spacer()
                    Button("Back to Current Letter") { model.selection = .letter }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The field as it is now, to tell what changed since.
    private func current(_ key: String, _ language: String) -> String? {
        guard let document = model.document, document.project.hasLetter else { return nil }
        return AppModel.text(document.project.letter(key) ?? .null, language)
    }
}

/// A field's text, selectable, with a button that copies all of it.
private struct ReadOnlyField: View {
    let text: String
    let multiline: Bool
    /// The text the current letter has here, or nil without a letter.
    let current: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 6) {
                Text(text.isEmpty ? "Empty" : text)
                    .foregroundStyle(text.isEmpty ? .tertiary : .primary)
                    .lineSpacing(multiline ? 2 : 0)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, minHeight: multiline ? 40 : nil, alignment: .topLeading)
                if !text.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Copy this field")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            if let current {
                Text(current == text ? "Same as now" : "Changed since")
                    .font(.caption2)
                    .foregroundStyle(current == text ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.orange))
            }
        }
    }
}
