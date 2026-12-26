import SwiftUI

extension Reader {
    static var savedBackground: NSColor {
        guard let c = UserDefaults.standard.array(forKey: "background") as? [Double], c.count == 3 else { return .white }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
    }

    func pickBackground() {
        let picker = NSColorPanel.shared
        picker.showsAlpha = false
        picker.mode = .wheel
        picker.color = background
        picker.makeKeyAndOrderFront(nil)
    }

    func setBackground(_ color: NSColor) {
        guard let c = color.usingColorSpace(.sRGB) else { return }
        background = c
        UserDefaults.standard.set([c.redComponent, c.greenComponent, c.blueComponent].map(Double.init),
                                  forKey: "background")
    }
}

// Multiplies a color over the page: white paper takes the color, black ink stays black.
struct Tint: NSViewRepresentable {
    let color: NSColor

    final class Overlay: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Overlay {
        let view = Overlay()
        view.wantsLayer = true
        view.layer?.compositingFilter = "multiplyBlendMode"
        return view
    }

    func updateNSView(_ view: Overlay, context: Context) {
        view.layer?.backgroundColor = color.cgColor
    }
}
