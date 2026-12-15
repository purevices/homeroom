using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace Classbell
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            if (args.Length > 0 && args[0] == "--self-test") return SelfTest(args);

            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += (sender, error) => Log.Error("UI thread exception", error.Exception);
            AppDomain.CurrentDomain.UnhandledException += (sender, error) =>
                Log.Error("Unhandled exception", error.ExceptionObject as Exception);
            TaskScheduler.UnobservedTaskException += (sender, error) =>
            {
                Log.Error("Unobserved task exception", error.Exception);
                error.SetObserved();
            };

            string instanceName = AppIdentity.InstanceName;
#if HOMEROOM
            string verification = args.Length == 2 && args[0] == "--verify-desktop" ? args[1] : null;
            if (verification != null) instanceName += ".Verify";
#endif
            bool firstInstance;
            using (var instance = new EventWaitHandle(false, EventResetMode.AutoReset, instanceName, out firstInstance))
            {
                if (!firstInstance)
                {
                    if (!args.Contains("--tray")) instance.Set();
                    return 0;
                }

                var store = new Store(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    AppIdentity.DataFolder, "preferences.json"));
                string seedFile = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "meeting-links.local.json");
#if HOMEROOM
                if (!File.Exists(seedFile))
                    seedFile = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "..", "meeting-links.local.json"));
#endif
                Preferences preferences;
                string startupMessage = null;
                try
                {
                    preferences = store.Load(seedFile);
                    Log.Info("Preferences loaded (auto-join " + preferences.AutoJoin +
                        ", catch-up " + preferences.CatchUpMinutes + " minutes).");
                }
                catch (Exception error)
                {
                    Log.Error("Load preferences", error);
                    preferences = new Preferences { AutoJoin = false };
                    startupMessage = "Couldn't read the saved settings. Check your meeting links.";
                }

                var ui = new WindowsFormsSynchronizationContext();
                SynchronizationContext.SetSynchronizationContext(ui);
#if HOMEROOM
#if !NOCHAT
                if (verification == null)
                    BackgroundHost.MigrateLegacyStartup(Path.GetFullPath(Path.Combine(
                        AppDomain.CurrentDomain.BaseDirectory, "..", "Classbell.exe")));
#endif
                DesktopWindow window = null;
                int exitCode;
                using (var host = new BackgroundHost(store, preferences, startupMessage,
                    () => window.Open(), verification == null, () => window.Dispose()))
                {
                    window = new DesktopWindow(host, verification);
                    var reopen = ThreadPool.RegisterWaitForSingleObject(instance,
                        (s, timedOut) => ui.Post(_ => window.Open(), null), null, Timeout.Infinite, false);
                    try
                    {
                        if (!args.Contains("--tray")) window.Open();
                        Application.Run(host);
                        if (verification != null) File.AppendAllText(verification, Environment.NewLine + "Message loop exited.");
                        exitCode = window.ExitCode;
                    }
                    finally
                    {
                        reopen.Unregister(null);
                        if (!window.IsDisposed) window.Dispose();
                    }
                }
                if (verification != null) File.AppendAllText(verification, Environment.NewLine + "Host disposed.");
                return exitCode;
#else
                using (var host = new BackgroundHost(store, preferences, startupMessage))
                    Application.Run(host);
                return 0;
#endif
            }
        }

        private static int SelfTest(string[] args)
        {
            string result = args.Length > 1 ? args[1] : null;
            string folder = Path.Combine(Path.GetTempPath(), "Classbell-test-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(folder);
            try
            {
                Log.Silent = true;
                var monday = new DateTime(2026, 11, 30);
                var friday = monday.AddDays(4);
                var filipino = monday.AddHours(8);
                Check(Schedule.On(monday).Count() == 7 && Schedule.Subjects.Length == 10, "schedule and subjects");
                Check(Enumerable.Range(0, 5).SelectMany(offset => Schedule.On(monday.AddDays(offset))).Count(period => !period.Vacant) == 33, "weekday classes");
                Check(Schedule.Next(monday.AddHours(7.7)).Subject == "Filipino", "Monday next class");
                Check(Schedule.Due(filipino.AddSeconds(-1)) == null && Schedule.Due(filipino).Subject == "Filipino", "start boundary");
                Check(Schedule.Due(filipino.AddMinutes(4).AddSeconds(59)).Subject == "Filipino" &&
                    Schedule.Due(filipino.AddMinutes(5)).Subject == "Filipino" &&
                    Schedule.Due(filipino.AddMinutes(14).AddSeconds(59)).Subject == "Filipino" &&
                    Schedule.Due(filipino.AddMinutes(15)) == null, "catch-up boundary");
                Check(Schedule.Due(filipino, 15, new[] { "2026-11-30" }, null) == null, "no-class date");
                var early = new Dictionary<string, string> { { "2026-11-30", "12:00" } };
                Check(Schedule.Due(monday.AddHours(11).AddMinutes(10), 15, null, early).Subject == "TLE", "class before early dismissal");
                Check(Schedule.Due(monday.AddHours(12).AddMinutes(40), 15, null, early) == null, "class after early dismissal");
                Check(Schedule.Cutoff(monday, early) == monday.AddHours(12), "early dismissal cutoff");
                Check(Schedule.Due(monday.AddDays(1).AddHours(8)).Subject == "MAPEH", "Tuesday morning");
                Check(Schedule.Due(monday.AddDays(2).AddHours(7)) == null && Schedule.Due(monday.AddDays(3).AddHours(7)).Subject == "ICT", "vacant and ICT");
                Check(Schedule.Due(monday.AddDays(3).AddHours(9).AddMinutes(10)) == null, "Thursday vacancy");
                Check(Schedule.Due(monday.AddHours(12).AddMinutes(20)) == null, "lunch");
                Check(Schedule.Next(friday.AddHours(15)).Start == monday.AddDays(7).AddHours(7), "weekend rollover");
                Check(Schedule.QatarTime(new DateTimeOffset(2026, 11, 29, 23, 30, 0, TimeSpan.Zero)) == monday.AddHours(2.5), "Qatar day boundary");

                var scheduler = new JoinScheduler();
                Period due = Schedule.Due(filipino);
                DateTime attemptTime = new DateTime(2026, 11, 30, 5, 0, 0, DateTimeKind.Utc);
                Check(scheduler.ShouldAttempt(due, attemptTime, false), "first join attempt");
                Check(scheduler.RecordAttempt(due, attemptTime) == 1, "first attempt count");
                Check(!scheduler.ShouldAttempt(due, attemptTime.AddSeconds(29), false), "retry waits");
                Check(scheduler.ShouldAttempt(due, attemptTime.AddSeconds(30), false), "retry after delay");
                scheduler.RecordAttempt(due, attemptTime.AddSeconds(30));
                scheduler.RecordAttempt(due, attemptTime.AddSeconds(60));
                scheduler.RecordAttempt(due, attemptTime.AddSeconds(90));
                Check(!scheduler.ShouldAttempt(due, attemptTime.AddSeconds(200), false), "retry limit");
                Check(!scheduler.ShouldAttempt(due, attemptTime, true), "recorded launch blocks retry");
                Check(scheduler.ShouldAttempt(Schedule.Due(monday.AddDays(1).AddHours(8)), attemptTime, false), "new class resets retry");

                var tracker = new MeetingTracker();
                tracker.Begin(attemptTime);
                Check(tracker.Observe(null, attemptTime) == null && tracker.Observe(null, attemptTime) == null &&
                    tracker.Observe(null, attemptTime) == JoinPhase.NeedsAttention, "missing meeting observations");
                tracker.Begin(attemptTime);
                Check(tracker.Observe(JoinPhase.Lobby, attemptTime) == JoinPhase.Lobby &&
                    tracker.Observe(JoinPhase.Ended, attemptTime) == JoinPhase.Ended, "lobby then meeting ended");
                tracker.Begin(attemptTime);
                Check(tracker.Observe(JoinPhase.Ended, attemptTime) == JoinPhase.NeedsAttention, "unconfirmed meeting ended");
                tracker.Begin(attemptTime);
                Check(tracker.Observe(JoinPhase.InMeeting, attemptTime) == null &&
                    tracker.Observe(JoinPhase.InMeeting, attemptTime.AddSeconds(1)) == JoinPhase.InMeeting, "meeting needs two observations");
                tracker.Begin(attemptTime);
                Check(tracker.Observe(JoinPhase.NeedsAttention, attemptTime.AddSeconds(6)) == null &&
                    tracker.Observe(JoinPhase.NeedsAttention, attemptTime.AddSeconds(7)) == JoinPhase.NeedsAttention, "attention grace period");

                Check(!HostPolicy.ScanTimedOut(attemptTime.AddSeconds(7), attemptTime) &&
                    HostPolicy.ScanTimedOut(attemptTime.AddSeconds(8), attemptTime), "status scan timeout");
                Check(!HostPolicy.ScanAbandoned(attemptTime.AddSeconds(19), attemptTime) &&
                    HostPolicy.ScanAbandoned(attemptTime.AddSeconds(20), attemptTime), "status scan abandon");
                Check(HostPolicy.ShouldCancelJoinAtEnd(monday.AddHours(9), due, true) &&
                    !HostPolicy.ShouldCancelJoinAtEnd(monday.AddHours(9), due, false), "cancel scheduled join at class end");
                Check(HostPolicy.ShouldClearMeeting(monday.AddHours(9), due, JoinPhase.NeedsAttention, attemptTime, attemptTime.AddMinutes(2)) &&
                    !HostPolicy.ShouldClearMeeting(monday.AddHours(9), due, JoinPhase.InMeeting, attemptTime, attemptTime.AddMinutes(2)) &&
                    !HostPolicy.ShouldClearMeeting(monday.AddHours(9), due, JoinPhase.NeedsAttention, attemptTime, attemptTime.AddMinutes(1)), "end-of-class cleanup");

                string sample = "https://teams.microsoft.com/meet/000000000000000?p=PaSSCase";
                Check(Log.Redact(sample) == "https://teams.microsoft.com/meet/000000000000000?...", "meeting passcode redaction");
                Check(TeamsMeeting.DesktopLink(sample) == "msteams://teams.microsoft.com/meet/000000000000000?p=PaSSCase", "case-sensitive Teams passcode");
                Check(TeamsMeeting.Valid("https://teams.microsoft.com/l/meetup-join/19%3ameeting_fake%40thread.v2/0?context=Example"), "long Teams link");
                Check(!TeamsMeeting.Valid("https://teams.microsoft.com.example/meet/123") && !TeamsMeeting.Valid("file:///meet/123"), "meeting link validation");
                Check(TeamsMeeting.ClassifyStatus(false, false, false, false, false, true) == null, "Leave alone cannot confirm attendance");
                Check(TeamsMeeting.ClassifyStatus(false, false, false, true, false, true) == null, "partial meeting toolbar remains unconfirmed");
                Check(TeamsMeeting.ClassifyStatus(false, false, true, true, true, true) == JoinPhase.NeedsAttention, "pre-join takes precedence over toolbar");
                Check(TeamsMeeting.ClassifyStatus(true, false, false, true, true, true) == JoinPhase.Lobby, "direct lobby message overrides toolbar");
                Check(TeamsMeeting.ClassifyStatus(false, true, false, false, false, true) == JoinPhase.Lobby, "lobby label with limited controls");
                Check(TeamsMeeting.ClassifyStatus(false, true, false, true, true, true) == JoinPhase.InMeeting, "attendee waiting label does not override a meeting toolbar");
                Check(TeamsMeeting.ClassifyStatus(false, false, false, true, true, true) == JoinPhase.InMeeting, "meeting toolbar confirms attendance");

                var store = new Store(Path.Combine(folder, "test.json"), false);
                string seed = Path.Combine(folder, "initial.json");
                File.WriteAllText(seed, "{\"Filipino\":\"" + sample + "\"}");
                Preferences preferences = store.Load(seed);
                Check(preferences.LinkFor("Filipino") == sample && preferences.LinkFor("Homeroom") == null, "link preload");
                Check(preferences.CatchUpMinutes == 15 && preferences.NoClassDates.Count == 0, "new preference defaults");
                store.Record(preferences, Schedule.Due(filipino));
                store.Record(preferences, Schedule.Due(filipino));
                Preferences saved = store.Load(seed);
                Check(saved.Opened.SequenceEqual(new[] { "20261130-0800" }), "one launch across restarts");
                saved.AutoJoin = false;
                store.Save(saved);
                Check(!store.Load(seed).AutoJoin && store.Load(seed).LinkFor("Filipino") == sample, "atomic preferences update");
                Check(saved.ChatMode == MeetingChatMode.Off && saved.ChatMessage == "present po", "chat is opt-in with a default message");
                Check(TeamsMeeting.ValidChatMessage("present po") && TeamsMeeting.ValidChatMessage("hello \uD83D\uDE00") &&
                    !TeamsMeeting.ValidChatMessage("  ") && !TeamsMeeting.ValidChatMessage("hello\nworld") &&
                    !TeamsMeeting.ValidChatMessage(new string('x', 161)) &&
                    !TeamsMeeting.ValidChatMessage(new string(new[] { '\uD83D' })) &&
                    !TeamsMeeting.ValidChatMessage(new string(new[] { '\uDE00' })), "single-line chat limits");
                saved.AutoPost = true;
                Check(saved.ChatMode == MeetingChatMode.AutoSend, "legacy auto-post selection still enables auto-send");
                saved.ChatMode = MeetingChatMode.DraftOnly;
                saved.ChatMessage = "Good morning po";
                Check(store.ReserveChatAttempt(saved, Schedule.Due(filipino)), "first scheduled chat reservation");
                Preferences reloaded = store.Load(seed);
                Check(reloaded.ChatMode == MeetingChatMode.DraftOnly && !reloaded.AutoPost && reloaded.ChatMessage == "Good morning po" &&
                    !store.ReserveChatAttempt(reloaded, Schedule.Due(filipino)), "chat settings and duplicate protection survive restart");

                Check(reloaded.GeneratedMessages && reloaded.RecentMessages.Count == 0, "generated chat lines are the default");
                var rng = new Random(9);
                var morning = new DateTime(2026, 11, 30, 7, 2, 0);
                var lines = new HashSet<string>();
                for (int index = 0; index < 20000; index++)
                {
                    string line = MessageGenerator.Compose(Schedule.Subjects[index % Schedule.Subjects.Length], index % 2 == 0 ? morning : morning.AddHours(6), rng);
                    if (!TeamsMeeting.ValidChatMessage(line) || line.Contains("{s}") || line.Contains("  ")) Check(false, "generated line is valid: " + line);
                    lines.Add(line);
                }
                Check(lines.Count > 8000, "generated lines vary (" + lines.Count + " distinct in 20000)");
                var recentLines = new List<string>();
                for (int index = 0; index < 40; index++)
                {
                    string line = MessageGenerator.Next("Math", morning, recentLines);
                    Check(!recentLines.Any(other => MessageGenerator.Key(other) == MessageGenerator.Key(line)), "no repeat of a recent line");
                    recentLines = MessageGenerator.Remember(recentLines, line);
                }
                Check(recentLines.Count == MessageGenerator.RecentLimit, "recent lines are capped");

                string blockedPath = Path.Combine(folder, "blocked.json");
                Directory.CreateDirectory(blockedPath);
                var blocked = new Store(blockedPath, false);
                var blockedPreferences = new Preferences();
                try
                {
                    blocked.Record(blockedPreferences, Schedule.Due(filipino));
                    Check(false, "blocked launch history should fail");
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                Check(blockedPreferences.Opened.Count == 0, "launch history rolls back after a save failure");

                string recoveryPath = Path.Combine(folder, "recovery.json");
                string recoverySeed = Path.Combine(folder, "recovery-seed.json");
                File.WriteAllText(recoverySeed, "{\"Math\":\"" + sample + "\"}");
                var recovery = new Store(recoveryPath, false);
                Preferences first = recovery.Load(recoverySeed);
                first.AutoJoin = false;
                recovery.Save(first);
                Preferences second = recovery.Load(recoverySeed);
                second.AutoJoin = true;
                recovery.Save(second);
                File.WriteAllText(recoveryPath, "{not json");
                Preferences recovered = recovery.Load(recoverySeed);
                Check(!recovered.AutoJoin && recovered.LinkFor("Math") == sample, "corrupt preferences recover from backup");
                Check(File.Exists(recoveryPath), "recovered preferences rewritten");
                File.Delete(recoveryPath + ".bak");
                File.WriteAllText(recoveryPath, "{not json");
                Preferences fallback = recovery.Load(recoverySeed);
                Check(fallback.AutoJoin && fallback.LinkFor("Math") == sample, "corrupt preferences fall back to seed");
                Check(Directory.GetFiles(folder, "recovery.json.corrupt-*.json").Length >= 1, "corrupt preferences quarantined");

                string orphanPath = Path.Combine(folder, "orphan.json");
                var orphan = new Store(orphanPath, false);
                Preferences orphanFirst = orphan.Load(recoverySeed);
                orphanFirst.AutoJoin = false;
                orphan.Save(orphanFirst);
                Preferences orphanSecond = orphan.Load(recoverySeed);
                orphanSecond.AutoJoin = true;
                orphan.Save(orphanSecond);
                File.Delete(orphanPath);
                Check(!orphan.Load(recoverySeed).AutoJoin, "missing preferences recover from backup");

                string calendarFolder = Path.Combine(folder, "calendar");
                Directory.CreateDirectory(calendarFolder);
                File.WriteAllText(Path.Combine(calendarFolder, "calendar.local.json"),
                    "{\"NoClassDates\":[\"2026-12-25\"],\"EarlyDismissal\":{\"2026-12-18\":\"8:00\"}}");
                var calendarStore = new Store(Path.Combine(calendarFolder, "preferences.json"), false);
                Preferences calendar = calendarStore.Load(seed);
                Check(calendar.NoClassDates.SequenceEqual(new[] { "2026-12-25" }) &&
                    calendar.EarlyDismissal["2026-12-18"] == "08:00", "calendar overrides load");

                saved.CatchUpMinutes = 500;
                saved.NoClassDates = new List<string> { "2026-12-25", "bad", "2026-12-25" };
                saved.EarlyDismissal = new Dictionary<string, string> { { "2026-12-18", "8:00" }, { "bad", "9:00" } };
                store.Save(saved);
                Preferences normalized = store.Load(seed);
                Check(normalized.CatchUpMinutes == 15 &&
                    normalized.NoClassDates.SequenceEqual(new[] { "2026-12-25" }) &&
                    normalized.EarlyDismissal["2026-12-18"] == "08:00", "preference normalization");

                if (result != null) File.WriteAllText(result, "Schedule, retries, recovery, calendar, Teams links, join signals, and chat preferences passed.");
                return 0;
            }
            catch (Exception error)
            {
                if (result != null) File.WriteAllText(result, error.ToString());
                return 1;
            }
            finally { Directory.Delete(folder, true); }
        }

        private static void Check(bool condition, string name)
        {
            if (!condition) throw new InvalidOperationException("Check failed for " + name);
        }
    }
}
