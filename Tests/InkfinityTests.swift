import XCTest
import SwiftUI
import UIKit
@testable import Inkfinity

final class InkfinityTests: XCTestCase {
    let title = Series(id: "test", title: "Test Shelf", alias: "ÐŸÐ¾Ð»ÐºÐ°", kind: "Manga",
                       cover: "", synopsis: "", genres: [])
    let provider = SourceLink(name: "Fixture", url: URL(string: "https://example.test/")!, adapter: "buff")

    func testSwitchLanguageAndMissingTranslation() {
        var bilingual = title
        bilingual.synopsisRU = "Описание"
        XCTAssertEqual(bilingual.displayName("ru"), title.alias)
        XCTAssertEqual(bilingual.displayName("en"), title.title)
        XCTAssertEqual(bilingual.displaySynopsis("ru"), "Описание")
        XCTAssertEqual(bilingual.displaySynopsis("en"), title.synopsis)
        let untranslated = Series(id: "fixture", title: "Test", alias: "", kind: "Manga",
                                  cover: "", synopsis: "Example", genres: [])
        XCTAssertEqual(untranslated.displayName("ru"), untranslated.title)
        XCTAssertEqual(untranslated.displaySynopsis("ru"), untranslated.synopsis)
        let chapter = Chapter(id: "test", number: "2", volume: nil, title: "", credit: "", count: 3)
        XCTAssertEqual(chapter.label("ru"), "Глава 2")
        XCTAssertEqual(chapter.label("en"), "Chapter 2")
    }

    func testRussianInterfaceResource() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(bundle.localizedString(forKey: "Read now", value: nil, table: nil), "Читать")
    }

    func testLibraryRoundTrip() throws {
        var state = LibraryData()
        state.toggle(title)
        let chapter = Chapter(id: "ch", number: "2", volume: "1", title: "", credit: "Team", count: 8)
        state.marks[title.id] = ReadingMark(book: title, chapter: chapter, page: 3, language: "ru", date: Date())
        let restored = try JSONDecoder().decode(LibraryData.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.saved, [title])
        XCTAssertEqual(restored.history, [title])
        XCTAssertEqual(restored.marks[title.id]?.fraction, 0.5)
        XCTAssertTrue(title.matches("Ð¿Ð¾Ð»Ðº"))
        state.toggle(title)
        XCTAssertTrue(state.saved.isEmpty)
        XCTAssertEqual(state.history.count, 1)
    }

    func testRemovingRetiredBundlePreservesCatalogHistory() throws {
        var state = LibraryData()
        let retired = Series(id: "old", title: "Test", alias: "", kind: "Fixture", cover: "",
                             synopsis: "", genres: [], pages: ["asset.jpg"])
        for book in [title, retired] {
            state.toggle(book)
            let chapter = Chapter(id: book.id, number: "1", volume: nil, title: "", credit: "", count: 2)
            state.marks[book.id] = ReadingMark(book: book, chapter: chapter, page: 1, language: "ru", date: Date())
        }
        var restored = try JSONDecoder().decode(LibraryData.self, from: JSONEncoder().encode(state))
        restored.removeBundledTitles()
        XCTAssertEqual(restored.saved, [title])
        XCTAssertEqual(restored.history, [title])
        XCTAssertEqual(restored.marks[title.id]?.page, 1)
    }

    func testNavigationSkipsAlternateTranslations() {
        let list = ["1", "1", "2"].enumerated().map {
            Chapter(id: String($0.offset), number: $0.element, volume: "1", title: "", credit: "", count: 2)
        }
        XCTAssertEqual(Chapter.neighbor(in: list, index: 0, step: 1), 2)
        XCTAssertNil(Chapter.neighbor(in: list, index: 2, step: 1))
        XCTAssertNil(Chapter.neighbor(in: list, index: 0, step: -1))
    }

    func testPreviouslyPagedLibraryKeepsReadingPosition() throws {
        var state = LibraryData()
        state.toggle(title)
        let chapter = Chapter(id: "first", number: "1", volume: nil, title: "", credit: "", count: 6)
        state.marks[title.id] = ReadingMark(book: title, chapter: chapter, page: 3, language: "en", date: Date())
        let encoded = try JSONEncoder().encode(state)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy["modes"] = [title.id: true]
        let restored = try JSONDecoder().decode(LibraryData.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(restored.saved, [title])
        XCTAssertEqual(restored.marks[title.id]?.page, 3)
        XCTAssertEqual(restored.marks[title.id]?.chapter, chapter)
        let updated = try JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as? [String: Any]
        XCTAssertNil(updated?["modes"])
    }

    @MainActor
    func testReturningToPageReusesPixelsAndLayout() async throws {
        let url = URL(fileURLWithPath: "/fixture/page.png")
        let cache = ReaderPageCache()
        let data = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 80)).pngData { _ in }
        let first = try await cache.page(url) { _ in data }
        let second = try await cache.page(url) { _ in
            XCTFail("Scrolling back should not fetch the same page again")
            return data
        }
        XCTAssertTrue(first === second)
        XCTAssertEqual(cache.aspectRatio(url), 0.25)
        XCTAssertNil(cache.cached(url.appendingPathExtension("other")))
    }

    @MainActor
    func testFailedPageCanRetry() async throws {
        let url = URL(fileURLWithPath: "/fixture/retry.png")
        let cache = ReaderPageCache()
        do {
            _ = try await cache.page(url) { _ in Data() }
            XCTFail("Invalid page was accepted")
        } catch Catalog.Failure.invalid {}
        XCTAssertNil(cache.cached(url))
        XCTAssertNil(cache.aspectRatio(url))
        let data = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 48)).pngData { _ in }
        _ = try await cache.page(url) { _ in data }
        XCTAssertNotNil(cache.cached(url))
    }

    @MainActor
    func testShowingPageDoesNotRestartLoader() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let data = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 128)).pngData { _ in }
        try data.write(to: file)
        defer { window.isHidden = true; try? FileManager.default.removeItem(at: file) }
        let cache = ReaderPageCache()
        var completions = 0
        let view = ReaderImage(url: file, number: 1, cache: cache) { completions += 1 }
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        for _ in 0..<100 where completions == 0 { try await Task.sleep(for: .milliseconds(20)) }
        // Allow several more render passes after the progress view is replaced.
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(completions, 1)
        XCTAssertNotNil(cache.cached(file))
    }

    func testSourceScopeAndLazyPages() throws {
        let base = "https://example.test/manga/fixture"
        let source = try XCTUnwrap(SourcePage(base + "/1/2", sites: [provider]))
        XCTAssertNil(SourcePage("https://example.test.other/manga/test", sites: [provider]))
        XCTAssertNil(SourcePage("http://example.test/manga/test", sites: [provider]))
        let text = """
        <a href="/manga/fixture/1/10">ten</a><a href="/manga/fixture/1/2">two</a>
        <a href="/manga/other/1/1">wrong book</a>
        <img src="/chapters/first.jpg"><img data-src="https://cdn.example.test/chapters/lazy.jpg">
        <img src="https://other.test/chapters/unrelated.jpg">
        """
        XCTAssertEqual(source.chapters(in: text).map(\.number), ["2","10"])
        XCTAssertEqual(source.pages(in: text).map(\.lastPathComponent), ["first.jpg","lazy.jpg"])
    }

    func testUnreleasedChapterIsNotPreviousChapter() throws {
        let site = SourceLink(name: "Fixture", url: provider.url, adapter: "poisk")
        let page = try XCTUnwrap(SourcePage("https://example.test/manga/slug/chapter/1-20", sites: [site]))
        XCTAssertTrue(page.pages(in: #"<img src="/pages/preview.jpg">"#).isEmpty)
        XCTAssertEqual(page.pages(in: #"<img src="/pages/live.jpg" class="page-image">"#).count, 1)
    }
}
