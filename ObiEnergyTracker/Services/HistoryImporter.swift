import Foundation

struct HistoryImportProgress: Sendable, Equatable {
    /// Start of the oldest chunk fetched so far.
    let reachedDate: Date
    let insertedSoFar: Int
}

struct HistoryImportResult: Sendable, Equatable {
    let inserted: Int
    let reachedDate: Date
    /// True when the import stopped early because several chunks in a row were empty.
    let stoppedAtEmptyHistory: Bool
}

/// Fetches older meter data backwards in fixed chunks, from `before` down to `from`.
struct HistoryImporter: Sendable {
    /// Chunk size; the reference integration's longest request is 30 days.
    static let chunk: TimeInterval = 30 * 24 * 3600
    /// Stop after this many consecutive chunks without records (sensor not installed yet).
    static let maxEmptyChunks = 3

    let source: EnergyDataSource
    let sink: ReadingSink
    var backoff = BackoffPolicy()
    var sleep: Sleeper = Retry.taskSleep

    func importHistory(
        from: Date,
        before: Date,
        progress: @Sendable (HistoryImportProgress) async -> Void = { _ in }
    ) async throws -> HistoryImportResult {
        let device = try await Retry.run(policy: backoff, sleep: sleep) { try await source.fetchDeviceStatus() }
        var end = before
        var inserted = 0
        var emptyInARow = 0
        while end > from {
            try Task.checkCancellation()
            let start = max(from, end.addingTimeInterval(-Self.chunk))
            let minutes = Int((end.timeIntervalSince(start) / 60).rounded(.up))
            let records = try await Retry.run(policy: backoff, sleep: sleep) {
                try await source.fetchMeterRecords(bridgeId: device.bridgeId, deviceId: device.deviceId, start: start, minutes: minutes)
            }
            let snapshots = SnapshotBuilder.build(records: records, device: device, attachStatus: false)
            inserted += try await sink.insert(snapshots)
            Log.polling.info("History chunk from \(start, privacy: .public): \(records.count, privacy: .public) records")
            await progress(HistoryImportProgress(reachedDate: start, insertedSoFar: inserted))

            emptyInARow = records.isEmpty ? emptyInARow + 1 : 0
            end = start
            if emptyInARow >= Self.maxEmptyChunks {
                return HistoryImportResult(inserted: inserted, reachedDate: end, stoppedAtEmptyHistory: true)
            }
        }
        return HistoryImportResult(inserted: inserted, reachedDate: end, stoppedAtEmptyHistory: false)
    }
}
