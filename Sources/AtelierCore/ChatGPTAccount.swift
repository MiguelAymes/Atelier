import Foundation
import CryptoKit
import Security

public struct ChatGPTAccountInfo: Identifiable, Sendable, Equatable {
    public let id: String
    public let email: String?
    public let signedIn: Bool
    public let hasPlanAccess: Bool
    public var label: String { (email ?? "ChatGPT account") + " · " + String(id.suffix(6)) }
}

struct ChatGPTRegistration: Codable, Sendable {
    var clientID: String
    var subject: String
    var email: String?
    var accessToken: String?
    var refreshToken: String?
    var idToken: String?
    var expiresAt: Date
    var scopes: [String]
    var info: ChatGPTAccountInfo {
        .init(id: clientID, email: email, signedIn: accessToken != nil,
            hasPlanAccess: scopes.contains("chatgpt.tokens.use.direct") && scopes.contains("resource.invoke"))
    }
}

public struct ChatGPTLoginAttempt: Sendable {
    public let authorizationURL: URL
    public let state: String
    let verifier: String
    let nonce: String
    let redirectURI: String
    let clientID: String
    let expectedSubject: String?
}

public enum OAuthSecurity {
    public static func randomValue() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw ProviderError.signIn("Could not prepare a secure sign-in attempt.")
        }
        return base64URL(Data(bytes))
    }
    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func decodeBase64URL(_ value: String) -> Data? {
        let input = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: input + String(repeating: "=", count: (4 - input.count % 4) % 4))
    }
    public static func challenge(for verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    public static func authorizationURL(clientID: String, hostID: String, redirectURI: String,
        state: String, nonce: String, verifier: String, idTokenHint: String? = nil) throws -> URL {
        guard let callback = URLComponents(string: redirectURI), callback.scheme == "http", callback.host == "127.0.0.1",
            callback.path == "/auth/callback", callback.port != nil, callback.query == nil else { throw ProviderError.invalidEndpoint }
        var parts = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
        var parameters = ["client_id": clientID, "ext_agent_host_id": hostID, "response_type": "code",
            "redirect_uri": redirectURI, "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            "resource": "https://api.openai.com/v1", "state": state, "nonce": nonce,
            "code_challenge_method": "S256", "code_challenge": challenge(for: verifier)]
        if clientID == "dynamic_agent_client" { parameters["agent_name_hint"] = "Atelier" }
        else if let idTokenHint { parameters["id_token_hint"] = idTokenHint }
        parts.queryItems = parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw ProviderError.invalidEndpoint }
        return url
    }

    public static func callbackParameters(_ url: URL, expectedState: String, returningClientID: String?) throws -> (code: String, clientID: String) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme == "http", parts.host == "127.0.0.1", parts.path == "/auth/callback" else {
            throw ProviderError.signIn("The sign-in callback was not valid.")
        }
        var values: [String: String] = [:]
        for item in parts.queryItems ?? [] {
            guard values[item.name] == nil else { throw ProviderError.signIn("The sign-in callback was not valid.") }
            values[item.name] = item.value ?? ""
        }
        guard values["state"] == expectedState else { throw ProviderError.signIn("The sign-in state did not match. Please start again.") }
        if values["error"] != nil { throw ProviderError.signIn("ChatGPT sign-in or plan permission was declined. Your previous connection is unchanged.") }
        guard let code = values["code"], !code.isEmpty else { throw ProviderError.signIn("The browser did not return an authorization code.") }
        let issuedID = values["client_id"] ?? returningClientID
        guard let issuedID, !issuedID.isEmpty, issuedID != "dynamic_agent_client", issuedID.count <= 512 else {
            throw ProviderError.signIn("ChatGPT registration did not return a client ID. Please start again.")
        }
        if let returningClientID, returningClientID != issuedID { throw ProviderError.signIn("The returned account registration did not match.") }
        return (code, issuedID)
    }
}

public struct VerifiedChatGPTIdentity: Sendable {
    public let subject: String
    public let email: String?
}

public enum OpenAIIdentityValidator {
    public static func verify(token: String, jwksData: Data, clientID: String, nonce: String?, now: Date = Date()) throws -> VerifiedChatGPTIdentity {
        let invalid = ProviderError.signIn("ChatGPT identity verification failed. No credentials were saved.")
        guard token.utf8.count < 65536 else { throw invalid }
        let segments = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard segments.count == 3,
            let headerData = OAuthSecurity.decodeBase64URL(segments[0]),
            let claimsData = OAuthSecurity.decodeBase64URL(segments[1]),
            let signature = OAuthSecurity.decodeBase64URL(segments[2]),
            let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
            header["alg"] as? String == "RS256", let kid = header["kid"] as? String,
            let jwks = try? JSONSerialization.jsonObject(with: jwksData) as? [String: Any],
            let keys = jwks["keys"] as? [[String: Any]],
            let jwk = keys.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
            let n = jwk["n"] as? String, let e = jwk["e"] as? String,
            let modulus = OAuthSecurity.decodeBase64URL(n), let exponent = OAuthSecurity.decodeBase64URL(e),
            modulus.count >= 256, modulus.count <= 1024,
            let publicKey = SecKeyCreateWithData(rsaDER(modulus: modulus, exponent: exponent) as CFData,
                [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil),
            SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                Data((segments[0] + "." + segments[1]).utf8) as CFData, signature as CFData, nil),
            let claims = try? JSONSerialization.jsonObject(with: claimsData) as? [String: Any],
            claims["iss"] as? String == "https://auth.openai.com",
            let expiration = claims["exp"] as? Double, expiration > now.timeIntervalSince1970,
            let subject = claims["sub"] as? String, !subject.isEmpty else { throw invalid }
        let audience = (claims["aud"] as? [String]) ?? (claims["aud"] as? String).map { [$0] } ?? []
        guard audience.contains(clientID), nonce == nil || claims["nonce"] as? String == nonce else { throw invalid }
        if audience.count > 1 && claims["azp"] as? String != clientID { throw invalid }
        if let issued = claims["iat"] as? Double, issued > now.timeIntervalSince1970 + 60 { throw invalid }
        return .init(subject: subject, email: claims["email"] as? String)
    }
    private static func length(_ count: Int) -> Data {
        if count < 128 { return Data([UInt8(count)]) }
        var value = count
        var bytes: [UInt8] = []
        while value > 0 { bytes.insert(UInt8(value & 255), at: 0); value >>= 8 }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
    private static func integer(_ data: Data) -> Data {
        var bytes = Array(data.drop(while: { $0 == 0 }))
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return Data([0x02]) + length(bytes.count) + Data(bytes)
    }
    static func rsaDER(modulus: Data, exponent: Data) -> Data {
        let contents = integer(modulus) + integer(exponent)
        return Data([0x30]) + length(contents.count) + contents
    }
}

public actor ChatGPTAccounts {
    public static let shared = ChatGPTAccounts()
    private let secrets: ProviderSecrets
    private var refreshing: [String: Task<ChatGPTRegistration, Error>] = [:]
    public init(secrets: ProviderSecrets = ProviderSecrets()) { self.secrets = secrets }
    private func records() throws -> [String: ChatGPTRegistration] {
        guard let data = try secrets.read("chatgpt.accounts") else { return [:] }
        return try JSONDecoder().decode([String: ChatGPTRegistration].self, from: data)
    }
    private func save(_ records: [String: ChatGPTRegistration]) throws {
        try secrets.write(JSONEncoder().encode(records), account: "chatgpt.accounts")
    }
    public func accounts() throws -> [ChatGPTAccountInfo] { try records().values.map(\.info).sorted { $0.label < $1.label } }
    public func begin(redirectURI: String, accountID: String?) throws -> ChatGPTLoginAttempt {
        let existing = try accountID.flatMap { try records()[$0] }
        let hostID: String
        if let data = try secrets.read("chatgpt.hostID"), let value = String(data: data, encoding: .utf8) { hostID = value }
        else { hostID = "urn:uuid:" + UUID().uuidString.lowercased(); try secrets.write(Data(hostID.utf8), account: "chatgpt.hostID") }
        let state = try OAuthSecurity.randomValue(), nonce = try OAuthSecurity.randomValue(), verifier = try OAuthSecurity.randomValue()
        let clientID = existing?.clientID ?? "dynamic_agent_client"
        let url = try OAuthSecurity.authorizationURL(clientID: clientID, hostID: hostID, redirectURI: redirectURI,
            state: state, nonce: nonce, verifier: verifier, idTokenHint: existing?.idToken)
        return .init(authorizationURL: url, state: state, verifier: verifier, nonce: nonce,
            redirectURI: redirectURI, clientID: clientID, expectedSubject: existing?.subject)
    }
    public func complete(_ attempt: ChatGPTLoginAttempt, callbackURL: URL) async throws -> ChatGPTAccountInfo {
        guard URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.port == URLComponents(string: attempt.redirectURI)?.port else {
            throw ProviderError.signIn("The callback address changed during sign-in.")
        }
        let callback = try OAuthSecurity.callbackParameters(callbackURL, expectedState: attempt.state,
            returningClientID: attempt.clientID == "dynamic_agent_client" ? nil : attempt.clientID)
        let response = try await Self.exchange(["grant_type": "authorization_code", "client_id": callback.clientID,
            "code": callback.code, "code_verifier": attempt.verifier, "redirect_uri": attempt.redirectURI, "resource": "https://api.openai.com/v1"])
        guard let idToken = response.id_token else { throw ProviderError.signIn("ChatGPT did not return an identity token.") }
        let jwks = try await ProviderHTTP.data(for: URLRequest(url: URL(string: "https://auth.openai.com/.well-known/jwks.json")!))
        let identity = try OpenAIIdentityValidator.verify(token: idToken, jwksData: jwks, clientID: callback.clientID, nonce: attempt.nonce)
        guard attempt.expectedSubject == nil || identity.subject == attempt.expectedSubject else {
            throw ProviderError.signIn("This is a different ChatGPT account. Use Add account to register it separately.")
        }
        let record = ChatGPTRegistration(clientID: callback.clientID, subject: identity.subject, email: identity.email,
            accessToken: response.access_token, refreshToken: response.refresh_token, idToken: idToken,
            expiresAt: Date().addingTimeInterval(response.expires_in), scopes: (response.scope ?? "").split(separator: " ").map(String.init))
        try Task.checkCancellation()
        var records = try records()
        if let prior = records[record.clientID], prior.subject != record.subject {
            throw ProviderError.signIn("This registration belongs to another saved account. No credentials were replaced.")
        }
        records[record.clientID] = record; try save(records)
        return record.info
    }
    public func accessToken(accountID: String) async throws -> String {
        guard let current = try records()[accountID], current.accessToken != nil else { throw ProviderError.signIn("Continue with ChatGPT in Organization Settings to connect your account.") }
        guard current.info.hasPlanAccess else { throw ProviderError.signIn("This connection does not have ChatGPT plan permission. Reconnect and allow plan usage in the browser.") }
        if current.expiresAt > Date().addingTimeInterval(90), let token = current.accessToken { return token }
        if let pending = refreshing[accountID] {
            let renewed = try await pending.value
            guard try records()[accountID]?.accessToken != nil, renewed.info.hasPlanAccess, let token = renewed.accessToken else { throw CancellationError() }
            return token
        }
        let task = Task { try await Self.renew(current) }
        refreshing[accountID] = task
        defer { refreshing[accountID] = nil }
        let renewed = try await task.value
        var records = try records()
        guard records[accountID]?.refreshToken == current.refreshToken else { throw CancellationError() }
        records[accountID] = renewed; try save(records)
        guard renewed.info.hasPlanAccess, let token = renewed.accessToken else { throw ProviderError.uploadNotApproved }
        return token
    }
    public func signOut(accountID: String) async throws -> Bool {
        guard var record = try records()[accountID] else { return true }
        var revoked = record.refreshToken == nil
        if let refreshToken = record.refreshToken {
            var request = URLRequest(url: URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!)
            request.httpMethod = "POST"; request.timeoutInterval = 15
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = ProviderHTTP.form(["token": refreshToken, "token_type_hint": "refresh_token", "client_id": record.clientID])
            for index in 0..<2 {
                do { _ = try await ProviderHTTP.data(for: request); revoked = true; break }
                catch { if index == 0 { try? await Task.sleep(for: .milliseconds(500)) } }
            }
        }
        var records = try records()
        guard records[accountID]?.refreshToken == record.refreshToken else { throw CancellationError() }
        record.accessToken = nil; record.refreshToken = nil; record.idToken = nil; record.scopes = []
        records[accountID] = record; try save(records)
        return revoked
    }
    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String?
        let id_token: String?
        let expires_in: Double
        let scope: String?
    }
    private static func exchange(_ form: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://auth.openai.com/api/accounts/oauth/token")!)
        request.httpMethod = "POST"; request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = ProviderHTTP.form(form)
        return try JSONDecoder().decode(TokenResponse.self, from: await ProviderHTTP.data(for: request))
    }
    private static func renew(_ old: ChatGPTRegistration) async throws -> ChatGPTRegistration {
        guard let refresh = old.refreshToken else { throw ProviderError.signIn("Your ChatGPT connection has expired. Reconnect in Organization Settings.") }
        let response = try await exchange(["grant_type": "refresh_token", "client_id": old.clientID,
            "refresh_token": refresh, "resource": "https://api.openai.com/v1"])
        var record = old
        if let token = response.id_token {
            let jwks = try await ProviderHTTP.data(for: URLRequest(url: URL(string: "https://auth.openai.com/.well-known/jwks.json")!))
            let identity = try OpenAIIdentityValidator.verify(token: token, jwksData: jwks, clientID: old.clientID, nonce: nil)
            guard identity.subject == old.subject else { throw ProviderError.signIn("The refreshed ChatGPT identity changed. Reconnect your account.") }
            record.idToken = token; record.email = identity.email
        }
        record.accessToken = response.access_token
        record.refreshToken = response.refresh_token ?? old.refreshToken
        record.expiresAt = Date().addingTimeInterval(response.expires_in)
        if let scope = response.scope { record.scopes = scope.split(separator: " ").map(String.init) }
        return record
    }
}
