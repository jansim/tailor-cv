import AppKit
import SwiftUI
import TailorCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("Open project") {
                if let url = model.url {
                    LabeledContent(url.lastPathComponent) {
                        Button("Reveal in Finder") { model.revealProject() }
                        Button("Open in Editor") { model.openProjectInEditor() }
                    }
                    Text((url.path as NSString).abbreviatingWithTildeInPath).font(.callout.monospaced()).foregroundStyle(.secondary)
                } else {
                    Text("No project open").foregroundStyle(.secondary)
                }
                Text("Template, template options and sections are stored in the project file, not here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Tools") {
                tool("Typst", model.typst, model.typstVersion, path: $settings.typstPath, hint: Typst.installHint)
                tool("Git", model.git, model.gitVersion, path: $settings.gitPath, hint: Git.installHint)
            }
            Section("Translation") {
                LabeledContent("Apple Intelligence") {
                    switch model.translator {
                    case .available: Text("✓ Available").foregroundStyle(.green)
                    case let .unavailable(reason): Text(reason).foregroundStyle(.orange)
                    }
                }
                Text("Missing translations can be filled in with the language model built into macOS, on this Mac: nothing is sent anywhere. Use the translate buttons in Edit mode or CV → Translate Missing Text, and read the result before you send the CV.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Behaviour") {
                Toggle("Push to the remote after each commit", isOn: $settings.pushAfterCommit)
                Toggle("Reopen the last project when Tailor starts", isOn: $settings.reopenLastProject)
                Picker("Render the preview after typing stops for", selection: $settings.renderDelay) {
                    ForEach([100, 300, 600, 1000], id: \.self) { Text("\($0) ms").tag($0) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.checkTranslator() }
        .onChange(of: settings.typstPath) { model.locateTools(); model.render() }
        .onChange(of: settings.gitPath) { model.locateTools(); model.refreshGit() }
    }

    private func tool(_ name: String, _ tool: Tool?, _ version: String?, path: Binding<String>, hint: String) -> some View {
        LabeledContent(name) {
            HStack {
                if let tool {
                    Text(tool.url.path).font(.callout.monospaced()).foregroundStyle(.secondary)
                    Text("✓ \(version ?? "")").foregroundStyle(.green)
                } else {
                    Text(path.wrappedValue.isEmpty ? "Not found. \(hint)" : "Not found at \(path.wrappedValue)")
                        .foregroundStyle(.orange)
                }
                Button("Change…") {
                    let panel = NSOpenPanel()
                    panel.message = "Choose the \(name.lowercased()) program"
                    panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
                    if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path }
                }
                if !path.wrappedValue.isEmpty {
                    Button("Find Automatically") { path.wrappedValue = "" }
                }
            }
        }
    }
}
