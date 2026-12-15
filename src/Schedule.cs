using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Web.Script.Serialization;

namespace Classbell
{
    internal sealed class Period
    {
        internal readonly string Subject;
        internal readonly DateTime Start;
        internal readonly DateTime End;

        internal Period(string subject, DateTime start, DateTime end)
        {
            Subject = subject;
            Start = start;
            End = end;
        }

        internal bool Vacant { get { return Subject == null; } }
        internal string Key { get { return Start.ToString("yyyyMMdd-HHmm", CultureInfo.InvariantCulture); } }
    }

    internal static class Schedule
    {
        internal const int DefaultCatchUpMinutes = 15;

        internal static readonly string[] Days = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday" };
        private static readonly int[] Starts = { 420, 480, 550, 610, 670, 760, 820 };
        private static readonly string[][] Week = {
            new[] { "Homeroom", "Filipino", "Values Education", "Math", "TLE", "AP", "Science" },
            new[] { "English", "MAPEH", "Filipino", "Science", "TLE", "AP", "Math" },
            new[] { null, "Math", "Science", "ICT", "English", "MAPEH", "Filipino" },
            new[] { "ICT", "Values Education", null, "TLE", "Science", "English", "MAPEH" },
            new[] { "ICT", "Filipino", "AP", "Values Education", "MAPEH", "English", "Math" }
        };

        internal static readonly string[] Subjects = Week.SelectMany(day => day).Where(subject => subject != null)
            .Distinct().OrderBy(subject => subject, StringComparer.Ordinal).ToArray();

        internal static DateTime QatarTime(DateTimeOffset clock)
        {
            return clock.ToOffset(TimeSpan.FromHours(3)).DateTime;
        }

        internal static DateTime Monday(DateTime day)
        {
            return day.Date.AddDays(-((int)day.DayOfWeek + 6) % 7);
        }

        internal static IEnumerable<Period> On(DateTime date)
        {
            int day = (int)date.DayOfWeek - 1;
            if (day < 0 || day >= Week.Length) yield break;

            for (int index = 0; index < Starts.Length; index++)
            {
                DateTime start = date.Date.AddMinutes(Starts[index]);
                yield return new Period(Week[day][index], start, start.AddHours(1));
            }
        }

        internal static Period Next(DateTime now)
        {
            return Enumerable.Range(0, 8).SelectMany(offset => On(now.Date.AddDays(offset)))
                .First(period => !period.Vacant && period.Start > now);
        }

        internal static Period Due(DateTime now)
        {
            return Due(now, DefaultCatchUpMinutes, null, null);
        }

        internal static Period Due(DateTime now, int catchUpMinutes)
        {
            return Due(now, catchUpMinutes, null, null);
        }

        internal static Period Due(DateTime now, int catchUpMinutes, ICollection<string> noClassDates,
            IDictionary<string, string> earlyDismissal)
        {
            if (catchUpMinutes < 1) catchUpMinutes = 1;
            if (catchUpMinutes > 60) catchUpMinutes = 60;
            DateTime? cutoff = Cutoff(now, earlyDismissal);
            return On(now).FirstOrDefault(period => !period.Vacant &&
                !IsSkipped(period.Start, noClassDates) &&
                (!cutoff.HasValue || period.Start < cutoff.Value) &&
                now >= period.Start &&
                now < period.Start.AddMinutes(catchUpMinutes) &&
                (!cutoff.HasValue || now < cutoff.Value));
        }

        internal static bool IsSkipped(DateTime date, ICollection<string> noClassDates)
        {
            return noClassDates != null &&
                noClassDates.Contains(date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));
        }

        internal static DateTime? Cutoff(DateTime date, IDictionary<string, string> earlyDismissal)
        {
            if (earlyDismissal == null) return null;
            string value;
            if (!earlyDismissal.TryGetValue(date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture), out value) ||
                string.IsNullOrWhiteSpace(value)) return null;
            DateTime parsed;
            if (!DateTime.TryParseExact(value.Trim(), new[] { "H:mm", "HH:mm" }, CultureInfo.InvariantCulture,
                DateTimeStyles.None, out parsed)) return null;
            return date.Date.Add(parsed.TimeOfDay);
        }
    }

    internal enum MeetingChatMode { Off, DraftOnly, AutoSend }

    public sealed class Preferences
    {
        public bool AutoJoin { get; set; }
        public string InterfaceFont { get; set; }
        public int DesignRevision { get; set; }
        public bool ReduceMotion { get; set; }
        public bool AutoPost { get; set; }
        public bool DraftChatOnly { get; set; }
        public string ChatMessage { get; set; }
        public Dictionary<string,string> SubjectMessages { get; set; }
        // "Generated" writes a new Taglish line every class; "Custom" uses ChatMessage and SubjectMessages.
        public string MessageStyle { get; set; }
        public List<string> RecentMessages { get; set; }
        internal bool GeneratedMessages { get { return MessageStyle != "Custom"; } }
        internal string MessageFor(string subject)
        {
            string value;
            return SubjectMessages != null && SubjectMessages.TryGetValue(subject, out value) && TeamsMeeting.ValidChatMessage(value) ? value : ChatMessage;
        }
        public int CatchUpMinutes { get; set; }
        public Dictionary<string, string> Links { get; set; }
        public List<string> Opened { get; set; }
        public List<string> ChatAttempts { get; set; }
        public List<string> NoClassDates { get; set; }
        public Dictionary<string, string> EarlyDismissal { get; set; }

        internal MeetingChatMode ChatMode
        {
            get { return DraftChatOnly ? MeetingChatMode.DraftOnly : AutoPost ? MeetingChatMode.AutoSend : MeetingChatMode.Off; }
            set
            {
                DraftChatOnly = value == MeetingChatMode.DraftOnly;
                AutoPost = value == MeetingChatMode.AutoSend;
            }
        }

        public Preferences()
        {
            AutoJoin = true;
            ChatMessage = "present po";
            SubjectMessages = new Dictionary<string,string>();
            MessageStyle = "Generated";
            RecentMessages = new List<string>();
            CatchUpMinutes = Schedule.DefaultCatchUpMinutes;
            Links = new Dictionary<string, string>();
            Opened = new List<string>();
            ChatAttempts = new List<string>();
            NoClassDates = new List<string>();
            EarlyDismissal = new Dictionary<string, string>();
        }

        internal string LinkFor(string subject)
        {
            string url;
            return Links.TryGetValue(subject, out url) && TeamsMeeting.Valid(url) ? url : null;
        }
    }

    public sealed class CalendarFile
    {
        public List<string> NoClassDates { get; set; }
        public Dictionary<string, string> EarlyDismissal { get; set; }
    }

    internal sealed class Store
    {
        private readonly string path;
        private readonly bool includeExecutableCalendar;
        private readonly JavaScriptSerializer json = new JavaScriptSerializer();

        internal Store(string path) : this(path, true) { }

        internal Store(string path, bool includeExecutableCalendar)
        {
            this.path = path;
            this.includeExecutableCalendar = includeExecutableCalendar;
        }

        internal Preferences Load(string seedPath)
        {
            Preferences saved;
            if (TryRead(path, out saved))
            {
                Normalize(saved);
                MergeCalendar(saved);
                return saved;
            }

            bool mainExists = File.Exists(path);
            if (mainExists) Log.Warn("Preferences could not be read: " + path);

            if (TryRead(path + ".bak", out saved))
            {
                Normalize(saved);
                bool cleared = !mainExists || Quarantine(path);
                if (cleared)
                {
                    try { Save(saved); }
                    catch (Exception error) { Log.Error("Restore preferences backup", error); }
                }
                MergeCalendar(saved);
                Log.Info("Recovered preferences from " + path + ".bak");
                return saved;
            }

            if (mainExists)
            {
                Quarantine(path);
                Log.Warn("Preferences were corrupt; starting from the seed.");
            }

            var preferences = new Preferences();
#if HOMEROOM && !MANUAL
            preferences.SubjectMessages = new Dictionary<string,string> {
                { "TLE", "present po, my cam's broken right now" },
                { "Math", "here po, my cam isn't working rn" },
                { "Science", "present po, i'm on with my cam off for now" },
                { "English", "i'm here po. my cam's acting up" },
                { "Filipino", "present po, ayaw gumana ng cam ko ngayon" },
                { "MAPEH", "here po. cam's not working today" },
                { "AP", "nandito po ako, may problema lang sa cam ko" },
                { "ICT", "present po, having some cam trouble rn" },
                { "Values Education", "i'm here po, can't use my cam right now" },
                { "Homeroom", "morning po, i'm here. my cam's down" }
            };
#endif
            if (File.Exists(seedPath))
            {
                try
                {
                    var links = json.Deserialize<Dictionary<string, string>>(File.ReadAllText(seedPath));
                    if (links != null) preferences.Links = links;
                }
                catch (Exception error) { Log.Error("Read meeting link seed", error); }
            }
            MergeCalendar(preferences);
            return preferences;
        }

        internal void Save(Preferences preferences)
        {
            string folder = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(folder)) Directory.CreateDirectory(folder);
            string temporary = path + ".tmp";
            try
            {
                File.WriteAllText(temporary, json.Serialize(preferences));
                if (File.Exists(path)) File.Replace(temporary, path, path + ".bak");
                else File.Move(temporary, path);
            }
            finally
            {
                if (File.Exists(temporary))
                {
                    try { File.Delete(temporary); }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                    catch (System.Security.SecurityException) { }
                    catch (Exception) { }
                }
            }
        }

        internal void Record(Preferences preferences, Period period)
        {
            if (period == null) return;
            if (preferences.Opened == null) preferences.Opened = new List<string>();
            if (preferences.Opened.Contains(period.Key)) return;
            var previous = preferences.Opened;
            preferences.Opened = previous.Concat(new[] { period.Key }).Reverse().Take(64).Reverse().ToList();
            try { Save(preferences); }
            catch
            {
                preferences.Opened = previous;
                throw;
            }
        }

        internal bool ReserveChatAttempt(Preferences preferences, Period period)
        {
            if (period == null) return false;
            if (preferences.ChatAttempts == null) preferences.ChatAttempts = new List<string>();
            if (preferences.ChatAttempts.Contains(period.Key)) return false;
            var previous = preferences.ChatAttempts;
            preferences.ChatAttempts = previous.Concat(new[] { period.Key }).Reverse().Take(64).Reverse().ToList();
            try { Save(preferences); }
            catch
            {
                preferences.ChatAttempts = previous;
                throw;
            }
            return true;
        }

        private bool TryRead(string file, out Preferences preferences)
        {
            preferences = null;
            if (!File.Exists(file)) return false;
            try
            {
                preferences = json.Deserialize<Preferences>(File.ReadAllText(file));
                return preferences != null;
            }
            catch (Exception error)
            {
                Log.Error("Read preferences " + file, error);
                return false;
            }
        }

        private static bool Quarantine(string file)
        {
            try
            {
                if (!File.Exists(file)) return true;
                string target = file + ".corrupt-" +
                    DateTime.Now.ToString("yyyyMMdd-HHmmss-fff", CultureInfo.InvariantCulture) + ".json";
                File.Move(file, target);
                Log.Warn("Quarantined unreadable preferences as " + target);
                return true;
            }
            catch (Exception error)
            {
                Log.Error("Quarantine preferences", error);
                return false;
            }
        }

        private static void Normalize(Preferences saved)
        {
            saved.SubjectMessages = saved.SubjectMessages ?? new Dictionary<string,string>();
            if (saved.MessageStyle != "Custom") saved.MessageStyle = "Generated";
            var recent = (saved.RecentMessages ?? new List<string>()).Where(TeamsMeeting.ValidChatMessage).ToList();
            saved.RecentMessages = recent.Skip(Math.Max(0, recent.Count - MessageGenerator.RecentLimit)).ToList();
            saved.Links = saved.Links ?? new Dictionary<string, string>();
            saved.Opened = saved.Opened ?? new List<string>();
            saved.ChatAttempts = saved.ChatAttempts ?? new List<string>();
            saved.NoClassDates = NormalizeDates(saved.NoClassDates);
            saved.EarlyDismissal = NormalizeTimes(saved.EarlyDismissal);
            if (saved.CatchUpMinutes < 1 || saved.CatchUpMinutes > 60)
                saved.CatchUpMinutes = Schedule.DefaultCatchUpMinutes;
            if (!TeamsMeeting.ValidChatMessage(saved.ChatMessage))
            {
                saved.ChatMode = MeetingChatMode.Off;
                saved.ChatMessage = "present po";
            }
        }

        private void MergeCalendar(Preferences preferences)
        {
            string folder = Path.GetDirectoryName(path);
            if (string.IsNullOrEmpty(folder)) folder = Directory.GetCurrentDirectory();
            string calendarPath = Path.Combine(folder, "calendar.local.json");
            if (!File.Exists(calendarPath) && includeExecutableCalendar)
            {
                string besideExecutable = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "calendar.local.json");
                if (File.Exists(besideExecutable)) calendarPath = besideExecutable;
            }
            if (!File.Exists(calendarPath)) return;
            try
            {
                var calendar = json.Deserialize<CalendarFile>(File.ReadAllText(calendarPath));
                if (calendar == null) return;
                var dates = NormalizeDates(calendar.NoClassDates);
                preferences.NoClassDates = NormalizeDates(preferences.NoClassDates.Concat(dates).ToList());
                var times = NormalizeTimes(calendar.EarlyDismissal);
                foreach (var pair in times) preferences.EarlyDismissal[pair.Key] = pair.Value;
                Log.Info("Loaded calendar overrides from " + calendarPath);
            }
            catch (Exception error) { Log.Error("Read calendar.local.json", error); }
        }

        private static bool ValidDate(string value)
        {
            DateTime parsed;
            return !string.IsNullOrWhiteSpace(value) && DateTime.TryParseExact(value.Trim(), "yyyy-MM-dd",
                CultureInfo.InvariantCulture, DateTimeStyles.None, out parsed);
        }

        private static List<string> NormalizeDates(List<string> values)
        {
            if (values == null) return new List<string>();
            return values.Where(ValidDate).Select(value => value.Trim())
                .Distinct(StringComparer.Ordinal).OrderBy(value => value, StringComparer.Ordinal).ToList();
        }

        private static Dictionary<string, string> NormalizeTimes(Dictionary<string, string> values)
        {
            var result = new Dictionary<string, string>(StringComparer.Ordinal);
            if (values == null) return result;
            foreach (var pair in values)
            {
                if (!ValidDate(pair.Key) || string.IsNullOrWhiteSpace(pair.Value)) continue;
                DateTime time;
                if (!DateTime.TryParseExact(pair.Value.Trim(), new[] { "H:mm", "HH:mm" },
                    CultureInfo.InvariantCulture, DateTimeStyles.None, out time)) continue;
                result[pair.Key.Trim()] = time.ToString("HH:mm", CultureInfo.InvariantCulture);
            }
            return result;
        }
    }
}
