import Foundation
import AppKit
import Observation
import AtelierCore

@MainActor @Observable
final class ChatGPTLoginFlow {
    var isSigningIn = false
    var status = ""
    var connectedAccount: ChatGPTAccountInfo?
    private var task: Task<Void, Never>?
    private var listener: OAuthLoopbackListener?

    func start(accountID: String?) {
        guard !isSigningIn else { return }
        isSigningIn = true; connectedAccount = nil; status = "Opening secure browser sign-in…"
        task = Task {
            defer { listener?.stop(); listener = nil; isSigningIn = false; task = nil }
            do {
                let listener = try OAuthLoopbackListener()
                self.listener = listener
                let port = try await listener.start()
                let attempt = try await ChatGPTAccounts.shared.begin(redirectURI: "http://127.0.0.1:\(port)/auth/callback", accountID: accountID)
                listener.expectedState = attempt.state
                try Task.checkCancellation()
                guard NSWorkspace.shared.open(attempt.authorizationURL) else { throw ProviderError.signIn("Could not open your browser.") }
                status = "Finish signing in and review Atelier’s permissions in your browser."
                let callback = try await listener.callback()
                try Task.checkCancellation()
                status = "Verifying your ChatGPT connection…"
                let account = try await ChatGPTAccounts.shared.complete(attempt, callbackURL: callback)
                connectedAccount = account
                status = account.hasPlanAccess ? "Connected to ChatGPT. Choose an available model below." : "Signed in, but plan usage was not authorized. Reconnect to allow it."
            } catch {
                status = Task.isCancelled ? "Sign-in cancelled. Your previous connection is unchanged." : error.localizedDescription
            }
        }
    }
    func cancel() { task?.cancel(); listener?.stop() }
}

