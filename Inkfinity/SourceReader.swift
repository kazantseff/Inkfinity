import Foundation

/// An individual public link, resolved on demand. No site logins or restricted APIs.
struct SourcePage: Hashable {
    let source: SourceLink
    let seriesURL: URL
    let chapterURL: URL?

    init?(_ text: String, sites: [SourceLink] = SourceLink.load()) {
        guard let url = URL(string: text), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil,
              let site = sites.first(where: { $0.url.host == url.host && $0.adapter != nil })
        else { return nil }
        var parts = url.pathComponents
        if parts.last == "/" { parts.removeLast() }
        let english = site.adapter == "read"
        guard [3, english ? 4 : 5].contains(parts.count), parts[1] == "manga",
              parts[2].range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil
        else { return nil }
        let series = site.url.appending(path: "manga").appending(path: parts[2], directoryHint: english ? .isDirectory : .notDirectory)
        source = site
        seriesURL = series
        if english && parts.count == 4 {
            guard parts[3].range(of: #"^chapter-[0-9]+(?:[.-][0-9]+)?$"#, options: .regularExpression) != nil else { return nil }
            chapterURL = series.appending(path: parts[3], directoryHint: .isDirectory)
        } else if parts.count == 5 {
            let rule = site.adapter == "poisk" ? #"^chapter/[0-9.]+-[0-9.]+(?:_[\w-]+)?$"# : #"^[0-9.]+/[0-9.]+$"#
            let part = parts[3] + "/" + parts[4]
            guard !part.contains(".."), part.range(of: rule, options: .regularExpression) != nil else { return nil }
            chapterURL = series.appending(path: part)
        } else { chapterURL = nil }
    }

    static func html(_ url: URL) async throws -> String {
        let request = URLRequest(url: url, timeoutInterval: 10)
        let (bytes,response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode,
           [404, 410].contains(status) || (url.path.hasPrefix("/offline/chapters/") && [401, 403, 422].contains(status)) {
            throw Catalog.Failure.invalid
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url?.scheme == "https", response.url?.host == url.host,
              let html = String(data: bytes, encoding: .utf8) else {
            throw Catalog.Failure.unavailable
        }
        return html
    }

    private func matches(_ text: String, _ pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive,.dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range]).replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
        }
    }

    private func imageURL(_ path: String) -> URL? {
        guard let url = URL(string: path, relativeTo: source.url)?.absoluteURL, url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil,
              let domain = source.url.host, let host = url.host, host == domain || host.hasSuffix("." + domain)
        else { return nil }
        return url
    }

    func series() async throws -> Series {
        let markup = try await Self.html(seriesURL)
        let pattern = source.adapter == "poisk" ? #"<h1\b[^>]*>.*?<span[^>]*>([^<]+)"# : #"<h1\b[^>]*>([^<]+)"#
        guard let title = matches(markup, pattern).first?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { throw Catalog.Failure.invalid }
        let cover = matches(markup,#"<img\b[^>]*\bsrc="([^"]*/posters/[^"]+)""#).first.flatMap(imageURL)
        return Series(id: seriesURL.absoluteString, title: title, alias: "", kind: source.name,
                      cover: cover?.absoluteString ?? "",
                      synopsis: "This list shows the chapters linked from the title page. For others, paste a public chapter link into Search.",
                      genres: [source.language == "en" ? "English" : "Russian"], credit: source.name, link: (chapterURL ?? seriesURL).absoluteString)
    }

    private func makeChapter(_ url: URL) -> Chapter {
        let parts = url.pathComponents
        if source.adapter == "read" {
            let number = String(parts[3].dropFirst("chapter-".count)).replacingOccurrences(of: "-", with: ".")
            return Chapter(id: url.absoluteString, number: number, volume: nil, title: "", credit: source.name, count: 0)
        }
        let pair = source.adapter == "poisk" ? String(parts[4].prefix { $0 != "_" }).components(separatedBy: "-") : [parts[3],parts[4]]
        return Chapter(id: url.absoluteString, number: pair.last ?? "", volume: pair.first,
                       title: "", credit: source.name, count: 0)
    }

    private func chapterLinks(in html: String) -> [URL] {
        matches(html, #"<a\b[^>]*\bhref="([^"]+)""#).compactMap { href -> URL? in
            guard let absolute = URL(string: href, relativeTo: source.url)?.absoluteString,
                  let link = SourcePage(absolute, sites: [source]), link.seriesURL == seriesURL else { return nil }
            return link.chapterURL
        }
    }

    private func orderedChapters(_ links: [URL]) -> [Chapter] {
        var seen = Set<URL>()
        var urls = links
        if let chapterURL { urls.append(chapterURL) }
        return urls.filter { seen.insert($0).inserted }.map(makeChapter).sorted(by: Self.earlier)
    }

    func chapters(in html: String) -> [Chapter] { orderedChapters(chapterLinks(in: html)) }

    static func earlier(_ a: Chapter, _ b: Chapter) -> Bool {
        if a.volume != b.volume { return (a.volume ?? "").localizedStandardCompare(b.volume ?? "") == .orderedAscending }
        return a.number.localizedStandardCompare(b.number) == .orderedAscending
    }

    private struct PoiskPage: Decodable {
        let props: Props
        struct Props: Decodable { let chapters: Listing }
        struct Listing: Decodable { let meta: Pagination }
        struct Pagination: Decodable { let current_page: Int, last_page: Int }
    }

    private struct PoiskTitle: Decodable {
        let props: Props
        struct Props: Decodable { let manga: Manga }
        struct Manga: Decodable { let data: Details }
        struct Details: Decodable { let link: String, name_en: String }
    }

    private func poiskState<T: Decodable>(_ type: T.Type, in html: String) -> T? {
        guard let state = matches(html, #"\bdata-page="([^"]+)""#).first else { return nil }
        return try? JSONDecoder().decode(type, from: Data(state.utf8))
    }

    func englishTitle(in overview: String) -> String? {
        guard source.adapter == "poisk",
              let details = poiskState(PoiskTitle.self, in: overview)?.props.manga.data,
              URL(string: details.link, relativeTo: source.url)?.absoluteURL == seriesURL else { return nil }
        return details.name_en
    }

    func chapters(firstBatchOnly: Bool = false,
                  fetch: (URL) async throws -> String = SourcePage.html) async throws -> [Chapter] {
        try await chapters(overview: fetch(seriesURL), firstBatchOnly: firstBatchOnly, fetch: fetch)
    }

    func chapters(overview: String, firstBatchOnly: Bool,
                  fetch: (URL) async throws -> String) async throws -> [Chapter] {
        let tab = seriesURL.appending(queryItems: [URLQueryItem(name: "tab", value: "chapters")])
        guard source.adapter == "poisk", !firstBatchOnly,
              matches(overview, #"<a\b[^>]*\bhref="([^"]+)""#).contains(where: {
                  URL(string: $0, relativeTo: source.url)?.absoluteURL == tab
              }) else { return chapters(in: overview) }

        // The overview only links the endpoints. Read the public tab's pagination
        // metadata, constructing each request from the original series URL.
        var links = [URL]()
        var page = 1
        while true {
            try Task.checkCancellation()
            let url = page == 1 ? tab : tab.appending(queryItems: [URLQueryItem(name: "page", value: String(page))])
            let html = try await fetch(url)
            guard let decoded = poiskState(PoiskPage.self, in: html) else {
                throw Catalog.Failure.providers
            }
            let meta = decoded.props.chapters.meta
            let rows = chapterLinks(in: html)
            guard meta.current_page == page, (page...200).contains(meta.last_page),
                  !rows.isEmpty || meta.last_page == 1 else { throw Catalog.Failure.providers }
            links += rows
            if page == meta.last_page { break }
            page += 1
        }
        return orderedChapters(links)
    }

    func pages(in html: String) -> [URL] {
        let tags = matches(html, #"(<img\b[^>]+>)"#)
        return tags.compactMap { tag in
            if source.adapter == "read" {
                guard tag.contains("wp-manga-chapter-img"),
                      let path = matches(tag, #"\b(?:data-)?src="([^"]*/WP-manga/data/[^"]+)""#).first else { return nil }
                return imageURL(path.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard source.adapter != "poisk" || tag.contains("page-image"),
                  let src = matches(tag, #"\b(?:data-)?src="([^"]*/(?:pages|chapters)/[^"]+)""#).first
            else { return nil }
            return imageURL(src)
        }
    }

    // MangaBuff can enable streaming while withholding offline access. Only use
    // the offline action advertised by this chapter and its matching manifest.
    func offlinePages(fetch: (URL) async throws -> String = SourcePage.html) async throws -> [URL] {
        guard source.adapter == "buff", let chapterURL else { throw Catalog.Failure.invalid }
        let document = try await fetch(chapterURL)
        guard let number = matches(document, #"<a\b[^>]*\shref="/offline#save-([0-9]+)""#).first,
              let id = Int(number) else { throw Catalog.Failure.invalid }
        struct Manifest: Decodable {
            let id: Int
            let url: String
            let pages: [String]
        }
        let json = try await fetch(source.url.appending(path: "offline/chapters/\(id)"))
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(json.utf8))
        let urls = manifest.pages.compactMap(imageURL)
        guard manifest.id == id, imageURL(manifest.url) == chapterURL,
              !urls.isEmpty, urls.count == manifest.pages.count else { throw Catalog.Failure.invalid }
        return urls
    }

    func content() async throws -> (urls: [URL], following: Chapter?) {
        guard let chapterURL else { throw Catalog.Failure.invalid }
        let document = try await Self.html(chapterURL)
        let urls = pages(in: document)
        guard !urls.isEmpty else { throw Catalog.Failure.invalid }
        let current = makeChapter(chapterURL)
        let next = chapters(in: document).first {
            $0.volume == current.volume && Double($0.number) == (Double(current.number) ?? -2) + 1
        }
        return (urls, next)
    }
}
