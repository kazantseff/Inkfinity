import SwiftUI

@main
struct InkfinityApp: App {
    @State private var library = Library()
    var body: some Scene {
        WindowGroup {
            Root().environment(library)
                .environment(\.locale, Locale(identifier: library.data.language)).preferredColorScheme(.dark)
        }
    }
}

enum Ink {
    static let base = Color(red: 0.035, green: 0.039, blue: 0.059)
    static let paper = Color(red: 0.985, green: 0.985, blue: 1)
    static let ice = Color(red: 0.65, green: 0.91, blue: 1)
    static let gutter: CGFloat = 20
}

struct Root: View {
    @Environment(Library.self) private var library
    var body: some View {
        TabView {
            Tab("Home", systemImage: "house") { NavigationStack { Home() } }
            Tab("Discover", systemImage: "safari") { NavigationStack { DiscoverView() } }
            Tab("Picks", systemImage: "sparkles") { NavigationStack { PicksView() } }
            Tab("Library", systemImage: "books.vertical") { NavigationStack { CollectionView() } }
            Tab("Search", systemImage: "magnifyingglass", role: .search) { NavigationStack { SearchView() } }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(Ink.ice)
        .alert("Inkfinity", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
            Button("OK") { library.problem = nil }
        } message: { Text(library.text(library.problem ?? "")) }
    }
}

struct Artwork: View {
    let book: Series
    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Color.indigo.opacity(0.35),Ink.base], startPoint: .top, endPoint: .bottom)
                AsyncImage(url: URL(string: book.cover)) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    case .failure: Image(systemName: "book.closed").foregroundStyle(.secondary)
                    default: ProgressView()
                    }
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }.accessibilityHidden(true)
    }
}

struct SaveButton: View {
    @Environment(Library.self) private var library
    let book: Series
    var saved: Bool { library.data.saved.contains { $0.id == book.id } }
    var body: some View {
        Button { library.data.toggle(book) } label: {
            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                .foregroundStyle(saved ? Ink.ice : .white).frame(width: 48, height: 48)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(Text(library.text(saved ? "Remove from library" : "Save to library")))
        .sensoryFeedback(.selection, trigger: saved)
    }
}

struct LanguageButton: View {
    @Environment(Library.self) private var library
    var body: some View {
        Menu {
            ForEach(["ru", "en"], id: \.self) { code in
                Button { library.data.language = code } label: {
                    Label(code == "ru" ? "Русский" : "English", systemImage: library.data.language == code ? "checkmark" : "globe")
                }
            }
        } label: {
            Label(library.data.language.uppercased(), systemImage: "globe")
                .font(.subheadline.bold()).foregroundStyle(.white).padding(.horizontal, 16).frame(height: 44)
                .glassEffect()
        }.accessibilityLabel("Chapter language")
    }
}

struct Feature: View {
    @Environment(Library.self) private var library
    let book: Series
    var detail = false
    var busy = false
    var onRead: () -> Void
    var onTitle: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 125)
            HStack(spacing: 8) {
                Capsule().fill(Ink.ice).frame(width: 20, height: 2)
                Text((book.credit ?? (detail ? library.text(book.kind) + " · MangaDex" : library.text("Spotlight") + " · " + library.text(book.kind))).uppercased())
                    .font(.caption.bold()).tracking(1.45)
            }
            Button { onTitle?() } label: {
                let parts = library.name(book).components(separatedBy: ": ")
                let heading = parts.count == 2 ? Text(parts[0] + ":\n") + Text(parts[1]).italic() : Text(library.name(book))
                heading.font(.system(size: detail ? 42 : 50, weight: .medium, design: .serif))
                    .tracking(-1.6).lineLimit(detail ? nil : 3).minimumScaleFactor(0.64)
                    .multilineTextAlignment(.leading).shadow(radius: 9)
            }.buttonStyle(.plain).allowsHitTesting(!detail)
            Text(book.genres.map(library.text).joined(separator: "   ·   ")).font(.subheadline.weight(.medium))
            HStack(spacing: 12) {
                Button(action: onRead) {
                    Label(library.text(library.data.marks[book.id] == nil ? "Read now" : "Resume"), systemImage: "book")
                        .font(.headline).foregroundStyle(.black).padding(.horizontal, 24)
                        .frame(height: 48).background(Ink.paper, in: Capsule())
                }.disabled(busy).opacity(busy ? 0.55 : 1)
                SaveButton(book: book)
            }.padding(.top, 10)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Ink.gutter).padding(.bottom, 10)
        .background {
            ZStack {
                Artwork(book: book)
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.58), location: 0), .init(color: .clear, location: 0.25),
                    .init(color: .black.opacity(0.15), location: 0.39), .init(color: .black.opacity(0.68), location: 0.65),
                    .init(color: Ink.base, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }.contentShape(Rectangle()).onTapGesture { onTitle?() }
        }
    }
}

struct Home: View {
    @Environment(Library.self) private var library
    @State private var spotlight = 0
    @State private var destination: Series?
    @State private var start = false
    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 26) {
                    TabView(selection: $spotlight) {
                        ForEach(Array(library.featured.enumerated()), id: \.element.id) { index, book in
                            Feature(book: book, onRead: {
                                start = true
                                destination = book
                            }, onTitle: {
                                start = false
                                destination = book
                            }).tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: max(410, min(geo.size.width * 1.36, geo.size.height * 0.74)))
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 5) {
                            ForEach(library.featured.indices, id: \.self) { i in
                                Capsule().fill(.white.opacity(i == spotlight ? 1 : 0.4)).frame(width: i == spotlight ? 18 : 6, height: 6)
                            }
                        }.padding(.trailing, 22).padding(.bottom, 31)
                    }
                    .overlay(alignment: .top) {
                        HStack(spacing: 7) {
                            Image(systemName: "infinity").font(.title.bold())
                            Text("Inkfinity").font(.title2.bold()).tracking(-0.9)
                            Spacer()
                            LanguageButton()
                        }.padding(.horizontal, Ink.gutter).padding(.top, geo.safeAreaInsets.top + 6)
                    }
                    Shelf(name: "Continue reading", books: library.data.history)
                    ForEach([DiscoveryKind.manhwa, .manga], id: \.self) { kind in
                        Shelf(name: kind.rawValue, books: library.shelf.filter { $0.kind == kind.rawValue }, discover: kind)
                    }
                    SourceCredit()
                }.padding(.bottom, 32)
            }
            .ignoresSafeArea(edges: .top).background(Ink.base).toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $destination) { book in TitleView(book: book, autoOpen: start) }
        }
    }
}

struct SourceCredit: View {
    var body: some View {
        if let source = URL(string: "https://mangadex.org") {
            Link("Catalog and translations via MangaDex", destination: source).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct Shelf: View {
    @Environment(Library.self) private var library
    let name: String
    let books: [Series]
    var discover: DiscoveryKind?
    var body: some View {
        if !books.isEmpty {
            VStack(spacing: 14) {
                NavigationLink {
                    if let discover { DiscoverView(kind: discover) }
                    else { ScrollView { BookGrid(books: books) }.navigationTitle(library.text(name)) }
                } label: {
                    HStack {
                        Text(library.text(name)).font(.title2.bold()).tracking(-0.6)
                        Spacer()
                        Text("See all").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.horizontal, Ink.gutter)
                }.buttonStyle(.plain)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(books.prefix(15)) { book in Tile(book: book).frame(width: 132) }
                    }.scrollTargetLayout()
                }.contentMargins(.horizontal, Ink.gutter).scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

struct Tile: View {
    @Environment(Library.self) private var library
    let book: Series
    var body: some View {
        NavigationLink { TitleView(book: book) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Artwork(book: book).aspectRatio(0.705, contentMode: .fit)
                    .overlay(alignment: .bottom) {
                        if let mark = library.data.marks[book.id] {
                            ProgressView(value: mark.fraction).tint(Ink.ice)
                        }
                    }.clipShape(.rect(cornerRadius: 15)).padding(.bottom, 4)
                Text(library.name(book)).font(.subheadline.bold()).lineLimit(2).multilineTextAlignment(.leading)
                if let mark = library.data.marks[book.id] {
                    Text(library.text("Ch.") + " \(mark.chapter.number) · " + library.text("p.") + " \(mark.page + 1)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(book.latest.map { library.text("Ch.") + " " + library.text($0) } ?? library.text(book.kind)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.buttonStyle(.plain)
    }
}
struct BookGrid: View {
    let books: [Series]
    var nearingEnd: (() -> Void)? = nil
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 12, alignment: .top)], spacing: 20) {
            ForEach(books) { book in
                Tile(book: book).onAppear {
                    if let nearingEnd, books.suffix(6).contains(where: { $0.id == book.id }) { nearingEnd() }
                }
            }
        }.padding(.horizontal, Ink.gutter)
    }
}
