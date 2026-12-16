import Foundation

/// Headless checks for the rules the macOS app depends on. The build script
/// runs these before packaging the DMG.
public enum SelfTest {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public static func run() throws -> String {
        Log.silent = true
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Homeroom-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let monday = Schedule.calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 30, hour: 0, minute: 0, second: 0
        ))!
        let friday = monday.addingTimeInterval(4 * 86_400)
        let filipino = at(monday, hour: 8)

        try check(Schedule.on(monday).count == 7 && Schedule.subjects.count == 10, "schedule and subjects")
        var weekdayClasses = 0
        for offset in 0..<5 {
            weekdayClasses += Schedule.on(monday.addingTimeInterval(TimeInterval(offset) * 86_400))
                .filter { $0.subject != nil }.count
        }
        try check(weekdayClasses == 33, "weekday classes")
        try check(Schedule.next(after: at(monday, hour: 7, minute: 42))?.subject == "Filipino", "Monday next class")

        try check(Schedule.due(now: filipino.addingTimeInterval(-1)) == nil, "start boundary")
        try check(Schedule.due(now: filipino)?.subject == "Filipino", "start boundary")
        try check(Schedule.due(now: filipino.addingTimeInterval(4 * 60 + 59))?.subject == "Filipino", "catch-up boundary")
        try check(Schedule.due(now: filipino.addingTimeInterval(5 * 60))?.subject == "Filipino", "catch-up boundary")
        try check(Schedule.due(now: filipino.addingTimeInterval(14 * 60 + 59))?.subject == "Filipino", "catch-up boundary")
        try check(Schedule.due(now: filipino.addingTimeInterval(15 * 60)) == nil, "catch-up boundary")
        try check(Schedule.due(now: filipino, noClassDates: ["2026-11-30"]) == nil, "no-class date")

        let early = ["2026-11-30": "12:00"]
        try check(Schedule.due(now: at(monday, hour: 11, minute: 10), earlyDismissal: early)?.subject == "TLE", "class before early dismissal")
        try check(Schedule.due(now: at(monday, hour: 12, minute: 40), earlyDismissal: early) == nil, "class after early dismissal")
        try check(Schedule.cutoff(on: monday, earlyDismissal: early) == at(monday, hour: 12), "early dismissal cutoff")

        try check(Schedule.due(now: at(monday.addingTimeInterval(86_400), hour: 8))?.subject == "MAPEH", "Tuesday morning")
        try check(Schedule.due(now: at(monday.addingTimeInterval(2 * 86_400), hour: 7)) == nil, "Wednesday vacancy")
        try check(Schedule.due(now: at(monday.addingTimeInterval(3 * 86_400), hour: 7))?.subject == "ICT", "Thursday morning")
        try check(Schedule.due(now: at(monday.addingTimeInterval(3 * 86_400), hour: 9, minute: 10)) == nil, "Thursday vacancy")
        try check(Schedule.due(now: at(monday, hour: 12, minute: 20)) == nil, "lunch")
        try check(Schedule.next(after: at(friday, hour: 15))?.start == at(monday.addingTimeInterval(7 * 86_400), hour: 7), "weekend rollover")

        let utcBoundary = ISO8601DateFormatter().date(from: "2026-11-29T23:30:00Z")!
        try check(Schedule.dateKey(utcBoundary) == "2026-11-30", "Qatar day boundary")
        try check(Schedule.calendar.component(.hour, from: utcBoundary) == 2 &&
            Schedule.calendar.component(.minute, from: utcBoundary) == 30, "Qatar wall clock")

        let scheduler = JoinScheduler()
        let due = Schedule.due(now: filipino)!
        let attemptTime = Date(timeIntervalSince1970: 1_800_000_000)
        try check(scheduler.shouldAttempt(due, now: attemptTime, opened: false), "first join attempt")
        try check(scheduler.recordAttempt(due, now: attemptTime) == 1, "first attempt count")
        try check(!scheduler.shouldAttempt(due, now: attemptTime.addingTimeInterval(29), opened: false), "retry waits")
        try check(scheduler.shouldAttempt(due, now: attemptTime.addingTimeInterval(30), opened: false), "retry after delay")
        scheduler.recordAttempt(due, now: attemptTime.addingTimeInterval(30))
        scheduler.recordAttempt(due, now: attemptTime.addingTimeInterval(60))
        scheduler.recordAttempt(due, now: attemptTime.addingTimeInterval(90))
        try check(!scheduler.shouldAttempt(due, now: attemptTime.addingTimeInterval(200), opened: false), "retry limit")
        try check(!scheduler.shouldAttempt(due, now: attemptTime, opened: true), "recorded launch blocks retry")
        let tuesday = Schedule.due(now: at(monday.addingTimeInterval(86_400), hour: 8))!
        try check(scheduler.shouldAttempt(tuesday, now: attemptTime, opened: false), "new class resets retry")

        let tracker = MeetingTracker()
        tracker.begin(attemptTime)
        try check(tracker.observe(nil, now: attemptTime) == nil &&
            tracker.observe(nil, now: attemptTime) == nil &&
            tracker.observe(nil, now: attemptTime) == .needsAttention, "missing meeting observations")
        tracker.begin(attemptTime)
        try check(tracker.observe(.lobby, now: attemptTime) == .lobby &&
            tracker.observe(.ended, now: attemptTime) == .ended, "lobby then meeting ended")
        tracker.begin(attemptTime)
        try check(tracker.observe(.ended, now: attemptTime) == .needsAttention, "unconfirmed meeting ended")
        tracker.begin(attemptTime)
        try check(tracker.observe(.inMeeting, now: attemptTime) == nil &&
            tracker.observe(.inMeeting, now: attemptTime.addingTimeInterval(1)) == .inMeeting,
            "meeting needs two observations")
        tracker.begin(attemptTime)
        try check(tracker.observe(.needsAttention, now: attemptTime.addingTimeInterval(6)) == nil &&
            tracker.observe(.needsAttention, now: attemptTime.addingTimeInterval(7)) == .needsAttention,
            "attention grace period")

        try check(!HostPolicy.scanTimedOut(now: attemptTime.addingTimeInterval(7), scanStarted: attemptTime) &&
            HostPolicy.scanTimedOut(now: attemptTime.addingTimeInterval(8), scanStarted: attemptTime),
            "status scan timeout")
        try check(!HostPolicy.scanAbandoned(now: attemptTime.addingTimeInterval(19), scanStarted: attemptTime) &&
            HostPolicy.scanAbandoned(now: attemptTime.addingTimeInterval(20), scanStarted: attemptTime),
            "status scan abandon")
        try check(HostPolicy.shouldCancelJoinAtEnd(now: at(monday, hour: 9), period: due, joiningScheduled: true) &&
            !HostPolicy.shouldCancelJoinAtEnd(now: at(monday, hour: 9), period: due, joiningScheduled: false),
            "cancel scheduled join at class end")
        try check(HostPolicy.shouldClearMeeting(
            now: at(monday, hour: 9), period: due, phase: .needsAttention,
            phaseChangedAt: attemptTime, nowUtc: attemptTime.addingTimeInterval(120)
        ) && !HostPolicy.shouldClearMeeting(
            now: at(monday, hour: 9), period: due, phase: .inMeeting,
            phaseChangedAt: attemptTime, nowUtc: attemptTime.addingTimeInterval(120)
        ) && !HostPolicy.shouldClearMeeting(
            now: at(monday, hour: 9), period: due, phase: .needsAttention,
            phaseChangedAt: attemptTime, nowUtc: attemptTime.addingTimeInterval(60)
        ), "end-of-class cleanup")

        let sample = "https://teams.microsoft.com/meet/000000000000000?p=PaSSCase"
        try check(Log.redact(sample) == "https://teams.microsoft.com/meet/000000000000000?...", "meeting passcode redaction")
        try check(TeamsLink.desktopLink(sample) == "msteams://teams.microsoft.com/meet/000000000000000?p=PaSSCase", "case-sensitive Teams passcode")
        try check(TeamsLink.valid("https://teams.microsoft.com/l/meetup-join/19%3ameeting_fake%40thread.v2/0?context=Example"), "long Teams link")
        try check(!TeamsLink.valid("https://teams.microsoft.com.example/meet/123") &&
            !TeamsLink.valid("file:///meet/123"), "meeting link validation")

        let store = Store(url: folder.appendingPathComponent("test.json"), includeExecutableCalendar: false)
        let seed = folder.appendingPathComponent("initial.json")
        let seedData = try JSONSerialization.data(withJSONObject: ["Filipino": sample])
        try seedData.write(to: seed)
        let preferences = store.load(seedURL: seed)
        try check(preferences.link(for: "Filipino") == sample && preferences.link(for: "Homeroom") == nil, "link preload")
        try check(preferences.CatchUpMinutes == 15 && preferences.NoClassDates.isEmpty, "new preference defaults")
        try store.record(preferences, Schedule.due(now: filipino))
        try store.record(preferences, Schedule.due(now: filipino))
        let saved = store.load(seedURL: seed)
        try check(saved.Opened == ["20261130-0800"], "one launch across restarts")
        saved.AutoJoin = false
        try store.save(saved)
        let reloaded = store.load(seedURL: seed)
        try check(!reloaded.AutoJoin && reloaded.link(for: "Filipino") == sample, "atomic preferences update")
        try check(reloaded.chatMode == .off && reloaded.ChatMessage == "present po", "chat is opt-in with a default message")

        try check(TeamsLink.validChatMessage("present po") &&
            TeamsLink.validChatMessage("hello 😀") &&
            !TeamsLink.validChatMessage("  ") &&
            !TeamsLink.validChatMessage("hello\nworld") &&
            !TeamsLink.validChatMessage(String(repeating: "x", count: 161)), "single-line chat limits")

        saved.AutoPost = true
        try check(saved.chatMode == .autoSend, "legacy auto-post selection still enables auto-send")
        saved.chatMode = .draftOnly
        saved.ChatMessage = "Good morning po"
        let reserved = try store.reserveChatAttempt(saved, Schedule.due(now: filipino))
        try check(reserved, "first scheduled chat reservation")
        let chatReloaded = store.load(seedURL: seed)
        let duplicate = try store.reserveChatAttempt(chatReloaded, Schedule.due(now: filipino))
        try check(chatReloaded.chatMode == .draftOnly && !chatReloaded.AutoPost &&
            chatReloaded.ChatMessage == "Good morning po" && !duplicate,
            "chat settings and duplicate protection survive restart")

        let blockedURL = folder.appendingPathComponent("blocked.json")
        try FileManager.default.createDirectory(at: blockedURL, withIntermediateDirectories: true)
        let blocked = Store(url: blockedURL, includeExecutableCalendar: false)
        let blockedPreferences = Preferences()
        do {
            try blocked.record(blockedPreferences, Schedule.due(now: filipino))
            try check(false, "blocked launch history should fail")
        } catch {}
        try check(blockedPreferences.Opened.isEmpty, "launch history rolls back after a save failure")

        let recoveryURL = folder.appendingPathComponent("recovery.json")
        let recoverySeed = folder.appendingPathComponent("recovery-seed.json")
        try JSONSerialization.data(withJSONObject: ["Math": sample]).write(to: recoverySeed)
        let recovery = Store(url: recoveryURL, includeExecutableCalendar: false)
        let first = recovery.load(seedURL: recoverySeed)
        first.AutoJoin = false
        try recovery.save(first)
        let second = recovery.load(seedURL: recoverySeed)
        second.AutoJoin = true
        try recovery.save(second)
        try Data("{not json".utf8).write(to: recoveryURL)
        let recovered = recovery.load(seedURL: recoverySeed)
        try check(!recovered.AutoJoin && recovered.link(for: "Math") == sample, "corrupt preferences recover from backup")
        try check(FileManager.default.fileExists(atPath: recoveryURL.path), "recovered preferences rewritten")
        try FileManager.default.removeItem(at: recovery.backupURL)
        try Data("{not json".utf8).write(to: recoveryURL)
        let fallback = recovery.load(seedURL: recoverySeed)
        try check(fallback.AutoJoin && fallback.link(for: "Math") == sample, "corrupt preferences fall back to seed")
        let quarantined = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("recovery.json.corrupt-") }
        try check(!quarantined.isEmpty, "corrupt preferences quarantined")

        let orphanURL = folder.appendingPathComponent("orphan.json")
        let orphan = Store(url: orphanURL, includeExecutableCalendar: false)
        let orphanFirst = orphan.load(seedURL: recoverySeed)
        orphanFirst.AutoJoin = false
        try orphan.save(orphanFirst)
        let orphanSecond = orphan.load(seedURL: recoverySeed)
        orphanSecond.AutoJoin = true
        try orphan.save(orphanSecond)
        try FileManager.default.removeItem(at: orphanURL)
        try check(!orphan.load(seedURL: recoverySeed).AutoJoin, "missing preferences recover from backup")

        let calendarFolder = folder.appendingPathComponent("calendar", isDirectory: true)
        try FileManager.default.createDirectory(at: calendarFolder, withIntermediateDirectories: true)
        try Data("{\"NoClassDates\":[\"2026-12-25\"],\"EarlyDismissal\":{\"2026-12-18\":\"8:00\"}}".utf8)
            .write(to: calendarFolder.appendingPathComponent("calendar.local.json"))
        let calendarStore = Store(
            url: calendarFolder.appendingPathComponent("preferences.json"),
            includeExecutableCalendar: false
        )
        let calendar = calendarStore.load(seedURL: seed)
        try check(calendar.NoClassDates == ["2026-12-25"] &&
            calendar.EarlyDismissal["2026-12-18"] == "08:00", "calendar overrides load")

        saved.CatchUpMinutes = 500
        saved.NoClassDates = ["2026-12-25", "bad", "2026-12-25"]
        saved.EarlyDismissal = ["2026-12-18": "8:00", "bad": "9:00"]
        try store.save(saved)
        let normalized = store.load(seedURL: seed)
        try check(normalized.CatchUpMinutes == 15 &&
            normalized.NoClassDates == ["2026-12-25"] &&
            normalized.EarlyDismissal["2026-12-18"] == "08:00", "preference normalization")

        var recent: [String] = []
        for index in 0..<400 {
            let line = MessageGenerator.next(Schedule.subjects[index % Schedule.subjects.count], now: filipino, recent: recent)
            try check(TeamsLink.validChatMessage(line) && !line.contains("{s}"), "generated line is valid: \(line)")
            try check(!recent.map(MessageGenerator.key).contains(MessageGenerator.key(line)), "no repeat of a recent line")
            recent = Array((recent + [line]).suffix(MessageGenerator.recentLimit))
        }
        try check(TeamsLabels.normalize("Mute mic (⌘⇧M)") == "mute mic" && TeamsLabels.normalize("Type a message…") == "type a message", "Teams labels ignore shortcuts")
        let toolbar: Set<String> = ["people", "raise", "leave"]
        try check(TeamsLabels.classify(labels: toolbar, actions: toolbar) == .inMeeting, "meeting toolbar confirms attendance")
        try check(TeamsLabels.classify(labels: ["leave"], actions: ["leave"]) == nil, "Leave alone cannot confirm attendance")
        try check(TeamsLabels.classify(labels: ["join now"], actions: toolbar.union(["join now"])) == .needsAttention, "pre-join takes precedence")
        try check(TeamsLabels.classify(labels: ["someone in the meeting should let you in soon"], actions: toolbar) == .lobby, "lobby message overrides toolbar")

        let ids: Set<String> = ["video-button", "microphone-button", "hangup-button"]
        try check(TeamsLabels.classify(labels: [], actions: [], ids: ids) == .inMeeting, "localized toolbar IDs")
        try check(TeamsLabels.classify(labels: [], actions: [], ids: ids.union(["prejoin-join-button"])) == .needsAttention,
                  "pre-join ID blocks a stale toolbar")
        try check(TeamsLabels.publicID("new-message-private") == "new-message-*" &&
            TeamsLabels.publicID("private") == nil && !TeamsLabels.knownLabels.contains("Student Name"), "diagnostic redaction")

        var join = JoinConfirmation(now: 0)
        try check(join.observe(now: 0, screen: true, safeToPress: true, phase: nil) == .wait, "pre-join settles")
        try check(join.observe(now: 2, screen: true, safeToPress: false, phase: nil) == .wait, "unknown media blocks Join")
        try check(join.observe(now: 3, screen: true, safeToPress: true, phase: nil) == .press, "safe Join")
        try check(join.observe(now: 4, screen: true, safeToPress: true, phase: .inMeeting) == .wait, "press alone cannot confirm")
        try check(join.observe(now: 6, screen: true, safeToPress: true, phase: nil) == .press, "ignored press is retried")
        try check(join.observe(now: 7, screen: false, safeToPress: false, phase: .inMeeting) == .wait, "transient toolbar")
        try check(join.observe(now: 8, screen: false, safeToPress: false, phase: .inMeeting) == .confirmed(.inMeeting), "stable toolbar")
        var delayed = JoinConfirmation(now: 0)
        try check(delayed.observe(now: 19, screen: false, safeToPress: false, phase: .lobby) == .wait, "ignore another meeting")
        try check(delayed.observe(now: 20, screen: false, safeToPress: false, phase: nil) == .fallback, "retry link after 20 seconds")
        try check(delayed.observe(now: 40, screen: false, safeToPress: false, phase: nil) == .wait, "fallback only once")
        try check(delayed.observe(now: 90, screen: false, safeToPress: false, phase: nil) == .failed, "unconfirmed join times out")

        let wake = Preferences()
        wake.Links["Filipino"] = sample
        try check(!HostPolicy.shouldStayAwake(now: filipino.addingTimeInterval(-121), preferences: wake) &&
                  HostPolicy.shouldStayAwake(now: filipino.addingTimeInterval(-120), preferences: wake), "idle sleep lead time")
        wake.NoClassDates = ["2026-11-30"]
        try check(!HostPolicy.shouldStayAwake(now: filipino, preferences: wake), "sleep normally on days off")
        wake.NoClassDates = []
        wake.Opened = [due.key]
        try check(!HostPolicy.shouldStayAwake(now: filipino, preferences: wake), "release idle sleep assertion after join")
        return "Schedule, retries, recovery, calendar, Teams links, join confirmation, privacy, idle sleep, chat and message generation passed."
    }

    private static func at(_ day: Date, hour: Int, minute: Int = 0) -> Date {
        Schedule.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private static func check(_ condition: Bool, _ name: String) throws {
        if !condition { throw Failure("Check failed for \(name)") }
    }
}
