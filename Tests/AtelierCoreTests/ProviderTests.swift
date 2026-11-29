import Foundation
import Testing
import Security
@testable import AtelierCore

@Test func legacyAutomationSettingsKeepLocalProviderAndNoCloudPermission() throws {
    var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(AutomationSettings())) as? [String: Any])
    for key in ["apiConnections", "chatGPTAccountID", "chatGPTModel", "allowChatGPTImageUploads"] { old.removeValue(forKey: key) }
    let restored = try JSONDecoder().decode(AutomationSettings.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(restored.engine == .ollama)
    #expect(restored.allowChatGPTImageUploads != true)
    #expect(!restored.connection(for: .openAI).uploadsApproved(for: .openAI))
}

@Test func endpointsAndPermissionsCannotFollowProviderChanges() throws {
    var connection = APIConnectionSettings(model: "vision", baseURL: "https://example.test/v1/")
    connection.approvedImageDestination = try connection.endpoint(for: .compatible).absoluteString
    let firstID = try connection.credentialID(for: .compatible)
    #expect(connection.uploadsApproved(for: .compatible))
    connection.baseURL = "https://other.example.test/v1"
    #expect(!connection.uploadsApproved(for: .compatible))
    #expect(try connection.credentialID(for: .compatible) != firstID)
    for url in ["http://example.test/v1", "https://user:password@example.test/v1", "https://example.test/v1?key=secret", "https://example.test/v1#fragment"] {
        let invalid = APIConnectionSettings(model: "vision", baseURL: url)
        #expect(throws: ProviderError.self) { try invalid.endpoint(for: .compatible) }
    }
    #expect(try APIConnectionSettings(model: "vision", baseURL: "http://127.0.0.1:1234/v1").endpoint(for: .compatible).host == "127.0.0.1")
    #expect(try connection.endpoint(for: .openAI).host == "api.openai.com")
}

private func apiSettings(_ engine: AnalysisEngine) throws -> AutomationSettings {
    var settings = AutomationSettings(); settings.engine = engine
    if engine == .chatGPT { settings.allowChatGPTImageUploads = true; settings.chatGPTModel = "account-model" }
    else {
        var connection = engine == .compatible ? APIConnectionSettings(model: "vision", baseURL: "https://example.test/v1") : .defaults(for: engine)
        connection.approvedImageDestination = try connection.endpoint(for: engine).absoluteString
        connection.workspaceID = "wrkspc_fixture"
        settings.setConnection(connection, for: engine)
    }
    return settings
}

@Test func providerWireFormatsKeepCredentialsOutOfBodiesAndUseCorrectImageInputs() throws {
    let image = Data([1, 2, 3])
    for engine in [AnalysisEngine.openAI, .anthropic, .compatible, .chatGPT] {
        let settings = try apiSettings(engine)
        let request = try RemoteVisionClient.request(image: image, settings: settings, credential: "fixture-credential")
        let bodyData = try #require(request.httpBody)
        let text = String(decoding: bodyData, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        #expect(!text.contains("fixture-credential"))
        #expect(!request.url!.absoluteString.contains("fixture-credential"))
        let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        if engine == .anthropic {
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "fixture-credential")
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
            #expect(request.value(forHTTPHeaderField: "anthropic-workspace-id") == "wrkspc_fixture")
            #expect(request.url?.path == "/v1/messages")
            #expect(text.contains("image/jpeg") && text.contains("output_config"))
        } else {
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-credential")
            #expect(text.contains("data:image/jpeg;base64,AQID"))
        }
        if engine == .chatGPT {
            #expect(body["store"] as? Bool == false && body["stream"] as? Bool == true)
            #expect(body["max_output_tokens"] == nil && body["temperature"] == nil && body["previous_response_id"] == nil)
            #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        }
    }
    var unapproved = AutomationSettings(); unapproved.engine = .openAI
    #expect(throws: ProviderError.self) { try RemoteVisionClient.request(image: image, settings: unapproved, credential: "fixture") }
}

@Test func providerResponsesDecodeAndRejectIncompleteResults() throws {
    let content = "{\"description\":\"A green graphic.\",\"tags\":[\"green\",\"graphic\"],\"category\":\"Design & illustration\"}"
    let openAI: [String: Any] = ["status": "completed", "output": [["content": [["type": "output_text", "text": content]]]]]
    let claude: [String: Any] = ["stop_reason": "end_turn", "content": [["type": "text", "text": content]]]
    let compatible: [String: Any] = ["choices": [["finish_reason": "stop", "message": ["content": content]]]]
    for (engine, payload) in [(AnalysisEngine.openAI, openAI), (.anthropic, claude), (.compatible, compatible), (.chatGPT, openAI)] {
        let result = try RemoteVisionClient.decode(data: JSONSerialization.data(withJSONObject: payload), settings: apiSettings(engine))
        #expect(result.generatedTags == ["green", "graphic"])
        #expect(result.generatedCategory == "Design & illustration")
        #expect(result.engine.contains(engine.title))
    }
    let incomplete: [String: Any] = ["status": "incomplete", "output": [["content": [["type": "output_text", "text": content]]]]]
    #expect(throws: ProviderError.self) { try RemoteVisionClient.decode(data: JSONSerialization.data(withJSONObject: incomplete), settings: apiSettings(.openAI)) }
}

@Test func streamedDeltasRequireACompletedTerminalEvent() throws {
    var stream = ResponsesEventCollector()
    #expect(try stream.consume(line: "data: {\"type\":\"response.output_text.delta\",\"delta\":\"partial\"}") == nil)
    #expect(try stream.consume(line: "") == nil)
    #expect(try stream.consume(line: "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\",\"output\":[]}}") == nil)
    let completed = try #require(try stream.consume(line: ""))
    #expect(String(decoding: completed, as: UTF8.self).contains("completed"))
    var failed = ResponsesEventCollector()
    _ = try failed.consume(line: "data: {\"type\":\"response.failed\",\"response\":{\"error\":{\"code\":\"subscription_sharing_usage_limit_exceeded\"}}}")
    #expect(throws: ProviderError.self) { try failed.consume(line: "") }
}

@Test func oauthUsesPKCEAndAppRegistrationWithoutAClientSecret() throws {
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    #expect(OAuthSecurity.challenge(for: verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    let url = try OAuthSecurity.authorizationURL(clientID: "dynamic_agent_client", hostID: "urn:uuid:fixture",
        redirectURI: "http://127.0.0.1:12345/auth/callback", state: "state", nonce: "nonce", verifier: verifier)
    let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    let values = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    #expect(parts.host == "auth.openai.com")
    #expect(values["agent_name_hint"] == "Atelier")
    #expect(values["client_secret"] == nil && values["code_verifier"] == nil)
    #expect(values["scope"]?.contains("chatgpt.tokens.use.direct") == true)
    #expect(values["code_challenge_method"] == "S256")
}

@Test func oauthRejectsWrongStateMissingRegistrationAndAccountReplacement() throws {
    let valid = URL(string: "http://127.0.0.1:12345/auth/callback?state=expected&code=code&client_id=oaiapp_fixture")!
    #expect(try OAuthSecurity.callbackParameters(valid, expectedState: "expected", returningClientID: nil).clientID == "oaiapp_fixture")
    #expect(throws: ProviderError.self) { try OAuthSecurity.callbackParameters(valid, expectedState: "wrong", returningClientID: nil) }
    #expect(throws: ProviderError.self) { try OAuthSecurity.callbackParameters(valid, expectedState: "expected", returningClientID: "another-account") }
    let missing = URL(string: "http://127.0.0.1:12345/auth/callback?state=expected&code=code")!
    #expect(throws: ProviderError.self) { try OAuthSecurity.callbackParameters(missing, expectedState: "expected", returningClientID: nil) }
    let duplicate = URL(string: "http://127.0.0.1:12345/auth/callback?state=expected&state=expected&code=code&client_id=abc")!
    #expect(throws: ProviderError.self) { try OAuthSecurity.callbackParameters(duplicate, expectedState: "expected", returningClientID: nil) }
}

private func signedIdentityFixture(expiration: Double = Date().addingTimeInterval(3600).timeIntervalSince1970) throws -> (token: String, jwks: Data) {
    let key = try #require(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
    let publicKey = try #require(SecKeyCopyPublicKey(key))
    let der = Array(try #require(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data)
    var position = 0
    func length() -> Int {
        let byte = Int(der[position]); position += 1
        if byte < 128 { return byte }
        var count = 0
        for _ in 0..<(byte & 127) { count = count * 256 + Int(der[position]); position += 1 }
        return count
    }
    position += 1; _ = length()
    position += 1; let modulusLength = length()
    let modulus = Data(der[position..<(position + modulusLength)].drop(while: { $0 == 0 })); position += modulusLength
    position += 1; let exponentLength = length(); let exponent = Data(der[position..<(position + exponentLength)])
    let jwks = try JSONSerialization.data(withJSONObject: ["keys": [["kid": "fixture", "kty": "RSA", "n": OAuthSecurity.base64URL(modulus), "e": OAuthSecurity.base64URL(exponent)]]])
    let header = OAuthSecurity.base64URL(try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "fixture"]))
    let claims = OAuthSecurity.base64URL(try JSONSerialization.data(withJSONObject: ["iss": "https://auth.openai.com", "aud": "fixture-client", "sub": "fixture-subject", "nonce": "fixture-nonce", "exp": expiration]))
    let message = header + "." + claims
    let signature = try #require(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(message.utf8) as CFData, nil)) as Data
    return (message + "." + OAuthSecurity.base64URL(signature), jwks)
}

@Test func oidcValidatesRSASignatureNonceAudienceAndExpiration() throws {
    let fixture = try signedIdentityFixture()
    let identity = try OpenAIIdentityValidator.verify(token: fixture.token, jwksData: fixture.jwks, clientID: "fixture-client", nonce: "fixture-nonce")
    #expect(identity.subject == "fixture-subject")
    #expect(throws: ProviderError.self) { try OpenAIIdentityValidator.verify(token: fixture.token, jwksData: fixture.jwks, clientID: "wrong", nonce: "fixture-nonce") }
    #expect(throws: ProviderError.self) { try OpenAIIdentityValidator.verify(token: fixture.token, jwksData: fixture.jwks, clientID: "fixture-client", nonce: "wrong") }
    let expired = try signedIdentityFixture(expiration: Date().addingTimeInterval(-30).timeIntervalSince1970)
    #expect(throws: ProviderError.self) { try OpenAIIdentityValidator.verify(token: expired.token, jwksData: expired.jwks, clientID: "fixture-client", nonce: "fixture-nonce") }
    let tampered = fixture.token.dropLast(8) + "AAAAAAAA"
    #expect(throws: ProviderError.self) { try OpenAIIdentityValidator.verify(token: String(tampered), jwksData: fixture.jwks, clientID: "fixture-client", nonce: "fixture-nonce") }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["ATELIER_RUN_KEYCHAIN_TESTS"] == "1"))
func keychainCredentialsRoundTripWithoutLibraryStorage() throws {
    let secrets = ProviderSecrets(service: "app.atelier.tests." + UUID().uuidString)
    defer { try? secrets.remove("fixture") }
    try secrets.write(Data("synthetic-test-value".utf8), account: "fixture")
    #expect(try secrets.read("fixture") == Data("synthetic-test-value".utf8))
    try secrets.remove("fixture")
    #expect(try secrets.read("fixture") == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["ATELIER_RUN_LOOPBACK_TESTS"] == "1"))
@MainActor func loopbackListenerRejectsWrongStateThenAcceptsTheRightCallback() async throws {
    let listener = try OAuthLoopbackListener()
    defer { listener.stop() }
    let port = try await listener.start()
    listener.expectedState = "expected"
    let bad = URL(string: "http://127.0.0.1:\(port)/auth/callback?state=wrong&code=fixture")!
    let (_, rejected) = try await URLSession.shared.data(from: bad)
    #expect((rejected as? HTTPURLResponse)?.statusCode == 400)
    let good = URL(string: "http://127.0.0.1:\(port)/auth/callback?state=expected&code=fixture&client_id=oaiapp_fixture")!
    let (_, accepted) = try await URLSession.shared.data(from: good)
    #expect((accepted as? HTTPURLResponse)?.statusCode == 200)
    let callback = try await listener.callback()
    #expect(callback == good)
}
