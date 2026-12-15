using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace Classbell
{
    // Builds a low-key Taglish attendance line for meeting chat, different every class:
    // optional greeting + a "present" line + optional thanks, with casing and punctuation
    // that drift the way a person types ("Present po" one day, "gm po present" the next).
    internal static class MessageGenerator
    {
        internal const int RecentLimit = 20;

        private static readonly string[] Morning =
        {
            "gm", "gm po", "good morning", "good morning po", "morning po", "goodmorning po",
            "magandang umaga po", "magandang umaga", "g'morning po", "morning",
        };

        private static readonly string[] Afternoon =
        {
            "good afternoon", "good afternoon po", "magandang hapon po", "magandang hapon", "good aft po", "hapon po",
        };

        private static readonly string[] Anytime = { "hello po", "hi po", "hello", "hi", "hellooo po" };

        // {s} is replaced with how a student would type the subject.
        private static readonly string[] Present =
        {
            "present", "present po", "present po ako", "present na po", "present na", "here po", "here",
            "andito na po", "nandito na po ako", "nandito na po", "andito po", "present po, nakapasok na",
            "nakajoin na po, present", "joined na po, present", "present po, ready na", "present, ready na po",
            "present po sa {s}", "{s} - present po", "present po for {s}", "present for {s} po", "{s} present po",
            "attendance po: present", "ako po ay present", "present po ako for {s}", "here po for {s}",
        };

        private static readonly Dictionary<string, string[]> SubjectLines = new Dictionary<string, string[]>
        {
            { "Filipino", new[] { "narito na po ako", "present po, handa na po", "magandang araw po, present po" } },
            { "English", new[] { "present and ready", "present, good to go", "here and ready po" } },
            { "Math", new[] { "present po, ready na sa math", "present, dala ko na calculator" } },
            { "Science", new[] { "present po, ready na sa science" } },
            { "Homeroom", new[] { "present po sa homeroom", "good day po, present" } },
        };

        private static readonly Dictionary<string, string[]> Spoken = new Dictionary<string, string[]>
        {
            { "Homeroom", new[] { "homeroom", "Homeroom", "HR" } },
            { "English", new[] { "english", "English", "eng" } },
            { "Filipino", new[] { "filipino", "Filipino", "fil" } },
            { "MAPEH", new[] { "MAPEH", "mapeh" } },
            { "Math", new[] { "math", "Math" } },
            { "Values Education", new[] { "values", "Values", "VE", "ESP" } },
            { "ICT", new[] { "ICT", "ict" } },
            { "Science", new[] { "science", "Science", "sci" } },
            { "TLE", new[] { "TLE", "tle" } },
            { "AP", new[] { "AP", "ap", "araling panlipunan" } },
        };

        private static readonly string[] Thanks = { "ty po", "thank you po", "salamat po", "thanks po", "tysm po", "salamat" };
        private static readonly string[] Joiners = { " ", " ", ", ", ", ", "! ", ". ", " - " };
        private static readonly Random Shared = new Random();

        /// <summary>A fresh line that does not repeat any of the recent ones.</summary>
        internal static string Next(string subject, DateTime qatarNow, IList<string> recent)
        {
            var seen = new HashSet<string>((recent ?? new string[0]).Select(Key));
            string message = null;
            for (int attempt = 0; attempt < 60; attempt++)
            {
                message = Compose(subject, qatarNow, Shared);
                if (!seen.Contains(Key(message)) && TeamsMeeting.ValidChatMessage(message)) return message;
            }
            return message;
        }

        /// <summary>Several different sample lines, for the dashboard preview.</summary>
        internal static string[] Samples(DateTime qatarNow, int count)
        {
            var subjects = Schedule.Subjects.ToArray();
            var picked = new List<string>();
            for (int index = 0; picked.Count < count && index < count * 20; index++)
            {
                string line = Next(subjects[Shared.Next(subjects.Length)], qatarNow, picked);
                if (!picked.Any(other => Key(other) == Key(line))) picked.Add(line);
            }
            return picked.ToArray();
        }

        /// <summary>Records a sent line so the next few classes avoid it.</summary>
        internal static List<string> Remember(IList<string> recent, string message)
        {
            var list = new List<string>(recent ?? new string[0]);
            list.Add(message);
            if (list.Count > RecentLimit) list.RemoveRange(0, list.Count - RecentLimit);
            return list;
        }

        internal static string Compose(string subject, DateTime qatarNow, Random random)
        {
            string[] names;
            if (subject == null || !Spoken.TryGetValue(subject, out names)) names = new[] { "class" };

            var lines = new List<string>(Present);
            string[] extra;
            if (subject != null && SubjectLines.TryGetValue(subject, out extra)) { lines.AddRange(extra); lines.AddRange(extra); }
            string core = Pick(lines, random).Replace("{s}", Pick(names, random));

            var text = new StringBuilder();
            if (random.NextDouble() < 0.55)
            {
                string[] greetings = random.NextDouble() < 0.2 ? Anytime : qatarNow.Hour < 12 ? Morning : Afternoon;
                text.Append(Pick(greetings, random));
                string joiner = Pick(Joiners, random);
                text.Append(joiner);
                bool sentenceBreak = joiner == ". " || joiner == "! ";
                text.Append(sentenceBreak && random.NextDouble() < 0.6 ? Capitalize(core) : core);
            }
            else text.Append(core);

            if (random.NextDouble() < 0.22) text.Append(random.NextDouble() < 0.5 ? ", " : " ").Append(Pick(Thanks, random));

            string message = text.ToString();
            // A capital first letter about half the time, and "Present" with a capital P now and then.
            if (random.NextDouble() < 0.5) message = Capitalize(message);
            if (random.NextDouble() < 0.2) message = message.Replace(" present", " Present");

            double end = random.NextDouble();
            if (end < 0.18) message += ".";
            else if (end < 0.26) message += "!";
            else if (end < 0.29) message += " 🙏";
            return message;
        }

        // Two lines count as the same if only casing or punctuation differ.
        internal static string Key(string message)
        {
            var key = new StringBuilder();
            foreach (char character in message ?? "")
                if (char.IsLetterOrDigit(character) || character == ' ') key.Append(char.ToLowerInvariant(character));
            return string.Join(" ", key.ToString().Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries));
        }

        private static string Pick(IList<string> list, Random random)
        {
            return list[random.Next(list.Count)];
        }

        private static string Capitalize(string text)
        {
            return string.IsNullOrEmpty(text) ? text : char.ToUpperInvariant(text[0]) + text.Substring(1);
        }
    }
}
