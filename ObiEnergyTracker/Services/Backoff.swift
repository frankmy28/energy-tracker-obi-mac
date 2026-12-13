import Foundation

/// Exponential backoff: delay(n) = min(maxDelay, initialDelay * multiplier^(n-1)) ± jitter.
struct BackoffPolicy: Sendable, Equatable {
    var initialDelay: TimeInterval = 2
    var multiplier: Double = 2
    var maxDelay: TimeInterval = 120
    /// Total attempts including the first one.
    var maxAttempts: Int = 5
    /// Fraction of the delay to randomise, e.g. 0.1 = ±10 %.
    var jitter: Double = 0.1

    /// Delay before retry number `retry` (1-based). `random` in -1...1 scales the jitter.
    func delay(forRetry retry: Int, random: Double = .random(in: -1...1)) -> TimeInterval {
        let exponent = Double(max(0, retry - 1))
        let base = min(maxDelay, initialDelay * pow(multiplier, exponent))
        let jittered = base * (1 + jitter * min(1, max(-1, random)))
        return max(0, min(maxDelay, jittered))
    }
}

typealias Sleeper = @Sendable (TimeInterval) async throws -> Void

enum Retry {
    static let taskSleep: Sleeper = { seconds in
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    /// Runs `operation`, retrying errors that `isRetryable` accepts with the policy's backoff.
    static func run<T>(
        policy: BackoffPolicy,
        sleep: Sleeper = taskSleep,
        random: @Sendable () -> Double = { .random(in: -1...1) },
        isRetryable: (Error) -> Bool = { $0.isRetryable },
        onRetry: (Int, TimeInterval, Error) -> Void = { _, _, _ in },
        operation: () async throws -> T
    ) async throws -> T {
        var attempt = 1
        while true {
            do {
                return try await operation()
            } catch {
                guard attempt < policy.maxAttempts, isRetryable(error), !Task.isCancelled else { throw error }
                let delay = policy.delay(forRetry: attempt, random: random())
                onRetry(attempt, delay, error)
                try await sleep(delay)
                attempt += 1
            }
        }
    }
}
