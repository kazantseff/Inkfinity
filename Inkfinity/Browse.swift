import SwiftUI

struct CollectionView: View {
    @Environment(Library.self) private var library
    @State private var segment = "Saved"
    var body: some View {
        ScrollView {
            Picker("Shelf", selection: $segment) {
                ForEach(["Saved", "History", "Downloads"], id: \.self) { Text(library.text($0)) }
            }.pickerStyle(.segmented).padding(20)
            if segment == "Downloads" {
                if let transfer = library.transfer {
                    TransferStatus(transfer: transfer).padding(.horizontal, Ink.gutter)
                } else if library.data.downloaded.isEmpty {
                    ContentUnavailableView("No downloads", systemImage: "arrow.down.circle",
                                           description: Text("Open a title and tap Download All to read offline."))
                }
                LazyVStack {
                    ForEach(library.data.downloaded) { item in
                        HStack {
                            NavigationLink {
                                DownloadReader(item: item)
                            } label: {
                                HStack {
                                    Artwork(book: item.book).frame(width: 56, height: 78).clipShape(.rect(cornerRadius: 9))
                                    VStack(alignment: .leading) {
                                        Text(library.name(item.book)).bold().lineLimit(2)
                                        Text(item.chapter.label(library.data.language)).font(.footnote).foregroundStyle(.secondary)
                                    }.multilineTextAlignment(.leading)
                                    Spacer()
                                }
                            }.buttonStyle(.plain)
                            Button(role: .destructive) { library.remove(item) } label: {
                                Image(systemName: "trash").frame(width: 44, height: 44)
                            }.accessibilityLabel("Remove downloaded chapter")
                        }.padding(.horizontal, Ink.gutter)
                    }
                }
            } else {
                let books = segment == "Saved" ? library.data.saved : library.data.history
                if books.isEmpty {
                    ContentUnavailableView(LocalizedStringKey(segment == "Saved" ? "Your shelf is empty" : "No history yet"),
                                           systemImage: "books.vertical",
                                           description: Text(library.text(segment == "Saved" ? "Bookmark a title to save it here." : "Open a chapter to start reading.")))
                } else { BookGrid(books: books) }
            }
        }.background(Ink.base).navigationTitle("Library")
    }
}

struct DownloadReader: View {
    @Environment(Library.self) private var library
    let item: Download
    var body: some View {
        let chapters = item.readingOrder(in: library.data.downloaded)
        let index = chapters.firstIndex(where: { $0.id == item.id })
        Reader(book: item.book, chapters: index == nil ? [item.chapter] : chapters, index: index ?? 0, language: item.language)
            .toolbar(.hidden, for: .navigationBar, .tabBar)
    }
}

private struct TransferStatus: View {
    @Environment(Library.self) private var library
    let transfer: DownloadProgress
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(library.name(transfer.book)).lineLimit(1)
                    Spacer()
                    Text("\(transfer.current) / \(transfer.total)").monospacedDigit().fixedSize()
                }.font(.subheadline.bold())
                ProgressView(value: (Double(transfer.current - 1) + transfer.fraction) / Double(transfer.total))
            }
            Button("Cancel") { library.cancelDownload() }.buttonStyle(.glass)
        }
    }
}

private struct DownloadAllButton: View {
    @Environment(Library.self) private var library
    let book: Series
    let chapters: [Chapter]
    @State private var confirming = false

    var body: some View {
        if let transfer = library.transfer, transfer.book.id == book.id {
            TransferStatus(transfer: transfer)
        } else if let first = chapters.first {
            let pending = Download.pending(chapters, saved: library.data.downloaded)
            let source = SourcePage(first.id)?.source
            if pending.isEmpty {
                Label("All chapters downloaded", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.bold()).foregroundStyle(Ink.ice)
            } else {
                Button { confirming = true } label: {
                    HStack {
                        Label("Download All", systemImage: "arrow.down.circle.fill")
                        Spacer()
                        Text(String(pending.count)).monospacedDigit()
                    }.font(.headline).padding(.horizontal, 8).frame(minHeight: 34)
                }
                .buttonStyle(.glass).disabled(library.transfer != nil)
                .alert("Download All", isPresented: $confirming) {
                    Button("Download") {
                        library.download(book, chapters: pending, language: source?.language ?? library.data.language)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    let provider = source?.name ?? "MangaDex"
                    let info = library.text("Keep Inkfinity open. Large titles can use a lot of data and storage.")
                    let notice = source?.adapter == "poisk" ? "\n\n" + library.text("Continue only if MangaPoisk has authorized you to download automatically.") : ""
                    Text("\(provider) Â· \(library.text("Chapters")): \(pending.count)\n\n\(info)\(notice)")
                }
            }
        }
    }
}

struct SearchView: View {
    @Environment(Library.self) private var library
    @State private var term = ""
    @State private var filter = "All"
    @State private var online = [Series]()
    @State private var fetching = false
    @State private var error: String?
    var results: [Series] {
        let local = library.shelf.filter { $0.matches(term) }
        var seen = Set<String>()
        return (online + local).filter { (filter == "All" || $0.kind == filter) && seen.insert($0.id).inserted }
    }
    var body: some View {
        ScrollView {
            Picker("Type", selection: $filter) {
                ForEach(["All","Manga","Manhwa"], id: \.self) { Text(library.text($0)) }
            }.pickerStyle(.segmented).padding(20)
            if fetching { ProgressView() }
            if let error { Text(library.text(error)).font(.subheadline).padding() }
            if results.isEmpty && !fetching {
                ContentUnavailableView.search(text: term)
            } else { BookGrid(books: results) }
            SourceCredit().padding()
            DisclosureGroup("Read from a link") {
                Text("Paste a public MangaBuff, MangaPoisk or MangaRead title or chapter URL in Search.")
                    .foregroundStyle(.secondary).font(.subheadline)
            }.padding(.horizontal, Ink.gutter)
        }
        .background(Ink.base).navigationTitle("Search")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { LanguageButton() } }
        .searchable(text: $term, prompt: "Find a title or paste a link")
        .task(id: term + "|" + library.data.language) {
            fetching = false
            online = []
            error = nil
            let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty || library.data.language == "en" else { return }
            fetching = true
            do {
                try await Task.sleep(for: .milliseconds(350))
                let list: [Series]
                if let source = SourcePage(query) {
                    list = [try await source.series()]
                } else if query.contains("://") {
                    throw URLError(.unsupportedURL)
                } else { list = try await Catalog.search(query, language: library.data.language) }
                try Task.checkCancellation()
                library.refreshAliases(from: list)
                online = list
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
            }
            fetching = false
        }
    }
}

struct SourceLink: Decodable, Identifiable, Hashable {
    let name: String
    let url: URL
    var adapter: String? = nil
    var language: String? = nil
    var id: URL { url }
    static func load() -> [SourceLink] {
        guard let file = Bundle.main.url(forResource: "sources", withExtension: "json") else { return [] }
        return (try? JSONDecoder().decode([SourceLink].self, from: Data(contentsOf: file))) ?? []
    }
}

struct TitleView: View {
    @Environment(Library.self) private var library
    let book: Series
    var autoOpen = false
    @State private var chapters = [Chapter]()
    @State private var listedChapters = [Chapter]()
    @State private var opening: Int?
    @State private var reversed = false
    @State private var expanded = false
    @State private var loading = true
    @State private var error: String?
    @State private var attempted = false
    @State private var revision = 0

    var startIndex: Int {
        if let link = book.link, let exact = chapters.firstIndex(where: { $0.id == link }) { return exact }
        return chapters.firstIndex { $0.id == library.data.marks[book.id]?.chapter.id } ?? 0
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Feature(book: book, detail: true, busy: chapters.isEmpty, onRead: { opening = startIndex })
                    .frame(minHeight: 425)
                VStack(alignment: .leading, spacing: 14) {
                    DownloadAllButton(book: book, chapters: listedChapters)
                    let details = library.localized(book)
                    let other = library.name(book) == book.title ? details.alias : book.title
                    let synopsis = library.text(details.displaySynopsis(library.data.language))
                    if !other.isEmpty && other != library.name(book) { Text(other).font(.subheadline).foregroundStyle(.secondary) }
                    if !synopsis.isEmpty {
                        Text(synopsis).lineLimit(expanded ? nil : 3).lineSpacing(4)
                        if synopsis.count > 110 {
                            Button(library.text(expanded ? "Show less" : "Show more")) { expanded.toggle() }
                        }
                    }
                    if book.link == nil { SourceCredit() }
                    HStack {
                        Text("Chapters").font(.title2.bold())
                        Spacer()
                        Button(library.text(reversed ? "Newest first" : "Oldest first")) { reversed.toggle() }.font(.subheadline)
                    }
                    if loading { ProgressView("Checking available chaptersâ€¦").frame(maxWidth: .infinity) }
                    if let error {
                        Text(library.text(error)).foregroundStyle(.secondary)
                        Button("Retry") { revision += 1 }
                    } else if !loading && chapters.isEmpty {
                        Text("No readable chapters in this language. Try another translation.").foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, Ink.gutter)
                ForEach(reversed ? Array(chapters.indices.reversed()) : Array(chapters.indices), id: \.self) { i in
                    chapterRow(i).padding(.horizontal, Ink.gutter)
                }
            }.padding(.bottom, 24)
        }
        .background(Ink.base).ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if book.link == nil { ToolbarItem(placement: .topBarTrailing) { LanguageButton() } } }
        .task(id: library.data.language + String(revision)) {
            loading = true
            error = nil
            chapters = []
            listedChapters = []
            let language = library.data.language
            do {
                let rows = try await Catalog.chapters(book, language: language)
                try Task.checkCancellation()
                listedChapters = rows
                chapters = rows
                if let mark = library.data.marks[book.id], let page = SourcePage(mark.chapter.id),
                   (book.link != nil || page.source.language == language),
                   !rows.contains(where: { $0.id == mark.chapter.id }) {
                    if let first = rows.first, SourcePage(first.id)?.seriesURL == page.seriesURL {
                        chapters = (rows + [mark.chapter]).sorted(by: SourcePage.earlier)
                    } else if book.link != nil || autoOpen || rows.isEmpty {
                        chapters.append(mark.chapter)
                    }
                }
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
                let edition = book.link.flatMap { SourcePage($0)?.source.language } ?? language
                chapters = library.data.downloaded.filter { $0.book.id == book.id && $0.language == edition }.map(\.chapter).sorted(by: SourcePage.earlier)
            }
            loading = false
            if !attempted && autoOpen && !chapters.isEmpty { opening = startIndex }
            attempted = true
        }
        .fullScreenCover(isPresented: Binding(get: { opening != nil }, set: { if !$0 { opening = nil } })) {
            if let opening, chapters.indices.contains(opening) {
                Reader(book: book, chapters: chapters, index: opening, language: library.data.language)
            }
        }
        .alert("Download", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
            Button("OK") { library.problem = nil }
        } message: { Text(library.text(library.problem ?? "")) }
    }

    private func chapterRow(_ i: Int) -> some View {
        let c = chapters[i]
        let active = library.data.marks[book.id]?.chapter.id == c.id
        return HStack(spacing: 8) {
            Button { opening = i } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(c.label(library.data.language)).bold().foregroundStyle(active ? Ink.ice : .white)
                        Text([c.title,library.text(c.credit)].filter { !$0.isEmpty }.joined(separator: " Â· "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if c.count > 0 { Text("\(c.count) " + library.text("pp.")).font(.caption).foregroundStyle(.secondary) }
                }.frame(minHeight: 52).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let transfer = library.transfer, transfer.chapterID == c.id {
                ProgressView(value: transfer.fraction).progressViewStyle(.circular).frame(width: 44)
            } else if library.data.downloaded.contains(where: { $0.id == c.id }) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.ice).frame(width: 44)
            } else if book.link == nil && UUID(uuidString: c.id) != nil {
                Button {
                    library.download(book, chapters: [c], language: library.data.language)
                } label: { Image(systemName: "arrow.down.circle").frame(width: 44, height: 44) }
                .disabled(library.transfer != nil).accessibilityLabel("Download chapter")
            }
        }.overlay(alignment: .bottom) { Divider().offset(y: 8) }
    }
}
