import Foundation

/// Abstraction over the network so tests never touch the real API.
protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            // Ephemeral: no cookies, cache or credentials written to disk.
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 120
            self.session = URLSession(configuration: configuration)
        }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        return (data, http)
    }
}

enum APIError: Error, Equatable, LocalizedError {
    case missingCredentials
    case invalidCredentials
    case signInRequired
    case http(status: Int)
    case invalidResponse
    case decoding(String)
    case noBridge
    case noSensor

    var errorDescription: String? {
        switch self {
        case .missingCredentials: String(localized: "Email or password is missing. Open Settings to enter them.")
        case .invalidCredentials: String(localized: "Login was rejected. Check email, password and country.")
        case .signInRequired: String(localized: "Not signed in to OBI, or the sign-in has expired. Open Settings and sign in.")
        case .http(let status): String(localized: "The server answered with HTTP \(status).")
        case .invalidResponse: String(localized: "The server sent an unexpected response.")
        case .decoding(let detail): String(localized: "Could not read the server response (\(detail)).")
        case .noBridge: String(localized: "No OBI bridge is linked to this account.")
        case .noSensor: String(localized: "No sensor is linked to the OBI bridge.")
        }
    }
}

extension Error {
    /// Whether a retry with backoff might succeed: transport errors and transient server errors.
    var isRetryable: Bool {
        if let urlError = self as? URLError {
            return urlError.code != .cancelled && urlError.code != .userAuthenticationRequired
        }
        if let apiError = self as? APIError {
            switch apiError {
            case .http(let status): return status == 408 || status == 429 || (500...599).contains(status)
            case .invalidResponse: return true
            default: return false
            }
        }
        return false
    }
}
