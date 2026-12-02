using System;
using System.IO;
using System.Text;

namespace Classbell
{
    internal static class Log
    {
        private static readonly object Gate = new object();
        private static readonly string Folder = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Classbell", "logs");
        private static readonly string FilePath = Path.Combine(Folder, "classbell.log");
        private const long Limit = 1024 * 1024;

        internal static bool Silent { get; set; }

        internal static void Info(string message) { Write("INFO", message, null); }
        internal static void Warn(string message) { Write("WARN", message, null); }
        internal static void Error(string context, Exception error) { Write("ERROR", context, error); }

        private static void Write(string level, string message, Exception error)
        {
            if (Silent) return;
            try
            {
                lock (Gate)
                {
                    Directory.CreateDirectory(Folder);
                    Rotate();
                    var line = new StringBuilder();
                    line.Append(DateTimeOffset.Now.ToString("yyyy-MM-dd HH:mm:ss.fff zzz")).Append(' ')
                        .Append(level).Append(' ').Append(message ?? string.Empty);
                    if (error != null)
                    {
                        line.Append(" | ").Append(error.GetType().FullName).Append(": ").Append(error.Message)
                            .Append(Environment.NewLine).Append(error.StackTrace);
                    }
                    line.Append(Environment.NewLine);
                    File.AppendAllText(FilePath, line.ToString(), new UTF8Encoding(false));
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            catch (System.Security.SecurityException) { }
            catch (Exception) { }
        }

        private static void Rotate()
        {
            var info = new FileInfo(FilePath);
            if (!info.Exists || info.Length < Limit) return;
            string previous = Path.Combine(Folder, "classbell.previous.log");
            if (File.Exists(previous)) File.Delete(previous);
            File.Move(FilePath, previous);
        }

        internal static string Redact(string url)
        {
            if (string.IsNullOrEmpty(url)) return url;
            int query = url.IndexOf('?');
            return query < 0 ? url : url.Substring(0, query) + "?...";
        }
    }
}
