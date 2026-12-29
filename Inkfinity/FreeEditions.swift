import Foundation

/// Only public title, chapter and image URLs from the configured reader adapters.
enum FreeEditions {
    static func queries(_ book: Series, language: String) -> [String] {
        let names = language == "ru" ? [book.alias, book.title] : book.catalogNames.filter {
            $0.range(of: #"\p{Cyrillic}"#, options: .regularExpression) == nil
        }
        var seen = Set<String>()
        return Array(names.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(3))
    }

    private static func key(_ name: String) -> String {
        PickRequest.key(name.replacingOccurrences(of: "×", with: "x"))
    }

    static func searchURL(_ title: String, site: SourceLink) -> URL? {
        guard var url = URLComponents(url: site.url, resolvingAgainstBaseURL: false) else { return nil }
        switch site.adapter {
        case "read":
            url.queryItems = [URLQueryItem(name: "s", value: title), URLQueryItem(name: "post_type", value: "wp-manga")]
        case "poisk", "buff":
            url.path = "/search"
            url.queryItems = [URLQueryItem(name: "q", value: title)]
            if site.adapter == "buff" { url.queryItems?.append(URLQueryItem(name: "type", value: "manga")) }
        default: return nil
        }
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return url.url
    }

    struct Candidate {
        let page: SourcePage
        let needsTitleCheck: Bool
    }

    static func candidates(_ html: String, site: SourceLink, book: Series) -> [Candidate] {
        let pattern = site.adapter == "buff"
            ? #"<a\s+href="([^"]+)"\s+class="cards__item"[^>]*>(?:(?!</a>).)*?class="cards__name">([^<]+)"#
            : #"<a\s+href="([^"]+)"\s+title="([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return [] }
        let targets = Set(book.catalogNames.map(key).filter { !$0.isEmpty })
        var seen = Set<URL>()
        var alternatives = [Candidate]()
        let exact = regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match -> Candidate? in
            guard let href = Range(match.range(at: 1), in: html), let title = Range(match.range(at: 2), in: html) else { return nil }
            let name = String(html[title]).replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&#8217;", with: "'").replacingOccurrences(of: "&#039;", with: "'")
                .replacingOccurrences(of: "&quot;", with: "\"")
            // Some listings repeat the same title twice with different spacing.
            let parts = name.components(separatedBy: ",").map(key)
            let repeated = parts.count == 2 && parts[0] == parts[1] && targets.contains(parts[0])
            guard let link = URL(string: String(html[href]), relativeTo: site.url)?.absoluteURL,
                  let page = SourcePage(link.absoluteString, sites: [site]),
                  page.chapterURL == nil else { return nil }
            guard targets.contains(key(name)) || repeated else {
                if site.adapter == "poisk", alternatives.count < 2, !alternatives.contains(where: { $0.page == page }) {
                    alternatives.append(Candidate(page: page, needsTitleCheck: true))
                }
                return nil
            }
            guard seen.insert(page.seriesURL).inserted else { return nil }
            return Candidate(page: page, needsTitleCheck: false)
        }
        return exact.isEmpty ? alternatives : exact
    }

    static func find(_ book: Series, language: String, sites: [SourceLink] = SourceLink.load(),
                     firstBatchOnly: Bool = false,
                     fetch: (URL) async throws -> String = SourcePage.html,
                     verify: (URL) async throws -> Void = { url in _ = try await Catalog.image(url) }) async throws -> [Chapter] {
        var tried = Set<URL>()
        var partial: [Chapter] = []
        var failed = false
        let terms = queries(book, language: language)
        for site in sites where site.language == language {
            for query in terms {
                try Task.checkCancellation()
                guard let url = searchURL(query, site: site), tried.insert(url).inserted else { continue }
                let results: [Candidate]
                do { results = candidates(try await fetch(url), site: site, book: book) }
                catch { try Task.checkCancellation(); failed = true; break }
                for result in results.prefix(2) where !tried.contains(result.page.seriesURL) {
                    do {
                        let page = result.page
                        let overview = try await fetch(page.seriesURL)
                        if result.needsTitleCheck {
                            guard let name = page.englishTitle(in: overview), !key(name).isEmpty,
                                  book.catalogNames.map(key).contains(key(name)) else { continue }
                        }
                        tried.insert(page.seriesURL)
                        let chapters = try await page.chapters(overview: overview, firstBatchOnly: firstBatchOnly, fetch: fetch)
                        guard let first = chapters.first, let chapter = SourcePage(first.id, sites: [site]),
                              let address = chapter.chapterURL,
                              let image = chapter.pages(in: try await fetch(address)).first else { continue }
                        try await verify(image)
                        try Task.checkCancellation()
                        // Prefer a readable opening to a longer list starting mid-series.
                        if (Double(first.number) ?? .infinity) <= 1 { return chapters }
                        if partial.isEmpty || (Double(first.number) ?? .infinity) < (Double(partial[0].number) ?? .infinity) {
                            partial = chapters
                        }
                    } catch { try Task.checkCancellation(); failed = true }
                }
            }
        }
        if failed && partial.isEmpty { throw Catalog.Failure.providers }
        return partial
    }
}
