import SwiftUI

enum DiscoveryKind: String, CaseIterable {
    case all = "All", manga = "Manga", manhwa = "Manhwa"
    var languages: [String] {
        switch self {
        case .all: ["ja", "ko"]
        case .manga: ["ja"]
        case .manhwa: ["ko"]
        }
    }
}

enum DiscoverySort: String, CaseIterable {
    case popular = "Popular", rating = "Top rated", updated = "Recently updated"
    case newest = "Newest releases", title = "Title A–Z"

    var field: String {
        switch self {
        case .popular: "followedCount"
        case .rating: "rating"
        case .updated: "latestUploadedChapter"
        case .newest: "year"
        case .title: "title"
        }
    }
}

enum DiscoveryStatus: String, CaseIterable {
    case any = "Any status", ongoing = "Ongoing", completed = "Completed", hiatus = "Hiatus", cancelled = "Cancelled"
}

struct DiscoveryGenre: Identifiable, Hashable {
    let id: String
    let name: String
}

struct DiscoveryQuery: Hashable {
    let language: String
    var kind: DiscoveryKind = .all
    var genres: Set<String> = []
    var sort: DiscoverySort = .popular
    var status: DiscoveryStatus = .any
    var title = ""

    static let maxOffset = 10_000
    func parameters(offset: Int) -> [(String,String)] {
        var items = [("availableTranslatedLanguage[]",language),
                     ("order[\(sort.field)]",sort == .title ? "asc" : "desc"),
                     ("limit",String(min(30, Self.maxOffset - offset))), ("offset",String(offset))]
        items += kind.languages.map { ("originalLanguage[]",$0) }
        if !title.isEmpty { items.append(("title",title)) }
        if status != .any { items.append(("status[]",status.rawValue.lowercased())) }
        if !genres.isEmpty {
            items.append(("includedTagsMode","AND"))
            items += genres.sorted().map { ("includedTags[]",$0) }
        }
        return items
    }
}

struct DiscoveryPage {
    let books: [Series]
    let total: Int
}

struct DiscoveryResults {
    private(set) var books: [Series] = []
    private(set) var offset = 0
    private(set) var total: Int?
    private var seen = Set<String>()
    private(set) var more = true

    mutating func append(_ page: DiscoveryPage) {
        total = page.total
        offset += page.books.count
        for book in page.books where seen.insert(book.id).inserted { books.append(book) }
        more = !page.books.isEmpty && offset < min(page.total, DiscoveryQuery.maxOffset)
    }
}

struct DiscoverView: View {
    @Environment(Library.self) private var library
    @State private var kind: DiscoveryKind
    @State private var sort: DiscoverySort = .popular
    @State private var status: DiscoveryStatus = .any
    @State private var selected = Set<String>()
    @State private var tags = [DiscoveryGenre]()
    @State private var genreError = false
    @State private var retry = 0
    @State private var showGenres = false
    @State private var title = ""

    let loadGenres: () async throws -> [DiscoveryGenre]
    let loadPage: (DiscoveryQuery, Int) async throws -> DiscoveryPage

    init(kind: DiscoveryKind = .all, loadGenres: @escaping () async throws -> [DiscoveryGenre] = Catalog.genres,
         loadPage: @escaping (DiscoveryQuery, Int) async throws -> DiscoveryPage = Catalog.discover) {
        _kind = State(initialValue: kind)
        self.loadGenres = loadGenres
        self.loadPage = loadPage
    }

    private var query: DiscoveryQuery {
        DiscoveryQuery(language: library.data.language, kind: kind, genres: selected, sort: sort,
                       status: status, title: title.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var sortedTags: [DiscoveryGenre] {
        tags.sorted { library.text($0.name).localizedStandardCompare(library.text($1.name)) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            DiscoveryControls(kind: $kind, sort: $sort, status: $status)
            if genreError {
                Button("Retry loading genres") { retry += 1 }.frame(minHeight: 44)
            } else if tags.isEmpty {
                ProgressView().frame(height: 52)
            } else {
                HStack(spacing: 8) {
                    Button { showGenres = true } label: {
                        Label(library.text("Genres") + (selected.isEmpty ? "" : " \(selected.count)"),
                              systemImage: "slider.horizontal.3")
                            .font(.subheadline.bold()).frame(minHeight: 44)
                    }.fixedSize()
                    Divider().frame(height: 24)
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            if !selected.isEmpty {
                                Button("Clear") { selected.removeAll() }.font(.subheadline).frame(minHeight: 44)
                            }
                            ForEach(sortedTags) { genre in
                                let active = selected.contains(genre.id)
                                Button {
                                    if active { selected.remove(genre.id) } else { selected.insert(genre.id) }
                                } label: {
                                    HStack(spacing: 4) {
                                        if active { Image(systemName: "checkmark") }
                                        Text(library.text(genre.name))
                                    }
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(active ? Ink.base : Ink.paper)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(active ? Ink.ice : Ink.paper.opacity(0.09), in: Capsule())
                                    .frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityAddTraits(active ? .isSelected : [])
                            }
                        }
                    }.scrollIndicators(.hidden)
                }.padding(.leading, Ink.gutter).padding(.vertical, 4)
            }
            DiscoveryGrid(query: query, clear: reset, loadPage: loadPage).id(query)
        }
        .background(Ink.base).navigationTitle("Discover").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $title, placement: .navigationBarDrawer(displayMode: .always), prompt: "Filter by title")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { LanguageButton() } }
        .task(id: retry) {
            guard tags.isEmpty else { return }
            genreError = false
            do {
                let genres = try await loadGenres()
                try Task.checkCancellation()
                tags = genres
                genreError = genres.isEmpty
            } catch { if !Task.isCancelled { genreError = true } }
        }
        .sheet(isPresented: $showGenres) {
            GenreSelection(genres: sortedTags, initial: selected) { selected = $0 }
        }
    }

    private func reset() {
        kind = .all
        status = .any
        sort = .popular
        selected.removeAll()
        title = ""
    }
}

struct DiscoveryControls: View {
    @Environment(Library.self) private var library
    @Binding var kind: DiscoveryKind
    @Binding var sort: DiscoverySort
    @Binding var status: DiscoveryStatus

    var body: some View {
        VStack(spacing: 0) {
            Picker("Type", selection: $kind) {
                ForEach(DiscoveryKind.allCases, id: \.self) { type in
                    Text(library.text(type.rawValue)).tag(type)
                }
            }.pickerStyle(.segmented)
            HStack(spacing: 8) {
                Menu {
                    Picker("Sort by", selection: $sort) {
                        ForEach(DiscoverySort.allCases, id: \.self) { order in
                            Text(library.text(order.rawValue)).tag(order)
                        }
                    }
                } label: {
                    Label(library.text(sort.rawValue), systemImage: "arrow.up.arrow.down")
                        .frame(minHeight: 44)
                }
                Spacer(minLength: 0)
                Menu {
                    Picker("Publication status", selection: $status) {
                        ForEach(DiscoveryStatus.allCases, id: \.self) { option in
                            Text(library.text(option.rawValue)).tag(option)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(library.text(status.rawValue))
                        Image(systemName: "chevron.down").font(.caption2.bold())
                    }.frame(minHeight: 44)
                }
            }.font(.subheadline.weight(.medium)).lineLimit(2)
        }.padding(.horizontal, Ink.gutter).padding(.top, 8)
    }
}

private struct GenreSelection: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let genres: [DiscoveryGenre]
    @State private var draft: Set<String>
    let apply: (Set<String>) -> Void

    init(genres: [DiscoveryGenre], initial: Set<String>, apply: @escaping (Set<String>) -> Void) {
        self.genres = genres
        _draft = State(initialValue: initial)
        self.apply = apply
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(genres) { genre in
                        let checked = draft.contains(genre.id)
                        Button {
                            if checked { draft.remove(genre.id) } else { draft.insert(genre.id) }
                        } label: {
                            HStack {
                                Text(library.text(genre.name)).foregroundStyle(.primary)
                                Spacer()
                                if checked { Image(systemName: "checkmark").foregroundStyle(Ink.ice) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(checked ? .isSelected : [])
                    }
                } header: { Text("Match all selected genres") }
            }
            .navigationTitle("Genres").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply(draft); dismiss() } }
                ToolbarItem(placement: .bottomBar) { Button("Clear") { draft.removeAll() }.disabled(draft.isEmpty) }
            }
        }
    }
}

private struct DiscoveryGrid: View {
    @Environment(Library.self) private var library
    let query: DiscoveryQuery
    let clear: () -> Void
    let loadPage: (DiscoveryQuery, Int) async throws -> DiscoveryPage
    @State private var results = DiscoveryResults()
    @State private var requested = 0
    @State private var finished = -1
    @State private var issue: String?
    private var loading: Bool { requested != finished }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let total = results.total, !results.books.isEmpty {
                    HStack {
                        Text(library.text("Catalog matches") + " · " + total.formatted())
                            .font(.footnote.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                        Spacer()
                        Button("Reset filters", action: clear).font(.footnote).frame(minHeight: 44)
                    }.padding(.horizontal, Ink.gutter)
                    BookGrid(books: results.books) {
                        if !loading && issue == nil && results.more { requested += 1 }
                    }
                }
                if loading {
                    ProgressView().frame(minHeight: 64)
                } else if let issue {
                    Text(library.text(issue)).foregroundStyle(.secondary)
                    Button("Retry") { requested += 1 }.buttonStyle(.glass)
                } else if results.books.isEmpty {
                    ContentUnavailableView("No titles found", systemImage: "books.vertical")
                    Button("Reset filters", action: clear).buttonStyle(.glass)
                } else if results.more {
                    Button("Load more") { requested += 1 }.buttonStyle(.glass)
                } else if (results.total ?? 0) > DiscoveryQuery.maxOffset {
                    Text("Narrow your filters to see more titles.").font(.footnote).foregroundStyle(.secondary)
                }
                SourceCredit().padding(.vertical, 16)
            }.frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: requested) {
            guard loading else { return }
            let ticket = requested
            issue = nil
            do {
                if results.offset == 0 { try await Task.sleep(for: .milliseconds(300)) }
                let page = try await loadPage(query, results.offset)
                try Task.checkCancellation()
                library.refreshAliases(from: page.books)
                results.append(page)
            } catch {
                if Task.isCancelled { return }
                issue = error.localizedDescription
            }
            finished = ticket
        }
    }
}
