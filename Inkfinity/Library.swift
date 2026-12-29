import Foundation
import SwiftUI

struct Series: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    var alias: String
    let kind: String
    let cover: String
    let synopsis: String
    let genres: [String]
    var synopsisRU: String?
    var latest: String?
    var updated: String?
    var credit: String?
    // Only the retired bundle stored page filenames on a series.
    var pages: [String]?
    var link: String?
    var alternativeNames: [String]?

    var catalogNames: [String] {
        ([title, alias] + (alternativeNames ?? [])).filter { !$0.isEmpty }
    }

    func displayName(_ language: String) -> String {
        language == "ru" && !alias.isEmpty ? alias : title
    }

    func displaySynopsis(_ language: String) -> String {
        if language == "ru", let text = synopsisRU, !text.isEmpty { return text }
        return synopsis
    }

    func matches(_ text: String) -> Bool {
        text.isEmpty || title.localizedCaseInsensitiveContains(text) || alias.localizedCaseInsensitiveContains(text)
    }
}

struct Chapter: Codable, Identifiable, Hashable {
    let id: String
    let number: String
    let volume: String?
    let title: String
    let credit: String
    let count: Int

    func label(_ language: String) -> String {
        let ru = language == "ru"
        let prefix = volume.map { (ru ? "Том " : "Vol. ") + $0 + "  ·  " } ?? ""
        if number == "One-shot" { return prefix + (ru ? "Ваншот" : number) }
        return prefix + (ru ? "Глава " : "Chapter ") + number
    }

    static func neighbor(in chapters: [Chapter], index: Int, step: Int) -> Int? {
        guard chapters.indices.contains(index), abs(step) == 1 else { return nil }
        let current = chapters[index]
        var next = index + step
        while chapters.indices.contains(next) {
            let item = chapters[next]
            if item.number != current.number || item.volume != current.volume {
                if current.id.hasPrefix("https://"), let a = Double(current.number), let b = Double(item.number),
                   abs(a - b) > 1 { return nil }
                return next
            }
            next += step
        }
        return nil
    }
}

struct ReadingMark: Codable {
    var book: Series
    let chapter: Chapter
    let page: Int
    let language: String
    let date: Date
    var fraction: Double { min(1, Double(page + 1) / Double(max(1, chapter.count))) }
}

struct Download: Codable, Identifiable {
    var book: Series
    let chapter: Chapter
    let language: String
    var id: String { chapter.id }
}

struct LibraryData: Codable {
    var saved: [Series] = []
    var marks: [String: ReadingMark] = [:]
    var downloaded: [Download] = []
    var language = "ru"
    var picks: PickProfile?
    var history: [Series] { marks.values.sorted { $0.date > $1.date }.map(\.book) }

    // Refresh saved copies from live results without sending reading history to the catalog.
    mutating func refreshAliases(from results: [Series]) -> Bool {
        var changed = false
        let aliases = Dictionary(results.filter { $0.link == nil && !$0.alias.isEmpty }.map { ($0.id, $0.alias) },
                                 uniquingKeysWith: { first, _ in first })
        func update(_ book: inout Series) {
            guard let alias = aliases[book.id], book.alias != alias else { return }
            book.alias = alias
            changed = true
        }
        for i in saved.indices { update(&saved[i]) }
        for key in aliases.keys where marks[key] != nil { update(&marks[key]!.book) }
        for i in downloaded.indices { update(&downloaded[i].book) }
        return changed
    }

    mutating func removeBundledTitles() {
        saved.removeAll { $0.pages != nil }
        marks = marks.filter { $0.value.book.pages == nil }
        downloaded.removeAll { $0.book.pages != nil }
    }

    mutating func toggle(_ book: Series) {
        if saved.contains(where: { $0.id == book.id }) { saved.removeAll { $0.id == book.id } }
        else { saved.insert(book, at: 0) }
    }
}

@MainActor @Observable
final class Library {
    let shelf: [Series]
    var data: LibraryData { didSet { save() } }
    var problem: String?
    var activeDownload: String?
    var progress = 0.0
    private let stateFile: URL
    private let root: URL

    init() {
        let support = URL.applicationSupportDirectory.appending(path: "Inkfinity", directoryHint: .isDirectory)
        root = support
        stateFile = support.appending(path: "shelf-v1.json")
        var restored = (try? JSONDecoder().decode(LibraryData.self, from: Data(contentsOf: stateFile))) ?? LibraryData()
        restored.removeBundledTitles()
        data = restored
        shelf = Self.resource("shelf") ?? []
    }

    private static func resource<T: Decodable>(_ name: String) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(data).write(to: stateFile, options: .atomic)
        } catch { problem = "Couldn't save the library. Check your available storage." }
    }

    func text(_ key: String) -> String {
        guard data.language == "ru", let path = Bundle.main.path(forResource: "ru", ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    func refreshAliases(from results: [Series]) {
        var updated = data
        if updated.refreshAliases(from: results) { data = updated }
    }

    func localized(_ book: Series) -> Series {
        guard data.language == "ru", var local = shelf.first(where: { $0.id == book.id }) else { return book }
        if !book.alias.isEmpty && book.alternativeNames?.contains(local.alias) == true { local.alias = book.alias }
        return local
    }

    func name(_ book: Series) -> String { localized(book).displayName(data.language) }

    var featured: [Series] {
        let webtoons = shelf.filter { $0.kind == "Manhwa" }.sorted { ($0.updated ?? "") > ($1.updated ?? "") }
        return Array(webtoons.prefix(2)) + [shelf.first { $0.kind == "Manga" && $0.title.count < 22 }].compactMap { $0 }
    }

    func offline(_ chapter: Chapter) -> [URL]? {
        guard data.downloaded.contains(where: { $0.id == chapter.id }) else { return nil }
        let folder = root.appending(path: chapter.id)
        let urls = (0..<chapter.count).map { folder.appending(path: String($0)) }
        return urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } ? urls : nil
    }

    func download(_ item: Download) async {
        guard activeDownload == nil, UUID(uuidString: item.id) != nil else { return }
        activeDownload = item.id
        progress = 0
        let fs = FileManager.default
        let temp = root.appending(path: UUID().uuidString)
        let target = root.appending(path: item.id)
        defer { activeDownload = nil; try? fs.removeItem(at: temp) }
        do {
            try fs.createDirectory(at: temp, withIntermediateDirectories: true)
            var directory = temp
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let urls = try await Catalog.pages(item.chapter)
            guard urls.count == item.chapter.count else { throw Catalog.Failure.invalid }
            for (index, url) in urls.enumerated() {
                try Task.checkCancellation()
                let bytes = try await Catalog.image(url)
                try bytes.write(to: temp.appending(path: String(index)))
                progress = Double(index + 1) / Double(urls.count)
            }
            if fs.fileExists(atPath: target.path) { try fs.removeItem(at: target) }
            try fs.moveItem(at: temp, to: target)
            data.downloaded.removeAll { $0.id == item.id }
            data.downloaded.insert(item, at: 0)
        } catch { problem = "Download incomplete. Check your network and storage, then retry." }
    }

    func remove(_ item: Download) {
        guard UUID(uuidString: item.id) != nil else { return }
        let url = root.appending(path: item.id)
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            data.downloaded.removeAll { $0.id == item.id }
        } catch { problem = error.localizedDescription }
    }
}
