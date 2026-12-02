using System;

namespace Classbell
{
    /// <summary>
    /// Tracks scheduled join attempts for the current class. A transient Teams failure
    /// is retried a few times instead of being recorded as a completed launch.
    /// </summary>
    internal sealed class JoinScheduler
    {
        internal const int MaxAttempts = 4;
        internal static readonly TimeSpan RetryDelay = TimeSpan.FromSeconds(30);

        private string key;
        private DateTime attemptedAtUtc;
        private int attempts;

        internal bool ShouldAttempt(Period period, DateTime nowUtc, bool opened)
        {
            if (period == null || opened) return false;
            if (!string.Equals(key, period.Key, StringComparison.Ordinal)) return true;
            return attempts < MaxAttempts && nowUtc >= attemptedAtUtc + RetryDelay;
        }

        internal int RecordAttempt(Period period, DateTime nowUtc)
        {
            if (period == null) return 0;
            if (!string.Equals(key, period.Key, StringComparison.Ordinal))
            {
                key = period.Key;
                attempts = 0;
            }
            attempts++;
            attemptedAtUtc = nowUtc;
            return attempts;
        }

        internal int AttemptsFor(Period period)
        {
            return period != null && string.Equals(key, period.Key, StringComparison.Ordinal) ? attempts : 0;
        }

        internal void Reset()
        {
            key = null;
            attempts = 0;
            attemptedAtUtc = DateTime.MinValue;
        }
    }
}
