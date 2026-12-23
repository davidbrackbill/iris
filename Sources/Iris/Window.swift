import SwiftUI

struct WindowHook: NSViewRepresentable {
    let reader: Reader
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            reader.window = window
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = true
            }
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
