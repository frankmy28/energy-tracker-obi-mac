import Foundation

/// Request builders for the unofficial heyOBI backend. See docs/api-notes.md.
enum ObiEndpoints {
    static let authBaseURL = URL(string: "https://www.obi.de/regi/auth/api/public")!
    static let energyBaseURL = URL(string: "https://energy-tracking-backend.prod-eks.dbs.obi.solutions")!

    /// Client identification for all energy-backend (data) calls.
    static let userAgent = "ObiEnergyTrackerMac/1.0 (personal, non-commercial)"
    /// The login endpoint answers 404 to any other User-Agent (verified 2026-12-13), so the login
    /// request alone sends the heyOBI app's value, as the reference Bruno collection does.
    static let loginUserAgent = "heyOBI APP / Android Phone 30"

    enum Accept {
        static let user = "application/vnd.obi.companion.energy-tracking.user.v1+json"
        static let historicalRecord = "application/vnd.obi.companion.energy-tracking.historical-record.v1+json"
    }

    static func login(email: String, password: String, country: String) throws -> URLRequest {
        var request = URLRequest(url: authBaseURL.appendingPathComponent("login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("b2c", forHTTPHeaderField: "x-app-type")
        request.setValue("de-DE", forHTTPHeaderField: "x-obi-locale")
        request.setValue(loginUserAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(["email": email, "password": password, "country": country])
        return request
    }

    static func user(userId: String, token: String) -> URLRequest {
        let url = energyBaseURL.appendingPathComponent("users").appendingPathComponent(userId)
        return authorized(URLRequest(url: url), token: token, accept: Accept.user)
    }

    static func meter(bridgeId: String, deviceId: String, start: Date, minutes: Int, token: String) -> URLRequest {
        let url = energyBaseURL
            .appendingPathComponent("historical-data")
            .appendingPathComponent(bridgeId)
            .appendingPathComponent(deviceId)
            .appendingPathComponent("meter")
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "duration", value: duration(start: start, minutes: minutes)),
            URLQueryItem(name: "measures", value: "energy,negative_energy"),
        ]
        return authorized(URLRequest(url: components.url!), token: token, accept: Accept.historicalRecord)
    }

    /// ISO-8601 interval `<start>/PT<minutes>M`, start as `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`.
    static func duration(start: Date, minutes: Int) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return "\(formatter.string(from: start))/PT\(max(1, minutes))M"
    }

    private static func authorized(_ request: URLRequest, token: String, accept: String) -> URLRequest {
        var request = request
        request.httpMethod = "GET"
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }
}
