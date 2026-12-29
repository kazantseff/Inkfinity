import Foundation
import CryptoKit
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
    var count: Int

    func label(_ language: String) -> String {
        let ru = language == "ru"
        let prefix = volume.map { (ru ? "Ð¢Ð¾Ð¼ " : "Vol. ") + $0 + "  Â·  " } ?? ""
        if number == "One-shot" { return prefix + (ru ? "Ð’Ð°Ð½ÑˆÐ¾Ñ‚" : number) }
        return prefix + (ru ? "Ð“Ð»Ð°Ð²Ð° " : "Chapter ") + number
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

    // Keep existing MangaDex folders. Never interpret a provider URL as a file path.
    static func folderName(_ id: String) -> String {
        if UUID(uuidString: id) != nil { return id }
        return "source-" + SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func pending(_ chapters: [Chapter], saved: [Download]) -> [Chapter] {
        var seen = Set(saved.map(\.id))
        return chapters.filter { seen.insert($0.id).inserted }
    }

    func readingOrder(in saved: [Download]) -> [Chapter] {
        let host = URL(string: id)?.host
        return saved.filter {
            $0.book.id == book.id && $0.language == language && URL(string: $0.id)?.host == host
        }.map(\.chapter).sorted(by: SourcePage.earlier)
    }

    static func pages(_ chapter: Chapter) async throws -> [URL] {
        if let source = SourcePage(chapter.id), source.source.adapter == "buff" {
            return try await source.offlinePages()
        }
        return try await Catalog.pages(chapter)
    }
}

struct DownloadProgress {
    let book: Series
    let total: Int
    var current: Int
    var chapterID: String
    var fraction = 0.0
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
    @ObservationIgnored private var saveFailed = false
    var problem: String?
    private(set) var transfer: DownloadProgress?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    private let stateFile: URL
    private let root: URL

    init(support: URL = URL.applicationSupportDirectory.appending(path: "Inkfinity", directoryHint: .isDirectory)) {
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
            saveFailed = false
        } catch {
            saveFailed = true
            problem = "Couldn't save the library. Check your available storage."
        }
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
        guard let saved = data.downloaded.first(where: { $0.id == chapter.id }), saved.chapter.count > 0 else { return nil }
        let folder = root.appending(path: Download.folderName(chapter.id))
        let urls = (0..<saved.chapter.count).map { folder.appending(path: String($0)) }
        return urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } ? urls : nil
    }

    func cancelDownload() { downloadTask?.cancel() }

    @discardableResult
    func download(_ book: Series, chapters: [Chapter], language: String,
                  pages: @escaping (Chapter) async throws -> [URL] = Download.pages,
                  image: @escaping (URL) async throws -> Data = Catalog.image) -> Task<Void, Never>? {
        let pending = Download.pending(chapters, saved: data.downloaded)
        guard transfer == nil, let first = pending.first else { return nil }
        transfer = DownloadProgress(book: book, total: pending.count, current: 1, chapterID: first.id)
        let task = Task {
            defer { transfer = nil; downloadTask = nil }
            var failed = false
            var nextManifest = ContinuousClock.now
            for (index, chapter) in pending.enumerated() {
                if Task.isCancelled { return }
                transfer = DownloadProgress(book: book, total: pending.count, current: index + 1, chapterID: chapter.id)
                do {
                    if UUID(uuidString: chapter.id) != nil {
                        // MangaDex allows 40 chapter manifests per minute.
                        try await Task.sleep(until: nextManifest, clock: .continuous)
                        nextManifest = ContinuousClock.now.advanced(by: .milliseconds(1550))
                    } else {
                        guard SourcePage(chapter.id)?.chapterURL?.absoluteString == chapter.id else {
                            throw Catalog.Failure.invalid
                        }
                    }
                    let item = Download(book: book, chapter: chapter, language: language)
                    try await store(item, pages: pages, image: image)
                } catch {
                    if Task.isCancelled { return }
                    failed = true
                    // Skip unavailable chapters, but stop on a connection, rate or disk error.
                    if case Catalog.Failure.invalid = error { continue }
                    break
                }
            }
            if failed { problem = "Some chapters could not be saved. Check availability, connection and storage, then retry. Saved chapters will be skipped." }
        }
        downloadTask = task
        return task
    }

    private func store(_ item: Download, pages: (Chapter) async throws -> [URL],
                       image: (URL) async throws -> Data) async throws {
        let fs = FileManager.default
        let temp = root.appending(path: ".partial-chapter")
        let target = root.appending(path: Download.folderName(item.id))
        let urls = try await pages(item.chapter)
        guard !urls.isEmpty, item.chapter.count == 0 || urls.count == item.chapter.count else { throw Catalog.Failure.invalid }
        // A force-quit can leave the single in-flight chapter behind.
        if fs.fileExists(atPath: temp.path) { try fs.removeItem(at: temp) }
        try fs.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fs.removeItem(at: temp) }
        var directory = temp
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            let bytes = try await image(url)
            try Task.checkCancellation()
            try bytes.write(to: temp.appending(path: String(index)))
            transfer?.fraction = Double(index + 1) / Double(urls.count)
        }
        if fs.fileExists(atPath: target.path) { try fs.removeItem(at: target) }
        try fs.moveItem(at: temp, to: target)
        var chapter = item.chapter
        chapter.count = urls.count
        data.downloaded.insert(Download(book: item.book, chapter: chapter, language: item.language), at: 0)
        if saveFailed {
            data.downloaded.removeFirst()
            try fs.removeItem(at: target)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func remove(_ item: Download) {
        let url = root.appending(path: Download.folderName(item.id))
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            data.downloaded.removeAll { $0.id == item.id }
        } catch { problem = error.localizedDescription }
    }
}
