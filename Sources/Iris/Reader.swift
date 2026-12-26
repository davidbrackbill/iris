import SwiftUI
import PDFKit
import WebKit

@MainActor
final class Reader: ObservableObject {
    @Published var book: URL?
    @Published var error: String?
    @Published var importing = false
    weak var web: BookWebView?
    weak var pdf: PDFView?
    weak var flow: FlowPage?
    @Published var reflow = false
    @Published var background = Reader.savedColor("background", default: 0xFFFFFF)
    @Published var textColor = Reader.savedColor("text", default: 0)

    func toggleReflow() {
        guard let book, book.pathExtension.lowercased() == "pdf" else { return }
        save()
        panel = nil
        reflow.toggle()
        UserDefaults.standard.set(reflow, forKey: "flow:" + book.path)
    }

    weak var window: NSWindow?
    enum Panel {
        case files, palette, contents, recent, search
        var isPicker: Bool { self == .palette || self == .search }
    }
    @Published var panel: Panel? {
        didSet {
            if oldValue == .search && panel != .search { resetSearch() }
        }
    }
    @Published var folder = FileManager.default.homeDirectoryForCurrentUser
    @Published var entries: [URL] = []
    @Published var index = 0
    @Published var query = "" {
        didSet {
            index = 0
            if panel == .search { startSearch() }
        }
    }
    var searchTask: Task<Void, Never>?
    @Published var matches: [Row] = []
    @Published var searchStatus = ""
    private var recent = UserDefaults.standard.stringArray(forKey: "recent") ?? []

    @Published var revision = 0
    struct Chapter {
        let title: String
        let depth: Int
        let destination: PDFDestination?
    }
    @Published var chapters: [Chapter] = []

    struct Row {
        let title: String
        let icon: String
        var depth = 0
        var detail = ""
        let run: () -> Void
    }

    var rows: [Row] {
        switch panel {
        case .search: return matches
        case .palette:
            var commands: [Row] = []
            commands.append(Row(title: "Recent Books", icon: "clock") { self.toggle(.recent) })
            if let book {
                commands.append(Row(title: "Find in Book", icon: "magnifyingglass", detail: "/") { self.toggle(.search) })
                commands.append(Row(title: "Reload Book", icon: "arrow.clockwise") {
                    self.open(book)
                    self.revision += 1
                })
                commands.append(Row(title: "Table of Contents", icon: "list.bullet", detail: "⌘]") { self.toggle(.contents) })
                if book.pathExtension.lowercased() == "pdf" {
                    commands.append(Row(title: reflow ? "Show Original PDF" : "Read PDF by Screen",
                                        icon: "doc", detail: "⌘R") { self.toggleReflow() })
                }
            }
            commands += Self.themes.map { theme in
                Row(title: "Theme: " + theme.name, icon: "circle.lefthalf.filled",
                    detail: background == theme.background && textColor == theme.text ? "✓" : "") {
                    self.setColors(theme.background, text: theme.text)
                }
            }
            commands.append(Row(title: "Background Color…", icon: "paintpalette") { self.pickBackground() })
            commands.append(Row(title: "Open Book…", icon: "book", detail: "⌘O") { self.importing = true })
            commands.append(Row(title: "File Drawer", icon: "sidebar.left", detail: "⌘[") { self.toggle(.files) })
            return commands.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
        case .contents:
            return chapters.enumerated().map { i, chapter in
                Row(title: chapter.title, icon: "bookmark", depth: chapter.depth) {
                    if let destination = chapter.destination {
                        if self.reflow { self.flow?.jump(to: destination) }
                        else { self.pdf?.go(to: destination) }
                    } else {
                        self.web?.evaluateJavaScript("void goToChapter(\(i))")
                    }
                }
            }
        case .files, .recent:
            let urls = panel == .files ? entries : recent.map { URL(fileURLWithPath: $0) }
            return urls.map { url in
                Row(title: url.lastPathComponent, icon: url.hasDirectoryPath ? "folder.fill" : "book.closed",
                    detail: url.path == book?.path ? "✓" : "") {
                    if url.hasDirectoryPath { self.browse(url) } else { self.open(url) }
                }
            }
        case nil: return []
        }
    }

    func browse(_ url: URL, selecting: URL? = nil) {
        do {
            let files = try FileManager.default.contentsOfDirectory(at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: .skipsHiddenFiles)
            entries = files.filter {
                if $0.hasDirectoryPath { return (try? $0.resourceValues(forKeys: [.isPackageKey]).isPackage) != true }
                return ["pdf","epub"].contains($0.pathExtension.lowercased())
            }.sorted {
                if $0.hasDirectoryPath != $1.hasDirectoryPath { return $0.hasDirectoryPath }
                return $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            folder = url
            index = entries.firstIndex { $0.lastPathComponent == selecting?.lastPathComponent } ?? 0
        } catch { self.error = error.localizedDescription }
    }

    func toggle(_ target: Panel) {
        if panel == target { panel = nil; return }
        query = ""
        if target == .files { browse(book?.deletingLastPathComponent() ?? folder, selecting: book) }
        if target == .contents, book?.pathExtension.lowercased() == "pdf",
           let doc = reflow ? flow?.document : pdf?.document {
            chapters = Self.outline(doc)
            let page = UserDefaults.standard.integer(forKey: "page:" + (book?.path ?? ""))
            index = chapters.lastIndex { chapter in
                guard let target = chapter.destination?.page else { return false }
                return doc.index(for: target) <= page
            } ?? 0
        }
        panel = target
    }

    func open(_ url: URL) {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            error = "Cannot read " + url.path
            return
        }
        save()
        panel = nil
        reflow = UserDefaults.standard.bool(forKey: "flow:" + url.path)
        chapters = []
        book = url
        recent.removeAll { $0 == url.path }
        recent.insert(url.path, at: 0)
        recent = Array(recent.prefix(60))
        UserDefaults.standard.set(recent, forKey: "recent")
        UserDefaults.standard.set(url, forKey: "lastBook")
    }

    func choose(_ item: Int) {
        let items = rows
        guard items.indices.contains(item) else { return }
        if panel != .files { panel = nil }
        items[item].run()
    }

    func save() {
        if let pdf { Paper.Position.save(pdf) }
    }

    func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window == window, window.isKeyWindow, window.attachedSheet == nil else { return event }
        if panel == nil,
           event.modifierFlags.contains(.command),
           event.modifierFlags.isDisjoint(with: [.control, .option]) {
            if let flow, flow.window == window {
                switch event.charactersIgnoringModifiers {
                case "=", "+": flow.zoom(1.12)
                case "-": flow.zoom(1 / 1.12)
                case "0": flow.zoom(0)
                default: return event
                }
                return nil
            }
            if let pdf, pdf.window == window {
                switch event.charactersIgnoringModifiers {
                case "=", "+": pdf.zoomIn(nil)
                case "-": pdf.zoomOut(nil)
                case "0": pdf.autoScales = true
                default: return event
                }
                return nil
            }
            guard let web, web.window == window else { return event }
            switch event.charactersIgnoringModifiers {
            case "=", "+": web.zoom(by: 1.15)
            case "-": web.zoom(by: 1 / 1.15)
            case "0": web.pageZoom = 1
            default: return event
            }
            return nil
        }
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return event }
        let key = event.charactersIgnoringModifiers
        if panel == nil, key == "/", book != nil {
            toggle(.search)
            return nil
        }
        if let panel {
            if panel == .contents, key == "h" || key == "l" {
                let parents = chapters.indices.filter { chapters[$0].depth == 0 }
                if key == "h" {
                    index = parents.last(where: { $0 < index }) ?? index
                } else {
                    index = parents.first(where: { $0 > index }) ?? index
                }
                return nil
            }
            if panel == .search, event.keyCode == 125 || event.keyCode == 126 {
                let count = matches.count
                if count > 0 { index = (index + (event.keyCode == 125 ? 1 : -1) + count) % count }
                return nil
            }
            switch event.keyCode {
            case 53: self.panel = nil
            case 36, 76: choose(index)
            case 125: index = min(index + 1, max(0, rows.count - 1))
            case 126: index = max(0, index - 1)
            default:
                guard !panel.isPicker else { return event }
                switch key {
                case "j", "J": index = min(index + (key == "J" ? 5 : 1), max(0, rows.count - 1))
                case "k", "K": index = max(0, index - (key == "K" ? 5 : 1))
                case "h", "\u{f702}", "\u{7f}":
                    if panel == .files { browse(folder.deletingLastPathComponent(), selecting: folder) }
                    else { self.panel = nil }
                case "l", "\u{f703}": choose(index)
                case "~" where panel == .files: browse(FileManager.default.homeDirectoryForCurrentUser)
                default: return event
                }
            }
            return nil
        }
        if let flow, flow.window == window {
            switch key {
            case " ": flow.turn(!event.modifierFlags.contains(.shift))
            case "j", "h", "l", "\u{f703}": flow.turn(true)
            case "k", "\u{f702}": flow.turn(false)
            case "{", "}": flow.chapter(key == "}")
            default: return event
            }
            return nil
        }
        guard !(window.firstResponder is NSTextView) else { return event }
        if key == " ", let pdf, pdf.window == window {
            let down = !event.modifierFlags.contains(.shift)
            let height = pdf.documentView?.enclosingScrollView?.contentView.frame.height ?? pdf.bounds.height
            if !scroll(pdf, down: down, step: max(1, height - 32)) {
                turnPDF(pdf, forward: down)
            }
            return nil
        }
        guard let key, ["h","j","k","l","g","G","{","}"].contains(key) else { return event }
        if let pdf, pdf.window == window {
            switch key {
            case "g", "G": scroll(pdf, down: key == "G", edge: true)
            case "{", "}": chapter(pdf, next: key == "}")
            case "k":
                if !scroll(pdf, down: false) { turnPDF(pdf, forward: false) }
            default:
                if key == "l" || !scroll(pdf, down: true) {
                    turnPDF(pdf, forward: true)
                }
            }
        } else {
            web?.evaluateJavaScript("navigateBook('\(key)'); null")
        }
        return nil
    }

    private func turnPDF(_ pdf: PDFView, forward: Bool) {
        if forward {
            guard pdf.canGoToNextPage else { return }
            pdf.goToNextPage(nil)
        } else {
            guard pdf.canGoToPreviousPage else { return }
            pdf.goToPreviousPage(nil)
        }
        pdf.layoutSubtreeIfNeeded()
        scroll(pdf, down: !forward, edge: true)
    }

    @discardableResult
    private func scroll(_ pdf: PDFView, down: Bool, edge: Bool = false, step: CGFloat? = nil) -> Bool {
        guard let scroll = pdf.documentView?.enclosingScrollView else { return false }
        let clip = scroll.contentView
        let direction: CGFloat = clip.isFlipped == down ? 1 : -1
        let unitsPerPoint = clip.bounds.height / max(1, clip.frame.height)
        let extent = clip.documentRect.height + clip.bounds.height
        let distance: CGFloat
        if edge { distance = extent }
        else if let step { distance = step * unitsPerPoint }
        else {
            let low = clip.constrainBoundsRect(clip.bounds.offsetBy(dx:0,dy:-extent)).minY
            let high = clip.constrainBoundsRect(clip.bounds.offsetBy(dx:0,dy:extent)).minY
            distance = max(160 * unitsPerPoint, (high-low)/2)
        }
        let target = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: direction * distance))
        let travel = (target.minY - clip.bounds.minY) * direction
        guard travel > 0.5 * unitsPerPoint else { return false }
        clip.scroll(to: target.origin)
        scroll.reflectScrolledClipView(clip)
        return true
    }

    static func outline(_ doc: PDFDocument) -> [Chapter] {
        guard let root = doc.outlineRoot else { return [] }
        var result: [Chapter] = []
        func collect(_ node: PDFOutline, depth: Int) {
            let destination = node.destination ?? (node.action as? PDFActionGoTo)?.destination
            if let page = destination?.page, page.document === doc {
                result.append(Chapter(title: node.label ?? "Page \(doc.index(for: page) + 1)",
                                      depth: max(0, depth), destination: destination))
            }
            for i in 0..<node.numberOfChildren {
                if let child = node.child(at: i) { collect(child, depth: depth + 1) }
            }
        }
        collect(root, depth: -1)
        return result
    }

    static func chapterStarts(_ doc: PDFDocument) -> Set<Int> {
        Set(outline(doc).compactMap { $0.destination?.page.map { doc.index(for: $0) } })
    }

    private func chapter(_ pdf: PDFView, next: Bool) {
        guard let doc = pdf.document, let page = pdf.currentPage else { return }
        let starts = Self.chapterStarts(doc)
        let current = doc.index(for: page)
        if !next, starts.contains(current), scroll(pdf, down: false, edge: true) { return }
        let index = next ? starts.filter { $0 > current }.min() : starts.filter { $0 < current }.max()
        guard let index, let target = doc.page(at: index) else { return }
        pdf.go(to: target)
        pdf.layoutSubtreeIfNeeded()
        scroll(pdf, down: false, edge: true)
    }
    private var monitor: Any?
    init() {
        if let last = UserDefaults.standard.url(forKey: "lastBook"),
           FileManager.default.isReadableFile(atPath: last.path) {
            open(last)
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }
}
