import Foundation

/// Small UI-free timing rules, kept in sync with the Windows host.
public enum HostPolicy {
    public static let scanTimeout: TimeInterval = 8
    public static let scanAbandon: TimeInterval = 20
    public static let meetingEndGrace: TimeInterval = 120

    /// Hold off idle sleep only around an eligible class, with a saved link.
    /// Looking ahead through due() also checks holidays, dismissal and vacancies.
    public static func shouldStayAwake(now: Date, preferences: Preferences) -> Bool {
        guard preferences.AutoJoin else { return false }
        for time in [now, now.addingTimeInterval(120)] {
            guard let period = Schedule.due(now: time, catchUpMinutes: preferences.CatchUpMinutes,
                                            noClassDates: Set(preferences.NoClassDates),
                                            earlyDismissal: preferences.EarlyDismissal),
                  let subject = period.subject, preferences.link(for: subject) != nil,
                  !preferences.Opened.contains(period.key) else { continue }
            return true
        }
        return false
    }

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
