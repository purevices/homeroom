using System;

namespace Classbell
{
    /// <summary>
    /// Turns raw Teams observations into stable phase changes. Two consecutive
    /// in-meeting observations are required so a transient toolbar read cannot
    /// mark a lobby as attendance.
    /// </summary>
    internal sealed class MeetingTracker
    {
        private bool trackedPresence;
        private JoinPhase? priorObservation;
        private int missingObservations;
        private DateTime requestedAtUtc;

        internal void Reset()
        {
            trackedPresence = false;
            priorObservation = null;
            missingObservations = 0;
            requestedAtUtc = DateTime.MinValue;
        }

        internal void Begin(DateTime nowUtc)
        {
            Reset();
            requestedAtUtc = nowUtc;
        }

        internal JoinPhase? Observe(JoinPhase? seen, DateTime nowUtc)
        {
            if (seen == JoinPhase.Ended)
                return trackedPresence ? JoinPhase.Ended : JoinPhase.NeedsAttention;

            if (seen == null)
            {
                if (++missingObservations >= 3) return JoinPhase.NeedsAttention;
                priorObservation = null;
                return null;
            }

            missingObservations = 0;
            if (seen == JoinPhase.Lobby || (seen == JoinPhase.InMeeting && priorObservation == seen))
            {
                trackedPresence = true;
                priorObservation = seen;
                return seen;
            }
            if (seen == JoinPhase.NeedsAttention && nowUtc - requestedAtUtc >= TimeSpan.FromSeconds(7))
            {
                priorObservation = seen;
                return seen;
            }
            priorObservation = seen;
            return null;
        }
    }
}
