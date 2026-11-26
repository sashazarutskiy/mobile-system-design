import Foundation

/// Transport adapters classify errors before consulting the policy.
enum RetryFailure: Sendable {
    case transient, permanent, cancelled
}

struct RetryPolicy: Sendable {
    let maxRetries: Int

    init(maxRetries: Int = 2) {
        precondition((0...10).contains(maxRetries))
        self.maxRetries = maxRetries
    }

    /// retryIndex is zero for the first retry after the initial failure.
    func delay(failure: RetryFailure, retryIndex: Int, allowsRetry: Bool) -> Duration? {
        guard allowsRetry, retryIndex >= 0, retryIndex < maxRetries else { return nil }
        guard case .transient = failure else { return nil }
        let ceiling = min(8.0, pow(2.0, Double(retryIndex)))
        return .seconds(Double.random(in: 0.0...ceiling))
    }
}

/// Transport-independent retry mechanism; callers opt in per operation.
struct RequestExecutor: Sendable {
    let policy: RetryPolicy

    func execute<T: Sendable>(
        allowsRetry: Bool = false,
        classify: @Sendable (any Error) -> RetryFailure,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        var retryIndex = 0
        while true {
            try Task.checkCancellation()
            do { return try await operation() }
            catch {
                try Task.checkCancellation()
                guard let delay = policy.delay(failure: classify(error), retryIndex: retryIndex, allowsRetry: allowsRetry) else { throw error }
                retryIndex += 1
                try await Task.sleep(for: delay)
            }
        }
    }
}
