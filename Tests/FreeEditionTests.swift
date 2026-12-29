import XCTest
@testable import Inkfinity

final class FreeEditionTests: XCTestCase {
    let book = Series(id: "sample", title: "Test Run", alias: "Пример", kind: "Manga", cover: "",
                      synopsis: "", genres: [], alternativeNames: ["Other Name"])
    let en = SourceLink(name: "EN", url: URL(string: "https://english.test/")!, adapter: "read", language: "en")
    let ru = SourceLink(name: "RU", url: URL(string: "https://russian.test/")!, adapter: "poisk", language: "ru")
    let other = SourceLink(name: "Second", url: URL(string: "https://second.test/")!, adapter: "buff", language: "ru")

    private let overview = """
    <a href="/manga/example?tab=chapters">Index</a>
    <a href="/manga/example/chapter/1-0"><a href="/manga/example/chapter/2-4">
    """

    private func index(_ page: Int, _ links: [String]) -> String {
        let state = #"{"props":{"chapters":{"meta":{"current_page":\#(page),"last_page":2}}}}"#
        let encoded = state.replacingOccurrences(of: "\"", with: "&quot;")
        return "<div data-page=\"\(encoded)\">" + links.map { "<a href=\"/manga/example/chapter/\($0)\">" }.joined()
    }

    func testPoiskCatalogFollowsWholeIndexBeforeVerifyingOpening() async throws {
        var requests = [String]()
        let rows = try await FreeEditions.find(book, language: "ru", sites: [ru], fetch: { url in
            XCTAssertEqual(url.host, self.ru.url.host)
            if url.path == "/search" { return #"<a href="/manga/example" title="Пример">"# }
            requests.append(url.query ?? url.path)
            switch url.query {
            case "tab=chapters":
                return self.index(1, ["2-4", "2-3", "1-2_extra"]) +
                    #"<a href="/manga/wrong/chapter/1-7"><a href="https://other.test/manga/example/chapter/1-8">"#
            case "tab=chapters&page=2": return self.index(2, ["1-2_extra", "1-1.5", "1-1", "1-0"])
            default: return url.path == "/manga/example" ? self.overview : #"<img class="page-image" src="/pages/p.jpg">"#
            }
        }, verify: { XCTAssertEqual($0.lastPathComponent, "p.jpg") })
        XCTAssertEqual(requests, ["/manga/example", "tab=chapters", "tab=chapters&page=2", "/manga/example/chapter/1-0"])
        XCTAssertEqual(rows.map(\.number), ["0", "1", "1.5", "2", "3", "4"])
        XCTAssertTrue(rows[3].id.hasSuffix("1-2_extra"))
        XCTAssertEqual(Chapter.neighbor(in: rows, index: 3, step: 1), 4)
    }

    func testPastedPoiskChapterIsMergedOnceAndChecksCanSkipPagination() async throws {
        let source = try XCTUnwrap(SourcePage("https://russian.test/manga/example/chapter/1-2", sites: [ru]))
        let rows = try await source.chapters { url in
            guard let query = url.query else { return self.overview }
            return query == "tab=chapters" ? self.index(1, ["2-4", "2-3"]) : self.index(2, ["1-1", "1-0"])
        }
        XCTAssertEqual(rows.map(\.number), ["0", "1", "2", "3", "4"])
        let preview = try await source.chapters(firstBatchOnly: true) { url in
            XCTAssertNil(url.query)
            return self.overview
        }
        XCTAssertEqual(preview.map(\.number), ["0", "2", "4"])
    }

    func testRepeatedIndexPageDoesNotSilentlyTruncateTheList() async throws {
        let source = try XCTUnwrap(SourcePage("https://russian.test/manga/example", sites: [ru]))
        do {
            _ = try await source.chapters { url in
                url.query == nil ? self.overview : self.index(1, ["2-4"])
            }
            XCTFail("Expected a retryable failure")
        } catch Catalog.Failure.providers {}
    }

    func testAlternateQueriesAndRepeatedNames() {
        XCTAssertEqual(FreeEditions.queries(book, language: "en"), ["Test Run", "Other Name"])
        XCTAssertEqual(FreeEditions.queries(book, language: "ru"), ["Пример", "Test Run"])
        let html = """
        <a href="/manga/wrong/" title="Test Run, A Sequel">
        <a href="/manga/correct/" title="Test Run, testrun">
        """
        XCTAssertEqual(FreeEditions.candidates(html, site: en, book: book).map(\.page.seriesURL.lastPathComponent), ["correct"])
    }

    func testPoiskTranslationDifferenceRequiresExactTitleOnSameSeries() async throws {
        var checked = [String]()
        let rows = try await FreeEditions.find(book, language: "ru", sites: [ru], fetch: { url in
            checked.append(url.path)
            switch url.path {
            case "/search":
                return #"<a href="/manga/b" title="Рассказ"><a href="/manga/a" title="Повесть">"#
            case "/manga/b", "/manga/a":
                let name = url.path == "/manga/b" ? "Test Run Again" : "Test Run"
                let state = #"{"props":{"manga":{"data":{"link":"\#(url.path)","name_en":"\#(name)"}}}}"#
                let encoded = state.replacingOccurrences(of: "\"", with: "&quot;")
                return "<div data-page=\"\(encoded)\"><a href=\"\(url.path)/chapter/1-1\">"
            default: return #"<img class="page-image" src="/pages/p.jpg">"#
            }
        }, verify: { _ in })
        XCTAssertEqual(checked, ["/search", "/manga/b", "/manga/a", "/manga/a/chapter/1-1"])
        XCTAssertEqual(rows.map(\.number), ["1"])
        let source = try XCTUnwrap(SourcePage("https://russian.test/manga/a", sites: [ru]))
        let wrong = #"{"props":{"manga":{"data":{"link":"/manga/b","name_en":"Test Run"}}}}"#
        let encoded = wrong.replacingOccurrences(of: "\"", with: "&quot;")
        XCTAssertNil(source.englishTitle(in: "<div data-page=\"\(encoded)\">"))
    }

    func testEnglishFallbackFiltersSeriesAndImages() async throws {
        let series = "https://english.test/manga/test/"
        var checked = [URL]()
        let chapters = try await FreeEditions.find(book, language: "en", sites: [ru,en], fetch: { url in
            XCTAssertEqual(url.host, self.en.url.host)
            if url.query != nil {
                return """
                <a href="/manga/wrong/" title="Test Run Again">
                <a href="https://external.test/manga/test/" title="Test Run">
                <a href="\(series)" title="Other Name">
                """
            }
            if url.absoluteString == series {
                return """
                <a href="/manga/another/chapter-1/">
                <a href="\(series)chapter-10/"><a href="\(series)chapter-1/">
                <a href="\(series)chapter-1/"><a href="\(series)chapter-1-5/">
                """
            }
            XCTAssertEqual(url.absoluteString, series + "chapter-1/")
            return """
            <img src="/WP-manga/data/promo.jpg">
            <img src="https://external.test/WP-manga/data/bad.jpg" class="wp-manga-chapter-img">
            <img id="image-0" src="
                https://english.test/wp-content/uploads/WP-manga/data/p.jpg" class="wp-manga-chapter-img">
            """
        }, verify: { checked.append($0) })
        XCTAssertEqual(checked.map(\.lastPathComponent), ["p.jpg"])
        XCTAssertEqual(chapters.map(\.number), ["1","1.5","10"])
        XCTAssertEqual(chapters.first?.credit, en.name)
        XCTAssertNil(chapters.first?.volume)
    }

    func testPreferOpeningChaptersInRequestedLanguage() async throws {
        let chapters = try await FreeEditions.find(book, language: "ru", sites: [en,ru,other], fetch: { url in
            XCTAssertNotEqual(url.host, self.en.url.host)
            if url.path == "/search" {
                if url.host == self.ru.url.host { return #"<a href="/manga/a" title="Пример">"# }
                return #"<a href="/manga/b" class="cards__item"><div class="cards__name">Пример</div></a>"#
            }
            switch url.path {
            case "/manga/a": return #"<a href="/manga/a/chapter/2-50">"#
            case "/manga/b": return #"<a href="/manga/b/1/1">"#
            default: return #"<img class="page-image" src="/pages/p.jpg">"#
            }
        }, verify: { _ in })
        XCTAssertEqual(chapters.map(\.number), ["1"])
        XCTAssertEqual(chapters.first?.credit, other.name)
    }

    func testBlockedImageNeverCountsAsReadable() async throws {
        do {
            _ = try await FreeEditions.find(book, language: "ru", sites: [ru], fetch: { url in
                switch url.path {
                case "/search": return #"<a href="/manga/a" title="Пример">"#
                case "/manga/a": return #"<a href="/manga/a/chapter/1-1">"#
                default: return #"<img class="page-image" src="/pages/p.jpg">"#
                }
            }, verify: { _ in throw URLError(.cannotLoadFromNetwork) })
            XCTFail("An inaccessible image should give a retryable error")
        } catch Catalog.Failure.providers {}
    }

    func testPicksKeepOtherTitlesAfterProviderFailure() async throws {
        let request = PickRequest(prompt: "fixture", category: "All", data: LibraryData(), dialogue: [])
        let picks = ["Test Run", "Other Name"].map { Pick(title: $0, synopsis: "Example", why: "Example") }
        var attempts = 0
        let matches = try await request.match(picks, excluding: [], search: { _,_ in [self.book] }, hasPages: { _,_ in
            attempts += 1
            if attempts == 1 { throw Catalog.Failure.providers }
            return true
        })
        XCTAssertEqual(matches.map(\.id), [book.id])
    }
}
