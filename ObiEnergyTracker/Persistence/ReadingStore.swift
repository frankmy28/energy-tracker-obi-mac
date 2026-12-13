import Foundation
import SwiftData

/// Where the polling service puts new readings. Mocked in tests.
protocol ReadingSink: Sendable {
    func latestTimestamp(deviceId: String) async -> Date?
    func insert(_ snapshots: [ReadingSnapshot]) async throws -> Int
}

/// SwiftData store on the main context, so `@Query` views refresh immediately.
@MainActor
final class SwiftDataReadingStore: ReadingSink {
    let container: ModelContainer
    private var context: ModelContext { container.mainContext }

    init(container: ModelContainer) {
        self.container = container
    }

    static func makeContainer(inMemory: Bool) throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: Reading.self, configurations: configuration)
    }

    func latestTimestamp(deviceId: String) async -> Date? {
        latestReading(deviceId: deviceId)?.timestamp
    }

    func latestReading(deviceId: String? = nil) -> Reading? {
        var descriptor = FetchDescriptor<Reading>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        if let deviceId { descriptor.predicate = #Predicate { $0.deviceId == deviceId } }
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    func oldestReading() -> Reading? {
        var descriptor = FetchDescriptor<Reading>(sortBy: [SortDescriptor(\.timestamp)])
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Inserts only readings whose (device, timestamp) is not stored yet. Returns how many were added.
    func insert(_ snapshots: [ReadingSnapshot]) async throws -> Int {
        guard let first = snapshots.min(by: { $0.timestamp < $1.timestamp }),
              let last = snapshots.max(by: { $0.timestamp < $1.timestamp }) else { return 0 }
        let deviceIds = Set(snapshots.map(\.deviceId))
        var existing = Set<String>()
        for deviceId in deviceIds {
            let from = first.timestamp, to = last.timestamp
            let descriptor = FetchDescriptor<Reading>(predicate: #Predicate {
                $0.deviceId == deviceId && $0.timestamp >= from && $0.timestamp <= to
            })
            existing.formUnion(try context.fetch(descriptor).map(\.key))
        }
        let new = ReadingDeduplicator.newSnapshots(snapshots, existingKeys: existing)
        for snapshot in new { context.insert(Reading(snapshot: snapshot)) }
        if context.hasChanges { try context.save() }
        Log.store.info("Stored \(new.count, privacy: .public) of \(snapshots.count, privacy: .public) readings")
        return new.count
    }

    func allReadings() throws -> [Reading] {
        try context.fetch(FetchDescriptor<Reading>(sortBy: [SortDescriptor(\.timestamp)]))
    }
}
