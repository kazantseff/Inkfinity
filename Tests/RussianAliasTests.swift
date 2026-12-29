import XCTest
@testable import Inkfinity

final class RussianAliasTests: XCTestCase {
    private let alternatives = [["ru": "Скай Сити 2"], ["en": "Sky City 2"], ["ru": "Город неба: Возвращение"]]

    private func relation(_ kind: String, _ name: String) throws -> Catalog.Relationship {
        let json = #"{"type":"manga","related":"\#(kind)","attributes":{"title":{"en":"Sky City"},"altTitles":[{"ru":"\#(name)"}]}}"#
        return try JSONDecoder().decode(Catalog.Relationship.self, from: Data(json.utf8))
    }

    func testUsesCompleteRelatedNameRegardlessOfPunctuationAndCase() throws {
        for kind in ["prequel", "main_story", "same_franchise", "spin_off"] {
            let related = try relation(kind, "ГОРОД — Неба")
            XCTAssertEqual(Catalog.russianAlias(title: [:], alternatives: alternatives, relationships: [related]),
                           "Город неба: Возвращение")
        }
    }

    func testPrimaryNameAndUnrelatedAliasesArePreserved() throws {
        let family = try relation("prequel", "Город неба")
        XCTAssertEqual(Catalog.russianAlias(title: ["ru": "Издание"], alternatives: alternatives,
                                            relationships: [family]), "Издание")
        let unrelated = [try relation("adapted_from", "Город неба"), try relation("prequel", "Город неб")]
        XCTAssertEqual(Catalog.russianAlias(title: [:], alternatives: alternatives, relationships: unrelated), "Скай Сити 2")
        XCTAssertEqual(Catalog.russianAlias(title: [:], alternatives: [["en": "Sky"]], relationships: [family]), "")
    }

    func testCatalogRefreshKeepsProgressAndEnglishTitle() throws {
        let old = Series(id: "example", title: "Sky City 2", alias: "Скай Сити 2", kind: "Manga",
                         cover: "", synopsis: "", genres: [])
        var fresh = old
        fresh.alias = "Город неба: Возвращение"
        let chapter = Chapter(id: "chapter", number: "4", volume: nil, title: "", credit: "Team", count: 15)
        var data = LibraryData()
        data.saved = [old]
        data.marks[old.id] = ReadingMark(book: old, chapter: chapter, page: 7, language: "ru", date: Date())
        data.downloaded = [Download(book: old, chapter: chapter, language: "ru")]
        XCTAssertTrue(data.refreshAliases(from: [fresh]))
        XCTAssertFalse(data.refreshAliases(from: [fresh]))
        XCTAssertEqual(data.saved.first?.displayName("ru"), fresh.alias)
        XCTAssertEqual(data.saved.first?.displayName("en"), old.title)
        XCTAssertEqual(data.history.first?.alias, fresh.alias)
        XCTAssertEqual(data.marks[old.id]?.page, 7)
        XCTAssertEqual(data.downloaded.first?.book.alias, fresh.alias)
    }
}
