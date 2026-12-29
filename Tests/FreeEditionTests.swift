import XCTest
@testable import Inkfinity

final class FreeEditionTests: XCTestCase {
    let book = Series(id: "sample", title: "Test Run", alias: "Пример", kind: "Manga", cover: "",
                      synopsis: "", genres: [], alternativeNames: ["Other Name"])
    let en = SourceLink(name: "EN", url: URL(string: "https://english.test/")!, adapter: "read", language: "en")
    let ru = SourceLink(name: "RU", url: URL(string: "https://russian.test/")!, adapter: "poisk", language: "ru")
    let other = SourceLink(name: "Second", url: URL(string: "https://second.test/")!, adapter: "buff", language: "ru")

    func testAlternateQueriesAndRepeatedNames() {
        XCTAssertEqual(FreeEditions.queries(book, language: "en"), ["Test Run", "Other Name"])
        XCTAssertEqual(FreeEditions.queries(book, language: "ru"), ["Пример", "Test Run"])
        let html = """
        <a href="/manga/wrong/" title="Test Run, A Sequel">
        <a href="/manga/correct/" title="Test Run, testrun">
        """
        XCTAssertEqual(FreeEditions.matches(html, site: en, book: book).map(\.seriesURL.lastPathComponent), ["correct"])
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
