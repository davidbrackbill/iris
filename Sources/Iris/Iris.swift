import SwiftUI
import UniformTypeIdentifiers

@main
struct Iris: App {
    @StateObject private var reader = Reader()

    var body: some Scene {
        Window(reader.book?.lastPathComponent ?? "Iris", id: "reader") {
            ZStack {
                if let url = reader.book {
                    if url.pathExtension.lowercased() == "pdf" {
                        if reader.reflow {
                            FlowReader(reader: reader, url: url).id(url)
                        } else {
                            Paper(reader: reader, url: url, night: reader.isNight).id(url)
                        }
                    } else if Bundle.main.url(forResource: "view", withExtension: "js", subdirectory: "web/foliate-js") != nil {
                        Ebook(reader: reader, url: url).id(url)
                    } else {
                        Text("EPUB support requires foliate-js. Rebuild Iris while online.")
                    }
                } else {
                    VStack(spacing: 18) {
                        Image(systemName: "book").font(.system(size: 48))
                        Button("Open Book…") { reader.importing = true }
                            .controlSize(.large)
                    }
                }
            }
            .id(reader.revision)
            .overlay {
                if reader.book != nil { PageColors(background: reader.background, text: reader.textColor).ignoresSafeArea() }
            }
            .frame(minWidth: 520, maxWidth: .infinity, minHeight: 380, maxHeight: .infinity)
            .background(WindowHook(reader: reader))
            .ignoresSafeArea(.container, edges: .top)
            .overlay {
                if let panel = reader.panel {
                    ZStack(alignment: panel == .contents ? .trailing : panel.isPicker ? .center : .leading) {
                        Color.black.opacity(0.23).onTapGesture { reader.panel = nil }
                        if !panel.isPicker {
                            Browser(reader: reader).frame(width: 340).id(panel)
                        } else {
                            Browser(reader: reader).id(panel).frame(maxWidth: 560, maxHeight: 370)
                                .clipShape(RoundedRectangle(cornerRadius: 16)).shadow(radius: 24).padding()
                        }
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSColorPanel.colorDidChangeNotification)) { _ in
                reader.setColors(NSColorPanel.shared.color, text: reader.textColor)
            }
            .onOpenURL { url in if url.isFileURL { reader.open(url) } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in reader.save() }
            .fileImporter(isPresented: $reader.importing, allowedContentTypes: [.pdf, UTType(filenameExtension: "epub")!]) { result in
                do {
                    let url = try result.get()
                    reader.open(url)
                }
                catch { reader.error = error.localizedDescription }
            }
            .alert("Cannot open book", isPresented: Binding(
                get: { reader.error != nil }, set: { if !$0 { reader.error = nil } }
            )) { Button("OK") {} } message: { Text(reader.error ?? "") }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(after: .toolbar) {
                Button(reader.reflow ? "Show Original PDF" : "Read PDF by Screen") {
                    reader.toggleReflow()
                }.keyboardShortcut("r").disabled(reader.book?.pathExtension.lowercased() != "pdf")
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Book…") { reader.panel = nil; reader.importing = true }.keyboardShortcut("o")
                Button("Toggle File Drawer") { reader.toggle(.files) }.keyboardShortcut("[")
                Button("Command Palette") { reader.toggle(.palette) }.keyboardShortcut("k")
                Button("Table of Contents") { reader.toggle(.contents) }.keyboardShortcut("]").disabled(reader.book == nil)
                Button("Theme Picker") { reader.toggle(.themes) }.keyboardShortcut("t")
                Button("Command Palette…") { reader.toggle(.palette) }.keyboardShortcut("p")
            }
        }
    }
}
