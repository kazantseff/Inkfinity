import SwiftUI

struct Reader: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Series
    @State var chapters: [Chapter]
    @State var index: Int
    let language: String
    @State private var page = 0
    @State private var scrollID: Int?
    @State private var urls: [URL] = []
    @State private var visible = true
    @State private var message: String?
    @State private var attempt = 0
    @State private var loaded: Set<Int> = []
    @State private var loadedChapterID: String?
    @State private var pageCache = ReaderPageCache()
    init(book: Series, chapters: [Chapter], index: Int, language: String) {
        self.book = book
        self.language = language
        _chapters = State(initialValue: chapters)
        _index = State(initialValue: index)
    }

    private var chapter: Chapter { chapters[index] }
    private var next: Int? { Chapter.neighbor(in: chapters, index: index, step: 1) }
    private var prior: Int? { Chapter.neighbor(in: chapters, index: index, step: -1) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let message {
                ContentUnavailableView {
                    Label("Couldn’t open chapter", systemImage: "book.closed")
                } description: { Text(message) } actions: {
                    Button("Retry") { attempt += 1 }.buttonStyle(.glass)
                }
            } else if urls.isEmpty {
                ProgressView()
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(urls.indices, id: \.self) { i in pageView(i).id(i) }
                        VStack(spacing: 16) {
                            Text(chapter.credit).font(.footnote).foregroundStyle(.secondary)
                            Text("End of chapter").font(.title2.bold())
                            if let next { Button("Next chapter") { index = next }.buttonStyle(.glassProminent) }
                            else { Button("Back to title") { dismiss() }.buttonStyle(.glass) }
                        }.padding(.top, 44).padding(.bottom, 164)
                    }.scrollTargetLayout()
                }
                .scrollPosition(id: $scrollID, anchor: .top)
                .scrollIndicators(.hidden)
                .ignoresSafeArea()
                .onChange(of: scrollID) { _, id in
                    if let id, urls.indices.contains(id) { page = id }
                }
                .id(loadedChapterID)
            }
            if visible || urls.isEmpty {
                chrome.transition(.opacity)
            }
        }
        .statusBarHidden(!visible)
        .persistentSystemOverlays(visible ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .task(id: chapter.id + String(attempt)) { await load() }
        .onChange(of: page) { _, _ in remember() }
        .sensoryFeedback(.selection, trigger: index)
    }

    private func pageView(_ i: Int) -> some View {
        ReaderImage(url: urls[i], number: i + 1, cache: pageCache) {
            if loaded.insert(i).inserted && i == page { remember() }
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { visible.toggle() } }
    }

    private var chrome: some View {
        VStack {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Close reader")
                Spacer()
                VStack(spacing: 2) {
                    Text(book.title).font(.subheadline.bold()).lineLimit(1)
                    Text(chapter.label).font(.caption).lineLimit(1)
                }.padding(.horizontal, 16).padding(.vertical, 8).glassEffect()
                Spacer()
                Color.clear.frame(width: 44, height: 44).allowsHitTesting(false)
            }
            Spacer()
            if !urls.isEmpty {
                VStack(spacing: 2) {
                    Text(chapter.credit).font(.caption).lineLimit(1)
                    HStack {
                        Button { if let prior { index = prior } } label: {
                            Image(systemName: "chevron.left").frame(width: 44, height: 44)
                        }.disabled(prior == nil).accessibilityLabel("Previous chapter")
                        Slider(value: Binding(get: { Double(page) }, set: {
                            page = Int($0)
                            scrollID = page
                        }), in: 0...Double(max(1, urls.count - 1)), step: 1)
                        .disabled(urls.count == 1).accessibilityLabel("Page")
                        Text("\(page + 1) / \(urls.count)").font(.caption.bold()).monospacedDigit()
                        Button { if let next { index = next } } label: {
                            Image(systemName: "chevron.right").frame(width: 44, height: 44)
                        }.disabled(next == nil).accessibilityLabel("Next chapter")
                    }
                }.padding(10).glassEffect(.regular, in: .rect(cornerRadius: 30))
            }
        }.padding(.horizontal, 14).padding(.vertical, 6).foregroundStyle(.white)
    }

    private func remember() {
        guard loadedChapterID == chapter.id, loaded.contains(page), urls.indices.contains(page) else { return }
        var currentBook = book
        if currentBook.link != nil { currentBook.link = book.id }
        let current = Chapter(id: chapter.id, number: chapter.number, volume: chapter.volume, title: chapter.title, credit: chapter.credit, count: urls.count)
        library.data.marks[book.id] = ReadingMark(book: currentBook, chapter: current, page: page, language: language, date: Date())
    }

    private func load() async {
        let target = chapter
        let mark = library.data.marks[book.id]
        let resume = mark?.chapter.id == target.id ? mark?.page ?? 0 : 0
        loadedChapterID = nil
        pageCache = ReaderPageCache()
        urls = []
        loaded = []
        visible = true
        message = nil
        do {
            let pages: [URL]
            if let local = book.pages {
                pages = local.compactMap { Bundle.main.url(forResource: $0, withExtension: nil) }
            } else if let saved = library.offline(target) {
                pages = saved
            } else if let source = SourcePage(target.id) {
                let content = try await source.content()
                try Task.checkCancellation()
                pages = content.urls
                if let following = content.following, !chapters.contains(where: { $0.id == following.id }) {
                    chapters.insert(following, at: index + 1)
                }
            } else { pages = try await Catalog.pages(target) }
            try Task.checkCancellation()
            guard !pages.isEmpty else { throw Catalog.Failure.invalid }
            page = min(max(resume,0), pages.count - 1)
            scrollID = page
            loadedChapterID = target.id
            urls = pages
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}

/// Keep recent pages warm without retaining a whole chapter of decoded images.
/// Remember layout even if iOS evicts the pixels under memory pressure.
@MainActor
final class ReaderPageCache {
    private let images = NSCache<NSURL, UIImage>()
    private var ratios: [URL: CGFloat] = [:]

    init() {
        images.totalCostLimit = 64 * 1024 * 1024
        images.countLimit = 12
    }

    func cached(_ url: URL) -> UIImage? { images.object(forKey: url as NSURL) }
    func aspectRatio(_ url: URL) -> CGFloat? { ratios[url] }

    func page(_ url: URL, fetch: (URL) async throws -> Data = Catalog.image) async throws -> UIImage {
        if let image = cached(url) { return image }
        let bytes = try await fetch(url)
        try Task.checkCancellation()
        guard let image = UIImage(data: bytes), image.size.height > 0 else { throw Catalog.Failure.invalid }
        ratios[url] = image.size.width / image.size.height
        if let pixels = image.cgImage {
            images.setObject(image, forKey: url as NSURL, cost: pixels.bytesPerRow * pixels.height)
        }
        return image
    }
}

struct ReaderImage: View {
    let url: URL
    let number: Int
    let cache: ReaderPageCache
    var ready: () -> Void
    @State private var image: UIImage?
    @State private var failed = false
    @State private var revision = 0
    var body: some View {
        // Attach the load and disappearance handlers to one stable container.
        // Replacing a spinner with its image must not tear down the loader.
        ZStack {
            if let image = image ?? cache.cached(url) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity)
                    .accessibilityLabel("Page \(number)")
            } else {
                if let ratio = cache.aspectRatio(url) {
                    Color.clear.aspectRatio(ratio, contentMode: .fit)
                } else {
                    Color.clear.frame(height: 420)
                }
                if failed {
                    Button("Retry page \(number)") { revision += 1 }.buttonStyle(.glass)
                } else {
                    ProgressView()
                }
            }
        }
        .task(id: url.absoluteString + "#" + String(revision)) {
            failed = false
            do {
                let decoded = try await cache.page(url)
                try Task.checkCancellation()
                image = decoded
                ready()
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .onDisappear { image = nil }
    }
}
