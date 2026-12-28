import AppKit

/// Takes the cursor out of a text field when clicking anywhere else in its window. AppKit only does so
/// when what was clicked takes the focus itself, which backgrounds, labels and buttons don't.
@MainActor
enum ClickAway {
    private static var monitor: Any?

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                // The click that brings a window to the front leaves its cursor where it was.
                if let window = event.window, window.isKeyWindow { clicked(at: event.locationInWindow, in: window) }
            }
            return event
        }
    }

    /// Ends the editing in `window` unless the click, in window coordinates, is in the text being edited,
    /// on another text field (which takes the focus itself), on a scroll bar or in the title bar.
    static func clicked(at point: NSPoint, in window: NSWindow) {
        guard let editor = window.firstResponder as? NSTextView, editor.isEditable,
              window.contentLayoutRect.contains(point) else { return }
        // A text field is edited in a text view shared by the window, whose delegate is the field.
        let edited = editor.isFieldEditor ? editor.delegate as? NSView : editor.enclosingScrollView
        let field = edited ?? editor
        // Views that don't clip may report more than their bounds as visible.
        if field.convert(field.visibleRect.intersection(field.bounds), to: nil).contains(point) { return }

        // The frame view fills the window, so its superview's coordinates are the window's.
        var view = (window.contentView?.superview ?? window.contentView)?.hitTest(point)
        while let current = view {
            if current is NSScroller { return }
            if let text = current as? NSTextView, text.isEditable { return }
            if let text = current as? NSTextField, text.isEditable { return }
            view = current.superview
        }
        window.makeFirstResponder(nil)
    }
}
