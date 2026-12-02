using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;

namespace Classbell
{
    internal enum JoinPhase { Opening, Connecting, Lobby, InMeeting, NeedsAttention, Ended }

    internal static partial class TeamsMeeting
    {
        private delegate bool WindowEnumerator(IntPtr handle, IntPtr state);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(WindowEnumerator callback, IntPtr state);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr handle, out uint processId);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr handle);

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr handle);

        [DllImport("user32.dll")]
        private static extern bool ShowWindowAsync(IntPtr handle, int command);

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr handle);

        private static readonly string[] CameraNames = { "Camera", "Video", "Camera toggle" };
        private static readonly string[] CameraOff = { "Turn camera on", "Turn your camera on", "Turn video on", "Turn camera on (Ctrl+Shift+O)" };
        private static readonly string[] CameraOn = { "Turn camera off", "Turn your camera off", "Turn video off", "Turn camera off (Ctrl+Shift+O)" };
        private static readonly string[] MicNames = { "Mic", "Microphone", "Microphone toggle" };
        private static readonly string[] MicOff = { "Unmute microphone", "Unmute mic", "Turn microphone on", "Turn your mic on", "Unmute mic (Ctrl+Shift+M)" };
        private static readonly string[] MicOn = { "Mute microphone", "Mute mic", "Turn microphone off", "Turn your mic off", "Mute mic (Ctrl+Shift+M)" };
        private static readonly string[] LobbyMessages = { "Someone in the meeting should let you in soon",
            "Someone in the meeting should let you in soon.", "We've let people know you're waiting",
            "We've let people know you're waiting.", "We’ve let people know you’re waiting.",
            "When the meeting starts, we'll let people know you're waiting.",
            "When the meeting starts, we’ll let people know you’re waiting.", "Please wait for the organizer to let you in." };
        private static readonly string[] LobbyLabels = { "Waiting in the lobby", "Waiting in lobby", "Waiting to be admitted" };
        private static readonly string[] JoinLabels = { "Join now" };
        private static readonly string[] AttendeeActions = { "People", "Show participants", "Hide participants", "Participants", "People (Ctrl+Shift+U)" };
        private static readonly string[] MeetingActions = { "Raise", "Raise hand", "React", "Share", "Share content", "Show conversation", "Chat" };
        private static readonly string[] LeaveActions = { "Leave", "Leave meeting", "Hang up", "Leave (Ctrl+Shift+H)" };
        private static readonly string[] StatusLabels = LobbyMessages.Concat(LobbyLabels).Concat(JoinLabels)
            .Concat(AttendeeActions).Concat(MeetingActions).Concat(LeaveActions).ToArray();

        internal static bool Valid(string url)
        {
            Uri meeting;
            return url != null && url.StartsWith("https://", StringComparison.OrdinalIgnoreCase) &&
                Uri.TryCreate(url, UriKind.Absolute, out meeting) && meeting.Scheme == Uri.UriSchemeHttps &&
                meeting.IsDefaultPort && meeting.UserInfo.Length == 0 &&
                (meeting.Host == "teams.microsoft.com" || meeting.Host == "teams.cloud.microsoft" || meeting.Host == "teams.live.com") &&
                (meeting.AbsolutePath.StartsWith("/l/meetup-join/", StringComparison.Ordinal) ||
                 meeting.AbsolutePath.StartsWith("/meet/", StringComparison.Ordinal));
        }

        internal static string DesktopLink(string url)
        {
            if (!Valid(url)) throw new ArgumentException("A Teams meeting link is required.");
            return "msteams://" + url.Substring("https://".Length);
        }

        internal static JoinResult OpenAndJoin(string url, CancellationToken cancellation, bool micOn = false, bool cameraOn = false)
        {
            var scan = Task.Run(() => FindPreJoin());
            HashSet<string> alreadyOpen = null;
            try
            {
                if (scan.Wait(5000, cancellation))
                    alreadyOpen = new HashSet<string>(scan.Result.Select(screen => screen.Key));
            }
            catch (AggregateException error) { Log.Error("Initial Teams scan", error); }
            cancellation.ThrowIfCancellationRequested();
            try { Open(DesktopLink(url)); }
            catch (Win32Exception error)
            {
                Log.Warn("The Teams app protocol did not open: " + error.Message);
                try { Open(url); }
                catch (Exception fallback) { Log.Error("Open meeting in browser", fallback); }
                return new JoinResult(null, false);
            }

            // A slow initial scan must not skip the join. Keep watching for the
            // new pre-join window after Teams has been asked to open.
            var baseline = alreadyOpen ?? new HashSet<string>();
            MeetingWindow observed = null;
            using (var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation))
            {
                CancellationToken joinToken = deadline.Token;
                var attempt = Task.Run(() => WaitForPreJoin(baseline, target => Volatile.Write(ref observed, target), joinToken, micOn, cameraOn));
                bool requested = false;
                try
                {
                    requested = attempt.Wait(60000, cancellation) && attempt.Result;
                }
                catch (AggregateException error)
                {
                    cancellation.ThrowIfCancellationRequested();
                    Log.Error("Wait for Teams pre-join", error);
                }
                finally { deadline.Cancel(); }
                if (!requested) Log.Warn("Teams did not present a joinable pre-join screen for " + Log.Redact(url) + ".");
                return new JoinResult(Volatile.Read(ref observed), requested);
            }
        }

        private static bool WaitForPreJoin(HashSet<string> alreadyOpen, Action<MeetingWindow> observe, CancellationToken cancellation, bool micOn, bool cameraOn)
        {
            var timer = Stopwatch.StartNew();
            IntPtr tracked = IntPtr.Zero;
            while (timer.Elapsed < TimeSpan.FromSeconds(60))
            {
                cancellation.ThrowIfCancellationRequested();
                List<PreJoin> screens;
                try { screens = FindPreJoin(); }
                catch (Exception error)
                {
                    Log.Error("Scan for Teams pre-join", error);
                    Thread.Sleep(500);
                    continue;
                }
                var opened = screens.Where(screen => !alreadyOpen.Contains(screen.Key) &&
                    (tracked == IntPtr.Zero || screen.Handle == tracked)).ToList();
                if (opened.Count > 0)
                {
                    PreJoin screen = opened[0];
                    try
                    {
                        if (tracked == IntPtr.Zero)
                        {
                            tracked = screen.Handle;
                            observe(new MeetingWindow(tracked));
                        }
                        if (TryJoinPreJoin(screen.Window, screen.Join, cancellation, micOn, cameraOn)) return true;
                    }
                    catch (ElementNotAvailableException) { }
                    catch (InvalidOperationException) { }
                    catch (COMException) { }
                    catch (TimeoutException) { }
                }
                Thread.Sleep(500);
            }
            Log.Warn("No joinable Teams pre-join screen appeared within 60 seconds.");
            return false;
        }

        internal static JoinPhase? ReadStatus(MeetingWindow target)
        {
            if (!target.Exists) return JoinPhase.Ended;
            try
            {
                var window = AutomationElement.FromHandle(target.Handle);
                var labels = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                var actions = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (AutomationElement match in LabelMatches(window, StatusLabels))
                {
                    try
                    {
                        AutomationElement.AutomationElementInformation control = match.Current;
                        if (control.IsOffscreen) continue;
                        labels.Add(control.Name);
                        if (control.IsEnabled && control.ControlType == ControlType.Button) actions.Add(control.Name);
                    }
                    catch (ElementNotAvailableException) { }
                    catch (InvalidOperationException) { }
                    catch (COMException) { }
                }
                return ClassifyStatus(labels.Overlaps(LobbyMessages), labels.Overlaps(LobbyLabels), actions.Overlaps(JoinLabels),
                    actions.Overlaps(AttendeeActions), actions.Overlaps(MeetingActions), actions.Overlaps(LeaveActions));
            }
            catch (ElementNotAvailableException) { return null; }
            catch (InvalidOperationException) { return null; }
            catch (COMException) { return null; }
            catch (TimeoutException) { return null; }
        }

        internal static JoinPhase? ClassifyStatus(bool lobbyMessage, bool lobbyLabel, bool preJoin, bool participants, bool meetingAction, bool leave)
        {
            // Teams may show a Leave control during pre-join or while waiting in the lobby.
            if (lobbyMessage || (lobbyLabel && !(participants && meetingAction))) return JoinPhase.Lobby;
            if (preJoin) return JoinPhase.NeedsAttention;
            return participants && meetingAction && leave ? (JoinPhase?)JoinPhase.InMeeting : null;
        }

        internal static void Open(string url)
        {
            using (Process.Start(new ProcessStartInfo(url) { UseShellExecute = true })) { }
        }

        internal static bool TryJoinPreJoin(AutomationElement window, AutomationElement join, CancellationToken cancellation, bool micOn = false, bool cameraOn = false)
        {
            cancellation.ThrowIfCancellationRequested();
            // Re-read changed controls on a later pass before invoking Join.
            if (!DeviceMatches(window, CameraNames, CameraOff, CameraOn, cameraOn)) return false;
            if (NoAudio(window))
            {
                if (micOn)
                {
                    var computer = FindControl(window, new[] { "Computer audio" }, AutomationElement.IsSelectionItemPatternAvailableProperty);
                    if (computer != null && computer.Current.IsEnabled)
                        ((SelectionItemPattern)computer.GetCurrentPattern(SelectionItemPattern.Pattern)).Select();
                    return false;
                }
            }
            else if (!DeviceMatches(window, MicNames, MicOff, MicOn, micOn)) return false;

            cancellation.ThrowIfCancellationRequested();
            object invoke;
            if (!join.Current.IsEnabled || !join.TryGetCurrentPattern(InvokePattern.Pattern, out invoke)) return false;
            ((InvokePattern)invoke).Invoke();
            return true;
        }

        private static List<PreJoin> FindPreJoin()
        {
            var screens = new List<PreJoin>();
            var teamProcesses = new HashSet<uint>();
            foreach (string processName in new[] { "ms-teams", "Teams" })
            {
                foreach (Process process in Process.GetProcessesByName(processName))
                using (process) teamProcesses.Add((uint)process.Id);
            }
            if (teamProcesses.Count == 0) return screens;

            var windows = new List<IntPtr>();
            EnumWindows((handle, state) =>
            {
                uint processId;
                GetWindowThreadProcessId(handle, out processId);
                if (teamProcesses.Contains(processId) && IsWindowVisible(handle)) windows.Add(handle);
                return true;
            }, IntPtr.Zero);
            foreach (IntPtr handle in windows)
            {
                try
                {
                    var window = AutomationElement.FromHandle(handle);
                    var join = FindControl(window, JoinLabels, AutomationElement.IsInvokePatternAvailableProperty);
                    if (join != null) screens.Add(new PreJoin(handle, window, join));
                }
                catch (ElementNotAvailableException) { }
                catch (InvalidOperationException) { }
                catch (COMException) { }
            }
            return screens;
        }

        private static AutomationElementCollection LabelMatches(AutomationElement window, string[] names)
        {
            Condition[] labels = names.Select(name => (Condition)new PropertyCondition(
                AutomationElement.NameProperty, name, PropertyConditionFlags.IgnoreCase)).ToArray();
            return window.FindAll(TreeScope.Descendants, labels.Length == 1 ? labels[0] : new OrCondition(labels));
        }

        private static AutomationElement FindControl(AutomationElement window, string[] names, AutomationProperty pattern)
        {
            // Teams often exposes the same action more than once (toolbar plus
            // overflow). Prefer an enabled, on-screen match instead of failing
            // the whole join when more than one element matches.
            AutomationElement control = null;
            bool controlEnabled = false;
            foreach (AutomationElement match in LabelMatches(window, names))
            {
                try
                {
                    var info = match.Current;
                    if (info.IsOffscreen || !Equals(match.GetCurrentPropertyValue(pattern), true)) continue;
                    if (control == null || (!controlEnabled && info.IsEnabled))
                    {
                        control = match;
                        controlEnabled = info.IsEnabled;
                    }
                }
                catch (ElementNotAvailableException) { }
                catch (InvalidOperationException) { }
                catch (COMException) { }
            }
            return control;
        }

        private static bool DeviceMatches(AutomationElement window, string[] names, string[] offLabels, string[] onLabels, bool wantOn)
        {
            var actions = offLabels.Concat(onLabels).ToArray();
            AutomationElement action = FindControl(window, actions, AutomationElement.IsTogglePatternAvailableProperty) ??
                FindControl(window, actions, AutomationElement.IsInvokePatternAvailableProperty);
            object pattern;
            if (action != null)
            {
                var label = action.Current.Name;
                if ((wantOn ? onLabels : offLabels).Contains(label, StringComparer.OrdinalIgnoreCase)) return true;
                if (!(wantOn ? offLabels : onLabels).Contains(label, StringComparer.OrdinalIgnoreCase)) return false;
                if (action.Current.IsEnabled)
                {
                    if (action.TryGetCurrentPattern(TogglePattern.Pattern, out pattern)) ((TogglePattern)pattern).Toggle();
                    else if (action.TryGetCurrentPattern(InvokePattern.Pattern, out pattern)) ((InvokePattern)pattern).Invoke();
                }
                return false;
            }

            AutomationElement button = FindControl(window, names, AutomationElement.IsTogglePatternAvailableProperty);
            if (button != null && button.TryGetCurrentPattern(TogglePattern.Pattern, out pattern))
            {
                var toggle = (TogglePattern)pattern;
                var state = toggle.Current.ToggleState;
                if (state == (wantOn ? ToggleState.On : ToggleState.Off)) return true;
                if (state != ToggleState.Indeterminate && button.Current.IsEnabled) toggle.Toggle();
                return false;
            }
            return false;
        }

        private static bool NoAudio(AutomationElement window)
        {
            AutomationElement option = FindControl(window, new[] { "Audio off", "Don't use audio" },
                AutomationElement.IsSelectionItemPatternAvailableProperty);
            object selection;
            return option != null && option.TryGetCurrentPattern(SelectionItemPattern.Pattern, out selection) &&
                ((SelectionItemPattern)selection).Current.IsSelected;
        }

        private sealed class PreJoin
        {
            internal readonly IntPtr Handle;
            internal readonly AutomationElement Window;
            internal readonly AutomationElement Join;
            internal readonly string Key;

            internal PreJoin(IntPtr handle, AutomationElement window, AutomationElement join)
            {
                Handle = handle;
                Window = window;
                Join = join;
                Key = window.Current.ProcessId + ":" + window.Current.NativeWindowHandle + ":" + string.Join(".", join.GetRuntimeId());
            }
        }

        internal sealed class JoinResult
        {
            internal readonly MeetingWindow Window;
            internal readonly bool Requested;

            internal JoinResult(MeetingWindow window, bool requested) { Window = window; Requested = requested; }
        }

        internal sealed class MeetingWindow
        {
            internal readonly IntPtr Handle;
            private readonly uint processId;

            internal MeetingWindow(IntPtr handle)
            {
                Handle = handle;
                GetWindowThreadProcessId(handle, out processId);
            }

            internal bool Exists
            {
                get
                {
                    uint current;
                    return GetWindowThreadProcessId(Handle, out current) != 0 && current == processId;
                }
            }

            internal bool Focus()
            {
                if (!Exists) return false;
                if (IsIconic(Handle)) ShowWindowAsync(Handle, 9);
                SetForegroundWindow(Handle);
                return true;
            }
        }
    }
}
