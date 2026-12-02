using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace Classbell
{
    internal static class ManualProgram
    {
        [STAThread]
        private static int Main(string[] args)
        {
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += (sender, error) => Log.Error("Manual UI thread exception", error.Exception);
            AppDomain.CurrentDomain.UnhandledException += (sender, error) =>
                Log.Error("Manual unhandled exception", error.ExceptionObject as Exception);
            TaskScheduler.UnobservedTaskException += (sender, error) =>
            {
                Log.Error("Manual unobserved task exception", error.Exception);
                error.SetObserved();
            };
            Log.Info("Starting " + AppIdentity.Name + " (manual).");

            var store = new Store(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Classbell", "preferences.json"));
            var seed = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "meeting-links.local.json");
            Preferences preferences;
            try { preferences = store.Load(seed); }
            catch (Exception error)
            {
                Log.Error("Load manual preferences", error);
                preferences = new Store(Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString())).Load(seed);
            }
            var report = args.Length == 2 && args[0] == "--verify-desktop" ? args[1] : null;
            string instanceName = AppIdentity.InstanceName;
            if (report != null) instanceName += ".Verify";
            bool first;
            using (var reopen = new EventWaitHandle(false, EventResetMode.AutoReset, instanceName, out first))
            {
                if (!first) { reopen.Set(); return 0; }
                return RunWindow(preferences, report, reopen);
            }
        }

        private static int RunWindow(Preferences preferences, string report, EventWaitHandle reopen)
        {
            using (var window = new DesktopWindow(null, report, preferences))
            {
                var ui = new WindowsFormsSynchronizationContext();
                var listener = ThreadPool.RegisterWaitForSingleObject(reopen,
                    (s, timeout) => ui.Post(_ => { if (!window.IsDisposed) window.Open(); }, null), null, Timeout.Infinite, false);
                try { Application.Run(window); return window.ExitCode; }
                finally { listener.Unregister(null); }
            }
        }
    }
}
