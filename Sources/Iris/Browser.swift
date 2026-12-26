import SwiftUI

struct Browser: View {
    @ObservedObject var reader: Reader
    @FocusState private var focused: Bool
    private var emptyMessage: String {
        switch reader.panel {
        case .search: return reader.searchStatus.isEmpty ? "Type to search this book" : reader.searchStatus
        case .palette: return "No matching commands"
        case .themes: return "No matching themes"
        case .contents: return "No table of contents"
        case .recent: return "No recent books"
        default: return "No books or folders"
        }
    }

    var body: some View {
        let search = reader.panel == .search
        let themes = reader.panel == .themes
        let palette = reader.panel == .palette || themes
        let items = reader.rows
        VStack(spacing: 0) {
            HStack {
                if palette || search {
                    Image(systemName: "magnifyingglass")
                    TextField(search ? "Find in book…" : themes ? "Search themes…" : "Search commands…", text: $reader.query)
                        .textFieldStyle(.plain).focused($focused).font(.title3)
                        .onAppear { focused = true }
                } else if reader.panel != .files {
                    Text(reader.panel == .contents ? "Table of Contents" : "Recent Books").font(.headline)
                    Spacer()
                } else {
                    Button { reader.browse(reader.folder.deletingLastPathComponent(), selecting: reader.folder) }
                        label: { Image(systemName: "chevron.left") }.buttonStyle(.plain)
                    Text(reader.folder.path).font(.headline).lineLimit(1).truncationMode(.head)
                    Spacer()
                }
                Button { reader.panel = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }.padding()
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if items.isEmpty {
                            Text(emptyMessage).foregroundStyle(.secondary).padding()
                        }
                        ForEach(items.indices, id: \.self) { i in
                            let item = items[i]
                            Button { reader.choose(i) } label: {
                                HStack {
                                    Image(systemName: item.icon).frame(width: 22)
                                    Text(item.title).lineLimit(reader.panel == .contents ? 3 : search ? 2 : 1)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                    Text(item.detail).fixedSize().opacity(0.8)
                                }.padding(.leading, CGFloat(min(item.depth, 6)) * 12)
                                .padding(9).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .foregroundColor(i == reader.index ? .white : .primary)
                            .background(i == reader.index ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .id(i)
                        }
                    }.padding(8)
                }
                .onAppear { proxy.scrollTo(reader.index) }
                .onChange(of: reader.index) { proxy.scrollTo($0) }
                .onChange(of: reader.query) { _ in proxy.scrollTo(0) }
            }
            Divider()
            HStack {
                if search {
                    Text("↑ ↓  Select    ↩  Open").font(.caption)
                    Spacer()
                    if !items.isEmpty {
                        Text("\(reader.index + 1) of \(items.count)  " + reader.searchStatus).font(.caption)
                    }
                } else if reader.panel == .contents {
                    Text("h l  Parents    j k  Move    ↩  Open").font(.caption)
                } else {
                    Text(palette ? "↑ ↓  Select    ↩  " + (themes ? "Apply" : "Run") : "h  Parent    j k  Move    l  Open").font(.caption)
                }
                if !search { Spacer() }
                if reader.panel == .files { Button("Browse…") { reader.panel = nil; reader.importing = true } }
            }.padding(12)
        }
        .background(.regularMaterial)
    }
}
