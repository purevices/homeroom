import Foundation

/// Small UI-free timing rules, kept in sync with the Windows host.
public enum HostPolicy {
    public static let scanTimeout: TimeInterval = 8
    public static let scanAbandon: TimeInterval = 20
    public static let meetingEndGrace: TimeInterval = 120

    public static func scanTimedOut(now: Date, scanStarted: Date) -> Bool {
        now.timeIntervalSince(scanStarted) >= scanTimeout
    }

    public static func scanAbandoned(now: Date, scanStarted: Date) -> Bool {
        now.timeIntervalSince(scanStarted) >= scanAbandon
    }

    public static func shouldCancelJoinAtEnd(now: Date, period: Period?, joiningScheduled: Bool) -> Bool {
        guard let period else { return false }
        return joiningScheduled && now >= period.end
    }

    public static func shouldClearMeeting(
        now: Date,
        period: Period?,
        phase: JoinPhase?,
        phaseChangedAt: Date,
        nowUtc: Date
    ) -> Bool {
        guard let period, now >= period.end else { return false }
        guard phase == .ended || phase == .needsAttention else { return false }
        return nowUtc >= phaseChangedAt.addingTimeInterval(meetingEndGrace)
    }
}
