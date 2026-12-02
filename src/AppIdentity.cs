using System;
using System.Diagnostics;
using System.Windows.Forms;

namespace Classbell
{
    internal static class AppIdentity
    {
        private static string name;
        private static string executable;

        internal static string ExecutablePath
        {
            get
            {
                if (executable != null) return executable;
                try { executable = Process.GetCurrentProcess().MainModule.FileName; }
                catch (Exception)
                {
                    try { executable = Application.ExecutablePath; }
                    catch (Exception) { executable = AppDomain.CurrentDomain.FriendlyName; }
                }
                if (string.IsNullOrEmpty(executable)) executable = AppDomain.CurrentDomain.FriendlyName;
                return executable;
            }
        }

        internal static string Name
        {
            get
            {
                if (name == null)
                {
#if NOCHAT
                    name = "Homeroom Auto Join";
#elif HOMEROOM && MANUAL
                    name = "Homeroom Manual";
#elif HOMEROOM
                    name = "Homeroom Automatic";
#else
                    name = "Classbell";
#endif
                }
                return name;
            }
        }

#if NOCHAT
        internal const string DataFolder = "Homeroom Auto Join Settings";
#else
        internal const string DataFolder = "Classbell";
#endif
        internal static string InstanceName { get { return @"Local\" + Name + ".Reopen.v1"; } }
        internal static string RunValueName { get { return Name; } }
    }
}
