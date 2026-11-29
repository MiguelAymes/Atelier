import Foundation
import Network

@MainActor public final class OAuthLoopbackListener {
    private let listener: NWListener
    public var expectedState: String?
    private var ready: CheckedContinuation<UInt16, Error>?
    private var waiter: CheckedContinuation<URL, Error>?
    private var result: Result<URL, Error>?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var timeout: Task<Void, Never>?
    private var port: UInt16?

    public init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }
    public func start() async throws -> UInt16 {
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = self.listener.port?.rawValue { self.port = port; let ready = self.ready; self.ready = nil; ready?.resume(returning: port) }
                case .failed:
                    self.stop(error: ProviderError.signIn("Could not start the local sign-in callback. Check firewall permissions and try again."))
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in self?.receive(connection) }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                ready = continuation
                listener.start(queue: .main)
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(300)) }
                    catch { return }
                    self?.stop(error: ProviderError.signIn("Sign-in timed out. Please start again."))
                }
            }
        } onCancel: { Task { @MainActor [weak self] in self?.stop() } }
    }
    public func callback() async throws -> URL {
        if let result { return try result.get() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter = $0 }
        } onCancel: { Task { @MainActor [weak self] in self?.stop() } }
    }
    public func stop(error: any Error = CancellationError()) {
        timeout?.cancel(); timeout = nil
        listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections = [:]
        let ready = ready; self.ready = nil; ready?.resume(throwing: error)
        if result == nil { result = .failure(error) }
        let waiter = waiter; self.waiter = nil; waiter?.resume(throwing: error)
    }
    private func receive(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: .main)
        read(connection, buffer: Data())
    }
    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, complete, error in
            Task { @MainActor [weak self] in
                guard let self else { connection.cancel(); return }
                let data = buffer + (chunk ?? Data())
                guard data.count <= 16384 else { self.respond(connection, status: 400); return }
                if let text = String(data: data, encoding: .utf8), text.contains("\r\n\r\n") {
                    self.handle(connection, request: text)
                } else if complete || error != nil { connection.cancel(); self.connections.removeValue(forKey: ObjectIdentifier(connection)) }
                else { self.read(connection, buffer: data) }
            }
        }
    }
    private func handle(_ connection: NWConnection, request: String) {
        let line = request.components(separatedBy: "\r\n").first?.split(separator: " ").map(String.init) ?? []
        guard line.count == 3, line[0] == "GET", line[1].hasPrefix("/"), let port,
            let url = URL(string: "http://127.0.0.1:\(port)" + line[1]),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.path == "/auth/callback" else {
            respond(connection, status: 404); return
        }
        let states = parts.queryItems?.filter { $0.name == "state" } ?? []
        guard states.count == 1, let expectedState, states.first?.value == expectedState else { respond(connection, status: 400); return }
        respond(connection, status: 200)
        guard result == nil else { return }
        result = .success(url)
        listener.cancel(); timeout?.cancel(); timeout = nil
        let waiter = waiter; self.waiter = nil; waiter?.resume(returning: url)
    }
    private func respond(_ connection: NWConnection, status: Int) {
        let text = status == 200 ? "You can return to Atelier to finish connecting." : "This callback was not accepted. Return to Atelier and try signing in again."
        let body = Data(text.utf8)
        var response = Data("HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Security-Policy: default-src 'none'\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            Task { @MainActor [weak self] in self?.connections.removeValue(forKey: ObjectIdentifier(connection)) }
        })
    }
}
