import XCTest
import SwiftUI
import UIKit
@testable import Inkfinity

final class DiscoveryTests: XCTestCase {
    private func book(_ id: String) -> Series {
        Series(id: id, title: "Test \(id)", alias: "История \(id)", kind: "Manhwa",
               cover: "", synopsis: "", genres: [])
    }

    func testCombinedFiltersUseProviderIdentifiers() {
        let query = DiscoveryQuery(language: "ru", kind: .manhwa, genres: ["b", "a"], sort: .rating,
                                   status: .completed, title: "Fixture")
        let parameters = query.parameters(offset: 30)
        func values(_ key: String) -> [String] { parameters.filter { $0.0 == key }.map { $0.1 } }
        XCTAssertEqual(values("availableTranslatedLanguage[]"), ["ru"])
        XCTAssertEqual(values("originalLanguage[]"), ["ko"])
        XCTAssertEqual(values("includedTags[]"), ["a", "b"])
        XCTAssertEqual(values("includedTagsMode"), ["AND"])
        XCTAssertEqual(values("order[rating]"), ["desc"])
        XCTAssertEqual(values("status[]"), ["completed"])
        XCTAssertEqual(values("title"), ["Fixture"])
        XCTAssertEqual(values("offset"), ["30"])
        XCTAssertEqual(values("limit"), ["30"])
    }

    func testUnfilteredBrowseAndLastRequest() {
        let query = DiscoveryQuery(language: "en", sort: .title)
        let parameters = query.parameters(offset: 9990)
        XCTAssertEqual(parameters.filter { $0.0 == "originalLanguage[]" }.map { $0.1 }, ["ja","ko"])
        XCTAssertEqual(parameters.first { $0.0 == "limit" }?.1, "10")
        XCTAssertEqual(parameters.first { $0.0 == "order[title]" }?.1, "asc")
        XCTAssertFalse(parameters.contains { ["status[]","title","includedTagsMode","includedTags[]"].contains($0.0) })
        XCTAssertEqual(DiscoveryKind.manga.languages, ["ja"])
    }

    func testPaginationKeepsProviderOffsetAndRemovesDuplicates() {
        var results = DiscoveryResults()
        results.append(DiscoveryPage(books: [book("a"), book("b")], total: 5))
        XCTAssertTrue(results.more)
        results.append(DiscoveryPage(books: [book("b"), book("c")], total: 5))
        XCTAssertEqual(results.offset, 4)
        XCTAssertEqual(results.books.map(\.id), ["a","b","c"])
        results.append(DiscoveryPage(books: [book("d")], total: 5))
        XCTAssertFalse(results.more)
        var empty = DiscoveryResults()
        empty.append(DiscoveryPage(books: [], total: 10))
        XCTAssertFalse(empty.more)
    }

    @MainActor
    func testCompactDiscoveryInRussian() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let library = Library()
        let rows = (1...30).map { book(String($0)) }
        var offsets: [Int] = []
        let screen = DiscoverView(kind: .manhwa, loadGenres: {
            [DiscoveryGenre(id: "sample-a", name: "Action"), DiscoveryGenre(id: "sample-b", name: "Fantasy"),
             DiscoveryGenre(id: "sample-c", name: "Adventure")]
        }, loadPage: { query, offset in
            XCTAssertEqual(query.kind, .manhwa)
            offsets.append(offset)
            return DiscoveryPage(books: offset == 0 ? rows : [self.book("31")], total: 31)
        })
        let root = NavigationStack { screen }
            .environment(library).environment(\.locale, Locale(identifier: "ru"))
            .preferredColorScheme(.dark).tint(Ink.ice)
            .frame(width: 375, height: 680)
        let host = UIHostingController(rootView: root)
        window.rootViewController = host
        window.isHidden = false
        for _ in 0..<100 where offsets.isEmpty { try await Task.sleep(for: .milliseconds(30)) }
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(offsets, [0])
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(data: try XCTUnwrap(image.pngData()), uniformTypeIdentifier: "public.png")
        attachment.name = "Discovery-layout.png"
        attachment.lifetime = .keepAlways
        add(attachment)

        func verticalScroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height * 2 { return scroll }
            for child in view.subviews {
                if let found = verticalScroll(child) { return found }
            }
            return nil
        }
        let scroll = try XCTUnwrap(verticalScroll(host.view))
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
        for _ in 0..<100 where offsets.count < 2 { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertEqual(offsets, [0,30])
    }
}
