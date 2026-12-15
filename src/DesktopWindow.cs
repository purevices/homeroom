using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Classbell
{
    internal sealed class DesktopWindow : Form
    {
        private const string DashboardUrl = "https://homeroom.local/desktop.html";
        private readonly BackgroundHost host;
        private readonly string verification;
        private readonly JavaScriptSerializer json = new JavaScriptSerializer();
        private readonly WebView2 view;
        internal int ExitCode { get; private set; }

        private readonly Preferences manual;
        private System.Threading.CancellationTokenSource manualJoin;
        private string manualStatus;

        internal DesktopWindow(BackgroundHost host, string verification, Preferences manual = null)
        {
            this.host = host;
            this.manual = manual;
            FormClosed += (s, e) => { if (manualJoin != null) manualJoin.Cancel(); };
            this.verification = verification;
            Text = "Homeroom";
            ShowInTaskbar = true;
            Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            BackColor = Color.FromArgb(22, 20, 18);
            FormBorderStyle = FormBorderStyle.None;
            MaximizeBox = false;
            var area = Screen.PrimaryScreen.WorkingArea;
            ClientSize = new Size(Math.Min(1082, area.Width - 48), Math.Min(721, area.Height - 40));
            StartPosition = FormStartPosition.CenterScreen;
            view = new WebView2 { Dock = DockStyle.Fill, DefaultBackgroundColor = BackColor };
            Controls.Add(view);
            Shown += (s, e) => InitializeDashboard();
        }

        private const int WindowCornerPreference = 33;
        private const int RoundCorners = 2;
        private const int WindowBorderColor = 34;

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

        [DllImport("dwmapi.dll")]
        private static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out int value, int size);

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            int corners = RoundCorners;
            if (DwmSetWindowAttribute(Handle, WindowCornerPreference, ref corners, sizeof(int)) == 0)
            {
                Region = null;
                int noBorder = unchecked((int)0xfffffffe);
                DwmSetWindowAttribute(Handle, WindowBorderColor, ref noBorder, sizeof(int));
                return;
            }
            // Older versions of Windows only support a shaped window region.
            const int diameter = 32;
            using (var outline = new GraphicsPath())
            {
                outline.AddArc(0, 0, diameter, diameter, 180, 90);
                outline.AddArc(Width - diameter, 0, diameter, diameter, 270, 90);
                outline.AddArc(Width - diameter, Height - diameter, diameter, diameter, 0, 90);
                outline.AddArc(0, Height - diameter, diameter, diameter, 90, 90);
                outline.CloseFigure();
                Region = new Region(outline);
            }
        }

        private void VerifyWindowShape()
        {
            if (FormBorderStyle != FormBorderStyle.None || MaximizeBox)
                throw new InvalidOperationException("The window must be fixed and frameless.");
            if (Region == null)
            {
                int preference;
                if (DwmGetWindowAttribute(Handle, WindowCornerPreference, out preference, sizeof(int)) != 0 || preference != RoundCorners)
                    throw new InvalidOperationException("Windows did not enable native rounded corners.");
            }
            else if (Region.IsVisible(0, 0) || Region.IsVisible(Width - 1, 0) ||
                Region.IsVisible(0, Height - 1) || Region.IsVisible(Width - 1, Height - 1) ||
                !Region.IsVisible(Width / 2, Height / 2))
                throw new InvalidOperationException("The native window corners are not clipped.");
        }

        internal void Open()
        {
            Show();
            if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
            Activate();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (manual == null && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                Hide();
            }
            base.OnFormClosing(e);
        }

        private async void InitializeDashboard()
        {
            try
            {
                string profile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    AppIdentity.DataFolder, verification == null ? "HomeroomWebView" : "HomeroomWebViewTest");
                var environment = await CoreWebView2Environment.CreateAsync(null, profile);
                await view.EnsureCoreWebView2Async(environment);
                using (var graphics = view.CreateGraphics())
                    view.ZoomFactor = Math.Min(view.ClientSize.Width / 1240.0, view.ClientSize.Height / 940.0) * 96.0 / graphics.DpiX;
                var browser = view.CoreWebView2;
                browser.Settings.IsZoomControlEnabled = false;
                browser.Settings.IsNonClientRegionSupportEnabled = true;
                browser.SetVirtualHostNameToFolderMapping("homeroom.local",
                    Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "dashboard"), CoreWebView2HostResourceAccessKind.Deny);
                browser.Settings.AreDevToolsEnabled = false;
                browser.Settings.AreDefaultContextMenusEnabled = false;
                browser.NavigationStarting += (s, e) => e.Cancel = e.Uri != DashboardUrl;
                browser.NewWindowRequested += (s, e) => e.Handled = true;
                browser.WebMessageReceived += OnMessage;
                if (manual != null)
                    await browser.AddScriptToExecuteOnDocumentCreatedAsync("window.homeroomManual = true;");
                if (verification != null) browser.NavigationCompleted += (s, e) => VerifyDashboard();
                browser.Navigate(DashboardUrl);
            }
            catch (Exception error)
            {
                if (verification != null) FinishVerification(error.Message, 1);
                else MessageBox.Show(this, "Couldn't load the Homeroom dashboard. " + error.Message,
                    Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        public sealed class Request
        {
            public string Action { get; set; }
            public string Value { get; set; }
            public bool Enabled { get; set; }
            public string Subject { get; set; }
            public string Mode { get; set; }
            public bool MicOn { get; set; }
            public bool CameraOn { get; set; }
        }

        private void OnMessage(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            if (e.Source != DashboardUrl) return;
            Request request;
            try { request = json.Deserialize<Request>(e.WebMessageAsJson); }
            catch (ArgumentException) { return; }
            catch (InvalidOperationException) { return; }
            if (request == null) return;

            switch (request.Action)
            {
                case "minimizeWindow": WindowState = FormWindowState.Minimized; return;
                case "closeWindow": Close(); return;
            }

            if (manual != null)
            {
                if (verification == null && request.Action == "joinClass" && Schedule.Subjects.Contains(request.Value))
                {
                    string url = manual.LinkFor(request.Value);
                    if (url != null && manualJoin == null) JoinWithDevices(request, url);
                }
                view.CoreWebView2.PostWebMessageAsJson(json.Serialize(new {
                    joining = manualJoin != null,
                    status = manualStatus,
                    linkedSubjects = Schedule.Subjects.Where(subject => manual.LinkFor(subject) != null).ToArray()
                }));
                return;
            }
            if (verification == null)
            {
                switch (request.Action)
                {
                    case "setAutoJoin": host.SetAutoJoin(request.Enabled); break;
                    case "setStartup": host.SetStartup(request.Enabled); break;
#if !NOCHAT
                    case "saveChat": host.SaveChat(request.Mode, request.Value, request.Subject); break;
                    case "setMessageStyle": host.SetMessageStyle(request.Value); break;
                    case "shuffleSamples": host.ShuffleSamples(); break;
#endif
                    case "saveLink": host.SaveLink(request.Subject, request.Value); break;
                    case "joinClass": host.JoinSubject(request.Value); break;
                    case "practice": host.PracticeLink(request.Value); break;
                }
            }
            view.CoreWebView2.PostWebMessageAsJson(json.Serialize(host.DashboardState()));
        }

        private async void JoinWithDevices(Request request, string url)
        {
            using (var attempt = new System.Threading.CancellationTokenSource())
            {
                manualJoin = attempt;
                manualStatus = request.Value + " · Applying your mic and camera settings…";
                try
                {
                    var result = await Task.Run(() => TeamsMeeting.OpenAndJoin(url, attempt.Token, request.MicOn, request.CameraOn));
                    manualStatus = request.Value + (result.Requested ? " · Join requested in Teams" : " · Check devices and join in Teams");
                }
                catch (OperationCanceledException) { }
                catch (Exception) { manualStatus = request.Value + " · Check the meeting in Teams"; }
                finally { manualJoin = null; }
            }
        }

        private async void VerifyDashboard()
        {
            try
            {
                for (int attempt = 0; attempt < 30; attempt++)
                {
                    if (manual != null)
                    {
                        if (await view.ExecuteScriptAsync("document.querySelector('[data-linked-subjects]')?.dataset.linkedSubjects === '9' && document.querySelectorAll('main li').length === 9 && !document.querySelector('[aria-label=\"Auto-join\"], input') && !!document.querySelector('aside video') && !!document.querySelector('[aria-label=\"Close\"]') && !!document.querySelector('header [aria-label=\"Drag window\"]')") == "true")
                        {
                            if (await view.ExecuteScriptAsync("!!document.querySelector('li [aria-label=\"Up next\"]') && document.querySelectorAll('main section')[1].textContent.includes('Up next · in')") != "true")
                                throw new InvalidOperationException("Next class was not marked and selected.");
                            await view.ExecuteScriptAsync("[...document.querySelectorAll('li button')].find(b => !b.querySelector('[aria-label=\"Up next\"]')).click()");
                            await Task.Delay(1000);
                            if (await view.ExecuteScriptAsync("!!document.querySelector('li [aria-label=\"Up next\"]') && document.querySelectorAll('main section')[1].textContent.includes('Selected class')") != "true")
                                throw new InvalidOperationException("Selecting a class changed the next-class marker.");
                            if (await view.ExecuteScriptAsync("document.querySelector('[data-selection-highlight]')?.closest('button').textContent.includes(document.querySelector('aside h2').textContent)") != "true")
                                throw new InvalidOperationException("Selection highlight did not follow the selected class.");
                            foreach (string weekday in new[] { "Mon", "Tue", "Wed", "Thu", "Fri" })
                            {
                                await view.ExecuteScriptAsync("[...document.querySelectorAll('main button')].find(b => b.textContent === '" + weekday + "').click()");
                                await Task.Delay(250);
                                if (await view.ExecuteScriptAsync("document.querySelectorAll('main li').length === 9 && document.querySelector('footer').getBoundingClientRect().bottom <= innerHeight + 1 && document.documentElement.scrollWidth <= innerWidth + 1 && document.documentElement.scrollHeight <= innerHeight + 1") != "true")
                                    throw new InvalidOperationException(weekday + " does not fit.");
                                if (await view.ExecuteScriptAsync("(()=>{const main=document.querySelector('.manual-dashboard'); const queue=main.querySelector('.coming-up'); const timetable=main.querySelector('section'); return Math.abs(queue.getBoundingClientRect().bottom-timetable.getBoundingClientRect().bottom)<2 && [...main.querySelectorAll('.class-name')].every(name=>name.scrollWidth<=name.clientWidth+1)})()") != "true")
                                    throw new InvalidOperationException(weekday + " class names or detail panels do not fit.");
                            }
                            await view.ExecuteScriptAsync("Array.from(document.querySelectorAll('li button')).pop().click()");
                            await Task.Delay(180);
                            if (await view.ExecuteScriptAsync("document.querySelectorAll('aside [data-subject]').length === 3 && document.querySelector('aside [data-subject]').textContent.includes('Mon')") != "true")
                                throw new InvalidOperationException("Coming up did not wrap from Friday to Monday.");
                            if (await view.ExecuteScriptAsync("matchMedia('(hover:hover) and (pointer:fine)').matches") == "true")
                            {
                                string moveToRow = await view.ExecuteScriptAsync("(()=>{const r=document.querySelector('.upcoming-class').getBoundingClientRect(); return {type:'mouseMoved',x:r.x+r.width/2,y:r.y+r.height/2}})()");
                                await view.CoreWebView2.CallDevToolsProtocolMethodAsync("Input.dispatchMouseEvent", moveToRow);
                                await Task.Delay(550);
                                if (await view.ExecuteScriptAsync("(()=>{const row=document.querySelector('.upcoming-class:hover'); if (!row) return false; const s=getComputedStyle(row.firstElementChild); const y=new DOMMatrix(s.transform==='none'?undefined:s.transform).m42; return s.backgroundColor!=='rgba(0, 0, 0, 0)' && (matchMedia('(prefers-reduced-motion:reduce)').matches ? y===0 : Math.abs(y+2)<.15)})()") != "true")
                                    throw new InvalidOperationException("Coming up hover did not apply the themed highlight and expected lift.");
                                await view.CoreWebView2.CallDevToolsProtocolMethodAsync("Input.dispatchMouseEvent", "{\"type\":\"mouseMoved\",\"x\":1,\"y\":1}");
                            }
                            await view.ExecuteScriptAsync("document.querySelector('aside [data-subject]').click()");
                            await Task.Delay(1000);
                            if (await view.ExecuteScriptAsync("document.querySelector('main h1').textContent === 'Monday' && document.querySelector('aside h2').textContent === 'Homeroom' && document.querySelector('aside').textContent.includes('No meeting link')") != "true")
                                throw new InvalidOperationException("Coming up did not select the next weekday and class.");
                            await view.ExecuteScriptAsync("document.querySelector('[aria-label=\"Settings\"]').click()");
                            await Task.Delay(250);
                            var gradients = new System.Collections.Generic.HashSet<string>();
                            var grips = new System.Collections.Generic.HashSet<string>();
                            foreach (string theme in json.Deserialize<string[]>(await view.ExecuteScriptAsync("Array.from(document.querySelectorAll('main button[aria-pressed]'), b => b.textContent.trim())")))
                            {
                                await view.ExecuteScriptAsync("[...document.querySelectorAll('main button')].find(b => b.textContent === '" + theme + "').click()");
                                await Task.Delay(200);
                                string gradient = await view.ExecuteScriptAsync("getComputedStyle(document.body).backgroundImage");
                                string grip = await view.ExecuteScriptAsync("getComputedStyle(document.querySelector('[data-drag-handle]')).backgroundImage");
                                if (!grip.Contains("linear-gradient") || !grips.Add(grip))
                                    throw new InvalidOperationException("Missing or duplicate grip gradient: " + theme);
                                if (!gradient.Contains("linear-gradient") || !gradients.Add(gradient))
                                    throw new InvalidOperationException("Missing or duplicate background gradient: " + theme);
                                if (await view.ExecuteScriptAsync("document.querySelectorAll('main button[aria-pressed]').length === 24 && document.querySelector('main [aria-pressed=true]').textContent === '" + theme + "' && localStorage.getItem('homeroom.manual.theme') === '" + theme + "' && document.documentElement.scrollHeight <= innerHeight + 1") != "true")
                                    throw new InvalidOperationException("Theme selection did not apply or fit: " + theme);
                            }
                            if (await view.ExecuteScriptAsync("matchMedia('(any-pointer:fine)').matches && !['header button', 'main button', 'footer'].every(selector => getComputedStyle(document.querySelector(selector)).cursor.includes('image/svg+xml'))") == "true")
                                throw new InvalidOperationException("The dot cursor is missing from the dashboard.");
                            if (await view.ExecuteScriptAsync("matchMedia('(hover:hover) and (pointer:fine) and (prefers-reduced-motion:no-preference)').matches") == "true")
                            {
                                if (await view.ExecuteScriptAsync("(()=>{const layer=document.querySelector('.theme-backdrop'), glow=getComputedStyle(layer,'::after'); return Math.abs(parseFloat(glow.width)/layer.clientWidth-.516)<.002 && Math.abs(parseFloat(glow.height)/layer.clientHeight-.504)<.002})()") != "true")
                                    throw new InvalidOperationException("Unexpected cursor glow size.");
                                foreach (int direction in new[] { -1, 1 })
                                {
                                    await view.ExecuteScriptAsync("window.dispatchEvent(new PointerEvent('pointermove',{clientX:innerWidth*(.5+.4*" + direction + "),clientY:innerHeight*(.5+.4*" + direction + "),pointerType:'mouse'}))");
                                    await Task.Delay(450);
                                    if (await view.ExecuteScriptAsync("(()=>{const base=getComputedStyle(document.querySelector('.theme-backdrop'),'::before'); const pan=new DOMMatrix(base.transform); return base.backgroundImage.includes('linear-gradient') && pan.m41*" + direction + ">innerWidth*.14 && pan.m42*" + direction + ">innerHeight*.14})()") != "true")
                                        throw new InvalidOperationException("The base theme gradient did not pan toward the cursor.");
                                    if (await view.ExecuteScriptAsync("(()=>{const s=getComputedStyle(document.querySelector('.theme-backdrop'),'::after'); const m=new DOMMatrix(s.transform); return s.backgroundImage.includes('radial-gradient') && m.m41*" + direction + ">innerWidth*.30 && m.m42*" + direction + ">innerHeight*.30 && m.m11===1 && m.m22===1})()") != "true")
                                        throw new InvalidOperationException("The gradient did not track the cursor across the window.");
                                }
                            }
                            VerifyWindowShape();
                            FinishVerification("Verified the themed grip, cursor gradient settings, rounded window and scroll-free layout.", 0);
                            return;
                        }
                        await Task.Delay(200);
                        continue;
                    }
                    const string check = "document.title === 'Homeroom' && " +
                        "document.querySelector('[data-linked-subjects]')?.dataset.linkedSubjects === '9' && " +
                        "!!document.querySelector('main > header') && " +
                        "!!document.querySelector('button[role=switch][aria-label=\"Auto-join\"]') && " +
                        "getComputedStyle(document.documentElement).getPropertyValue('--accent').trim() !== '' && " +
                        "document.querySelector('nav[aria-label=\"Pages\"]')?.querySelectorAll('button').length >= 3 && " +
                        "[...document.fonts].some(font => font.family === 'Inter' && font.status === 'loaded') && " +
                        "!!document.getElementById('class-list') && !!document.getElementById('status-panel') && " +
                        "document.documentElement.scrollWidth <= innerWidth + 1 && " +
                        "document.querySelector('[aria-label=\"Window controls\"]')?.children.length === 2";
                    const string fits = "document.querySelectorAll('main ul[aria-label$=\" classes\"] > li').length >= 5 && " +
                        "document.querySelector('main > div').scrollHeight <= document.querySelector('main > div').clientHeight + 1 && " +
                        "document.documentElement.scrollHeight <= innerHeight + 1";
                    Func<string, string> openPage = page =>
                        "[...document.querySelectorAll('nav[aria-label=\"Pages\"] button')].find(b => b.getAttribute('aria-label') === '" + page + "').click()";
                    if (await view.ExecuteScriptAsync(check) == "true")
                    {
                        foreach (string day in new[] { "Day 1", "Day 2", "Day 3", "Day 4", "Day 5" })
                        {
                            await view.ExecuteScriptAsync("document.querySelector('main [aria-label=\"Next day\"]').click()");
                            await Task.Delay(220);
                            if (await view.ExecuteScriptAsync(fits) != "true")
                                throw new InvalidOperationException(day + " timetable does not fit.");
                        }
                        await view.ExecuteScriptAsync(openPage("Teams"));
                        await Task.Delay(600);
                        if (await view.ExecuteScriptAsync("document.querySelector('main h1')?.textContent === 'Teams' && [...document.querySelectorAll('main li')].filter(li => li.querySelector('button')).length === 10") != "true")
                            throw new InvalidOperationException("The Teams page did not list every class.");
#if !NOCHAT
                        await view.ExecuteScriptAsync(openPage("Messages"));
                        await Task.Delay(600);
                        if (await view.ExecuteScriptAsync("!!document.querySelector('main [role=radiogroup][aria-label=\"Chat mode\"]') && !!document.querySelector('main [role=radiogroup][aria-label=\"Message style\"]')") != "true")
                            throw new InvalidOperationException("Meeting chat settings did not open.");
#endif
                        await view.ExecuteScriptAsync(openPage("Settings"));
                        await Task.Delay(600);
                        if (await view.ExecuteScriptAsync("document.querySelectorAll('main [role=switch]').length === 2 && document.querySelectorAll('main button[data-theme]').length === 7") != "true")
                            throw new InvalidOperationException("Settings did not open.");
                        await view.ExecuteScriptAsync(openPage("Home"));
                        await Task.Delay(600);
                        using (var image = File.Create(Path.ChangeExtension(verification, ".png")))
                            await view.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, image);
                        VerifyWindowShape();
                        await CheckWindowButton("Minimize", () => WindowState == FormWindowState.Minimized);
                        Open();
                        await CheckWindowButton("Close to tray", () => !Visible);
                        FinishVerification("Verified all four rounded window corners, fixed size, hidden scrollbar, and working minimize and close-to-tray controls.", 0);
                        return;
                    }
                    await Task.Delay(200);
                }
                FinishVerification("Homeroom did not render the connected dashboard.", 1);
            }
            catch (Exception error) { FinishVerification(error.Message, 1); }
        }

        private async Task CheckWindowButton(string label, Func<bool> applied)
        {
            await view.ExecuteScriptAsync("document.querySelector('button[aria-label=\"" + label + "\"]').click()");
            for (int attempt = 0; attempt < 15 && !applied(); attempt++)
                await Task.Delay(100);
            if (!applied()) throw new InvalidOperationException(label + " did not affect the window.");
        }

        private void FinishVerification(string message, int exitCode)
        {
            ExitCode = exitCode;
            File.WriteAllText(verification, message);
            BeginInvoke(new Action(() =>
            {
                if (manual != null) { Close(); return; }
                Dispose();
                File.AppendAllText(verification, Environment.NewLine + "Window disposed.");
                host.ExitThread();
            }));
        }
    }
}
