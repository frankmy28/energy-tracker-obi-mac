import Foundation
import Observation

/// One OAuth sign-in attempt: PKCE and `state` for the login page, then the code exchange.
@MainActor
@Observable
final class OAuthLoginViewModel {
    enum Phase: Equatable {
        case loading
        case ready
        case exchanging
        case failed(String)
        case done
    }

    private(set) var phase: Phase = .loading
    /// Host of the page shown, so the user can see they are on OBI's login server.
    var currentHost: String?

    @ObservationIgnored private let pkce: PKCE
    @ObservationIgnored private let state: String
    let authorizationURL: URL

    init(pkce: PKCE = PKCE(), state: String = PKCE.randomString(byteCount: 16)) {
        self.pkce = pkce
        self.state = state
        self.authorizationURL = OAuthClient.authorizationURL(state: state, challenge: pkce.challenge)
    }

    func pageLoaded(host: String?) {
        currentHost = host
        if phase == .loading { phase = .ready }
    }

    func pageFailed(_ message: String) {
        phase = .failed(message)
    }

    /// Handles the intercepted redirect: checks `state`, exchanges the code and signs in.
    func handleRedirect(_ url: URL, exchange: (String, String) async throws -> OAuthTokens, signIn: (OAuthTokens) throws -> Void) async {
        guard phase != .exchanging, phase != .done else { return }
        phase = .exchanging
        do {
            let code = try OAuthCallback.parse(url: url, expectedState: state)
            let tokens = try await exchange(code, pkce.verifier)
            try signIn(tokens)
            Log.auth.info("OAuth sign-in succeeded")
            phase = .done
        } catch {
            Log.auth.error("OAuth sign-in failed: \(error.localizedDescription, privacy: .public)")
            phase = .failed(error.localizedDescription)
        }
    }
}
