using System;

namespace Classbell
{
    /// <summary>
    /// Small, UI-free rules used by the host so the timing behavior can be
    /// checked without starting WinForms or Teams.
    /// </summary>
    internal static class HostPolicy
    {
        internal static readonly TimeSpan ScanTimeout = TimeSpan.FromSeconds(8);
        internal static readonly TimeSpan ScanAbandon = TimeSpan.FromSeconds(20);
        internal static readonly TimeSpan MeetingEndGrace = TimeSpan.FromMinutes(2);

        internal static bool ScanTimedOut(DateTime nowUtc, DateTime scanStartedUtc)
        {
            return nowUtc - scanStartedUtc >= ScanTimeout;
        }

        internal static bool ScanAbandoned(DateTime nowUtc, DateTime scanStartedUtc)
        {
            return nowUtc - scanStartedUtc >= ScanAbandon;
        }

        internal static bool ShouldCancelJoinAtEnd(DateTime nowQatar, Period period, bool joiningScheduled)
        {
            return period != null && joiningScheduled && nowQatar >= period.End;
        }

        internal static bool ShouldClearMeeting(DateTime nowQatar, Period period, JoinPhase? phase,
            DateTime phaseChangedAtUtc, DateTime nowUtc)
        {
            return period != null && nowQatar >= period.End &&
                (phase == JoinPhase.Ended || phase == JoinPhase.NeedsAttention) &&
                nowUtc >= phaseChangedAtUtc + MeetingEndGrace;
        }
    }
}
