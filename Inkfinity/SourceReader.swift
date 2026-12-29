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
            return String(text[range]).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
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

    func chapters(in html: String) -> [Chapter] {
        var seen = Set<URL>()
        var urls = matches(html, #"<a\b[^>]*\bhref="([^"]+)""#).compactMap { href -> URL? in
            guard let absolute = URL(string: href, relativeTo: source.url)?.absoluteString,
                  let link = SourcePage(absolute, sites: [source]), link.seriesURL == seriesURL else { return nil }
            return link.chapterURL
        }
        if let chapterURL { urls.append(chapterURL) }
        return urls.filter { seen.insert($0).inserted }.map(makeChapter).sorted(by: Self.earlier)
    }

    static func earlier(_ a: Chapter, _ b: Chapter) -> Bool {
        if a.volume != b.volume { return (a.volume ?? "").localizedStandardCompare(b.volume ?? "") == .orderedAscending }
        return a.number.localizedStandardCompare(b.number) == .orderedAscending
    }

    func chapters() async throws -> [Chapter] { chapters(in: try await Self.html(seriesURL)) }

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
