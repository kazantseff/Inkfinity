import Foundation
import CryptoKit
import Network
import Security
import SafariServices
import SwiftUI

struct PlanError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
    static let invalid = PlanError("Couldn’t verify ChatGPT sign-in. Please sign in again.")
    static let missing = PlanError("Sign in and allow ChatGPT plan usage to continue.")
    static let storage = PlanError("Couldn’t access the iPhone Keychain.")
    static let incomplete = PlanError("ChatGPT didn’t return a complete response. Your previous results are unchanged.")
}

private extension Data {
    var urlEncoded: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init(base64URL: String) throws {
        let value = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: value + String(repeating: "=", count: (4 - value.count % 4) % 4))
        else { throw PlanError.invalid }
        self = data
    }
}

struct PlanAccount: Codable, Identifiable {
    let id: String
    let subject: String
    let email: String
    var tokens: PlanTokens?
    var model: String?
}

struct PlanTokens: Codable {
    let access: String
    let refresh: String?
    let expires: Date
    let scope: String
}

struct PlanVault: Codable {
    var host = "urn:uuid:" + UUID().uuidString.lowercased()
    var accounts: [PlanAccount] = []
    var current: String?
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Inkfinity",
         kSecAttrAccount as String: "ChatGPT.plan.v1"]
    }

    static func load() throws -> PlanVault {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound {
            let vault = PlanVault()
            try vault.save()
            return vault
        }
        guard status == errSecSuccess, let bytes = item as? Data,
              let value = try? JSONDecoder().decode(Self.self, from: bytes) else { throw PlanError.storage }
        return value
    }

    func save() throws {
        let fields: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(Self.query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            let request = Self.query.merging(fields) { _, value in value }
            guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw PlanError.storage }
        } else if status != errSecSuccess { throw PlanError.storage }
    }
}

struct PlanAttempt {
    let prior: PlanAccount?
    let redirect: String
    let state: String
    let nonce: String
    let verifier: String
    let authorization: URL
    static let dynamic = "dynamic_agent_client"

    init(port: UInt16, host: String, prior: PlanAccount?) throws {
        func random() throws -> String {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw PlanError.invalid }
            return Data(bytes).urlEncoded
        }
        self.prior = prior
        redirect = "http://127.0.0.1:\(port)/auth/callback"
        state = try random()
        nonce = try random()
        verifier = try random()
        var params = ["client_id": prior?.id ?? Self.dynamic, "ext_agent_host_id": host,
                      "redirect_uri": redirect, "response_type": "code", "resource": PlanAPI.resource,
                      "scope": "openid profile email offline_access resource.invoke " + PlanAPI.permission,
                      "state": state, "nonce": nonce, "code_challenge_method": "S256",
                      "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).urlEncoded]
        if prior == nil { params["agent_name_hint"] = "Inkfinity" }
        var url = URLComponents(string: PlanAPI.issuer + "/api/accounts/authorize")!
        url.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let address = url.url else { throw PlanError.invalid }
        authorization = address
    }

    func grant(_ target: String) throws -> [String: String] {
        guard target.hasPrefix("/auth/callback?"), let items = URLComponents(string: target)?.queryItems
        else { throw PlanError.invalid }
        var values: [String: String] = [:]
        for item in items {
            guard values[item.name] == nil else { throw PlanError.invalid }
            values[item.name] = item.value ?? ""
        }
        guard values["state"] == state else { throw PlanError.invalid }
        if values["error"] != nil { throw PlanError.missing }
        guard let code = values["code"], !code.isEmpty, let id = values["client_id"] ?? prior?.id,
              !id.isEmpty, id != Self.dynamic, prior == nil || prior?.id == id else { throw PlanError.invalid }
        return ["grant_type":"authorization_code", "code":code, "client_id":id, "redirect_uri":redirect,
                "code_verifier":verifier, "resource":PlanAPI.resource]
    }
}

// OAuth is presented by Safari, with the app in the foreground to serve the loopback redirect.
struct PlanBrowser: UIViewControllerRepresentable, Identifiable {
    let id = UUID()
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

@MainActor
final class PlanCallback {
    private var listener: NWListener?
    private var timeout: Task<Void, Never>?
    private var attempt: PlanAttempt?
    private var connections: [NWConnection] = []
    private var complete: ((Result<(PlanAttempt, [String: String]), Error>) -> Void)?

    func start(host: String, prior: PlanAccount?, present: @escaping (PlanBrowser) -> Void,
               completion: @escaping (Result<(PlanAttempt, [String: String]), Error>) -> Void) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let endpoint = try NWListener(using: parameters)
        listener = endpoint
        complete = completion
        endpoint.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, let active = self.listener else { return }
                switch state {
                case .ready:
                    guard let port = active.port, self.attempt == nil else { return }
                    do {
                        let attempt = try PlanAttempt(port: port.rawValue, host: host, prior: prior)
                        self.attempt = attempt
                        present(PlanBrowser(url: attempt.authorization))
                    } catch { self.finish(.failure(error)) }
                case .failed: self.finish(.failure(PlanError("Couldn’t start the local sign-in callback.")))
                default: break
                }
            }
        }
        endpoint.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                guard let self, self.listener != nil, self.connections.count < 8 else { connection.cancel(); return }
                self.connections.append(connection)
                connection.start(queue: .main)
                self.receive(connection, Data())
            }
        }
        endpoint.start(queue: .main)
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.finish(.failure(PlanError("Sign-in timed out. Try again."))) }
        }
    }

    private func receive(_ connection: NWConnection, _ prefix: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, ended, error in
            MainActor.assumeIsolated {
                guard let self, let attempt = self.attempt, let bytes, error == nil else { connection.cancel(); return }
                let data = prefix + bytes
                let request = String(decoding: data, as: UTF8.self)
                guard request.contains("\r\n\r\n") else {
                    if !ended && data.count < 16384 { self.receive(connection, data) } else { connection.cancel() }
                    return
                }
                let parts = request.prefix { $0 != "\r\n" }.split(separator: " ")
                guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/auth/callback?") else {
                    connection.cancel()
                    self.connections.removeAll { $0 === connection }
                    return
                }
                let result = Result { (attempt, try attempt.grant(String(parts[1]))) }
                let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\nConnection: close\r\n\r\nReturn to Inkfinity."
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.finish(result)
                    }
                })
            }
        }
    }

    func cancel() { finish(.failure(CancellationError())) }
    private func finish(_ result: Result<(PlanAttempt, [String: String]), Error>) {
        timeout?.cancel()
        listener?.cancel()
        listener = nil
        connections.forEach { $0.cancel() }
        connections.removeAll()
        attempt = nil
        let callback = complete
        complete = nil
        callback?(result)
    }
}

enum PlanIdentity {
    struct Claims: Decodable {
        let iss, sub, nonce: String
        let email: String?
        let exp: TimeInterval
        let aud: String
    }
    private struct Header: Decodable { let alg, kid: String }
    private struct Keys: Decodable {
        struct Key: Decodable { let kty, kid, n, e: String; let alg: String? }
        let keys: [Key]
    }

    // Security.framework imports public RSA keys as PKCS#1 DER.
    private static func der(_ tag: UInt8, _ body: Data) throws -> Data {
        guard body.count < 65536 else { throw PlanError.invalid }
        let n = body.count
        if n < 128 { return Data([tag, UInt8(n)]) + body }
        if n < 256 { return Data([tag, 0x81, UInt8(n)]) + body }
        return Data([tag, 0x82, UInt8(n >> 8), UInt8(n & 255)]) + body
    }

    private static func integer(_ value: String) throws -> Data {
        var bytes = try Data(base64URL: value)
        guard let first = bytes.first else { throw PlanError.invalid }
        if first >= 128 { bytes.insert(0, at: 0) }
        return try der(2, bytes)
    }

    static func validate(_ token: String, jwks: Data, client: String, attempt: PlanAttempt) throws -> Claims {
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3 else { throw PlanError.invalid }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: Data(base64URL: parts[0]))
        let keys = try decoder.decode(Keys.self, from: jwks)
        guard header.alg == "RS256", let match = keys.keys.first(where: {
            $0.kid == header.kid && $0.kty == "RSA" && ($0.alg == nil || $0.alg == header.alg)
        }) else { throw PlanError.invalid }
        let encoded = try der(0x30, integer(match.n) + integer(match.e))
        let attributes: [String: Any] = [kSecAttrKeyType as String:kSecAttrKeyTypeRSA,
                                        kSecAttrKeyClass as String:kSecAttrKeyClassPublic]
        let message = Data((parts[0] + "." + parts[1]).utf8)
        let signature = try Data(base64URL: parts[2])
        guard let key = SecKeyCreateWithData(encoded as CFData, attributes as CFDictionary, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, signature as CFData, nil)
        else { throw PlanError.invalid }
        let claims = try decoder.decode(Claims.self, from: Data(base64URL: parts[1]))
        guard claims.iss == PlanAPI.issuer, claims.aud == client, claims.nonce == attempt.nonce,
              claims.exp > Date().timeIntervalSince1970, !claims.sub.isEmpty,
              attempt.prior == nil || attempt.prior?.subject == claims.sub else { throw PlanError.invalid }
        return claims
    }
}
