import XCTest
@testable import Inkfinity

final class RecommendationTests: XCTestCase {
    let title = Series(id: "one", title: "Test Story", alias: "Alias", kind: "Manga",
                       cover: "private-cover", synopsis: "private-plot", genres: ["Drama"])

    func testPlanCallbackBindsStateAndAccount() throws {
        let prior = PlanAccount(id: "issued", subject: "subject", email: "")
        let auth = try PlanAttempt(port: 54321, host: "urn:uuid:" + UUID().uuidString, prior: prior)
        let path = "/auth/callback?state=\(auth.state)&code=fixture"
        XCTAssertEqual(try auth.grant(path)["client_id"], prior.id)
        XCTAssertThrowsError(try auth.grant(path + "&client_id=other"))
        XCTAssertThrowsError(try auth.grant(path + "&state=extra"))
        XCTAssertThrowsError(try auth.grant("/auth/callback?state=bad&code=x"))
        XCTAssertThrowsError(try auth.grant(path + "&error=access_denied"))
        let first = try PlanAttempt(port: 54321, host: "urn:uuid:" + UUID().uuidString, prior: nil)
        XCTAssertThrowsError(try first.grant("/auth/callback?state=\(first.state)&code=x"))
        XCTAssertNotEqual(first.verifier, auth.verifier)
        XCTAssertFalse(first.authorization.absoluteString.contains(first.verifier))
    }

    func testAvailableModelsRespectEffort() throws {
        let presets = Data(#"{"fast":{"label":"Fast","base":"base","mode":"speed"}}"#.utf8)
        let regular = Data(#"{"models":[{"slug":"base","visibility":"list"}]}"#.utf8)
        XCTAssertTrue(try PlanModel.available(regular, presets: presets).isEmpty)
        let modes = Data(#"{"models":[{"slug":"base","visibility":"list","supported_reasoning_levels":[{"effort":"speed"}]}]}"#.utf8)
        let model = try XCTUnwrap(PlanModel.available(modes, presets: presets).first)
        XCTAssertEqual(model.effort, "speed")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: PlanAPI.body(model: model, input: "preview")) as? [String:Any])
        XCTAssertEqual(object["store"] as? Bool, false)
        XCTAssertEqual(object["stream"] as? Bool, true)
        XCTAssertEqual((object["input"] as? [[String:String]])?.first?["content"], "preview")
    }

    func testStreamRequiresCompletion() throws {
        var stream = PlanStream()
        XCTAssertNil(try stream.receive(#"data: {"type":"response.output_text.delta","delta":"Hi"}"#))
        XCTAssertThrowsError(try stream.receive(#"data: {"type":"response.incomplete"}"#))
        var complete = PlanStream()
        XCTAssertNil(try complete.receive(#"data: {"type":"response.output_text.delta","delta":"ok"}"#))
        XCTAssertEqual(try complete.receive(#"data: {"type":"response.completed"}"#), "ok")
    }

    func testPreviewOnlySharesSelectedFields() throws {
        var state = LibraryData()
        state.saved = [title]
        let chapter = Chapter(id: "hidden", number: "3", volume: nil, title: "", credit: "team", count: 8)
        state.marks[title.id] = ReadingMark(book: title, chapter: chapter, page: 0, language: "en", date: Date())
        func preview() throws -> String {
            try PickRequest(prompt: "request", category: "All", data: state, dialogue: []).preview()
        }
        XCTAssertFalse(try preview().contains(title.title))
        state.picks = PickProfile(includeLibrary: true)
        let shared = try preview()
        XCTAssertTrue(shared.contains(title.title))
        XCTAssertTrue(shared.contains("chapter"))
        for field in [title.cover, title.synopsis, chapter.id, chapter.credit] { XCTAssertFalse(shared.contains(field)) }
    }

    func testPicksRequireReadableMatches() async throws {
        let request = PickRequest(prompt: "request", category: "Manga", data: LibraryData(), dialogue: [])
        let picks = ["Test Story", "Other", "Alias"].map { Pick(title: $0, synopsis: "plot", why: "reason") }
        let empty = try await request.match(picks, excluding: [], search: { _,_ in [self.title] }, hasPages: { _,_ in false })
        XCTAssertTrue(empty.isEmpty)
        let matches = try await request.match(picks, excluding: [], search: { _,_ in [self.title] }, hasPages: { _,_ in true })
        XCTAssertEqual(matches.map(\.book), [title])
        let known = try await request.match(picks, excluding: [title.id], search: { _,_ in [self.title] }, hasPages: { _,_ in true })
        XCTAssertTrue(known.isEmpty)
    }

    func testFollowupAndVotes() throws {
        guard case .answer("Answer") = try PickRequest.parse(#"{"answer":"Answer"}"#) else { return XCTFail() }
        XCTAssertThrowsError(try PickRequest.parse(#"{"answer":"Answer","picks":[]}"#))
        var profile = PickProfile()
        profile.vote(title.title, 1)
        profile.vote(title.title, -1)
        XCTAssertEqual(profile.votes.map(\.value), [-1])
        profile.vote(title.title, -1)
        XCTAssertTrue(profile.votes.isEmpty)
    }
}
