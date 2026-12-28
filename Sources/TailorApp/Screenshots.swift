import AppKit
import SwiftUI
import TailorCore

/// Renders the main window in each of its views, in light and dark, to PNG files and quits, so that CI
/// can show what a change looks like:
///
///     TAILOR_SCREENSHOTS=<folder> TailorApp <project.cv.json>
///
/// The project is changed while doing so (an entry is selected, the letter removed at the end): use a copy.
@MainActor
enum Screenshots {
    private static var window: NSWindow?

    static func takeIfAsked() {
        guard let folder = ProcessInfo.processInfo.environment["TAILOR_SCREENSHOTS"],
              let project = CommandLine.arguments.dropFirst().first(where: { $0.hasSuffix(".json") }) else { return }
        let output = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        // A stuck render must not hold up CI.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { exit(1) }
        let model = AppModel.shared
        Task {
            model.open(URL(fileURLWithPath: project))
            try? await Task.sleep(for: .seconds(2))
            // CI runners may not open the app's windows by themselves: show the main view in one made here.
            if !NSApp.windows.contains(where: \.isVisible) {
                let window = Unconstrained(contentRect: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                           backing: .buffered, defer: false)
                let host = NSHostingView(rootView: ContentView().environment(model))
                host.sceneBridgingOptions = [.toolbars, .title]
                window.contentView = host
                window.makeKeyAndOrderFront(nil)
                Self.window = window
            }
            await checkIdle(model)
            let entry = model.document.flatMap { d in
                d.sections.first { $0.layout == .entries }.flatMap { s in
                    d.rows(s).first.map { EntryRef(section: s.id, id: $0["id"] ?? "") }
                }
            }
            let scenes: [(String, () -> Void)] = [
                ("cv-toggle", { model.kind = .cv; model.mode = .toggle; model.selection = nil }),
                ("cv-zoomed", {
                    if let preview { preview.toggleZoom(at: NSPoint(x: preview.bounds.midX / 2, y: 100)) }
                }),
                // One language, larger than fits but narrower than the preview: it stays in the middle.
                ("cv-zoomed-centered", {
                    UserDefaults.standard.set(model.languages[0], forKey: "previewLanguage")
                    preview?.zoom(to: 1.1)
                }),
                ("cv-edit", {
                    UserDefaults.standard.removeObject(forKey: "previewLanguage")
                    preview?.zoom(to: 1)
                    if let entry { model.edit(entry) }
                }),
                // One text the same as in English, and one missing that could be.
                ("cv-edit-same", {
                    if let entry, let last = model.languages.last {
                        model.change {
                            $0.set(entry, "title_\(last)", SameText.mark)
                            $0.setHighlight(entry, index: $0.highlights(entry).first?.index ?? 0, "text_\(last)", "")
                        }
                    }
                }),
                ("cv-search", {
                    model.undo()
                    model.search = "engineer"
                }),
                // A section and an entry left out: the section stays in the sidebar, the entry doesn't.
                ("cv-hidden", {
                    model.search = ""
                    model.selection = .profile
                    if let entry { model.change { $0.setShown(entry, false) } }
                    if let first = model.document?.sections.first { model.sectionShownBinding(first.id).wrappedValue = false }
                }),
                ("letter", {
                    if let entry { model.change { $0.setShown(entry, true) } }
                    if let first = model.document?.sections.first { model.sectionShownBinding(first.id).wrappedValue = true }
                    model.kind = .letter
                }),
                ("letter-history", { model.selection = model.letterVersions.last.map { AppModel.Selection.letterVersion($0.id) } }),
                ("export", { model.showExport = true }),
                ("letter-dark", {
                    model.showExport = false; model.selection = .letter; NSApp.appearance = NSAppearance(named: .darkAqua)
                }),
                ("cv-toggle-dark", { model.kind = .cv; model.mode = .toggle; model.selection = nil }),
                ("no-letter", { NSApp.appearance = nil; model.kind = .letter; model.change { $0.project.json["letter"] = nil } }),
            ]
            for (name, setUp) in scenes {
                setUp()
                try? await Task.sleep(for: .seconds(3))
                guard let window = NSApp.windows.filter({ $0.isVisible && $0.sheetParent == nil })
                        .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { continue }
                if window.frame.size != CGSize(width: 1440, height: 900) {
                    window.setFrame(CGRect(x: 0, y: 0, width: 1440, height: 900), display: true)
                    try? await Task.sleep(for: .seconds(1))
                }
                let shown = window.attachedSheet ?? window
                var data = png(of: shown)
                // The window server sometimes hands out a blank picture while a window redraws: try again.
                for _ in 0..<3 where data.map({ $0.count < 40_000 }) ?? true && shown === window {
                    try? await Task.sleep(for: .seconds(2))
                    data = png(of: shown)
                }
                try? data?.write(to: output.appendingPathComponent(name + ".png"))
                if name == "cv-edit" { checkClickAway(window) }
            }
            NSApp.terminate(nil)
        }
    }

    /// Writes to the log, for CI, whether the preview is rendered again while nothing changes, as when the
    /// app takes the PDFs it writes into the project folder for changes.
    private static func checkIdle(_ model: AppModel) async {
        guard let exported = model.folder?.appendingPathComponent("exported") else { return }
        try? FileManager.default.createDirectory(at: exported, withIntermediateDirectories: true)
        let settings = model.exportSettings
        model.exportSettings.folder = exported.path
        model.exportSettings.languages = model.languages
        model.exportSettings.keepUpdated = true
        model.refreshPreview()
        try? await Task.sleep(for: .seconds(3))
        let before = model.renderedAt
        try? await Task.sleep(for: .seconds(4))
        let idle = before != nil && model.renderedAt == before && !model.isRendering
        print(idle ? "Idle: not rendered again" : "Idle: RENDERED AGAIN")
        fflush(stdout)
        model.exportSettings = settings
        try? FileManager.default.removeItem(at: exported)
        try? await Task.sleep(for: .seconds(1))
    }

    private static var preview: PreviewScrollView? {
        NSApp.windows.lazy.compactMap { $0.contentView.flatMap { previewPages(in: $0) } }.first
    }

    /// Writes to the log, for CI, whether a click next to a text field takes the cursor out of it, and
    /// one in the field doesn't.
    private static func checkClickAway(_ window: NSWindow) {
        guard let field = window.contentView.flatMap({ textField(in: $0) }) else {
            return print("Click away: NO FIELD among", textViews(in: window.contentView))
        }
        window.makeFirstResponder(field)
        let frame = field.convert(field.bounds, to: nil)
        ClickAway.clicked(at: NSPoint(x: frame.midX, y: frame.midY), in: window)
        let kept = field.currentEditor() != nil
        // On the field's label.
        ClickAway.clicked(at: NSPoint(x: frame.minX - 40, y: frame.midY), in: window)
        let left = field.currentEditor() == nil
        print(kept && left ? "Click away: leaves the field" : "Click away: FAILED, kept: \(kept), left: \(left)")
        fflush(stdout)
    }

    private static func textViews(in view: NSView?) -> [String] {
        guard let view else { return [] }
        let own = view is NSTextField || view is NSTextView ? ["\(type(of: view)) \(view.bounds) \(view.visibleRect)"] : []
        return own + view.subviews.flatMap { textViews(in: $0) }
    }

    /// The first text field in view that can be edited, other than the search field.
    private static func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, !(field is NSSearchField),
           !field.isHiddenOrHasHiddenAncestor, field.visibleRect.insetBy(dx: -1, dy: -1).contains(field.bounds) { return field }
        return view.subviews.lazy.compactMap { textField(in: $0) }.first
    }

    private static func previewPages(in view: NSView) -> PreviewScrollView? {
        view as? PreviewScrollView ?? view.subviews.lazy.compactMap { previewPages(in: $0) }.first
    }

    /// The window as the window server shows it, title bar and toolbar included. An app may take
    /// pictures of its own windows without asking for screen recording.
    private static func png(of window: NSWindow) -> Data? {
        guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber),
                                                  [.boundsIgnoreFraming, .bestResolution]) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// A window that may be larger than the screen, which is small on CI runners.
    private final class Unconstrained: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }
}
