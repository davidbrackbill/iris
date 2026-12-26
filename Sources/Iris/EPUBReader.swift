import SwiftUI
import WebKit
import UniformTypeIdentifiers

final class BookWebView: WKWebView {
    func zoom(by factor: CGFloat) {
        pageZoom = min(4, max(0.5, pageZoom * factor))
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification)
    }
}

struct Ebook: NSViewRepresentable {
    let reader: Reader
    let url: URL

    func makeCoordinator() -> BookScheme { BookScheme(reader, url) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "contents")
        config.userContentController.add(context.coordinator, name: "position")
        config.userContentController.add(context.coordinator, name: "selection")
        config.setURLSchemeHandler(context.coordinator, forURLScheme: "reader")
        let view = BookWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.appearance = NSAppearance(named: .aqua) // light paper, so the background color shows in Dark Mode
        reader.web = view
        view.load(URLRequest(url: BookScheme.page))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

@MainActor
final class BookScheme: NSObject, WKURLSchemeHandler, WKNavigationDelegate, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === reader.web, reader.book == book else { return }
        if message.name == "contents", let items = message.body as? [[String: Any]] {
            reader.chapters = items.map {
                Reader.Chapter(title: $0["title"] as? String ?? "", depth: $0["depth"] as? Int ?? 0, destination: nil)
            }
            return
        }
        guard let cfi = message.body as? String else { return }
        if message.name == "selection" {
            if message.webView?.window?.isKeyWindow == true { copySelection(cfi) }
            return
        }
        UserDefaults.standard.set(cfi, forKey: "cfi:" + book.path)
    }

    static let page = URL(string: "reader://app/reader.html")!
    let reader: Reader
    let book: URL
    init(_ reader: Reader, _ book: URL) {
        self.reader = reader
        self.book = book
    }

    func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "app",
              let root = Bundle.main.resourceURL?.appendingPathComponent("web") else {
            return task.didFailWithError(URLError(.badURL))
        }
        let file: URL
        if url.path == "/book" {
            file = book
        } else {
            file = root.appendingPathComponent(url.path).resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(root.resolvingSymlinksInPath().path + "/") else {
                return task.didFailWithError(URLError(.noPermissionsToReadFile))
            }
        }
        do {
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            let types = ["html":"text/html", "js":"text/javascript", "css":"text/css",
                         "epub":"application/epub+zip", "json":"application/json"]
            var headers = ["Content-Type": types[file.pathExtension.lowercased()] ?? "application/octet-stream",
                           "Cache-Control": "no-store"]
            // WebKit can serialize a custom scheme's origin as "null" for module imports.
            if let origin = task.request.value(forHTTPHeaderField: "Origin"),
               origin == "null" || origin == "reader://app" {
                headers["Access-Control-Allow-Origin"] = origin
            }
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                           headerFields: headers)!)
            task.didReceive(data)
            task.didFinish()
        } catch { task.didFailWithError(error) }
    }
    func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) {}

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        guard view.url == Self.page else { return }
        let start = """
        if (typeof globalThis.openBook !== 'function') return 'Could not load reader.js.'
        return await globalThis.openBook(cfi)
        """
        view.callAsyncJavaScript(start, arguments: ["cfi": UserDefaults.standard.string(forKey: "cfi:" + book.path) ?? ""],
                                 in: nil, in: .page) { [weak self] result in
            guard let self, self.reader.book == self.book else { return }
            switch result {
            case .success(let value):
                if let message = value as? String { self.reader.error = message }
            case .failure(let error):
                let details = (error as NSError).userInfo
                self.reader.error = details["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
            }
        }
    }
}
