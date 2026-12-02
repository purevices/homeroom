using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Automation;

namespace Classbell
{
    internal enum ChatResult { Drafted, Submitted, Unconfirmed }

    internal static partial class TeamsMeeting
    {
#if !NOCHAT
        private static readonly string[] ChatPaneLabels = { "Meeting chat", "Meeting conversation" };
        private static readonly string[] ChatButtons = { "Show conversation", "Show chat", "Open meeting chat", "Chat", "Chat (Ctrl+Shift+G)" };
        private static readonly string[] ComposeLabels = { "Type a message", "Type a message…", "Type a message...", "Type a new message",
            "Type a message here", "Message compose box", "Compose message", "Enter a message", "Message" };
        private static readonly string[] SendLabels = { "Send", "Send message", "Send (Enter)", "Send message (Enter)" };

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint SendInput(uint count, NativeInput[] inputs, int size);

#endif
        internal static bool ValidChatMessage(string message)
        {
            if (string.IsNullOrWhiteSpace(message) || message.Length > 160) return false;
            for (int index = 0; index < message.Length; index++)
            {
                char character = message[index];
                if (char.IsHighSurrogate(character))
                {
                    if (index + 1 >= message.Length || !char.IsLowSurrogate(message[index + 1])) return false;
                    index++;
                    continue;
                }
                if (char.IsLowSurrogate(character) || char.IsControl(character) ||
                    character == '\u2028' || character == '\u2029') return false;
            }
            return true;
        }

#if !NOCHAT
        internal static ChatResult UpdateMeetingChat(MeetingWindow target, MeetingChatMode mode, string message, CancellationToken cancellation)
        {
            if (mode != MeetingChatMode.DraftOnly && mode != MeetingChatMode.AutoSend) return ChatResult.Unconfirmed;
            if (!PrepareChatDraft(target, message, cancellation)) return ChatResult.Unconfirmed;
            if (mode == MeetingChatMode.DraftOnly) return ChatResult.Drafted;
            var window = AutomationElement.FromHandle(target.Handle);
            var sendTimer = Stopwatch.StartNew();
            while (sendTimer.Elapsed < TimeSpan.FromSeconds(4))
            {
                cancellation.ThrowIfCancellationRequested();
                var editor = FindChatEditor(window);
                if (editor == null || ReadEditor(editor) != message) return ChatResult.Unconfirmed;
                var send = FindSend(window);
                if (send != null && send.Current.IsEnabled)
                {
                    if (ReadStatus(target) != JoinPhase.InMeeting || ReadEditor(editor) != message) return ChatResult.Unconfirmed;
                    ChatSnapshot previous = SnapshotChat(window, message);
                    cancellation.ThrowIfCancellationRequested();
                    ((InvokePattern)send.GetCurrentPattern(InvokePattern.Pattern)).Invoke();
                    return WaitForChatSubmission(window, message, previous, cancellation);
                }
                Thread.Sleep(200);
            }
            return ChatResult.Unconfirmed;
        }

        internal static bool PrepareChatDraft(MeetingWindow target, string message, CancellationToken cancellation)
        {
            if (!ValidChatMessage(message) || ReadStatus(target) != JoinPhase.InMeeting) return false;
            cancellation.ThrowIfCancellationRequested();
            var window = AutomationElement.FromHandle(target.Handle);
            var editor = FindChatEditor(window);
            if (editor == null)
            {
                if (!OpenMeetingChat(window, cancellation)) return false;
                var paneTimer = Stopwatch.StartNew();
                while (paneTimer.Elapsed < TimeSpan.FromSeconds(6) && editor == null)
                {
                    cancellation.ThrowIfCancellationRequested();
                    Thread.Sleep(200);
                    editor = FindChatEditor(window);
                }
            }

            if (editor == null || ReadEditor(editor) != "") return false;
            cancellation.ThrowIfCancellationRequested();
            return TypeInEditor(target, editor, message, cancellation) &&
                WaitForDraft(editor, message, 2500, cancellation) && SendReady(window, cancellation);
        }

        private static AutomationElement FindSend(AutomationElement window)
        {
            return FindControl(window, SendLabels, AutomationElement.IsInvokePatternAvailableProperty);
        }

        private static bool SendReady(AutomationElement window, CancellationToken cancellation)
        {
            var timer = Stopwatch.StartNew();
            while (timer.Elapsed < TimeSpan.FromSeconds(2))
            {
                cancellation.ThrowIfCancellationRequested();
                try
                {
                    var send = FindSend(window);
                    if (send != null && send.Current.IsEnabled) return true;
                }
                catch (ElementNotAvailableException) { }
                catch (InvalidOperationException) { }
                catch (COMException) { }
                Thread.Sleep(100);
            }
            return false;
        }

        private static bool ClearEditor(AutomationElement editor, CancellationToken cancellation)
        {
            object value;
            if (editor.TryGetCurrentPattern(ValuePattern.Pattern, out value) && !((ValuePattern)value).Current.IsReadOnly)
            {
                try { ((ValuePattern)value).SetValue(""); }
                catch (InvalidOperationException) { }
                catch (COMException) { }
                return WaitForDraft(editor, "", 800, cancellation);
            }
            return ReadEditor(editor) == "";
        }

        private static bool OpenMeetingChat(AutomationElement window, CancellationToken cancellation)
        {
            if (ChatPaneVisible(window)) return true;
            var expandable = FindControl(window, ChatButtons, AutomationElement.IsExpandCollapsePatternAvailableProperty);
            if (expandable != null && expandable.Current.IsEnabled)
            {
                var chat = (ExpandCollapsePattern)expandable.GetCurrentPattern(ExpandCollapsePattern.Pattern);
                cancellation.ThrowIfCancellationRequested();
                if (chat.Current.ExpandCollapseState == ExpandCollapseState.Collapsed) chat.Expand();
                return true;
            }

            var button = FindControl(window, ChatButtons, AutomationElement.IsInvokePatternAvailableProperty);
            if (button == null || !button.Current.IsEnabled) return false;
            cancellation.ThrowIfCancellationRequested();
            ((InvokePattern)button.GetCurrentPattern(InvokePattern.Pattern)).Invoke();
            return true;
        }

        private static bool ChatPaneVisible(AutomationElement window)
        {
            return FindChatPane(window) != null;
        }

        private static AutomationElement FindChatPane(AutomationElement window)
        {
            foreach (AutomationElement item in LabelMatches(window, ChatPaneLabels))
            {
                try
                {
                    if (!item.Current.IsOffscreen) return item;
                }
                catch (ElementNotAvailableException) { }
                catch (InvalidOperationException) { }
                catch (COMException) { }
            }
            return null;
        }

        private static AutomationElement FindChatEditor(AutomationElement window)
        {
            if (!ChatPaneVisible(window)) return null;
            AutomationElement found = null;
            int foundScore = -1;
            foreach (AutomationElement item in LabelMatches(window, ComposeLabels))
            {
                try
                {
                    var info = item.Current;
                    if (info.IsOffscreen || !info.IsEnabled || !info.IsKeyboardFocusable ||
                        (info.ControlType != ControlType.Edit && info.ControlType != ControlType.Document)) continue;
                    int score = 0;
                    if (info.ControlType == ControlType.Document) score += 2;
                    if (info.AutomationId != null &&
                        info.AutomationId.StartsWith("new-message-", StringComparison.Ordinal)) score += 4;
                    if (score > foundScore)
                    {
                        found = item;
                        foundScore = score;
                    }
                }
                catch (ElementNotAvailableException) { }
                catch (InvalidOperationException) { }
                catch (COMException) { }
            }
            return found;
        }

        private static string ReadEditor(AutomationElement editor)
        {
            object pattern;
            string text;
            if (editor.TryGetCurrentPattern(ValuePattern.Pattern, out pattern)) text = ((ValuePattern)pattern).Current.Value;
            else if (editor.TryGetCurrentPattern(TextPattern.Pattern, out pattern)) text = ((TextPattern)pattern).DocumentRange.GetText(256);
            else return null;

            // Teams' WebView2 composer exposes its visible placeholder as the value of an empty draft.
            if ((text == "Type a message\n" || text == "Type a message\r\n") &&
                editor.Current.AutomationId != null &&
                editor.Current.AutomationId.StartsWith("new-message-", StringComparison.Ordinal) &&
                editor.Current.Name == "Type a message") return "";
            return text == null ? null : text.TrimEnd('\r', '\n', '\u200b');
        }

        private static bool WaitForDraft(AutomationElement editor, string message, int milliseconds, CancellationToken cancellation)
        {
            var timer = Stopwatch.StartNew();
            while (timer.ElapsedMilliseconds < milliseconds)
            {
                cancellation.ThrowIfCancellationRequested();
                string draft = ReadEditor(editor);
                if (draft == message) return true;
                if (draft == null || !message.StartsWith(draft, StringComparison.Ordinal)) return false;
                Thread.Sleep(120);
            }
            return false;
        }

        private static bool TypeInEditor(MeetingWindow target, AutomationElement editor, string message, CancellationToken cancellation)
        {
            if (!target.Focus() || GetForegroundWindow() != target.Handle) return false;
            editor.SetFocus();
            var focusTimer = Stopwatch.StartNew();
            while (!EditorHasFocus(editor))
            {
                cancellation.ThrowIfCancellationRequested();
                if (GetForegroundWindow() != target.Handle || focusTimer.ElapsedMilliseconds >= 1200) return false;
                Thread.Sleep(50);
            }
            if (ReadEditor(editor) != "" || GetForegroundWindow() != target.Handle) return false;

            var inputs = new List<NativeInput>(message.Length * 2);
            for (int index = 0; index < message.Length; index++)
            {
                // Surrogate pairs are sent as their two UTF-16 code units, in order.
                inputs.Add(NativeInput.Unicode(message[index], false));
                inputs.Add(NativeInput.Unicode(message[index], true));
            }
            var buffer = inputs.ToArray();
            cancellation.ThrowIfCancellationRequested();
            return GetForegroundWindow() == target.Handle && EditorHasFocus(editor) &&
                SendInput((uint)buffer.Length, buffer, Marshal.SizeOf(typeof(NativeInput))) == buffer.Length;
        }

        private static bool EditorHasFocus(AutomationElement editor)
        {
            var id = editor.GetRuntimeId();
            var focused = AutomationElement.FocusedElement;
            while (focused != null)
            {
                if (id.SequenceEqual(focused.GetRuntimeId())) return true;
                focused = TreeWalker.RawViewWalker.GetParent(focused);
            }
            return false;
        }

        private static ChatResult WaitForChatSubmission(AutomationElement window, string message, ChatSnapshot previous, CancellationToken cancellation)
        {
            var timer = Stopwatch.StartNew();
            while (timer.Elapsed < TimeSpan.FromSeconds(5))
            {
                cancellation.ThrowIfCancellationRequested();
                var editor = FindChatEditor(window);
                if (editor != null && ReadEditor(editor) == "")
                {
                    ChatSnapshot current = SnapshotChat(window, message);
                    if (current.ListItems > previous.ListItems || current.MessageMatches > previous.MessageMatches)
                        return ChatResult.Submitted;
                }
                Thread.Sleep(250);
            }
            return ChatResult.Unconfirmed;
        }

        private struct ChatSnapshot
        {
            internal int ListItems;
            internal int MessageMatches;
        }

        private static ChatSnapshot SnapshotChat(AutomationElement window, string message)
        {
            AutomationElement pane = FindChatPane(window);
            int items = CountListItems(pane ?? window);
            if (items == 0 && pane != null) items = CountListItems(window);
            return new ChatSnapshot { ListItems = items, MessageMatches = CountChatMessages(window, message) };
        }

        private static int CountListItems(AutomationElement scope)
        {
            int items = 0;
            try
            {
                var condition = new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ListItem);
                foreach (AutomationElement item in scope.FindAll(TreeScope.Descendants, condition))
                    if (!item.Current.IsOffscreen) items++;
            }
            catch (ElementNotAvailableException) { }
            catch (InvalidOperationException) { }
            catch (COMException) { }
            return items;
        }

        private static int CountChatMessages(AutomationElement window, string message)
        {
            try
            {
                return LabelMatches(window, new[] { message }).Cast<AutomationElement>()
                    .Count(item => !item.Current.IsOffscreen &&
                        (item.Current.ControlType == ControlType.Text || item.Current.ControlType == ControlType.ListItem));
            }
            catch (ElementNotAvailableException) { return 0; }
            catch (InvalidOperationException) { return 0; }
            catch (COMException) { return 0; }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct NativeInput
        {
            private uint type;
            private InputData data;

            internal static NativeInput Unicode(char character, bool keyUp)
            {
                return new NativeInput { type = 1, data = new InputData { Keyboard = new KeyboardInput {
                    ScanCode = character, Flags = keyUp ? 0x0006u : 0x0004u } } };
            }
        }

        [StructLayout(LayoutKind.Explicit)]
        private struct InputData
        {
            [FieldOffset(0)] internal KeyboardInput Keyboard;
            [FieldOffset(0)] private MouseInput mouse;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct KeyboardInput
        {
            internal ushort VirtualKey, ScanCode;
            internal uint Flags, Time;
            internal UIntPtr ExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MouseInput
        {
            internal int X, Y;
            internal uint MouseData, Flags, Time;
            internal UIntPtr ExtraInfo;
        }
#endif
    }
}
