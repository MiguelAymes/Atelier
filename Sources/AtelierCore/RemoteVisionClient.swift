import Foundation

public struct ProviderModel: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
}

public struct RemoteVisionClient: Sendable {
    private let session: URLSession
    public init(session: URLSession = ProviderHTTP.session) { self.session = session }

    public func models(engine: AnalysisEngine, connection: APIConnectionSettings, credential: String) async throws -> [ProviderModel] {
        let endpoint = engine == .chatGPT ? URL(string: "https://api.openai.com/v1")! : try connection.endpoint(for: engine)
        var request = URLRequest(url: endpoint.appendingPathComponent("models"))
        request.timeoutInterval = 20
        Self.authorize(&request, engine: engine, credential: credential, workspaceID: connection.workspaceID)
        let data = try await ProviderHTTP.data(for: request, session: session)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ProviderError.invalidResponse }
        if engine == .chatGPT {
            guard let models = object["models"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
            return models.filter { $0["visibility"] as? String == "list" }.compactMap {
                guard let slug = $0["slug"] as? String else { return nil }
                return ProviderModel(id: slug, name: $0["display_name"] as? String ?? slug)
            }
        }
        guard let models = object["data"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
        return models.compactMap {
            guard let id = $0["id"] as? String else { return nil }
            return ProviderModel(id: id, name: $0["display_name"] as? String ?? id)
        }.sorted { $0.name < $1.name }
    }

    public static func request(image: Data, settings: AutomationSettings, credential: String) throws -> URLRequest {
        let engine = settings.engine
        let connection = settings.connection(for: engine)
        let isChatGPT = engine == .chatGPT
        guard isChatGPT ? settings.allowChatGPTImageUploads == true : connection.uploadsApproved(for: engine) else { throw ProviderError.uploadNotApproved }
        guard !credential.isEmpty else { throw ProviderError.missingKey }
        let model = (isChatGPT ? settings.chatGPTModel : connection.model)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !model.isEmpty else { throw ProviderError.missingModel }
        let base = isChatGPT ? URL(string: "https://api.openai.com/v1")! : try connection.endpoint(for: engine)
        let prompt = OrganizationPrompt.text(settings)
        let schema = OrganizationPrompt.schema(settings)
        let imageString = image.base64EncodedString()
        var body: [String: Any]
        let route: String
        switch engine {
        case .openAI, .chatGPT:
            route = "responses"
            body = ["model": model, "store": false, "stream": isChatGPT,
                "input": [["role": "user", "content": [["type": "input_text", "text": prompt],
                    ["type": "input_image", "image_url": "data:image/jpeg;base64," + imageString]]]],
                "text": ["format": ["type": "json_schema", "name": "asset_organization", "strict": true, "schema": schema]]]
            if !isChatGPT { body["max_output_tokens"] = 2048 }
        case .anthropic:
            route = "messages"
            body = ["model": model, "max_tokens": 2048,
                "messages": [["role": "user", "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": imageString]],
                    ["type": "text", "text": prompt]]]],
                "output_config": ["format": ["type": "json_schema", "schema": schema]]]
        case .compatible:
            route = "chat/completions"
            body = ["model": model, "stream": false, "max_tokens": 1024,
                "messages": [["role": "user", "content": [["type": "text", "text": prompt],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + imageString]]]]],
                "response_format": ["type": "json_schema", "json_schema": ["name": "asset_organization", "strict": true, "schema": schema]]]
        default: throw ProviderError.invalidEndpoint
        }
        var request = URLRequest(url: base.appendingPathComponent(route))
        request.httpMethod = "POST"; request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request, engine: engine, credential: credential, workspaceID: connection.workspaceID)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public func analyze(image: Data, settings: AutomationSettings, credential: String) async throws -> AssetAnalysis {
        let request = try Self.request(image: image, settings: settings, credential: credential)
        let data: Data
        if settings.engine == .chatGPT {
            data = try await streamCompletedResponse(request)
        } else { data = try await ProviderHTTP.data(for: request, session: session) }
        return try Self.decode(data: data, settings: settings)
    }

    public static func decode(data: Data, settings: AutomationSettings) throws -> AssetAnalysis {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ProviderError.invalidResponse }
        let text: String
        switch settings.engine {
        case .openAI, .chatGPT:
            if object["status"] as? String == "incomplete" { throw ProviderError.incomplete }
            guard object["status"] == nil || object["status"] as? String == "completed" else { throw ProviderError.invalidResponse }
            let blocks = (object["output"] as? [[String: Any]] ?? []).flatMap { $0["content"] as? [[String: Any]] ?? [] }
            if blocks.contains(where: { $0["type"] as? String == "refusal" }) { throw ProviderError.refused }
            text = blocks.filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined()
        case .anthropic:
            if object["stop_reason"] as? String == "max_tokens" { throw ProviderError.incomplete }
            if object["stop_reason"] as? String == "refusal" { throw ProviderError.refused }
            text = (object["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        case .compatible:
            guard let choice = (object["choices"] as? [[String: Any]])?.first,
                let message = choice["message"] as? [String: Any] else { throw ProviderError.invalidResponse }
            if choice["finish_reason"] as? String == "length" { throw ProviderError.incomplete }
            if message["refusal"] as? String != nil { throw ProviderError.refused }
            text = message["content"] as? String ?? ""
        default: throw ProviderError.invalidResponse
        }
        let model = settings.engine == .chatGPT ? settings.chatGPTModel ?? "" : settings.connection(for: settings.engine).model
        return try OrganizationPrompt.decode(text, engine: settings.engine.title + " · " + model, settings: settings)
    }

    static func authorize(_ request: inout URLRequest, engine: AnalysisEngine, credential: String, workspaceID: String) {
        if engine == .anthropic {
            request.setValue(credential, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            if !workspaceID.isEmpty { request.setValue(workspaceID, forHTTPHeaderField: "anthropic-workspace-id") }
        } else { request.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization") }
    }

    private func streamCompletedResponse(_ request: URLRequest) async throws -> Data {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let response = response as? HTTPURLResponse else { throw ProviderError.invalidResponse }
            guard (200..<300).contains(response.statusCode) else { throw ProviderError.http(response.statusCode) }
            var stream = ResponsesEventCollector()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if let completed = try stream.consume(line: line) { return completed }
            }
            if let completed = try stream.consume(line: "") { return completed }
            throw ProviderError.incomplete
        } catch let error as ProviderError { throw error }
        catch { if Task.isCancelled { throw CancellationError() }; throw ProviderError.network }
    }
}

/// Deltas alone are never accepted as a successful ChatGPT plan response.
public struct ResponsesEventCollector {
    private var dataLines: [String] = []
    private var byteCount = 0
    public init() {}
    public mutating func consume(line: String) throws -> Data? {
        byteCount += line.utf8.count
        guard byteCount < 2_000_000 else { throw ProviderError.invalidResponse }
        if line.hasPrefix("data:") { dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)); return nil }
        guard line.isEmpty && !dataLines.isEmpty else { return nil }
        let payload = dataLines.joined(separator: "\n"); dataLines = []
        if payload == "[DONE]" { return nil }
        guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
            let type = event["type"] as? String else { throw ProviderError.invalidResponse }
        if type == "response.failed" || type == "error" { throw ProviderError.signIn("ChatGPT could not complete the request. Check your plan access and usage limits in ChatGPT settings.") }
        if type == "response.incomplete" { throw ProviderError.incomplete }
        if type == "response.completed" {
            guard let response = event["response"] as? [String: Any], response["status"] as? String == "completed" else { throw ProviderError.incomplete }
            return try JSONSerialization.data(withJSONObject: response)
        }
        return nil
    }
}
