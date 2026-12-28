import AppKit
import SwiftUI
import TailorCore

@main
struct TailorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
    @Environment(\.openWindow) private var openWindow
    /// Whether the History window is in front, where ⌘R refreshes the versions rather than the preview.
    @FocusedValue(\.isHistory) private var isHistory

    var body: some Scene {
        Window("Tailor", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { model.openPanel() }
                    .keyboardShortcut("o")
            }
            // Undo and Redo go back and forward in the changes to the CV, typing in a field being one
            // step, in every window; text fields don't keep an undo history of their own.
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }
                    .keyboardShortcut("z")
                    .disabled(!model.canUndo)
                Button("Redo") { model.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!model.canRedo)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Commit…") { model.showCommit = true }
                    .keyboardShortcut("s")
                    .disabled(model.gitPrefix == nil)
                Button("Export…") { model.showExport = true }
                    .keyboardShortcut("e")
                    .disabled(model.document == nil)
            }
            CommandMenu("CV") {
                Button("Toggle") { model.show(.cv); model.mode = .toggle }
                    .keyboardShortcut("1")
                Button("Edit") { model.show(.cv); model.mode = .edit }
                    .keyboardShortcut("2")
                Button("Cover Letter") { model.show(.letter) }
                    .keyboardShortcut("3")
                    .disabled(model.document == nil)
                Divider()
                Button("Find Entry…") { model.findRequest += 1 }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                    .disabled(model.document == nil)
                Button("New Entry") { model.newEntry() }
                    .keyboardShortcut("n")
                    .disabled(model.document == nil)
                Button("Show All") { model.change { $0.showAll() } }
                    .disabled(model.document == nil)
                if model.translationProgress != nil {
                    Button("Stop Translating") { model.stopTranslating() }
                } else {
                    Button("Translate Missing Text") { model.translate(model.translationTasks()) }
                        .keyboardShortcut("t", modifiers: [.command, .option])
                        .disabled(!model.translator.isAvailable || model.translationTasks().isEmpty)
                }
                Divider()
                Button("History") { openWindow(id: "history") }
                    .keyboardShortcut("y")
                    .disabled(model.document == nil)
                Button(isHistory == true ? "Refresh Versions" : "Refresh Preview") {
                    if isHistory == true { Task { await model.refresh() } } else { model.refreshPreview() }
                }
                .keyboardShortcut("r")
                .disabled(model.url == nil)
                Button("Pull") { Task { await model.pull() } }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(model.upstream == nil || model.isSyncing)
                Button("Push") { Task { await model.push() } }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                    .disabled(model.upstream == nil || model.isSyncing || (model.unpushed ?? 0) == 0)
                Button("Open Remote in Browser") { model.openRemote() }
                    .disabled(model.remoteWebURL == nil)
                Button("Sections…") { openWindow(id: "sections") }
                    .disabled(model.document == nil)
                Button("Show Preview PDFs in Finder") { model.revealPreviews() }
                    .disabled(model.previews[model.kind] == nil)
                Button("Open Project File in Editor") { model.openProjectInEditor() }
                    .disabled(model.document == nil)
            }
        }

        Window("History", id: "history") {
            HistoryView()
                .environment(model)
                .frame(minWidth: 800, minHeight: 500)
                .focusedSceneValue(\.isHistory, true)
        }
        .defaultSize(width: 1240, height: 800)

        Window("Sections", id: "sections") {
            SectionsView()
                .environment(model)
                .frame(minWidth: 800, minHeight: 500)
        }
        .defaultSize(width: 1000, height: 700)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

extension FocusedValues {
    private struct IsHistoryKey: FocusedValueKey { typealias Value = Bool }

    /// Set by the History window.
    var isHistory: Bool? {
        get { self[IsHistoryKey.self] }
        set { self[IsHistoryKey.self] = newValue }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched from `swift run` rather than as a bundled app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        MainActor.assumeIsolated {
            ClickAway.start()
            Screenshots.takeIfAsked()
        }
    }

    /// Files may have been edited in another app meanwhile, and tools installed.
    func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.locateTools()
            AppModel.shared.checkTranslator()
            AppModel.shared.reloadIfChangedOnDisk()
        }
    }

    /// Project files opened from the Finder or dropped onto the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            if let url = urls.first { AppModel.shared.open(url) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.flushSave() }
    }
}
