import Foundation

struct PlanModel: Identifiable, Equatable {
    let id: String
    let label: String
    let model: String
    let effort: String?
    private struct Preset: Decodable { let label: String; let base, mode, effort: String? }
    private struct CatalogResponse: Decodable {
        struct Entry: Decodable {
            struct Level: Decodable { let effort: String }
            let slug: String
            let visibility, display_name: String?
            let supported_reasoning_levels: [Level]?
        }
        let models: [Entry]
    }

    static func available(_ bytes: Data, presets: Data) throws -> [PlanModel] {
        let options = try JSONDecoder().decode([String: Preset].self, from: presets)
        let visible = try JSONDecoder().decode(CatalogResponse.self, from: bytes).models.filter { $0.visibility == "list" }
        return options.keys.sorted().compactMap { id in
            guard let preset = options[id] else { return nil }
            if visible.contains(where: { $0.slug == id }) {
                return PlanModel(id: id, label: preset.label, model: id, effort: preset.effort)
            }
            guard let mode = preset.mode, let base = visible.first(where: { $0.slug == preset.base }) else { return nil }
            if base.supported_reasoning_levels?.contains(where: { $0.effort == mode }) == true {
                return PlanModel(id: id, label: preset.label, model: base.slug, effort: mode)
            }
            guard base.display_name?.lowercased().components(separatedBy: " ").contains(mode) == true else { return nil }
            return PlanModel(id: id, label: preset.label, model: base.slug, effort: nil)
        }
    }
}

struct PlanStream {
    private var text = ""
    private struct Event: Decodable { let type: String; let delta: String? }
    mutating func receive(_ line: String) throws -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let event = try? JSONDecoder().decode(Event.self, from: Data(json.utf8)) else { throw PlanError.incomplete }
        switch event.type {
        case "response.output_text.delta":
            text += event.delta ?? ""
            if text.utf8.count > 100_000 { throw PlanError.incomplete }
        case "response.completed":
            guard !text.isEmpty else { throw PlanError.incomplete }
            return text
        case "response.failed", "response.incomplete", "error": throw PlanError.incomplete
        default: break
        }
        return nil
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

enum PlanAPI {
    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let permission = "chatgpt.tokens.use.direct"
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    struct Exchange: Decodable {
        let id_token, refresh_token, scope: String?
        let access_token: String
        let expires_in: TimeInterval

        private enum CodingKeys: String, CodingKey { case id_token, refresh_token, scope, access_token, expires_in }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id_token = try values.decodeIfPresent(String.self, forKey: .id_token)
            refresh_token = try values.decodeIfPresent(String.self, forKey: .refresh_token)
            access_token = try values.decode(String.self, forKey: .access_token)
            if let parts = try? values.decode([String].self, forKey: .scope) {
                guard parts.allSatisfy({ !$0.contains(where: { $0.isWhitespace }) }) else { throw PlanError.missing }
                scope = parts.joined(separator: " ")
            } else {
                scope = try values.decodeIfPresent(String.self, forKey: .scope)
            }
            if let seconds = try? values.decode(TimeInterval.self, forKey: .expires_in) {
                expires_in = seconds
            } else {
                let raw = try values.decode(String.self, forKey: .expires_in)
                guard let seconds = TimeInterval(raw), seconds.isFinite else {
                    throw DecodingError.dataCorruptedError(forKey: .expires_in, in: values, debugDescription: "Invalid lifetime")
                }
                expires_in = seconds
            }
        }
        func tokens(previous: PlanTokens? = nil) throws -> PlanTokens {
            let grants = scope ?? previous?.scope ?? ""
            guard !access_token.isEmpty, expires_in > 0, grants.split(separator: " ").contains(Substring(PlanAPI.permission))
            else { throw PlanError.missing }
            return PlanTokens(access: access_token, refresh: refresh_token ?? previous?.refresh,
                              expires: Date().addingTimeInterval(expires_in), scope: grants)
        }
    }

    private static func check(_ response: URLResponse) throws {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return
        case 400: throw PlanError("ChatGPT declined the request. Check the selected model or sign in again.")
        case 401, 403: throw PlanError.missing
        case 429: throw PlanError("ChatGPT usage limit reached. Check your plan usage or try later.")
        default: throw PlanError("ChatGPT is unavailable. Try again later.")
        }
    }

    private static func request(_ url: String, token: String? = nil, form: [String:String]? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 25)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            request.httpBody = Data(form.map { key, value in
                key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
            }.joined(separator: "&").utf8)
        }
        let (data, response) = try await session.data(for: request)
        try check(response)
        return data
    }

    private static func exchange(_ form: [String:String]) async throws -> Exchange {
        let data = try await request(issuer + "/api/accounts/oauth/token", form: form)
        return try PlanError.decode(Exchange.self, from: data, stage: "exchange")
    }

    static func connect(attempt: PlanAttempt, grant: [String: String]) async throws -> PlanAccount {
        let reply = try await exchange(grant)
        guard let id = grant["client_id"], let token = reply.id_token else { throw PlanError.invalid }
        let keys = try await request(issuer + "/.well-known/jwks.json")
        let identity = try PlanIdentity.validate(token, jwks: keys, client: id, attempt: attempt)
        return PlanAccount(id: id, subject: identity.sub, email: identity.email ?? "",
                           tokens: try reply.tokens(), model: attempt.prior?.model)
    }

    static func renew(_ account: PlanAccount) async throws -> PlanTokens {
        guard let old = account.tokens, let refresh = old.refresh else { throw PlanError.missing }
        let reply = try await exchange(["grant_type":"refresh_token","client_id":account.id,
                                        "refresh_token":refresh,"resource":resource])
        return try reply.tokens(previous: old)
    }

    static func revoke(_ account: PlanAccount) async throws {
        guard let refresh = account.tokens?.refresh else { return }
        let form = ["token":refresh,"token_type_hint":"refresh_token","client_id":account.id]
        for attempt in 0...1 {
            do {
                _ = try await request(issuer + "/api/accounts/oauth/revoke", form: form)
                return
            } catch {
                if attempt == 1 { throw PlanError("Signed out locally. Confirm disconnection in ChatGPT settings.") }
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    static func models(_ token: String) async throws -> [PlanModel] {
        guard let file = Bundle.main.url(forResource: "recommendation_models", withExtension: "json")
        else { throw PlanError("Model configuration missing.") }
        let data = try await request(resource + "/models", token: token)
        do { return try PlanModel.available(data, presets: Data(contentsOf: file)) }
        catch is DecodingError { throw PlanError("Signed in, but couldn’t read the ChatGPT model list. Refresh models in settings.") }
    }

    static func body(model: PlanModel, input: String) throws -> Data {
        var object: [String:Any] = ["model":model.model, "store":false, "stream":true,
                                    "instructions":PickRequest.instructions,
                                    "input":[["role":"user","content":input]]]
        if let effort = model.effort { object["reasoning"] = ["effort":effort] }
        return try JSONSerialization.data(withJSONObject: object)
    }

    static func ask(_ token: String, model: PlanModel, input: String) async throws -> String {
        var request = URLRequest(url: URL(string: resource + "/responses")!, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try body(model: model, input: input)
        let (stream, response) = try await session.bytes(for: request)
        try check(response)
        var events = PlanStream()
        for try await line in stream.lines {
            try Task.checkCancellation()
            if let output = try events.receive(line) { return output }
        }
        throw PlanError.incomplete
    }
}
