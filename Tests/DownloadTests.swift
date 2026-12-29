import XCTest
@testable import Inkfinity

final class DownloadTests: XCTestCase {
    let book = Series(id: "fixture", title: "Test", alias: "", kind: "Manhwa", cover: "", synopsis: "", genres: [])
    let page = URL(string: "https://images.example.test/page")!

    func chapter(_ id: String, _ number: String, count: Int = 0) -> Chapter {
        Chapter(id: id, number: number, volume: "1", title: "", credit: "Fixture", count: count)
    }

    func external(_ number: String, adapter: String = "buff") throws -> Chapter {
        let site = try XCTUnwrap(SourceLink.load().first { $0.adapter == adapter })
        let path = adapter == "read" ? "chapter-\(number)/" : adapter == "poisk" ? "chapter/1-\(number)" : "1/\(number)"
        let link = try XCTUnwrap(SourcePage(site.url.absoluteString + "manga/test/" + path)?.chapterURL)
        return chapter(link.absoluteString, number)
    }

    @MainActor
    func testBatchAndOfflineReadingAfterRelaunch() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(support: root)
        let first = try external("2"), last = try external("10")
        var requests = [String]()
        let task = try XCTUnwrap(library.download(book, chapters: [first, first, last], language: "ru", pages: {
            requests.append($0.id)
            return [self.page, self.page]
        }, image: { _ in Data([1]) }))
        XCTAssertEqual(library.transfer?.total, 2)
        XCTAssertNil(library.download(book, chapters: [first], language: "ru"))
        await task.value
        XCTAssertNil(library.problem)
        XCTAssertNil(library.transfer)
        XCTAssertEqual(requests, [first.id, last.id])
        let restored = Library(support: root)
        let urls = try XCTUnwrap(restored.offline(first))
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(try Data(contentsOf: urls[1]), Data([1]))
        XCTAssertFalse(Download.folderName(first.id).contains("/"))
        XCTAssertNil(restored.download(book, chapters: [first, last], language: "ru"))
        let saved = try XCTUnwrap(restored.data.downloaded.last)
        let other = Download(book: book, chapter: try external("3", adapter: "poisk"), language: "ru")
        XCTAssertEqual(saved.readingOrder(in: restored.data.downloaded + [other]).map(\.number), ["2", "10"])
        restored.remove(saved)
        XCTAssertNil(restored.offline(first))
        XCTAssertFalse(FileManager.default.fileExists(atPath: urls[0].path))
        XCTAssertEqual(restored.offline(last)?.count, 2)
    }

    @MainActor
    func testCancelDiscardsPartialChapterAndRetrySkipsCompleted() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(support: root)
        let first = try external("1", adapter: "read"), second = try external("2", adapter: "read")
        var count = 0
        let task = try XCTUnwrap(library.download(book, chapters: [first, second], language: "en", pages: { _ in
            [self.page, self.page]
        }, image: { _ in
            count += 1
            if count == 4 { library.cancelDownload() }
            return Data([2])
        }))
        await task.value
        XCTAssertNil(library.problem)
        XCTAssertNil(library.transfer)
        XCTAssertNotNil(library.offline(first))
        XCTAssertNil(library.offline(second))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 2)
        let retry = try XCTUnwrap(library.download(book, chapters: [first, second], language: "en", pages: {
            XCTAssertEqual($0.id, second.id)
            return [self.page]
        }, image: { _ in Data([3]) }))
        await retry.value
        XCTAssertEqual(library.offline(second)?.count, 1)
    }

    @MainActor
    func testUnavailableChapterAndLegacyFolder() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(support: root)
        let missing = try external("1", adapter: "poisk")
        let valid = chapter(UUID().uuidString, "2", count: 1)
        let task = try XCTUnwrap(library.download(book, chapters: [missing, valid], language: "ru", pages: {
            $0.id == missing.id ? [] : [self.page]
        }, image: { _ in Data([1]) }))
        await task.value
        XCTAssertNotNil(library.problem)
        XCTAssertNil(library.offline(missing))
        XCTAssertEqual(library.offline(valid)?.first?.deletingLastPathComponent().lastPathComponent, valid.id)
        XCTAssertEqual(Download.pending([missing,valid], saved: library.data.downloaded), [missing])
    }

    func testOfflineManifestMustBeOfferedAndMatchChapter() async throws {
        let site = SourceLink(name: "Fixture", url: URL(string: "https://example.test/")!, adapter: "buff")
        let source = try XCTUnwrap(SourcePage("https://example.test/manga/test/1/1", sites: [site]))
        let link = ##"<a href="/offline#save-42">save</a>"##
        let valid = #"{"id":42,"url":"/manga/test/1/1","pages":["/a","https://cdn.example.test/b"]}"#
        let pages = try await source.offlinePages { url in
            if url == source.chapterURL { return link }
            XCTAssertEqual(url.path, "/offline/chapters/42")
            return valid
        }
        XCTAssertEqual(pages.map(\.lastPathComponent), ["a","b"])
        for document in ["", link] {
            do {
                _ = try await source.offlinePages { url in
                    url == source.chapterURL ? document : valid.replacingOccurrences(of: "cdn.example.test", with: "elsewhere.test")
                }
                XCTFail("Missing action or untrusted page accepted")
            } catch Catalog.Failure.invalid {}
        }
    }
}
