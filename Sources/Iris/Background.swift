import SwiftUI

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

extension NSColor {
    var luminance: CGFloat { 0.21 * redComponent + 0.72 * greenComponent + 0.07 * blueComponent }
}

extension Reader {
    static let themes: [(name: String, background: NSColor, text: NSColor)] = [
        ("White", NSColor(hex: 0xFFFFFF), NSColor(hex: 0)),
        ("Paper", NSColor(hex: 0xF8F1E3), NSColor(hex: 0)),
        ("Soft Paper", NSColor(hex: 0xE8E2D6), NSColor(hex: 0)),
        ("Night", NSColor(hex: 0), NSColor(hex: 0xE8E8E8)),
        ("Soft Night", NSColor(hex: 0x121212), NSColor(hex: 0xE6E6E6)),
    ]

    static func savedColor(_ key: String, default fallback: Int) -> NSColor {
        guard let c = UserDefaults.standard.array(forKey: key) as? [Double], c.count == 3 else { return NSColor(hex: fallback) }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
    }

    func isCurrent(_ theme: (name: String, background: NSColor, text: NSColor)) -> Bool {
        background == theme.background && textColor == theme.text
    }

    var themeRows: [Row] {
        var rows = Self.themes.map { theme in
            Row(title: theme.name, icon: "circle.lefthalf.filled", detail: isCurrent(theme) ? "✓" : "") {
                self.setColors(theme.background, text: theme.text)
            }
        }
        rows.append(Row(title: "Custom Color…", icon: "paintpalette",
                        detail: Self.themes.contains(where: isCurrent) ? "" : "✓") { self.pickBackground() })
        return rows.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
    }

    var isNight: Bool { textColor.luminance > background.luminance }

    func setColors(_ background: NSColor, text: NSColor) {
        guard let paper = background.usingColorSpace(.sRGB), let ink = text.usingColorSpace(.sRGB) else { return }
        self.background = paper
        textColor = ink
        for (key, c) in [("background", paper), ("text", ink)] {
            UserDefaults.standard.set([c.redComponent, c.greenComponent, c.blueComponent].map(Double.init), forKey: key)
        }
    }

    // The wheel starts on the current background and keeps the current text color.
    func pickBackground() {
        let picker = NSColorPanel.shared
        picker.showsAlpha = false
        picker.mode = .wheel
        picker.color = background
        picker.makeKeyAndOrderFront(nil)
    }
}

// Blends over the page so that white paper becomes `background` and black ink becomes `text`.
struct PageColors: View {
    let background: NSColor
    let text: NSColor

    var body: some View {
        ZStack {
            if text.luminance > background.luminance {
                // Invert, scale to the distance between the two colors, then lift to the background.
                Blend(color: .white, filter: "differenceBlendMode")
                Blend(color: scale, filter: "multiplyBlendMode")
                Blend(color: background, filter: "screenBlendMode")
            } else {
                Blend(color: background, filter: "multiplyBlendMode")
            }
        }.allowsHitTesting(false)
    }

    private var scale: NSColor {
        func channel(_ t: CGFloat, _ b: CGFloat) -> CGFloat { t > b ? (t - b) / (1 - b) : 0 }
        return NSColor(srgbRed: channel(text.redComponent, background.redComponent),
                       green: channel(text.greenComponent, background.greenComponent),
                       blue: channel(text.blueComponent, background.blueComponent), alpha: 1)
    }
}

private struct Blend: NSViewRepresentable {
    let color: NSColor
    let filter: String

    final class Overlay: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Overlay {
        let view = Overlay()
        view.wantsLayer = true
        view.layer?.compositingFilter = filter
        return view
    }

    func updateNSView(_ view: Overlay, context: Context) {
        view.layer?.backgroundColor = color.cgColor
    }
}
