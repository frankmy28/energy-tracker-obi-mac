import Foundation
@testable import ObiEnergyTracker

/// Scripted HTTP client: never touches the network.
final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    typealias Handler = (URLRequest) throws -> (status: Int, body: Data)

    private let lock = NSLock()
    private var handler: Handler
    private var _requests: [URLRequest] = []

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var requests: [URLRequest] { lock.withLock { _requests } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let handler = lock.withLock { () -> Handler in
            _requests.append(request)
            return self.handler
        }
        let (status, body) = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (body, response)
    }
}

enum TestJWT {
    /// Builds an unsigned JWT with the given claims (Base64URL, no padding).
    static func make(_ claims: [String: Any]) -> String {
        func encode(_ object: Any) -> String {
            let data = try! JSONSerialization.data(withJSONObject: object)
            return data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return "\(encode(["alg": "HS256", "typ": "JWT"])).\(encode(claims)).signature"
    }
}

final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    func read(account: String) throws -> String? { lock.withLock { values[account] } }
    func save(_ value: String, account: String) throws { lock.withLock { values[account] = value } }
    func delete(account: String) throws { lock.withLock { values[account] = nil } }
}

actor MockSink: ReadingSink {
    private(set) var stored: [ReadingSnapshot] = []

    func latestTimestamp(deviceId: String) async -> Date? {
        stored.filter { $0.deviceId == deviceId }.map(\.timestamp).max()
    }

    func insert(_ snapshots: [ReadingSnapshot]) async throws -> Int {
        let new = ReadingDeduplicator.newSnapshots(snapshots, existingKeys: Set(stored.map(\.dedupKey)))
        stored.append(contentsOf: new)
        return new.count
    }
}

final class MockSource: EnergyDataSource, @unchecked Sendable {
    private let lock = NSLock()
    var device = DeviceStatus(bridgeId: "bridge-1", deviceId: "sensor-1", batteryLevel: 80, isOnline: true,
                              connectionStrength: "-60", lastRecordReceivedAt: nil, rawSensorJSON: "{}")
    var records: [MeterRecord] = []
    /// When set, answers meter requests per window instead of returning `records`.
    var meterHandler: ((Date, Int) -> [MeterRecord])?
    /// Errors thrown by the next calls to fetchDeviceStatus, in order.
    var failures: [Error] = []
    private(set) var meterCalls: [(start: Date, minutes: Int)] = []

    func fetchDeviceStatus() async throws -> DeviceStatus {
        try lock.withLock {
            if !failures.isEmpty { throw failures.removeFirst() }
            return device
        }
    }

    func fetchMeterRecords(bridgeId: String, deviceId: String, start: Date, minutes: Int) async throws -> [MeterRecord] {
        lock.withLock {
            meterCalls.append((start, minutes))
            return meterHandler?(start, minutes) ?? records
        }
    }
}

func date(_ iso: String) -> Date {
    ObiParser.parseDate(iso)!
}

func record(_ measure: String, _ wh: Double, _ iso: String) -> MeterRecord {
    MeterRecord(measure: measure, valueWh: wh, time: date(iso), rawJSON: "{\"measure\":\"\(measure)\",\"value\":\(wh)}")
}
