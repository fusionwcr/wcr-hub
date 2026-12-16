// WcrHub.cs — native host for WCR Hub (DESIGN.md §16).
// Floating borderless WebView2 window + tray icon + global hotkey; runs server\hub.ps1 in host mode.
// Built by host\build.ps1 with the in-box csc.exe (.NET Framework 4.x, C# 5 only:
// no string interpolation, no ?. operator, no expression-bodied members).
//
// Args: --background        start hidden (autostart at login); implies --delay 20
//       --delay <sec>       defer server + WebView2 start (tray + hotkey are ready at once)
//       --app <dir>         AppRoot   (default: nearest parent of the exe's folder containing server\hub.ps1)
//       --data <dir>        DataRoot  (default: %LOCALAPPDATA%\WCR-Hub\data)
//       --quit              tell a running instance to exit
//       --runname <name>    (test) HKCU Run value name instead of "WCR Hub"
//       --debug             (debug) DevTools, default context menu and browser shortcuts on
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace WcrHub
{
    // ---------------------------------------------------------------- options
    sealed class Options
    {
        public bool Background, Quit, DevTools, DataIsDefault = true, AppGiven, RunNameGiven;
        public int DelaySec = -1;
        public string AppRoot, DataRoot, RunName = "WCR Hub", ExePath;

        public static Options Parse(string[] args)
        {
            var o = new Options();
            o.ExePath = Application.ExecutablePath;
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i].ToLowerInvariant();
                string next = (i + 1 < args.Length) ? args[i + 1] : null;
                if (a == "--background") o.Background = true;
                else if (a == "--quit") o.Quit = true;
                else if (a == "--debug" || a == "--devtools") o.DevTools = true;
                else if (a == "--app" && next != null) { o.AppRoot = next; o.AppGiven = true; i++; }
                else if (a == "--data" && next != null) { o.DataRoot = next; o.DataIsDefault = false; i++; }
                else if (a == "--runname" && next != null) { o.RunName = next; o.RunNameGiven = true; i++; }
                else if (a == "--delay" && next != null) { int d; if (int.TryParse(next, out d)) o.DelaySec = Math.Max(0, d); i++; }
            }
            if (o.DelaySec < 0) o.DelaySec = o.Background ? 20 : 0;
            if (o.AppRoot == null) o.AppRoot = FindAppRoot(Path.GetDirectoryName(o.ExePath));
            if (o.DataRoot == null)
                o.DataRoot = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "WCR-Hub\\data");
            o.AppRoot = Path.GetFullPath(o.AppRoot).TrimEnd('\\');
            o.DataRoot = Path.GetFullPath(o.DataRoot).TrimEnd('\\');
            return o;
        }

        // app\host\WcrHub.exe -> app ; source tree host\bin\WcrHub.exe -> chrome-hub
        static string FindAppRoot(string exeDir)
        {
            string d = exeDir;
            for (int i = 0; i < 3 && d != null; i++)
            {
                d = Path.GetDirectoryName(d);
                if (d != null && File.Exists(Path.Combine(d, "server\\hub.ps1"))) return d;
            }
            return Path.GetDirectoryName(exeDir);
        }

        // Command stored in HKCU Run: same configuration, started hidden.
        public string AutostartCommand()
        {
            var sb = new StringBuilder();
            sb.Append('"').Append(ExePath).Append("\" --background");
            if (AppGiven) sb.Append(" --app \"").Append(AppRoot).Append('"');
            if (!DataIsDefault) sb.Append(" --data \"").Append(DataRoot).Append('"');
            if (RunNameGiven) sb.Append(" --runname \"").Append(RunName).Append('"');
            return sb.ToString();
        }
    }

    // ---------------------------------------------------------------- log
    static class Log
    {
        public static readonly Stopwatch Clock = Stopwatch.StartNew();
        static StreamWriter w;
        static int lines;
        static readonly object gate = new object();

        public static void Open(string path)
        {
            try
            {
                var fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.ReadWrite);
                w = new StreamWriter(fs, new UTF8Encoding(true));
                w.AutoFlush = true;
            }
            catch { w = null; }
        }

        public static void Write(string msg)
        {
            lock (gate)
            {
                if (w == null || lines > 2000) return;
                lines++;
                try { w.WriteLine(DateTime.Now.ToString("HH:mm:ss.fff") + " +" + Clock.ElapsedMilliseconds + "ms " + msg); }
                catch { }
            }
        }
    }

    // ---------------------------------------------------------------- native
    static class Native
    {
        public const int WM_HOTKEY = 0x0312, WM_DPICHANGED = 0x02E0, WM_NCLBUTTONDOWN = 0x00A1, HTCAPTION = 2;
        public const int WS_EX_TOOLWINDOW = 0x80;
        public const int MOD_ALT = 1, MOD_CONTROL = 2, MOD_SHIFT = 4, MOD_WIN = 8, MOD_NOREPEAT = 0x4000;
        public const int DWMWA_NCRENDERING_POLICY = 2, DWMWA_WINDOW_CORNER_PREFERENCE = 33, DWMWCP_ROUND = 2, DWMNCRP_ENABLED = 2;
        public const int GA_ROOTOWNER = 3;

        [StructLayout(LayoutKind.Sequential)] public struct MARGINS { public int L, R, T, B; }
        [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }

        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
        [DllImport("dwmapi.dll")] public static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref MARGINS m);
        [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr h, int id, int mods, int vk);
        [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr h, int id);
        [DllImport("user32.dll")] public static extern bool ReleaseCapture();
        [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
        [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, int flags);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
        [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
        [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
        [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int pid);
        [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
        [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
        [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT p, int flags);
        [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr mon, int type, out uint dx, out uint dy);
    }

    // ---------------------------------------------------------------- entry
    static class Program
    {
        [STAThread]
        static int Main(string[] args)
        {
            Options o = Options.Parse(args);
            // Single instance per DataRoot (the default DataRoot uses the plain name from the spec).
            string suffix = o.DataIsDefault ? "" : "." + Fnv(o.DataRoot.ToLowerInvariant());
            bool created;
            var mutex = new Mutex(true, "Local\\WCRHub.Single" + suffix, out created);
            var showEvt = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\WCRHub.Show" + suffix);
            var quitEvt = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\WCRHub.Quit" + suffix);
            if (!created)
            {
                // Second launch: wake the first instance (it may take foreground from us), then exit.
                if (o.Quit) quitEvt.Set();
                else if (!o.Background) { Native.AllowSetForegroundWindow(-1); showEvt.Set(); }
                return 0;
            }
            if (o.Quit) return 0;

            Directory.CreateDirectory(o.DataRoot);
            Log.Open(Path.Combine(o.DataRoot, "host.log"));
            try
            {
                double sinceProc = (DateTime.Now - Process.GetCurrentProcess().StartTime).TotalMilliseconds;
                Log.Write("start pid=" + Process.GetCurrentProcess().Id + " procStart->Main=" + (int)sinceProc + "ms app=" + o.AppRoot +
                          " data=" + o.DataRoot + " background=" + o.Background + " delay=" + o.DelaySec);
            }
            catch { }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            var form = new HubForm(o);
            var ctx = new ApplicationContext();
            form.ExitRequested += delegate { ctx.ExitThread(); };
            form.Start(showEvt, quitEvt);
            Application.Run(ctx);
            GC.KeepAlive(mutex);
            return 0;
        }

        static string Fnv(string s)
        {
            uint h = 2166136261;
            foreach (char c in s) { h ^= c; h *= 16777619; }
            return h.ToString("x8");
        }
    }

    // ---------------------------------------------------------------- main window
    sealed class HubForm : Form
    {
        const int HOTKEY_ID = 1;
        static readonly Size DefaultLogical = new Size(980, 640);

        public event EventHandler ExitRequested;

        readonly Options opt;
        readonly WebView2 web;
        readonly JavaScriptSerializer json = new JavaScriptSerializer();
        NotifyIcon tray;
        ContextMenuStrip menu;
        ToolStripMenuItem miAutostart;
        System.Windows.Forms.Timer delayTimer, urlTimeout;

        Process server;
        string serverUrl, serverOrigin, token;
        bool initStarted, wvReady, navReady, firstNavDone, pendingShow, pinned, quitting, serverFailed;
        bool hotkeyOk; string hotkeyText = "Ctrl+Alt+Space";
        Size logical = DefaultLogical;          // window size in DIPs (CSS px)
        DateTime lastAutoHide = DateTime.MinValue;
        readonly Stopwatch showSw = new Stopwatch();
        bool placing, memLevelWarned, lowPriority;

        public HubForm(Options o)
        {
            opt = o;
            Text = "WCR Hub";
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            MaximizeBox = false; MinimizeBox = false;
            TopMost = true;
            AutoScaleMode = AutoScaleMode.None;
            BackColor = Color.White;
            Icon = LoadIcon(new Size(32, 32));

            web = new WebView2();
            web.Dock = DockStyle.Fill;
            web.DefaultBackgroundColor = Color.White;
            Controls.Add(web);
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= Native.WS_EX_TOOLWINDOW;   // no Alt+Tab entry
                return cp;
            }
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            // Win11 rounded corners + DWM shadow for a borderless (WS_POPUP) window.
            int v = Native.DWMWCP_ROUND;
            Native.DwmSetWindowAttribute(Handle, Native.DWMWA_WINDOW_CORNER_PREFERENCE, ref v, 4);
            v = Native.DWMNCRP_ENABLED;
            Native.DwmSetWindowAttribute(Handle, Native.DWMWA_NCRENDERING_POLICY, ref v, 4);
            var m = new Native.MARGINS { L = 1, R = 1, T = 1, B = 1 };
            Native.DwmExtendFrameIntoClientArea(Handle, ref m);
        }

        // ------------------------------------------------------------ startup
        public void Start(EventWaitHandle showEvt, EventWaitHandle quitEvt)
        {
            IntPtr h = Handle;            // create the window (hidden) so hotkey/BeginInvoke work
            IntPtr hw = web.Handle;       // WebView2 needs its own HWND to initialise while hidden
            PlaceOnMouseMonitor(true);
            SetupTray();
            RegisterConfiguredHotkey();

            ThreadPool.RegisterWaitForSingleObject(showEvt, delegate
            {
                RestartShowClock();
                BeginInvoke(new Action(delegate { ShowHub("signal"); }));
            }, null, -1, false);
            ThreadPool.RegisterWaitForSingleObject(quitEvt, delegate
            {
                BeginInvoke(new Action(delegate { QuitApp("signal"); }));
            }, null, -1, false);

            if (!opt.Background) pendingShow = true;   // normal launch: show as soon as the page is ready
            if (opt.DelaySec > 0)
            {
                // Boot-friendly: tray + hotkey only; heavy init later (or at once on first use).
                Log.Write("deferring init " + opt.DelaySec + "s");
                delayTimer = new System.Windows.Forms.Timer();
                delayTimer.Interval = opt.DelaySec * 1000;
                delayTimer.Tick += delegate { BeginInit(true); };
                delayTimer.Start();
            }
            else BeginInit(false);
        }

        void BeginInit(bool background)
        {
            if (initStarted) return;
            initStarted = true;
            if (delayTimer != null) { delayTimer.Stop(); delayTimer.Dispose(); delayTimer = null; }
            if (background)
            {
                // Children inherit BelowNormal; RestorePriority() puts everything back to Normal.
                try { Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.BelowNormal; lowPriority = true; } catch { }
            }
            Log.Write("init start (background=" + background + ")");
            StartServer();
            InitWebView();
        }

        void RestorePriority()
        {
            if (!lowPriority) return;
            lowPriority = false;
            var pids = new List<int>();
            pids.Add(Process.GetCurrentProcess().Id);
            try { if (server != null && !server.HasExited) pids.Add(server.Id); } catch { }
            try
            {
                if (web.CoreWebView2 != null)
                    foreach (CoreWebView2ProcessInfo pi in web.CoreWebView2.Environment.GetProcessInfos()) pids.Add(pi.ProcessId);
            }
            catch { }
            try { if (web.CoreWebView2 != null) pids.Add((int)web.CoreWebView2.BrowserProcessId); } catch { }
            foreach (int pid in pids)
            {
                try { using (var p = Process.GetProcessById(pid)) p.PriorityClass = ProcessPriorityClass.Normal; } catch { }
            }
            Log.Write("priority restored to Normal (" + pids.Count + " pids)");
        }

        // ------------------------------------------------------------ server
        void StartServer()
        {
            serverUrl = null; serverOrigin = null; token = null; serverFailed = false;
            string ps1 = Path.Combine(opt.AppRoot, "server\\hub.ps1");
            string psExe = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell\\v1.0\\powershell.exe");
            string args = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + ps1 + "\" -NoBrowser -HostPid " +
                          Process.GetCurrentProcess().Id + " -AppRoot \"" + opt.AppRoot + "\" -DataRoot \"" + opt.DataRoot + "\"";
            var psi = new ProcessStartInfo(psExe, args);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8;
            psi.StandardErrorEncoding = Encoding.UTF8;
            psi.WorkingDirectory = opt.AppRoot;
            try
            {
                Process p = Process.Start(psi);
                server = p;
                p.EnableRaisingEvents = true;
                p.Exited += delegate { OnServerExited(p); };
                p.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) Log.Write("srv! " + e.Data); };
                p.BeginErrorReadLine();
                var t = new Thread(delegate() { ReadServerStdout(p); });
                t.IsBackground = true;
                t.Start();
                Log.Write("server started pid=" + p.Id);
            }
            catch (Exception ex)
            {
                Log.Write("server start failed: " + ex.Message);
                Balloon("เปิดเซิร์ฟเวอร์ไม่สำเร็จ: " + ex.Message, ToolTipIcon.Error);
                serverFailed = true;
                return;
            }
            if (urlTimeout == null)
            {
                urlTimeout = new System.Windows.Forms.Timer();
                urlTimeout.Interval = 15000;
                urlTimeout.Tick += delegate
                {
                    urlTimeout.Stop();
                    if (serverUrl != null) return;
                    Log.Write("server URL timeout (15 s)");
                    serverFailed = true;
                    Balloon("เซิร์ฟเวอร์ไม่ตอบใน 15 วินาที · ดู host.log", ToolTipIcon.Error);
                };
            }
            urlTimeout.Stop(); urlTimeout.Start();
        }

        void ReadServerStdout(Process p)
        {
            try
            {
                string line;
                bool gotUrl = false;
                while ((line = p.StandardOutput.ReadLine()) != null)
                {
                    string l = line.Trim();
                    if (!gotUrl && l.StartsWith("URL=", StringComparison.Ordinal))
                    {
                        gotUrl = true;
                        string url = l.Substring(4);
                        BeginInvoke(new Action(delegate { OnServerUrl(p, url); }));
                    }
                    else if (l == "ALREADY_RUNNING")
                        BeginInvoke(new Action(delegate { Balloon("มี WCR Hub อีกตัวใช้ข้อมูลชุดนี้อยู่", ToolTipIcon.Warning); }));
                    else if (l.Length > 0) Log.Write("srv: " + l);
                }
            }
            catch (Exception ex) { Log.Write("stdout reader: " + ex.Message); }
        }

        void OnServerUrl(Process p, string url)
        {
            if (p != server) return;
            Uri u;
            if (!Uri.TryCreate(url, UriKind.Absolute, out u) || u.Host != "127.0.0.1" && u.Host != "localhost")
            {
                Log.Write("bad URL from server: " + url);
                return;
            }
            serverUrl = url;
            serverOrigin = u.Scheme + "://" + u.Authority;
            token = null;
            foreach (string kv in u.Query.TrimStart('?').Split('&'))
                if (kv.StartsWith("t=", StringComparison.Ordinal)) token = Uri.UnescapeDataString(kv.Substring(2));
            if (urlTimeout != null) urlTimeout.Stop();
            Log.Write("server URL ready " + serverOrigin);
            NavigateHome();
        }

        void OnServerExited(Process p)
        {
            if (quitting) return;
            try
            {
                BeginInvoke(new Action(delegate
                {
                    if (p != server || quitting) return;
                    int code = -1; try { code = p.ExitCode; } catch { }
                    Log.Write("server exited unexpectedly code=" + code + " (restart on next show)");
                    serverFailed = true;
                    navReady = false;
                }));
            }
            catch { }
        }

        void StopServer()
        {
            Process p = server;
            server = null;
            if (p == null) return;
            try
            {
                if (p.HasExited) return;
                if (serverOrigin != null && token != null)
                {
                    try
                    {
                        // Host-mode server accepts the token in the header; body kept for the browser-mode variant.
                        var req = (HttpWebRequest)WebRequest.Create(serverOrigin + "/api/bye");
                        req.Method = "POST";
                        req.Proxy = null;
                        req.Timeout = 1000;
                        req.Headers.Add("X-Hub-Token", token);
                        req.ContentType = "text/plain";
                        byte[] body = Encoding.UTF8.GetBytes("t=" + token);
                        req.ContentLength = body.Length;
                        using (Stream s = req.GetRequestStream()) s.Write(body, 0, body.Length);
                        using (req.GetResponse()) { }
                        Log.Write("bye sent");
                    }
                    catch (Exception ex) { Log.Write("bye failed: " + ex.Message); }
                }
                if (!p.WaitForExit(1500)) { p.Kill(); Log.Write("server killed"); }
                else Log.Write("server exited after bye");
            }
            catch (Exception ex) { Log.Write("stop server: " + ex.Message); }
        }

        // ------------------------------------------------------------ WebView2
        async void InitWebView()
        {
            try
            {
                var envOpts = new CoreWebView2EnvironmentOptions();
                // Thai UI: no Edge translate bar/popup.
                envOpts.AdditionalBrowserArguments = "--disable-features=Translate,msEdgeTranslate,msEdgeTranslateUI --lang=th";
                envOpts.Language = "th";
                envOpts.EnableTrackingPrevention = false;   // local pages only
                var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(opt.DataRoot, "webview2"), envOpts);
                await web.EnsureCoreWebView2Async(env);
                CoreWebView2 cw = web.CoreWebView2;
                CoreWebView2Settings st = cw.Settings;
                st.AreDevToolsEnabled = opt.DevTools;
                st.AreBrowserAcceleratorKeysEnabled = opt.DevTools;   // no F5/F12/Ctrl+P/Ctrl+F browser actions; page owns keys
                st.AreDefaultContextMenusEnabled = opt.DevTools;      // minimal UI: no browser right-click menu
                st.IsStatusBarEnabled = false;
                st.IsZoomControlEnabled = false;
                st.IsPasswordAutosaveEnabled = false;
                st.IsGeneralAutofillEnabled = false;
                st.IsWebMessageEnabled = true;
                cw.WebMessageReceived += OnWebMessage;
                cw.NavigationStarting += OnNavigationStarting;
                cw.NavigationCompleted += OnNavigationCompleted;
                cw.NewWindowRequested += delegate(object s, CoreWebView2NewWindowRequestedEventArgs e)
                {
                    e.Handled = true;
                    OpenExternal(e.Uri);
                };
                cw.WindowCloseRequested += delegate { HideHub("window.close"); };
                cw.ProcessFailed += delegate(object s, CoreWebView2ProcessFailedEventArgs e)
                {
                    Log.Write("webview process failed: " + e.ProcessFailedKind);
                    if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessExited ||
                        e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessUnresponsive)
                        NavigateHome();
                };
                wvReady = true;
                Log.Write("webview ready (runtime " + env.BrowserVersionString + ")");
                NavigateHome();
            }
            catch (WebView2RuntimeNotFoundException)
            {
                Log.Write("WebView2 runtime not found");
                Balloon("ไม่พบ WebView2 Runtime · ติดตั้งจาก Microsoft ก่อน", ToolTipIcon.Error);
            }
            catch (Exception ex)
            {
                Log.Write("webview init failed: " + ex);
                Balloon("เปิดหน้าต่างไม่สำเร็จ: " + ex.Message, ToolTipIcon.Error);
            }
        }

        void NavigateHome()
        {
            if (!wvReady || serverUrl == null) return;
            navReady = false;
            web.CoreWebView2.Navigate(serverUrl);
        }

        void OnNavigationStarting(object s, CoreWebView2NavigationStartingEventArgs e)
        {
            // Keep the window on our server; anything else goes to the default browser.
            if (serverOrigin != null && (e.Uri.StartsWith(serverOrigin + "/", StringComparison.OrdinalIgnoreCase) || e.Uri == serverOrigin)) return;
            if (e.Uri.StartsWith("about:", StringComparison.OrdinalIgnoreCase)) return;
            e.Cancel = true;
            OpenExternal(e.Uri);
        }

        void OnNavigationCompleted(object s, CoreWebView2NavigationCompletedEventArgs e)
        {
            Log.Write("navigation completed ok=" + e.IsSuccess + (e.IsSuccess ? "" : " status=" + e.WebErrorStatus));
            if (!e.IsSuccess) return;
            navReady = true;
            PostState();
            if (!firstNavDone)
            {
                firstNavDone = true;
                Log.Write("READY (hidden) cold start " + Log.Clock.ElapsedMilliseconds + "ms");
                RestorePriority();
            }
            if (pendingShow) { pendingShow = false; ShowHub("ready"); }
            else if (!Visible) SetMemoryLow(true);
        }

        static void OpenExternal(string uri)
        {
            if (uri == null) return;
            if (!uri.StartsWith("http://", StringComparison.OrdinalIgnoreCase) && !uri.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return;
            try { Process.Start(uri); } catch { }
        }

        void Post(string jsonText)
        {
            try { if (web.CoreWebView2 != null && navReady) web.CoreWebView2.PostWebMessageAsJson(jsonText); }
            catch (Exception ex) { Log.Write("post failed: " + ex.Message); }
        }

        void PostState()
        {
            var d = new Dictionary<string, object>();
            d["event"] = "state";
            d["autostart"] = GetAutostart();
            d["hotkey"] = hotkeyText;
            d["hotkeyOk"] = hotkeyOk;
            Post(json.Serialize(d));
        }

        void SetMemoryLow(bool low)
        {
            try
            {
                if (web.CoreWebView2 == null) return;
                web.CoreWebView2.MemoryUsageTargetLevel = low ? CoreWebView2MemoryUsageTargetLevel.Low : CoreWebView2MemoryUsageTargetLevel.Normal;
            }
            catch (Exception ex)
            {
                // Older runtimes lack the API: ignore after logging once.
                if (!memLevelWarned) { memLevelWarned = true; Log.Write("MemoryUsageTargetLevel unavailable: " + ex.Message); }
            }
        }

        // ------------------------------------------------------------ page -> host
        void OnWebMessage(object s, CoreWebView2WebMessageReceivedEventArgs e)
        {
            if (serverOrigin == null || !e.Source.StartsWith(serverOrigin + "/", StringComparison.OrdinalIgnoreCase)) return;
            Dictionary<string, object> d = null;
            try { d = json.DeserializeObject(e.WebMessageAsJson) as Dictionary<string, object>; } catch { }
            if (d == null) return;
            string cmd = Str(d, "cmd");
            switch (cmd)
            {
                case "hide": HideHub("page"); break;
                case "drag": BeginDrag(); break;
                case "size": ResizeLogical(Num(d, "w", DefaultLogical.Width), Num(d, "h", DefaultLogical.Height)); break;
                case "quit": QuitApp("page"); break;
                case "autostart": SetAutostart(Bool(d, "on")); PostState(); break;
                case "pin": pinned = Bool(d, "on"); Log.Write("pin=" + pinned); break;
                default:
                    // Unknown commands are only logged (with time since the last show request: used to measure latency).
                    Log.Write("msg " + cmd + " (" + (showSw.IsRunning ? showSw.Elapsed.TotalMilliseconds.ToString("0.0") + "ms since show request" : "-") + ")");
                    break;
            }
        }

        static string Str(Dictionary<string, object> d, string k) { object v; return d.TryGetValue(k, out v) && v != null ? v.ToString() : ""; }
        static bool Bool(Dictionary<string, object> d, string k) { object v; return d.TryGetValue(k, out v) && v is bool && (bool)v; }
        static int Num(Dictionary<string, object> d, string k, int def)
        {
            object v;
            if (!d.TryGetValue(k, out v) || v == null) return def;
            try { return (int)Math.Round(Convert.ToDouble(v)); } catch { return def; }
        }

        void BeginDrag()
        {
            // Only start the move loop while the (physical) primary button is still down,
            // otherwise the window would follow the mouse until the next click.
            int vk = SystemInformation.MouseButtonsSwapped ? 0x02 : 0x01;
            if ((Native.GetAsyncKeyState(vk) & 0x8000) == 0) return;
            Native.ReleaseCapture();
            Native.SendMessage(Handle, Native.WM_NCLBUTTONDOWN, (IntPtr)Native.HTCAPTION, IntPtr.Zero);
        }

        // ------------------------------------------------------------ show / hide
        void RestartShowClock() { lock (showSw) showSw.Restart(); }

        void ShowHub(string reason)
        {
            if (quitting) return;
            if (!initStarted) { pendingShow = true; BeginInit(false); return; }
            if (serverFailed) { pendingShow = true; RestartServerIfNeeded(); return; }
            if (!navReady) { pendingShow = true; return; }

            if (!Visible) PlaceOnMouseMonitor(false);
            SetMemoryLow(false);
            if (!Visible) Show();
            ForceForeground();
            web.Focus();
            Post("{\"event\":\"shown\"}");
            Log.Write("shown [" + reason + "] " + (showSw.IsRunning ? showSw.Elapsed.TotalMilliseconds.ToString("0.0") + "ms after request" : ""));
        }

        void RestartServerIfNeeded()
        {
            if (server != null) { try { if (!server.HasExited) server.Kill(); } catch { } }
            server = null;
            Log.Write("restarting server");
            StartServer();
        }

        void HideHub(string reason)
        {
            if (!Visible) return;
            Hide();
            Post("{\"event\":\"hidden\"}");
            SetMemoryLow(true);
            Log.Write("hidden [" + reason + "]");
        }

        void ToggleHub(string reason)
        {
            if (Visible && Native.GetForegroundWindow() == Handle) HideHub(reason);
            else ShowHub(reason);
        }

        void ForceForeground()
        {
            Activate();
            IntPtr fg = Native.GetForegroundWindow();
            if (fg == Handle) return;
            // Foreground lock: borrow the foreground thread's input state briefly.
            uint fgThread = Native.GetWindowThreadProcessId(fg, IntPtr.Zero);
            uint me = Native.GetCurrentThreadId();
            if (fgThread != 0 && fgThread != me)
            {
                Native.AttachThreadInput(me, fgThread, true);
                Native.BringWindowToTop(Handle);
                Native.SetForegroundWindow(Handle);
                Native.AttachThreadInput(me, fgThread, false);
            }
            else Native.SetForegroundWindow(Handle);
        }

        protected override void OnDeactivate(EventArgs e)
        {
            base.OnDeactivate(e);
            if (quitting || pinned || logical != DefaultLogical) return;
            BeginInvoke(new Action(delegate
            {
                // Ignore activation moving to our own dialogs (e.g. a WebView2 script dialog owned by this window).
                IntPtr fg = Native.GetForegroundWindow();
                if (fg == Handle || (fg != IntPtr.Zero && Native.GetAncestor(fg, Native.GA_ROOTOWNER) == Handle)) return;
                if (pinned || !Visible) return;
                lastAutoHide = DateTime.UtcNow;
                HideHub("deactivate");
            }));
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            // Alt+F4 hides; real exit only via tray "ออก" / quit message / Windows shutdown.
            if (!quitting && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; HideHub("close"); return; }
            if (!quitting) QuitApp("closing " + e.CloseReason);
            base.OnFormClosing(e);
        }

        // ------------------------------------------------------------ placement / DPI
        static uint DpiAt(Point p)
        {
            try
            {
                var pt = new Native.POINT { X = p.X, Y = p.Y };
                IntPtr mon = Native.MonitorFromPoint(pt, 2);
                uint dx, dy;
                if (Native.GetDpiForMonitor(mon, 0, out dx, out dy) == 0) return dx;
            }
            catch { }
            return 96;
        }

        // Center on the monitor under the mouse (keeps the current position if it is already on that monitor).
        void PlaceOnMouseMonitor(bool force)
        {
            Point mouse = Cursor.Position;
            Screen scr = Screen.FromPoint(mouse);
            if (!force && Screen.FromHandle(Handle).DeviceName == scr.DeviceName && scr.WorkingArea.Contains(Bounds)) return;
            uint dpi = DpiAt(mouse);
            Rectangle wa = scr.WorkingArea;
            Size s = Physical(logical, dpi, wa);
            SetBoundsGuarded(new Rectangle(wa.Left + (wa.Width - s.Width) / 2, wa.Top + (wa.Height - s.Height) / 2, s.Width, s.Height));
        }

        static Size Physical(Size lg, uint dpi, Rectangle wa)
        {
            int w = (int)Math.Round(lg.Width * dpi / 96.0), h = (int)Math.Round(lg.Height * dpi / 96.0);
            return new Size(Math.Min(w, wa.Width - 16), Math.Min(h, wa.Height - 16));
        }

        void SetBoundsGuarded(Rectangle r)
        {
            placing = true;
            try { Bounds = r; } finally { placing = false; }
        }

        void ResizeLogical(int w, int h)
        {
            logical = new Size(Math.Max(480, Math.Min(w, 4000)), Math.Max(320, Math.Min(h, 3000)));
            Rectangle cur = Bounds;
            Point center = new Point(cur.Left + cur.Width / 2, cur.Top + cur.Height / 2);
            Rectangle wa = Screen.FromHandle(Handle).WorkingArea;
            uint dpi = 96;
            try { dpi = Native.GetDpiForWindow(Handle); } catch { }
            Size s = Physical(logical, dpi, wa);
            int x = Math.Max(wa.Left, Math.Min(center.X - s.Width / 2, wa.Right - s.Width));
            int y = Math.Max(wa.Top, Math.Min(center.Y - s.Height / 2, wa.Bottom - s.Height));
            SetBoundsGuarded(new Rectangle(x, y, s.Width, s.Height));
            Log.Write("size " + logical.Width + "x" + logical.Height + " -> " + s.Width + "x" + s.Height + "px");
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == Native.WM_HOTKEY && (int)m.WParam == HOTKEY_ID)
            {
                RestartShowClock();
                ToggleHub("hotkey");
                return;
            }
            if (m.Msg == Native.WM_DPICHANGED && !placing)
            {
                // Moved to a monitor with another scale: take the suggested rect (keeps the DIP size).
                var r = (Native.RECT)Marshal.PtrToStructure(m.LParam, typeof(Native.RECT));
                SetBoundsGuarded(Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom));
                return;
            }
            base.WndProc(ref m);
        }

        // ------------------------------------------------------------ hotkey
        void RegisterConfiguredHotkey()
        {
            int mods, vk;
            string cfg = ReadHotkeySetting();
            if (cfg == null || !ParseHotkey(cfg, out mods, out vk)) { cfg = "Ctrl+Alt+Space"; ParseHotkey(cfg, out mods, out vk); }
            hotkeyText = cfg;
            hotkeyOk = Native.RegisterHotKey(Handle, HOTKEY_ID, mods | Native.MOD_NOREPEAT, vk);
            Log.Write("hotkey " + cfg + (hotkeyOk ? " registered" : " FAILED (err " + Marshal.GetLastWin32Error() + ")"));
            if (!hotkeyOk) Balloon("คีย์ลัด " + cfg + " ถูกโปรแกรมอื่นใช้อยู่ · คลิกไอคอนที่ถาดแทนได้", ToolTipIcon.Warning);
        }

        string ReadHotkeySetting()
        {
            try
            {
                string p = Path.Combine(opt.DataRoot, "settings.json");
                if (!File.Exists(p)) return null;
                var d = json.DeserializeObject(File.ReadAllText(p, Encoding.UTF8)) as Dictionary<string, object>;
                string hk = d != null ? Str(d, "hotkey") : "";
                return hk.Length > 0 ? hk : null;
            }
            catch { return null; }
        }

        static bool ParseHotkey(string s, out int mods, out int vk)
        {
            mods = 0; vk = 0;
            foreach (string raw in s.Split('+'))
            {
                string p = raw.Trim();
                string k = p.ToLowerInvariant();
                if (k == "ctrl" || k == "control") mods |= Native.MOD_CONTROL;
                else if (k == "alt") mods |= Native.MOD_ALT;
                else if (k == "shift") mods |= Native.MOD_SHIFT;
                else if (k == "win") mods |= Native.MOD_WIN;
                else
                {
                    Keys key;
                    if (p.Length == 1 && char.IsDigit(p[0])) p = "D" + p;
                    if (!Enum.TryParse(p, true, out key)) return false;
                    vk = (int)key;
                }
            }
            return vk != 0 && mods != 0;
        }

        // ------------------------------------------------------------ tray
        Icon LoadIcon(Size size)
        {
            try
            {
                string ico = Path.Combine(opt.AppRoot, "brand\\wcr-hub.ico");
                if (File.Exists(ico)) return new Icon(ico, size);
            }
            catch { }
            try { return Icon.ExtractAssociatedIcon(opt.ExePath); } catch { return null; }
        }

        void SetupTray()
        {
            menu = new ContextMenuStrip();
            var miOpen = new ToolStripMenuItem("เปิด WCR Hub");
            miOpen.Font = new Font(miOpen.Font, FontStyle.Bold);
            miOpen.Click += delegate { RestartShowClock(); ShowHub("menu"); };
            var miReload = new ToolStripMenuItem("รีโหลดรายชื่อ");
            miReload.Click += delegate
            {
                // Navigate to the token URL again (a plain Reload would lose the token the page removed from the URL).
                if (!initStarted) BeginInit(false); else NavigateHome();
            };
            miAutostart = new ToolStripMenuItem("เปิดพร้อม Windows");
            miAutostart.Click += delegate { SetAutostart(!GetAutostart()); PostState(); };
            var miQuit = new ToolStripMenuItem("ออก");
            miQuit.Click += delegate { QuitApp("menu"); };
            menu.Items.AddRange(new ToolStripItem[] { miOpen, miReload, new ToolStripSeparator(), miAutostart, new ToolStripSeparator(), miQuit });
            menu.Opening += delegate { miAutostart.Checked = GetAutostart(); };

            tray = new NotifyIcon();
            tray.Icon = LoadIcon(SystemInformation.SmallIconSize) ?? Icon;
            tray.Text = "WCR Hub";
            tray.ContextMenuStrip = menu;
            tray.MouseClick += delegate(object s, MouseEventArgs e)
            {
                if (e.Button != MouseButtons.Left) return;
                RestartShowClock();
                if (Visible) HideHub("tray");
                else if ((DateTime.UtcNow - lastAutoHide).TotalMilliseconds < 600) { /* this click just auto-hid us */ }
                else ShowHub("tray");
            };
            tray.Visible = true;
            var names = new List<string>();
            foreach (ToolStripItem it in menu.Items) if (!(it is ToolStripSeparator)) names.Add(it.Text);
            Log.Write("tray ready; menu: " + string.Join(" | ", names.ToArray()));
        }

        void Balloon(string text, ToolTipIcon icon)
        {
            Log.Write("balloon: " + text);
            try { if (tray != null) tray.ShowBalloonTip(6000, "WCR Hub", text, icon); } catch { }
        }

        // ------------------------------------------------------------ autostart (HKCU Run)
        const string RunKey = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";

        bool GetAutostart()
        {
            try { using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RunKey)) return k != null && k.GetValue(opt.RunName) != null; }
            catch { return false; }
        }

        void SetAutostart(bool on)
        {
            try
            {
                using (RegistryKey k = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (on) k.SetValue(opt.RunName, opt.AutostartCommand());
                    else k.DeleteValue(opt.RunName, false);
                }
                Log.Write("autostart " + (on ? "on" : "off") + " (value '" + opt.RunName + "')");
            }
            catch (Exception ex) { Log.Write("autostart failed: " + ex.Message); }
        }

        // ------------------------------------------------------------ exit
        void QuitApp(string reason)
        {
            if (quitting) return;
            quitting = true;
            Log.Write("quit [" + reason + "]");
            try { Native.UnregisterHotKey(Handle, HOTKEY_ID); } catch { }
            if (tray != null) { tray.Visible = false; tray.Dispose(); }
            Hide();
            StopServer();
            try { web.Dispose(); } catch { }
            Log.Write("bye");
            if (ExitRequested != null) ExitRequested(this, EventArgs.Empty);
        }
    }
}
