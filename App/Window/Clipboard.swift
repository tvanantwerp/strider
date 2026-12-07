import AppKit

/// Puts text on the clipboard for the Copy buttons.
enum Clipboard {
    /// Replaces the clipboard's contents with `text`. Tests pass their own pasteboard.
    @MainActor static func copy(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
