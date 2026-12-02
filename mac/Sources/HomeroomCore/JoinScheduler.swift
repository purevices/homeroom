import Foundation

/// Tracks auto-join attempts for the current class so a transient failure is
/// retried a few times instead of disabling the class for the rest of the day.
public final class JoinScheduler {
    public static let maxAttempts = 4
    public static let retryDelay: TimeInterval = 30

    private var key: String?
    private var attemptedAt = Date.distantPast
    private var attempts = 0

    public init() {}

    public func shouldAttempt(_ period: Period?, now: Date, opened: Bool) -> Bool {
        guard let period, !opened else { return false }
        if key != period.key { return true }
        return attempts < Self.maxAttempts && now >= attemptedAt.addingTimeInterval(Self.retryDelay)
    }

    @discardableResult
    public func recordAttempt(_ period: Period?, now: Date) -> Int {
        guard let period else { return 0 }
        if key != period.key {
            key = period.key
            attempts = 0
        }
        attempts += 1
        attemptedAt = now
        return attempts
    }

    public func attempts(for period: Period?) -> Int {
        guard let period, key == period.key else { return 0 }
        return attempts
    }

    public func reset() {
        key = nil
        attempts = 0
        attemptedAt = Date.distantPast
    }
}
