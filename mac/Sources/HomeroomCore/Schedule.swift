import Foundation

/// One timetable row in Qatar wall-clock time.
public struct Period: Equatable, Sendable {
    public let subject: String?
    public let start: Date
    public let end: Date

    public init(subject: String?, start: Date, end: Date) {
        self.subject = subject
        self.start = start
        self.end = end
    }

    public var vacant: Bool { subject == nil }

    /// Stable key used by launch and chat history. Matches the Windows edition.
    public var key: String {
        Schedule.keyFormatter.string(from: start)
    }
}

/// The Grade 9 Orosa timetable, kept in Qatar time (UTC+3) regardless of the
/// Mac's local time zone. This mirrors `src/Schedule.cs`.
public enum Schedule {
    public static let defaultCatchUpMinutes = 15
    public static let days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"]
    public static let qatarTimeZone = TimeZone(secondsFromGMT: 3 * 60 * 60)!

    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = qatarTimeZone
        return calendar
    }()

    private static let starts = [420, 480, 550, 610, 670, 760, 820]

    private static let week: [[String?]] = [
        ["Homeroom", "Filipino", "Values Education", "Math", "TLE", "AP", "Science"],
        ["English", "MAPEH", "Filipino", "Science", "TLE", "AP", "Math"],
        [nil, "Math", "Science", "ICT", "English", "MAPEH", "Filipino"],
        ["ICT", "Values Education", nil, "TLE", "Science", "English", "MAPEH"],
        ["ICT", "Filipino", "AP", "Values Education", "MAPEH", "English", "Math"]
    ]

    public static let subjects: [String] = {
        var seen = Set<String>()
        for day in week {
            for subject in day.compactMap({ $0 }) {
                seen.insert(subject)
            }
        }
        return seen.sorted()
    }()

    static let keyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = qatarTimeZone
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = qatarTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    /// The Qatar date key (`yyyy-MM-dd`) for any instant.
    public static func dateKey(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    /// Validates a padded `yyyy-MM-dd` date.
    public static func validDateKey(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 10, let parsed = dateFormatter.date(from: trimmed) else { return false }
        return dateFormatter.string(from: parsed) == trimmed
    }

    /// Parses `H:mm` or `HH:mm` into minutes after midnight. Returns nil for
    /// anything else, including 24:00 and non-padded values.
    public static func parseClock(_ value: String) -> Int? {
        let pieces = value.split(separator: ":", omittingEmptySubsequences: false)
        guard pieces.count == 2,
              (1...2).contains(pieces[0].count),
              pieces[1].count == 2,
              pieces[0].allSatisfy({ $0.isNumber }),
              pieces[1].allSatisfy({ $0.isNumber }),
              let hour = Int(pieces[0]),
              let minute = Int(pieces[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            return nil
        }
        return hour * 60 + minute
    }

    /// Every row on the Qatar weekday containing `date` (including vacancies).
    public static func on(_ date: Date) -> [Period] {
        let dayIndex = calendar.component(.weekday, from: date) - 2
        guard dayIndex >= 0, dayIndex < week.count else { return [] }
        let dayStart = calendar.startOfDay(for: date)
        var periods: [Period] = []
        periods.reserveCapacity(starts.count)
        for (index, minute) in starts.enumerated() {
            guard let start = calendar.date(byAdding: .minute, value: minute, to: dayStart),
                  let end = calendar.date(byAdding: .hour, value: 1, to: start) else {
                continue
            }
            periods.append(Period(subject: week[dayIndex][index], start: start, end: end))
        }
        return periods
    }

    /// The next non-vacant class that starts after `now`. Day offsets are
    /// applied to midnight so evening lookups still reach the next school day.
    public static func next(after now: Date) -> Period? {
        let today = calendar.startOfDay(for: now)
        for offset in 0..<8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            if let period = on(day).first(where: { $0.subject != nil && $0.start > now }) {
                return period
            }
        }
        return nil
    }

    /// The class that is eligible for auto-join right now.
    public static func due(
        now: Date,
        catchUpMinutes: Int = defaultCatchUpMinutes,
        noClassDates: Set<String> = [],
        earlyDismissal: [String: String] = [:]
    ) -> Period? {
        let minutes = min(max(catchUpMinutes, 1), 60)
        let cutoff = cutoff(on: now, earlyDismissal: earlyDismissal)
        return on(now).first { period in
            guard period.subject != nil else { return false }
            if noClassDates.contains(dateKey(period.start)) { return false }
            if let cutoff, !(period.start < cutoff && now < cutoff) { return false }
            return now >= period.start
                && now < period.start.addingTimeInterval(TimeInterval(minutes * 60))
        }
    }

    public static func isSkipped(_ date: Date, noClassDates: Set<String>) -> Bool {
        noClassDates.contains(dateKey(date))
    }

    /// The early-dismissal cutoff for the day, when one is configured.
    public static func cutoff(on date: Date, earlyDismissal: [String: String]) -> Date? {
        guard let raw = earlyDismissal[dateKey(date)]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let minutes = parseClock(raw) else {
            return nil
        }
        return calendar.date(byAdding: .minute, value: minutes, to: calendar.startOfDay(for: date))
    }
}
