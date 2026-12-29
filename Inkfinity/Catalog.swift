import Foundation
import ImageIO

enum Catalog {
    enum Failure: LocalizedError {
        case invalid, unavailable, busy, providers
        var errorDescription: String? {
            switch self {
            case .providers: "Couldn’t verify a free edition. Try again later."
            case .busy: "MangaDex is busy. Please retry in a minute."
            case .invalid: "This edition has no readable pages."
            case .unavailable: "MangaDex could not be reached. Check the connection and retry."
            }
        }
    }

    private struct ResultSet: Decodable {
        let data: [Record]
        let total: Int
    }
    private struct Record: Decodable {
        let id: String
        let attributes: Attributes
        let relationships: [Relationship]
        struct Attributes: Decodable {
            let title: String?
            let chapter: String?
            let volume: String?
            let pages: Int
            let externalUrl: String?
        }
    }
    struct Relationship: Decodable {
        let type: String
        let related: String?
        let attributes: Details?
        struct Details: Decodable {
            let name: String?
            let fileName: String?
            let title: [String:String]?
            let altTitles: [[String:String]]?
        }
    }

    // Choose only an existing catalog translation. Prefer a complete related
    // title over a partial word match, keeping catalog order on ties.
    static func russianAlias(title: [String:String], alternatives: [[String:String]],
                             relationships: [Relationship]) -> String {
        if let primary = title["ru"], !primary.isEmpty { return primary }
        let names = alternatives.compactMap { $0["ru"] }.filter { !$0.isEmpty }
        guard names.count > 1 else { return names.first ?? "" }
        func words(_ name: String) -> [Substring] {
            name.lowercased().split { !$0.isLetter && !$0.isNumber }
        }
        let family = ["prequel", "main_story", "same_franchise", "sequel", "side_story", "spin_off"]
        var best = names[0]
        var length = 0
        for relation in relationships where relation.type == "manga" && family.contains(relation.related ?? "") {
            guard let details = relation.attributes,
                  let base = details.title?["ru"] ?? details.altTitles?.compactMap({ $0["ru"] }).first else { continue }
            let root = words(base)
            guard root.count > length else { continue }
            if let match = names.first(where: { words($0).starts(with: root) }) {
                best = match
                length = root.count
            }
        }
        return best
    }
    private struct SearchResult: Decodable {
        let data: [Item]
        let total: Int
        struct Item: Decodable {
            let id: String
            let attributes: Details
            let relationships: [Relationship]
        }
        struct Details: Decodable {
            let title: [String:String]
            let altTitles: [[String:String]]
            let description: [String:String]
            let originalLanguage: String
            let tags: [Tag]
            struct Tag: Decodable {
                let attributes: Fields
                struct Fields: Decodable { let name: [String:String]; let group: String }
            }
        }
    }
    private struct Manifest: Decodable {
        let baseUrl: URL
        let chapter: Files
        struct Files: Decodable { let hash: String; let data: [String] }
    }

    private static func get<T: Decodable>(_ path: String, _ query: [(String,String)] = []) async throws -> T {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "api.mangadex.org"
        url.path = "/" + path
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        guard let address = url.url else { throw Failure.invalid }
        var request = URLRequest(url: address, timeoutInterval: 18)
        request.setValue("Inkfinity/0.1 (personal reader)", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
        if http.statusCode == 429 { throw Failure.busy }
        guard http.statusCode == 200 else { throw Failure.unavailable }
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    static func search(_ text: String, language: String) async throws -> [Series] {
        var parameters = [
            ("title",text), ("originalLanguage[]","ja"),
            ("originalLanguage[]","ko"), ("order[followedCount]","desc"), ("limit","40")
        ]
        if text.isEmpty { parameters.append(("availableTranslatedLanguage[]",language)) }
        let result = try await listing(parameters)
        return result.books
    }

    static func genres() async throws -> [DiscoveryGenre] {
        struct Tags: Decodable {
            struct Tag: Decodable {
                let id: String
                let attributes: SearchResult.Details.Tag.Fields
            }
            let data: [Tag]
        }
        let tags: Tags = try await get("manga/tag")
        return tags.data.compactMap { tag in
            guard tag.attributes.group == "genre", let name = tag.attributes.name["en"] else { return nil }
            return DiscoveryGenre(id: tag.id, name: name)
        }
    }

    static func discover(_ query: DiscoveryQuery, offset: Int) async throws -> DiscoveryPage {
        try await listing(query.parameters(offset: offset))
    }

    private static func listing(_ parameters: [(String,String)]) async throws -> DiscoveryPage {
        let result: SearchResult = try await get("manga", parameters + [
            ("contentRating[]","safe"), ("contentRating[]","suggestive"), ("includes[]","cover_art"), ("includes[]","manga")
        ])
        let books = result.data.map { item in
            let a = item.attributes
            let cover = item.relationships.first { $0.type == "cover_art" }?.attributes?.fileName
            let alias = russianAlias(title: a.title, alternatives: a.altTitles, relationships: item.relationships)
            let name = a.title["en"] ?? a.altTitles.compactMap { $0["en"] }.first ?? a.title.values.first ?? alias
            let genres = a.tags.filter { $0.attributes.group == "genre" }.compactMap { $0.attributes.name["en"] }
            let synopsis = a.description["en"] ?? a.description["ru"] ?? ""
            return Series(id: item.id, title: name, alias: alias,
                          kind: a.originalLanguage == "ko" ? "Manhwa" : "Manga",
                          cover: cover.map { "https://uploads.mangadex.org/covers/\(item.id)/\($0).512.jpg" } ?? "",
                          synopsis: synopsis.components(separatedBy: "---").first ?? "", genres: Array(genres.prefix(3)),
                          synopsisRU: a.description["ru"]?.components(separatedBy: "---").first,
                          alternativeNames: ([a.title] + a.altTitles).flatMap { names in
                              ["en", "ru", "ja-ro", "ko-ro"].compactMap { names[$0] }
                          })
        }
        return DiscoveryPage(books: books, total: result.total)
    }

    static func chapters(_ book: Series, language: String, firstBatchOnly: Bool = false) async throws -> [Chapter] {
        if let link = book.link, let source = SourcePage(link) { return try await source.chapters(firstBatchOnly: firstBatchOnly) }
        let rows = try await hosted(book, language: language, firstBatchOnly: firstBatchOnly)
        guard rows.isEmpty else { return rows }
        return try await FreeEditions.find(book, language: language, firstBatchOnly: firstBatchOnly)
    }

    private static func hosted(_ book: Series, language: String, firstBatchOnly: Bool) async throws -> [Chapter] {
        var results: [Chapter] = []
        var offset = 0
        repeat {
            try Task.checkCancellation()
            let feed: ResultSet = try await get("manga/\(book.id)/feed", [
                ("translatedLanguage[]",language), ("includes[]","scanlation_group"), ("includeExternalUrl","0"),
                ("order[chapter]","asc"), ("limit","100"), ("offset",String(offset))
            ])
            for row in feed.data where row.attributes.pages > 0 && row.attributes.externalUrl == nil {
                let a = row.attributes
                let teams = row.relationships.filter { $0.type == "scanlation_group" }
                    .compactMap { $0.attributes?.name }.joined(separator: ", ")
                results.append(Chapter(id: row.id, number: a.chapter ?? "One-shot", volume: a.volume,
                                       title: a.title ?? "", credit: teams.isEmpty ? "MangaDex community" : teams,
                                       count: a.pages))
            }
            offset += feed.data.count
            if feed.data.isEmpty || offset >= feed.total || (firstBatchOnly && !results.isEmpty) { break }
            try await Task.sleep(for: .milliseconds(260))
        } while offset < 10000
        return results
    }

    static func pages(_ chapter: Chapter) async throws -> [URL] {
        if let source = SourcePage(chapter.id) { return try await source.content().urls }
        let manifest: Manifest = try await get("at-home/server/\(chapter.id)")
        guard manifest.baseUrl.scheme == "https", !manifest.chapter.data.isEmpty,
              let host = manifest.baseUrl.host, host.hasSuffix(".mangadex.network") || host.hasSuffix(".mangadex.org")
        else { throw Failure.invalid }
        return manifest.chapter.data.map {
            manifest.baseUrl.appending(path: "data").appending(path: manifest.chapter.hash).appending(path: $0)
        }
    }

    static func image(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url, options: .mappedIfSafe) }
        let start = Date()
        var bytes = 0, cached = false, ok = false
        defer {
            if url.host?.hasSuffix(".mangadex.network") == true && !Task.isCancelled {
                let stats = Report(url: url.absoluteString, success: ok, cached: cached, bytes: bytes,
                                   duration: Int(Date().timeIntervalSince(start) * 1000))
                Task { await stats.submit() }
            }
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        bytes = data.count
        if (response as? HTTPURLResponse)?.statusCode == 429 { throw URLError(.resourceUnavailable) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0
        else { throw Failure.invalid }
        cached = http.value(forHTTPHeaderField: "X-Cache")?.hasPrefix("HIT") == true
        ok = true
        return data
    }

    private struct Report: Encodable {
        let url: String
        let success: Bool
        let cached: Bool
        let bytes: Int
        let duration: Int
        func submit() async {
            guard let endpoint = URL(string: "https://api.mangadex.network/report") else { return }
            var req = URLRequest(url: endpoint, timeoutInterval: 8)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONEncoder().encode(self)
            _ = try? await URLSession.shared.data(for: req)
        }
    }
}
