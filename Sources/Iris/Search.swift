import PDFKit
import WebKit

extension Reader {
    func resetSearch() {
        searchTask?.cancel()
        searchTask = nil
        matches = []
        searchStatus = ""
    }

    func startSearch() {
        resetSearch()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let book, !term.isEmpty else { return }
        searchStatus = "Searching…"
        searchTask = Task { [self] in
            do {
                try await Task.sleep(for: .milliseconds(180))
                if book.pathExtension.lowercased() == "pdf" {
                    try await Self.findPDF(book, term: term) { batch in
                        guard !Task.isCancelled else { return }
                        self.matches.append(contentsOf: batch.map { hit in
                            Row(title: hit.text, icon: "doc", detail: hit.label) { [weak self] in
                                self?.showPDFMatch(hit)
                            }
                        })
                    }
                } else if let web {
                    try await findEPUB(web, term: term)
                }
                try Task.checkCancellation()
                searchStatus = matches.isEmpty ? "No matches" : ""
            } catch {
                if !Task.isCancelled { searchStatus = "Search failed" }
            }
        }
    }

    private struct PDFHit: Sendable {
        let page: Int
        let label: String
        let range: NSRange
        let text: String
    }

    // Keep text extraction off the UI thread and out of the rendering document.
    nonisolated private static func findPDF(_ url: URL, term: String,
        publish: @MainActor ([PDFHit]) -> Void) async throws {
        guard let doc = PDFDocument(url: url) else { throw CocoaError(.fileReadUnknown) }
        let pattern = term.split(whereSeparator: \.isWhitespace)
            .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s+"#)
        let regex = try NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        var batch: [PDFHit] = []
        for number in 0..<doc.pageCount {
            try Task.checkCancellation()
            autoreleasepool {
                guard let page = doc.page(at: number), let text = page.string else { return }
                let source = text as NSString
                for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                    let start = max(0, match.range.location - 36)
                    let end = min(source.length, NSMaxRange(match.range) + 48)
                    let snippet = source.substring(with: NSRange(location: start, length: end - start))
                        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    batch.append(PDFHit(page: number, label: "p. " + (page.label ?? String(number + 1)),
                                        range: match.range, text: snippet))
                }
            }
            if !batch.isEmpty && (number % 16 == 0 || number == doc.pageCount - 1) {
                await publish(batch)
                batch.removeAll()
            }
        }
    }

    private func showPDFMatch(_ hit: PDFHit) {
        let document = reflow ? flow?.document : pdf?.document
        guard let page = document?.page(at: hit.page),
              let selection = page.selection(for: hit.range) else { return }
        selection.color = .systemYellow
        if reflow {
            flow?.showMatch(selection, on: page)
        } else {
            pdf?.highlightedSelections = [selection]
            pdf?.go(to: selection)
        }
    }

    private func findEPUB(_ web: BookWebView, term: String) async throws {
        var section = 0
        while true {
            try Task.checkCancellation()
            let result = try await web.callAsyncJavaScript("return await searchSection(section, term)",
                arguments: ["section": section, "term": term], contentWorld: .page)
            try Task.checkCancellation()
            guard let items = result as? [[String: String]] else { break }
            let batch = items.compactMap { item -> Row? in
                guard let text = item["text"], let cfi = item["cfi"] else { return nil }
                return Row(title: text, icon: "book", detail: "§ \(section + 1)") { [weak web] in
                    web?.callAsyncJavaScript("await showMatch(cfi)", arguments: ["cfi": cfi],
                                             in: nil, in: .page, completionHandler: nil)
                }
            }
            if !batch.isEmpty { matches.append(contentsOf: batch) }
            section += 1
        }
    }
}
