import AppKit

@MainActor
func copySelection(_ text: String?) {
    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, NSApp.isActive else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
