import SwiftUI
import PDFKit

struct Paper: NSViewRepresentable {
    let reader: Reader
    let url: URL
    let night: Bool

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.displaysPageBreaks = false
        view.document = PDFDocument(url: url)
        view.autoScales = true
        if let document = view.document,
           let page = document.page(at: UserDefaults.standard.integer(forKey: "page:" + url.path)) {
            view.go(to: page)
        }
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Position.changed),
                                               name: .PDFViewPageChanged, object: view)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Position.selected),
                                               name: .PDFViewSelectionChanged, object: view)
        context.coordinator.surround = view.backgroundColor
        reader.pdf = view
        if view.document == nil {
            Task { @MainActor in reader.error = "Couldn’t read this PDF." }
        }
        return view
    }
    @MainActor final class Position: NSObject {
        private var pending: Task<Void, Never>?
        var surround = NSColor.white
        @objc func selected(_ note: Notification) {
            pending?.cancel()
            guard let view = note.object as? PDFView else { return }
            pending = Task { [weak view] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, view?.window?.isKeyWindow == true else { return }
                copySelection(view?.currentSelection?.string)
            }
        }
        @objc func changed(_ note: Notification) {
            if let view = note.object as? PDFView { Self.save(view) }
        }
        static func save(_ view: PDFView) {
            guard let page = view.currentPage,
                  let doc = view.document, let url = doc.documentURL else { return }
            let number = doc.index(for: page)
            guard number < doc.pageCount else { return }
            UserDefaults.standard.set(number, forKey: "page:" + url.path)
        }
    }
    func makeCoordinator() -> Position { Position() }
    // At night the area around the page must start white too, or inverting would light it up.
    func updateNSView(_ view: PDFView, context: Context) {
        view.backgroundColor = night ? .white : context.coordinator.surround
    }
}
