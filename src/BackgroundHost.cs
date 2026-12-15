using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

namespace Classbell
{
    internal sealed class BackgroundHost : ApplicationContext
    {
        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private readonly Store store;
        private readonly Preferences preferences;
        private readonly System.Windows.Forms.Timer timer;
        private readonly NotifyIcon tray;
        private string[] chatSamples;
        private readonly ToolStripItem pauseMenu;
        private readonly ToolStripItem statusMenu;
        private readonly ToolStripItem openTeamsMenu;
        private readonly ToolStripItem browserMenu;
        private readonly JoinScheduler scheduler = new JoinScheduler();
        private readonly MeetingTracker tracker = new MeetingTracker();
        private readonly bool settingsAvailable;
        private string browserUrl;
        private string missingLinkKey;
        private Period meetingPeriod;
        private JoinPhase? phase;
        private TeamsMeeting.MeetingWindow meetingWindow;
        private Task<JoinPhase?> statusScan;
        private DateTime scanStarted;
        private DateTime scanAfter;
        private DateTime phaseChangedAt;
        private DateTime attentionNoticeAt;
        private int scanGeneration;
        private bool scanTimedOut;
        private CancellationTokenSource chatPost;
        private CancellationTokenSource joining;
        private bool joiningScheduled;
        private string chatDetail;
        private string settingsError;
        private bool disposed;

        internal BackgroundHost(Store store, Preferences preferences, string startupMessage, Action showWindow = null,
            bool runScheduler = true, Action closeWindow = null)
        {
            this.store = store;
            this.preferences = preferences;
            settingsAvailable = startupMessage == null;
            Log.Info("Starting " + AppIdentity.Name + " (auto-join " + preferences.AutoJoin + ").");

            var menu = new ContextMenuStrip();
            if (showWindow != null) menu.Items.Add("Open Homeroom", null, (s, e) => showWindow());
            statusMenu = menu.Items.Add("");
            statusMenu.Enabled = false;
            pauseMenu = menu.Items.Add("", null, (s, e) => SetAutoJoin(!preferences.AutoJoin));
            pauseMenu.Enabled = settingsAvailable;
            var startupMenu = (ToolStripMenuItem)menu.Items.Add("Start with Windows");
            startupMenu.Click += (s, e) => SetStartup(!startupMenu.Checked);
            menu.Opening += (s, e) => startupMenu.Checked = StartupEnabled();

            var subjects = new ToolStripMenuItem("Join a class");
            foreach (string subject in Schedule.Subjects)
            {
                string url = preferences.LinkFor(subject);
                if (url != null)
                    subjects.DropDownItems.Add(subject, null, (s, e) => JoinManual(subject, url));
            }
            subjects.Enabled = subjects.DropDownItems.Count > 0;
            menu.Items.Add(subjects);
            menu.Items.Add("Test Teams link from clipboard", null, (s, e) => RunPractice());
            openTeamsMenu = menu.Items.Add("Open Teams", null, (s, e) => FocusMeeting());
            browserMenu = menu.Items.Add("Open meeting in browser", null, (s, e) => OpenBrowser());
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(showWindow == null ? "Exit Classbell" : "Exit Homeroom", null, (s, e) =>
            {
                if (closeWindow != null) closeWindow();
                ExitThread();
            });

            tray = new NotifyIcon
            {
                Icon = System.Drawing.Icon.ExtractAssociatedIcon(AppIdentity.ExecutablePath),
                ContextMenuStrip = menu,
                Text = AppIdentity.Name,
                Visible = true
            };
            if (showWindow != null) tray.DoubleClick += (s, e) => showWindow();
            UpdateControls();
            RenderStatus();
            if (startupMessage != null) Status(startupMessage, true);

            timer = new System.Windows.Forms.Timer { Interval = 1000 };
            timer.Tick += (s, e) => Tick();
            if (runScheduler) timer.Start();
        }

        private static DateTime Clock()
        {
            return Schedule.QatarTime(DateTimeOffset.Now);
        }

        private void Tick()
        {
            if (disposed) return;
            DateTime now = Clock();
            PollMeeting();
            Period due = Schedule.Due(now, preferences.CatchUpMinutes, preferences.NoClassDates, preferences.EarlyDismissal);
            if (preferences.AutoJoin && joining == null && due != null)
            {
                string url = preferences.LinkFor(due.Subject);
                if (url == null)
                {
                    if (missingLinkKey != due.Key)
                    {
                        missingLinkKey = due.Key;
                        Log.Warn(due.Subject + " has no meeting link.");
                        Status(due.Subject + " has no meeting link.", true);
                    }
                }
                else if (scheduler.ShouldAttempt(due, DateTime.UtcNow, preferences.Opened.Contains(due.Key)))
                {
                    Join(due, url, true);
                }
            }

            if (joining != null && HostPolicy.ShouldCancelJoinAtEnd(now, meetingPeriod, joiningScheduled))
                joining.Cancel();
            if (HostPolicy.ShouldClearMeeting(now, meetingPeriod, phase, phaseChangedAt, DateTime.UtcNow))
                ClearMeeting();
        }

        private async void Join(Period period, string url, bool scheduled)
        {
            if (disposed || joining != null) return;
            var attempt = new CancellationTokenSource();
            joining = attempt;
            joiningScheduled = scheduled;
            DateTime now = Clock();
            ClearMeeting();
            meetingPeriod = period;
            browserUrl = url;
            bool countsForClass = period != null && period.Start > DateTime.MinValue && now < period.End;
            int attemptNumber = countsForClass ? scheduler.RecordAttempt(period, DateTime.UtcNow) : 0;
            string label = period == null ? "practice" : period.Subject;
            SetPhase(JoinPhase.Opening);
            Log.Info("Joining " + label + " (" + (scheduled ? "scheduled" : "manual") +
                ", attempt " + attemptNumber + ") " + Log.Redact(url));
            try
            {
                TeamsMeeting.JoinResult result = await Task.Run(() => TeamsMeeting.OpenAndJoin(url, attempt.Token));
                if (disposed) return;
                meetingWindow = result.Window;
                tracker.Begin(DateTime.UtcNow);
                if (result.Requested)
                {
                    if (result.Window == null)
                    {
                        Log.Warn("Teams accepted the join but no meeting window was tracked for " + label + ".");
                        SetPhase(JoinPhase.NeedsAttention);
                    }
                    else SetPhase(JoinPhase.Connecting);
                    if (countsForClass) Record(period);
                    Log.Info("Teams join requested for " + label + ".");
                }
                else
                {
                    SetPhase(JoinPhase.NeedsAttention);
                    Log.Warn("Teams join was not requested for " + label + ".");
                }
            }
            catch (OperationCanceledException)
            {
                if (!disposed) ClearMeeting();
            }
            catch (Exception error)
            {
                Log.Error("Join " + label, error);
                if (!disposed) SetPhase(JoinPhase.NeedsAttention);
            }
            finally
            {
                joining = null;
                attempt.Dispose();
            }
        }

        private void ClearMeeting()
        {
            if (disposed) return;
            CancelChatPost();
            chatDetail = null;
            phase = null;
            meetingPeriod = null;
            meetingWindow = null;
            statusScan = null;
            scanGeneration++;
            scanTimedOut = false;
            tracker.Reset();
            browserUrl = null;
            scanAfter = DateTime.MinValue;
            RenderStatus();
        }

        private void PollMeeting()
        {
            if (disposed || meetingWindow == null) return;
            DateTime now = DateTime.UtcNow;
            if (statusScan == null)
            {
                if (now < scanAfter) return;
                TeamsMeeting.MeetingWindow target = meetingWindow;
                scanStarted = now;
                scanTimedOut = false;
                scanGeneration++;
                statusScan = Task.Run(() =>
                {
                    try { return TeamsMeeting.ReadStatus(target); }
                    catch (Exception error)
                    {
                        Log.Error("Status scan", error);
                        return (JoinPhase?)null;
                    }
                });
                return;
            }
            if (!statusScan.IsCompleted)
            {
                if (!scanTimedOut && HostPolicy.ScanTimedOut(now, scanStarted))
                {
                    scanTimedOut = true;
                    Log.Warn("Teams status scan timed out.");
                    SetPhase(JoinPhase.NeedsAttention);
                }
                if (HostPolicy.ScanAbandoned(now, scanStarted))
                {
                    scanGeneration++;
                    statusScan = null;
                    scanTimedOut = false;
                    scanAfter = now.AddSeconds(5);
                    Log.Warn("Abandoned a stuck Teams status scan.");
                }
                return;
            }

            int completedGeneration = scanGeneration;
            JoinPhase? seen;
            try { seen = statusScan.Result; }
            catch (AggregateException error)
            {
                Log.Error("Status scan result", error);
                seen = null;
            }
            statusScan = null;
            scanTimedOut = false;
            scanAfter = now.AddSeconds(1);
            if (completedGeneration != scanGeneration) return;

            JoinPhase? next = tracker.Observe(seen, now);
            if (seen == JoinPhase.Ended) meetingWindow = null;
            if (next.HasValue) SetPhase(next.Value);
        }

#if !NOCHAT
        private async void UpdateScheduledChat()
        {
            if (disposed) return;
            MeetingChatMode mode = preferences.ChatMode;
            if (!joiningScheduled || mode == MeetingChatMode.Off || chatPost != null ||
                meetingWindow == null || meetingPeriod == null || Clock() >= meetingPeriod.End) return;
            try
            {
                if (!store.ReserveChatAttempt(preferences, meetingPeriod)) return;
            }
            catch (IOException error)
            {
                Log.Error("Reserve chat attempt", error);
                ShowChatResult("Couldn't save the chat attempt. Send your message in Teams.");
                return;
            }
            catch (UnauthorizedAccessException error)
            {
                Log.Error("Reserve chat attempt", error);
                ShowChatResult("Couldn't save the chat attempt. Send your message in Teams.");
                return;
            }
            catch (Exception error)
            {
                Log.Error("Reserve chat attempt", error);
                ShowChatResult("Couldn't save the chat attempt. Send your message in Teams.");
                return;
            }

            var attempt = new CancellationTokenSource();
            chatPost = attempt;
            TeamsMeeting.MeetingWindow target = meetingWindow;
            string message = ChatLineFor(meetingPeriod.Subject);
            chatDetail = mode == MeetingChatMode.DraftOnly ? "Preparing a draft" : "Posting to meeting chat";
            RenderStatus();
            CancellationToken token = attempt.Token;
            var work = Task.Run(() =>
            {
                try { return TeamsMeeting.UpdateMeetingChat(target, mode, message, token); }
                catch (Exception error)
                {
                    Log.Error("Update meeting chat", error);
                    return ChatResult.Unconfirmed;
                }
            });
            try
            {
                Task completed = await Task.WhenAny(work, Task.Delay(18000, token));
                if (disposed || chatPost != attempt) return;
                ChatResult result = completed == work ? work.Result : ChatResult.Unconfirmed;
                Log.Info("Meeting chat result: " + result + ".");
                if (result == ChatResult.Submitted) ShowChatResult("Message sent");
                else if (result == ChatResult.Drafted) ShowChatResult("Draft ready in Teams chat");
                else ShowChatResult("Check Teams chat");
            }
            finally
            {
                if (chatPost == attempt) chatPost = null;
                attempt.Cancel();
                attempt.Dispose();
            }
        }

#endif
        private void CancelChatPost()
        {
            if (chatPost == null) return;
            var cancelled = chatPost;
            chatPost = null;
            cancelled.Cancel();
        }

        private void FocusMeeting()
        {
            if (disposed) return;
            if (meetingWindow != null && meetingWindow.Focus()) return;
            if (browserUrl == null) return;
            try { TeamsMeeting.Open(TeamsMeeting.DesktopLink(browserUrl)); }
            catch (Exception error)
            {
                Log.Error("Open Teams", error);
                OpenBrowser();
            }
        }

        private void OpenBrowser()
        {
            if (disposed || browserUrl == null) return;
            try { TeamsMeeting.Open(browserUrl); }
            catch (Exception error)
            {
                Log.Error("Open browser", error);
                Status("Windows couldn't open the browser link.", false);
            }
        }

        internal void SetAutoJoin(bool enabled)
        {
            if (disposed || !settingsAvailable || preferences.AutoJoin == enabled) return;
            preferences.AutoJoin = enabled;
            if (!TrySave())
            {
                preferences.AutoJoin = !enabled;
                UpdateControls();
                Status("Couldn't save the auto-join setting.", true);
                return;
            }
            if (!enabled && joining != null && joiningScheduled) joining.Cancel();
            UpdateControls();
            Log.Info("Auto-join " + (enabled ? "resumed" : "paused") + ".");
            Status(enabled ? "Auto-join resumed." : "Auto-join paused.", false);
            if (enabled) Tick();
        }

        private static string StartupCommand()
        {
            return "\"" + AppIdentity.ExecutablePath + "\" --tray";
        }

        private static bool StartupEnabled()
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKey))
                {
                    if (key == null) return false;
                    string current = key.GetValue(AppIdentity.RunValueName) as string;
                    if (string.Equals(current, StartupCommand(), StringComparison.OrdinalIgnoreCase)) return true;
                    if (!string.Equals(AppIdentity.RunValueName, "Classbell", StringComparison.Ordinal))
                    {
                        string legacy = key.GetValue("Classbell") as string;
                        return string.Equals(legacy, StartupCommand(), StringComparison.OrdinalIgnoreCase);
                    }
                    return false;
                }
            }
            catch (Exception error)
            {
                Log.Error("Read startup setting", error);
                return false;
            }
        }

        internal static void MigrateLegacyStartup(string legacyExecutable)
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKey, true))
                {
                    if (key == null) return;
                    if (key.GetValue(AppIdentity.RunValueName) != null) return;
                    string legacy = key.GetValue("Classbell") as string;
                    if (legacy == null) return;
                    bool sameExecutable = string.Equals(legacy, StartupCommand(), StringComparison.OrdinalIgnoreCase);
                    if (!sameExecutable)
                    {
                        string expected;
                        try { expected = "\"" + Path.GetFullPath(legacyExecutable) + "\" --tray"; }
                        catch (Exception) { expected = "\"" + legacyExecutable + "\" --tray"; }
                        if (!string.Equals(legacy, expected, StringComparison.OrdinalIgnoreCase)) return;
                    }
                    key.SetValue(AppIdentity.RunValueName, StartupCommand());
                    if (!string.Equals(AppIdentity.RunValueName, "Classbell", StringComparison.Ordinal))
                        key.DeleteValue("Classbell", false);
                    Log.Info("Migrated the Windows startup entry to " + AppIdentity.RunValueName + ".");
                }
            }
            catch (Exception error) { Log.Error("Migrate startup setting", error); }
        }

        internal void SetStartup(bool enabled)
        {
            if (disposed) return;
            try
            {
                using (RegistryKey key = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (key == null) throw new InvalidOperationException("The Windows startup key is unavailable.");
                    if (enabled)
                    {
                        key.SetValue(AppIdentity.RunValueName, StartupCommand());
                        string legacy = key.GetValue("Classbell") as string;
                        if (string.Equals(legacy, StartupCommand(), StringComparison.OrdinalIgnoreCase))
                            key.DeleteValue("Classbell", false);
                    }
                    else
                    {
                        key.DeleteValue(AppIdentity.RunValueName, false);
                        string legacy = key.GetValue("Classbell") as string;
                        if (string.Equals(legacy, StartupCommand(), StringComparison.OrdinalIgnoreCase))
                            key.DeleteValue("Classbell", false);
                    }
                }
                settingsError = null;
                Log.Info("Startup setting changed to " + enabled + ".");
                Status(enabled ? AppIdentity.Name + " will start with Windows." : "Start with Windows is off.", false);
            }
            catch (Exception error)
            {
                Log.Error("Change startup setting", error);
                settingsError = "Couldn't change the Windows startup setting.";
                Status(settingsError, true);
            }
        }

        private void Record(Period period)
        {
            if (disposed) return;
            try { store.Record(preferences, period); }
            catch (IOException error)
            {
                Log.Error("Save launch history", error);
                Status("Couldn't save the class launch history.", false);
            }
            catch (UnauthorizedAccessException error)
            {
                Log.Error("Save launch history", error);
                Status("Couldn't save the class launch history.", false);
            }
            catch (System.Security.SecurityException error)
            {
                Log.Error("Save launch history", error);
                Status("Couldn't save the class launch history.", false);
            }
            catch (Exception error)
            {
                Log.Error("Save launch history", error);
                Status("Couldn't save the class launch history.", false);
            }
        }

        private bool TrySave()
        {
            if (store == null) return true;
            try { store.Save(preferences); return true; }
            catch (IOException error) { Log.Error("Save preferences", error); return false; }
            catch (UnauthorizedAccessException error) { Log.Error("Save preferences", error); return false; }
            catch (System.Security.SecurityException error) { Log.Error("Save preferences", error); return false; }
            catch (Exception error) { Log.Error("Save preferences", error); return false; }
        }

        private void JoinManual(string subject, string url)
        {
            if (disposed) return;
            DateTime now = Clock();
            Period period = Schedule.On(now).FirstOrDefault(item =>
                item.Subject == subject && now >= item.Start.AddMinutes(-5) && now < item.End);
            Join(period ?? new Period(subject, DateTime.MinValue, DateTime.MinValue), url, false);
        }

        private void RunPractice()
        {
            if (disposed || joining != null) return;
            string url;
            try { url = (Clipboard.GetText() ?? string.Empty).Trim(); }
            catch (System.Runtime.InteropServices.ExternalException error)
            {
                Log.Error("Read clipboard", error);
                Status("Couldn't read the clipboard. Try again.", true);
                return;
            }
            if (!TeamsMeeting.Valid(url))
            {
                Status("Copy a valid Microsoft Teams meeting link first.", true);
                return;
            }
            Join(null, url, false);
        }

        private void SetPhase(JoinPhase state)
        {
            if (disposed || phase == state) return;
            phase = state;
            phaseChangedAt = DateTime.UtcNow;
            RenderStatus();
            string subject = meetingPeriod == null ? "Practice" : meetingPeriod.Subject;
            Log.Info("Phase " + state + " for " + subject + ".");
            if (state == JoinPhase.NeedsAttention)
            {
                if (DateTime.UtcNow >= attentionNoticeAt.AddMinutes(1))
                {
                    attentionNoticeAt = DateTime.UtcNow;
                    Status(statusMenu.Text, true);
                }
            }
            else if (state != JoinPhase.Opening) Status(statusMenu.Text, true);
#if !NOCHAT
            if (state == JoinPhase.InMeeting) UpdateScheduledChat();
#endif
        }

        private void RenderStatus()
        {
            if (disposed) return;
            openTeamsMenu.Enabled = browserUrl != null;
            browserMenu.Enabled = browserUrl != null;
            string subject = meetingPeriod == null ? "Practice" : meetingPeriod.Subject;
            switch (phase)
            {
                case JoinPhase.Opening: statusMenu.Text = subject + " · Opening Teams"; break;
                case JoinPhase.Connecting: statusMenu.Text = subject + " · Join requested"; break;
                case JoinPhase.Lobby: statusMenu.Text = subject + " · Waiting in the lobby"; break;
                case JoinPhase.InMeeting: statusMenu.Text = subject + " · In meeting"; break;
                case JoinPhase.NeedsAttention: statusMenu.Text = subject + " · Check Teams"; break;
                case JoinPhase.Ended: statusMenu.Text = subject + " · Meeting ended"; break;
                default: statusMenu.Text = "No active meeting"; break;
            }
            if (chatDetail != null && phase == JoinPhase.InMeeting) statusMenu.Text += " · " + chatDetail;
        }

        private void ShowChatResult(string message)
        {
            if (disposed) return;
            chatDetail = message;
            RenderStatus();
            Status(message, true);
        }

        private void UpdateControls()
        {
            if (disposed) return;
            pauseMenu.Text = preferences.AutoJoin ? "Pause auto-join" : "Resume auto-join";
            tray.Text = AppIdentity.Name + (preferences.AutoJoin ? " · Auto-join on" : " · Auto-join paused");
        }

        private void Status(string message, bool notify)
        {
            Log.Info("Notice: " + message);
            if (disposed || !notify) return;
            try
            {
                tray.ShowBalloonTip(4500, AppIdentity.Name, message, ToolTipIcon.Info);
            }
            catch (ObjectDisposedException) { }
            catch (InvalidOperationException) { }
        }

        internal void SaveChat(string mode, string message, string subject)
        {
            MeetingChatMode choice;
            if ((!string.IsNullOrEmpty(subject) && !Schedule.Subjects.Contains(subject)) || disposed || !settingsAvailable || mode == null || !Enum.TryParse(mode, out choice) ||
                choice.ToString() != mode || !Enum.IsDefined(typeof(MeetingChatMode), choice) ||
                !TeamsMeeting.ValidChatMessage(message))
            {
                settingsError = "Choose a chat mode and enter a single-line message of up to 160 characters.";
                return;
            }
            var previousMode = preferences.ChatMode;
            string previousMessage = preferences.ChatMessage;
            preferences.ChatMode = choice;
            var previousOverrides = preferences.SubjectMessages;
            if (string.IsNullOrEmpty(subject)) preferences.ChatMessage = message;
            else
            {
                preferences.SubjectMessages = new System.Collections.Generic.Dictionary<string,string>(previousOverrides);
                preferences.SubjectMessages[subject] = message;
            }
            if (!TrySave())
            {
                preferences.ChatMode = previousMode;
                preferences.ChatMessage = previousMessage;
                preferences.SubjectMessages = previousOverrides;
                settingsError = "Couldn't save your chat settings.";
                return;
            }
            settingsError = null;
            Log.Info("Chat settings changed to " + choice + ".");
            CancelChatPost();
        }

        private string ChatLineFor(string subject)
        {
            if (!preferences.GeneratedMessages) return preferences.MessageFor(subject);
            string line = MessageGenerator.Next(subject, Schedule.QatarTime(DateTimeOffset.UtcNow), preferences.RecentMessages);
            preferences.RecentMessages = MessageGenerator.Remember(preferences.RecentMessages, line);
            if (!TrySave()) Log.Warn("Couldn't save the recent chat lines.");
            return line;
        }

        internal void SetMessageStyle(string style)
        {
            if (disposed || !settingsAvailable || (style != "Generated" && style != "Custom")) return;
            string previous = preferences.MessageStyle;
            preferences.MessageStyle = style;
            if (!TrySave())
            {
                preferences.MessageStyle = previous;
                settingsError = "Couldn't save your message style.";
                return;
            }
            settingsError = null;
            Log.Info("Message style changed to " + style + ".");
        }

        internal void ShuffleSamples()
        {
            chatSamples = MessageGenerator.Samples(Schedule.QatarTime(DateTimeOffset.UtcNow), 5);
        }

        internal void SaveLink(string subject, string url)
        {
            if (disposed || !settingsAvailable || subject == null || !Schedule.Subjects.Contains(subject, StringComparer.Ordinal)) return;
            url = (url ?? "").Trim();
            if (!TeamsMeeting.Valid(url))
            {
                settingsError = "That isn't a Teams meeting link.";
                return;
            }
            var previous = new System.Collections.Generic.Dictionary<string, string>(preferences.Links);
            preferences.Links[subject] = url;
            if (!TrySave())
            {
                preferences.Links = previous;
                settingsError = "Couldn't save the " + subject + " link.";
                return;
            }
            settingsError = null;
            Log.Info("Saved the " + subject + " meeting link.");
        }

        // Enough of a saved link to recognise it, without showing the whole meeting id.
        private static string LinkHint(string url)
        {
            Uri meeting;
            if (!Uri.TryCreate(url, UriKind.Absolute, out meeting)) return null;
            string path = Uri.UnescapeDataString(meeting.AbsolutePath).TrimEnd('/');
            string tail = new string(path.Where(char.IsLetterOrDigit).ToArray());
            return meeting.Host + "/…" + (tail.Length > 6 ? tail.Substring(tail.Length - 6) : tail);
        }

        internal object DashboardState()
        {
            if (chatSamples == null) ShuffleSamples();
            string status = null;
            if (!disposed && phase.HasValue) status = statusMenu.Text;
            return new
            {
                platform = "windows",
                autoJoin = preferences.AutoJoin,
                startup = disposed ? false : StartupEnabled(),
#if NOCHAT
                chatAvailable = false,
#else
                chatAvailable = true,
#endif
                chatMode = preferences.ChatMode.ToString(),
                chatMessage = preferences.ChatMessage,
                subjectMessages = preferences.SubjectMessages,
                messageStyle = preferences.GeneratedMessages ? "Generated" : "Custom",
                chatSamples = chatSamples,
                linkHints = Schedule.Subjects.Where(subject => preferences.LinkFor(subject) != null)
                    .ToDictionary(subject => subject, subject => LinkHint(preferences.LinkFor(subject))),
                subjects = Schedule.Subjects,
                settingsError = settingsError,
                settingsAvailable = settingsAvailable,
                status = status,
                linkedSubjects = Schedule.Subjects.Where(subject => preferences.LinkFor(subject) != null).ToArray()
            };
        }

        internal void JoinSubject(string subject)
        {
            if (disposed || !Schedule.Subjects.Contains(subject, StringComparer.Ordinal)) return;
            string url = preferences.LinkFor(subject);
            if (url != null) JoinManual(subject, url);
        }

        internal void PracticeLink(string url)
        {
            if (disposed || !TeamsMeeting.Valid(url)) return;
            Join(null, url, false);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && !disposed)
            {
                disposed = true;
                timer.Dispose();
                if (joining != null) joining.Cancel();
                CancelChatPost();
                tray.Visible = false;
                var menu = tray.ContextMenuStrip;
                var icon = tray.Icon;
                tray.Dispose();
                if (menu != null) menu.Dispose();
                if (icon != null) icon.Dispose();
                Log.Info("Stopped " + AppIdentity.Name + ".");
            }
            base.Dispose(disposing);
        }
    }
}
