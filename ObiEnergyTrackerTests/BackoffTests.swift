import Foundation
import Testing
@testable import ObiEnergyTracker

/// Records requested sleeps instead of sleeping.
actor SleepRecorder {
    private(set) var delays: [TimeInterval] = []
    func record(_ delay: TimeInterval) { delays.append(delay) }
}

struct BackoffTests {
    @Test func delaysGrowExponentiallyAndAreCapped() {
        let policy = BackoffPolicy(initialDelay: 2, multiplier: 2, maxDelay: 30, maxAttempts: 10, jitter: 0)
        #expect((1...6).map { policy.delay(forRetry: $0, random: 0) } == [2, 4, 8, 16, 30, 30])
    }

    @Test func jitterStaysWithinBoundsAndBelowMax() {
        let policy = BackoffPolicy(initialDelay: 10, multiplier: 2, maxDelay: 100, maxAttempts: 5, jitter: 0.1)
        #expect(policy.delay(forRetry: 1, random: 1) == 11)
        #expect(policy.delay(forRetry: 1, random: -1) == 9)
        #expect(policy.delay(forRetry: 1, random: 5) == 11) // random is clamped
        #expect(policy.delay(forRetry: 10, random: 1) == 100) // never exceeds maxDelay
    }

    @Test func retriesRetryableErrorsThenSucceeds() async throws {
        let recorder = SleepRecorder()
        var calls = 0
        let policy = BackoffPolicy(initialDelay: 1, multiplier: 3, maxDelay: 60, maxAttempts: 5, jitter: 0)
        let value = try await Retry.run(policy: policy, sleep: { await recorder.record($0) }, random: { 0 }) {
            calls += 1
            if calls < 3 { throw URLError(.timedOut) }
            return "ok"
        }
        #expect(value == "ok")
        #expect(calls == 3)
        #expect(await recorder.delays == [1, 3])
    }

    @Test func givesUpAfterMaxAttempts() async {
        let recorder = SleepRecorder()
        var calls = 0
        let policy = BackoffPolicy(initialDelay: 1, multiplier: 2, maxDelay: 60, maxAttempts: 3, jitter: 0)
        await #expect(throws: URLError.self) {
            try await Retry.run(policy: policy, sleep: { await recorder.record($0) }, random: { 0 }) {
                calls += 1
                throw URLError(.notConnectedToInternet)
            }
        }
        #expect(calls == 3)
        #expect(await recorder.delays == [1, 2])
    }

    @Test func doesNotRetryNonRetryableErrors() async {
        let recorder = SleepRecorder()
        var calls = 0
        await #expect(throws: APIError.invalidCredentials) {
            try await Retry.run(policy: BackoffPolicy(), sleep: { await recorder.record($0) }) {
                calls += 1
                throw APIError.invalidCredentials
            }
        }
        #expect(calls == 1)
        #expect(await recorder.delays.isEmpty)
    }

    @Test func retryableClassification() {
        #expect(URLError(.timedOut).isRetryable)
        #expect(!URLError(.cancelled).isRetryable)
        #expect(APIError.http(status: 503).isRetryable)
        #expect(APIError.http(status: 429).isRetryable)
        #expect(!APIError.http(status: 404).isRetryable)
        #expect(!APIError.missingCredentials.isRetryable)
        #expect(!APIError.decoding("x").isRetryable)
    }
}
