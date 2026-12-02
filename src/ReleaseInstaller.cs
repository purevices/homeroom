using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

namespace HomeroomRelease
{
    internal static class Installer
    {
        private const string Version = "1.0.0";

        [STAThread]
        private static int Main(string[] args)
        {
            try
            {
                // Extraction mode verifies the exact downloadable package without installing it.
                if (args.Length == 2 && args[0] == "--extract-only")
                {
                    Extract(Path.GetFullPath(args[1]));
                    return 0;
                }
                string destination = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "Homeroom", "Releases", Version);
                using (var gate = new Mutex(false, @"Local\Homeroom.Install." + Version))
                {
                    bool acquired;
                    try { acquired = gate.WaitOne(60000); }
                    catch (AbandonedMutexException) { acquired = true; }
                    if (!acquired) throw new IOException("Another Homeroom installation is still running. Please try again.");
                    try
                    {
                        if (!Directory.Exists(destination))
                        {
                            Directory.CreateDirectory(Path.GetDirectoryName(destination));
                            string staging = destination + "." + Guid.NewGuid().ToString("N");
                            try
                            {
                                Extract(staging);
                                Directory.Move(staging, destination);
                            }
                            finally
                            {
                                if (Directory.Exists(staging)) Directory.Delete(staging, true);
                            }
                        }
                    }
                    finally { gate.ReleaseMutex(); }
                }
                string executable = Path.Combine(destination, "Homeroom.exe");
                CreateShortcut(executable);
                Process.Start(new ProcessStartInfo(executable) { WorkingDirectory = destination });
                return 0;
            }
            catch (Exception error)
            {
                MessageBox.Show(error.Message, "Homeroom setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }

        private static void Extract(string destination)
        {
            using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("Homeroom.Payload"))
            using (var archive = new ZipArchive(stream, ZipArchiveMode.Read))
                archive.ExtractToDirectory(destination);
        }

        private static void CreateShortcut(string executable)
        {
            // WScript creates a per-user desktop shortcut without requiring administrator access.
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(shellType);
            object shortcut = null;
            try
            {
                string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Homeroom.lnk");
                shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { path });
                Type shortcutType = shortcut.GetType();
                shortcutType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { executable });
                shortcutType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { Path.GetDirectoryName(executable) });
                shortcutType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
            }
            finally
            {
                if (shortcut != null) System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shortcut);
                System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell);
            }
        }
    }
}
