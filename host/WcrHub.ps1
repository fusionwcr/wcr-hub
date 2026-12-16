<#
  WCR Hub — host\WcrHub.ps1  (Windows PowerShell 5.1 · DESIGN §16 + §16b)
  Floating borderless WebView2 window + tray icon + global hotkey. Runs server\hub.ps1 in host mode.
  §16c: a real taskbar button (AppUserModelID WCR.Hub, brand\wcr-hub.ico) while shown/minimized · settings.json
  "afterOpen" = minimize (default) | hide | stay decides what {cmd:'opened'}, the hotkey and focus loss do.
  Replaces WcrHub.exe on PCs with Smart App Control on (unsigned exes are blocked). Same behavior as host\WcrHub.cs.

  Start:  conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File <app>\host\WcrHub.ps1 [args]
  Args:   --background        start hidden (autostart at login) · implies --delay 20
          --delay <sec>       tray + hotkey at once · server + WebView2 after <sec> (or at once on first tray/hotkey use)
          --app <dir>         AppRoot  (default: parent of host\)
          --data <dir>        DataRoot (default: %LOCALAPPDATA%\WCR-Hub\data)
          --quit              close the running instance
          --runname <name>    (test) HKCU Run value name instead of "WCR Hub"
          --server <inproc|process>   server inside this process (runspace, default) or as a child powershell.exe
          --debug             DevTools, browser right-click menu and browser shortcuts on
          --gpu               use GPU rendering (default off: measured 505 MB -> 250 MB total while shown, see README)

  Allowed by §16b: Add-Type -Path on the Microsoft-signed WebView2 DLLs, framework assemblies, short Win32 P/Invoke
  signatures (Add-Type -MemberDefinition). The program logic stays in PowerShell.
  Note: PS 5.1 classes cannot implement IMessageFilter (ref parameter), so WM_HOTKEY is received on a background
  runspace thread with its own message queue (RegisterHotKey(hWnd = 0) + MsgWaitForMultipleObjects).
#>
$ErrorActionPreference = 'Continue'
$script:Clock = [Diagnostics.Stopwatch]::StartNew()

# ------------------------------------------------------------------ args
$o = @{ Background = $false; Quit = $false; Debug = $false; Gpu = $false; Delay = -1; App = $null; Data = $null
        RunName = 'WCR Hub'; RunNameGiven = $false; AppGiven = $false; DataGiven = $false; Server = 'inproc' }
for ($i = 0; $i -lt $args.Count; $i++) {
  $a = ([string]$args[$i]).ToLowerInvariant()
  $n = $null; if ($i + 1 -lt $args.Count) { $n = [string]$args[$i + 1] }
  if ($a -eq '--background') { $o.Background = $true }
  elseif ($a -eq '--quit') { $o.Quit = $true }
  elseif ($a -eq '--debug' -or $a -eq '--devtools') { $o.Debug = $true }
  elseif ($a -eq '--gpu') { $o.Gpu = $true }
  elseif ($a -eq '--app' -and $null -ne $n) { $o.App = $n; $o.AppGiven = $true; $i++ }
  elseif ($a -eq '--data' -and $null -ne $n) { $o.Data = $n; $o.DataGiven = $true; $i++ }
  elseif ($a -eq '--runname' -and $null -ne $n) { $o.RunName = $n; $o.RunNameGiven = $true; $i++ }
  elseif ($a -eq '--server' -and $null -ne $n) { $o.Server = $n.ToLowerInvariant(); $i++ }
  elseif ($a -eq '--delay' -and $null -ne $n) { $d = 0; if ([int]::TryParse($n, [ref]$d)) { $o.Delay = [Math]::Max(0, $d) }; $i++ }
}
if ($o.Delay -lt 0) { if ($o.Background) { $o.Delay = 20 } else { $o.Delay = 0 } }
if (-not $o.App) { $o.App = [IO.Path]::GetDirectoryName($PSScriptRoot) }
if (-not $o.Data) { $o.Data = [IO.Path]::Combine($env:LOCALAPPDATA, 'WCR-Hub\data') }
$o.App = [IO.Path]::GetFullPath($o.App).TrimEnd('\')
$o.Data = [IO.Path]::GetFullPath($o.Data).TrimEnd('\')

# ------------------------------------------------------------------ single instance (before anything heavy)
$suffix = ''
if ($o.DataGiven) {
  [uint64]$h = 2166136261
  foreach ($c in $o.Data.ToLowerInvariant().ToCharArray()) { $h = (($h -bxor [uint64][int]$c) * 16777619) % 4294967296 }
  $suffix = '.' + $h.ToString('x8')
}
$created = $false
$script:Mutex = [Threading.Mutex]::new($true, 'Local\WCRHub.Single' + $suffix, [ref]$created)
$script:ShowEvt = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::AutoReset, 'Local\WCRHub.Show' + $suffix)
$script:QuitEvt = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::AutoReset, 'Local\WCRHub.Quit' + $suffix)
if (-not $created) {
  # Second launch: wake the first instance (it takes the foreground itself), then exit.
  if ($o.Quit) { [void]$script:QuitEvt.Set() } elseif (-not $o.Background) { [void]$script:ShowEvt.Set() }
  exit 0
}
if ($o.Quit) { exit 0 }

# ------------------------------------------------------------------ log
[void][IO.Directory]::CreateDirectory($o.Data)
$script:LogW = $null
try {
  $fs = [IO.FileStream]::new([IO.Path]::Combine($o.Data, 'host.log'), [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
  $sw0 = [IO.StreamWriter]::new($fs, [Text.UTF8Encoding]::new($true)); $sw0.AutoFlush = $true
  $script:LogW = [IO.TextWriter]::Synchronized($sw0)
} catch { }
$script:LogLines = 0
function Write-Log([string]$msg) {
  if ($null -eq $script:LogW -or $script:LogLines -gt 2000) { return }
  $script:LogLines++
  try { $script:LogW.WriteLine([DateTime]::Now.ToString('HH:mm:ss.fff') + ' +' + $script:Clock.ElapsedMilliseconds + 'ms ' + $msg) } catch { }
}
function Get-PrivMB { $p = [Diagnostics.Process]::GetCurrentProcess(); $v = [int]($p.PrivateMemorySize64 / 1MB); $p.Dispose(); return "${v}MB" }
$script:ProcStart = [Diagnostics.Process]::GetCurrentProcess().StartTime
Write-Log ("start pid=$PID procStart->script=" + [int]([DateTime]::Now - $script:ProcStart).TotalMilliseconds + "ms app=$($o.App) data=$($o.Data) background=$($o.Background) delay=$($o.Delay) server=$($o.Server)")

# ------------------------------------------------------------------ native (short P/Invoke signatures only)
Add-Type -Namespace WcrHub -Name Native -ReferencedAssemblies System.Drawing -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
[DllImport("dwmapi.dll")] public static extern int DwmExtendFrameIntoClientArea(IntPtr h, int[] margins);
[DllImport("user32.dll", SetLastError = true)] public static extern bool RegisterHotKey(IntPtr h, int id, uint mods, uint vk);
[DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr h, int id);
[DllImport("user32.dll")] public static extern uint MsgWaitForMultipleObjects(uint n, IntPtr[] handles, bool all, uint ms, uint mask);
[DllImport("user32.dll")] public static extern bool PeekMessage(IntPtr msg, IntPtr h, uint min, uint max, uint remove);
[DllImport("user32.dll")] public static extern bool ReleaseCapture();
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
[DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint flags);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
[DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
[DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
[DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
[DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
[DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
[DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
[DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(System.Drawing.Point p, uint flags);
[DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr mon, int type, out uint dx, out uint dy);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
[DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
'@
$N = [WcrHub.Native]
# Own taskbar group + the window's own icon (not "Windows PowerShell"). Must run before the first window exists.
$aumidHr = -1; try { $aumidHr = $N::SetCurrentProcessExplicitAppUserModelID('WCR.Hub') } catch { }
Write-Log ("AppUserModelID WCR.Hub hr=$aumidHr")
# Per-monitor v2 before any window exists; fall back to system-aware.
$dpiOk = $false
try { $dpiOk = $N::SetProcessDpiAwarenessContext([IntPtr](-4)) } catch { }
if (-not $dpiOk) { try { [void]$N::SetProcessDPIAware() } catch { } }
Write-Log ("native ready (PerMonitorV2=$dpiOk)")

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Web.Extensions
$lib = [IO.Path]::Combine($PSScriptRoot, 'lib')
Add-Type -Path ([IO.Path]::Combine($lib, 'Microsoft.Web.WebView2.Core.dll'))
Add-Type -Path ([IO.Path]::Combine($lib, 'Microsoft.Web.WebView2.WinForms.dll'))
Write-Log ('assemblies loaded (private ' + (Get-PrivMB) + ')')

$script:Js = [System.Web.Script.Serialization.JavaScriptSerializer]::new()
$script:DefW = 980; $script:DefH = 640
$script:DipW = $script:DefW; $script:DipH = $script:DefH         # window size in DIPs (user-resizable · window.json)
$script:InitStarted = $false; $script:WvReady = $false; $script:NavReady = $false; $script:FirstNav = $false
$script:PendingShow = $false; $script:Pinned = $false; $script:Modal = $false; $script:Quitting = $false
$script:SrvUrl = $null; $script:SrvOrigin = $null; $script:Token = $null; $script:SrvFailed = $false
$script:LastAutoHide = [DateTime]::MinValue; $script:LowPriority = $false; $script:MemWarned = $false
$script:HotkeyText = 'Ctrl+Alt+Space'
$script:Cw = $null
$script:WasMin = $false; $script:Showing = $false; $script:LastDeact = [DateTime]::MinValue

# ------------------------------------------------------------------ settings.json (shared with the page: it PUTs the whole file)
# The host reads "hotkey" and "afterOpen" · it writes only "afterOpen" (tray menu / page message), read-modify-write.
$script:SettingsPath = [IO.Path]::Combine($o.Data, 'settings.json')
$script:AfterOpenModes = @('minimize', 'hide', 'stay')
function Read-Settings {
  try {
    if (-not [IO.File]::Exists($script:SettingsPath)) { return $null }
    $d = $script:Js.DeserializeObject([IO.File]::ReadAllText($script:SettingsPath, [Text.Encoding]::UTF8))
    if ($d -is [Collections.Generic.Dictionary[string, object]]) { return $d }
  } catch { Write-Log ('settings.json read: ' + $_.Exception.Message) }
  return $null
}
function ConvertTo-AfterOpen($v) { $s = [string]$v; if ($script:AfterOpenModes -contains $s) { return $s }; return 'minimize' }
function Save-AfterOpen {
  try {
    $d = Read-Settings
    if ($null -eq $d) { $d = [Collections.Generic.Dictionary[string, object]]::new() }
    if ($d.ContainsKey('afterOpen') -and [string]$d['afterOpen'] -eq $script:AfterOpen) { return }
    $d['afterOpen'] = $script:AfterOpen
    $tmp = $script:SettingsPath + '.host.tmp'
    [IO.File]::WriteAllText($tmp, $script:Js.Serialize($d), [Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($script:SettingsPath)) { [IO.File]::Replace($tmp, $script:SettingsPath, [NullString]::Value) } else { [IO.File]::Move($tmp, $script:SettingsPath) }
    Write-Log ("settings.json afterOpen=$($script:AfterOpen) saved")
  } catch { Write-Log ('settings.json save: ' + $_.Exception.Message) }
}
$script:AfterOpen = 'minimize'
$s0 = Read-Settings
if ($null -ne $s0 -and $s0.ContainsKey('afterOpen')) { $script:AfterOpen = ConvertTo-AfterOpen $s0['afterOpen'] }
Write-Log ("afterOpen=$($script:AfterOpen)")
$script:Sync = [hashtable]::Synchronized(@{ ReqTs = [long]0; HotkeyOk = $false; HotkeyErr = 0; Log = $script:LogW })

function Get-MsSinceRequest {
  $t = [long]$script:Sync.ReqTs
  if ($t -eq 0) { return '-' }
  return (([Diagnostics.Stopwatch]::GetTimestamp() - $t) * 1000.0 / [Diagnostics.Stopwatch]::Frequency).ToString('0.0') + 'ms'
}
function Set-RequestClock { $script:Sync.ReqTs = [Diagnostics.Stopwatch]::GetTimestamp() }

# ------------------------------------------------------------------ autostart (HKCU Run)
$script:RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run'
function Get-AutostartCommand {
  $c = '"' + [IO.Path]::Combine($env:WINDIR, 'System32\conhost.exe') + '" --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "' + $PSCommandPath + '" --background'
  if ($o.AppGiven) { $c += ' --app "' + $o.App + '"' }
  if ($o.DataGiven) { $c += ' --data "' + $o.Data + '"' }
  if ($o.RunNameGiven) { $c += ' --runname "' + $o.RunName + '"' }
  if ($o.Server -ne 'inproc') { $c += ' --server ' + $o.Server }
  if ($o.Gpu) { $c += ' --gpu' }
  return $c
}
function Get-Autostart {
  try { $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:RunKey); if ($null -eq $k) { return $false }; $v = $k.GetValue($o.RunName); $k.Close(); return ($null -ne $v) } catch { return $false }
}
function Set-Autostart([bool]$on) {
  try {
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:RunKey)
    if ($on) { $k.SetValue($o.RunName, (Get-AutostartCommand)) } else { $k.DeleteValue($o.RunName, $false) }
    $k.Close()
    Write-Log ("autostart " + $(if ($on) { 'on' } else { 'off' }) + " (value '" + $o.RunName + "')")
  } catch { Write-Log ('autostart failed: ' + $_.Exception.Message) }
}

# ------------------------------------------------------------------ window
$form = [System.Windows.Forms.Form]::new()
$form.Text = 'WCR Hub'
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.ShowInTaskbar = $true      # taskbar button while shown or minimized (Hide() removes it) · set before the handle exists
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$form.MaximizeBox = $false; $form.MinimizeBox = $true
$form.TopMost = ($script:AfterOpen -eq 'hide')   # "minimize"/"stay": a normal window other apps can cover
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
$form.BackColor = [System.Drawing.Color]::White
$icoPath = [IO.Path]::Combine($o.App, 'brand\wcr-hub.ico')
function Get-HubIcon([int]$size) {
  try { if ([IO.File]::Exists($icoPath)) { return [System.Drawing.Icon]::new($icoPath, $size, $size) } } catch { }
  return [System.Drawing.SystemIcons]::Application
}

$web = [Microsoft.Web.WebView2.WinForms.WebView2]::new()
$web.Dock = [System.Windows.Forms.DockStyle]::Fill
$web.DefaultBackgroundColor = [System.Drawing.Color]::White
$cp = [Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties]::new()
$cp.UserDataFolder = [IO.Path]::Combine($o.Data, 'webview2')
# Thai UI without the translate bar · network service inside the browser process (-15 MB) ·
# software rendering: the GPU process grew to ~250 MB private while shown (~100 MB after hiding) vs ~20 MB without it.
$wvArgs = '--disable-features=Translate,msEdgeTranslate,msEdgeTranslateUI --lang=th --enable-features=NetworkServiceInProcess2'
if (-not $o.Gpu) { $wvArgs += ' --disable-gpu --disable-gpu-compositing' }
$cp.AdditionalBrowserArguments = $wvArgs
$cp.Language = 'th'
$web.CreationProperties = $cp
$form.Controls.Add($web)

# A real app window: taskbar button + Alt+Tab (WS_EX_APPWINDOW, never WS_EX_TOOLWINDOW) ·
# WS_MINIMIZEBOX | WS_SYSMENU so the taskbar button can minimize/restore it (WinForms gives a borderless form neither,
# and drops them again when it updates its styles, so Show-Hub re-applies them).
function Set-AppStyles {
  $hw = $form.Handle
  $ex = $N::GetWindowLong($hw, -20); $ex2 = ($ex -band (-bnot 0x80)) -bor 0x40000
  if ($ex2 -ne $ex) { [void]$N::SetWindowLong($hw, -20, $ex2) }
  $st = $N::GetWindowLong($hw, -16); $st2 = $st -bor 0x20000 -bor 0x80000
  if ($st2 -ne $st) { [void]$N::SetWindowLong($hw, -16, $st2) }
}
$form.add_HandleCreated({
  try {
    $hw = $form.Handle
    Set-AppStyles
    # Win11 rounded corners + DWM shadow for the borderless window; Region fallback (no shadow) elsewhere
    $v = 2; $r = $N::DwmSetWindowAttribute($hw, 33, [ref]$v, 4)
    $v = 2; [void]$N::DwmSetWindowAttribute($hw, 2, [ref]$v, 4)
    [void]$N::DwmExtendFrameIntoClientArea($hw, [int[]](1, 1, 1, 1))
    $script:UseRegion = ($r -ne 0)
    Write-Log ("window handle (corner pref hr=$r)")
  } catch { Write-Log ('handle setup: ' + $_.Exception.Message) }
})
function Set-RoundRegion {
  if (-not $script:UseRegion) { return }
  $w = $form.Width; $hh = $form.Height; $rad = 16
  $gp = [System.Drawing.Drawing2D.GraphicsPath]::new()
  $gp.AddArc(0, 0, $rad, $rad, 180, 90); $gp.AddArc($w - $rad, 0, $rad, $rad, 270, 90)
  $gp.AddArc($w - $rad, $hh - $rad, $rad, $rad, 0, 90); $gp.AddArc(0, $hh - $rad, $rad, $rad, 90, 90); $gp.CloseFigure()
  $form.Region = [System.Drawing.Region]::new($gp)
}

# ------------------------------------------------------------------ placement / DPI
function Get-DpiAt([System.Drawing.Point]$p) {
  try { $mon = $N::MonitorFromPoint($p, 2); $dx = [uint32]0; $dy = [uint32]0; if ($N::GetDpiForMonitor($mon, 0, [ref]$dx, [ref]$dy) -eq 0) { return [int]$dx } } catch { }
  return 96
}
# ICON_BIG at the primary monitor's DPI (taskbar button / Alt+Tab) · WinForms derives ICON_SMALL from the same .ico
$bigIco = 32; try { $bigIco = [int][Math]::Round(32 * (Get-DpiAt ([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Location)) / 96.0) } catch { }
$form.Icon = Get-HubIcon $bigIco
function Get-PhysSize([int]$dpi, [System.Drawing.Rectangle]$wa) {
  $w = [int][Math]::Round($script:DipW * $dpi / 96.0); $hh = [int][Math]::Round($script:DipH * $dpi / 96.0)
  return [System.Drawing.Size]::new([Math]::Min($w, $wa.Width - 16), [Math]::Min($hh, $wa.Height - 16))
}
function Set-HubBounds([System.Drawing.Rectangle]$r) { $form.Bounds = $r; Set-RoundRegion }
function Set-MinSize([int]$dpi) {
  $form.MinimumSize = [System.Drawing.Size]::new([int][Math]::Round($script:MinW * $dpi / 96.0), [int][Math]::Round($script:MinH * $dpi / 96.0))
}

# Last size (DIPs) + position per monitor (relative to its working area) in <DataRoot>\window.json
$script:MinW = 720; $script:MinH = 480
$script:WinPath = [IO.Path]::Combine($o.Data, 'window.json')
$script:WinPos = [Collections.Generic.Dictionary[string, object]]::new()
function Read-WindowState {
  try {
    if (-not [IO.File]::Exists($script:WinPath)) { return }
    $d = $script:Js.DeserializeObject([IO.File]::ReadAllText($script:WinPath, [Text.Encoding]::UTF8))
    if ($d -isnot [Collections.Generic.Dictionary[string, object]]) { return }
    if ($d.ContainsKey('w') -and $d.ContainsKey('h')) {
      $script:DipW = [Math]::Max($script:MinW, [Math]::Min([int]$d['w'], 4000))
      $script:DipH = [Math]::Max($script:MinH, [Math]::Min([int]$d['h'], 3000))
    }
    if ($d.ContainsKey('pos') -and $d['pos'] -is [Collections.Generic.Dictionary[string, object]]) { $script:WinPos = $d['pos'] }
    Write-Log ("window.json: $($script:DipW)x$($script:DipH), positions for $($script:WinPos.Count) monitor(s)")
  } catch { Write-Log ('window.json read: ' + $_.Exception.Message) }
}
function Save-WindowState {
  try {
    $dpi = 96; try { $dpi = [int]$N::GetDpiForWindow($form.Handle) } catch { }
    $b = $form.Bounds
    $script:DipW = [Math]::Max($script:MinW, [int][Math]::Round($b.Width * 96.0 / $dpi))
    $script:DipH = [Math]::Max($script:MinH, [int][Math]::Round($b.Height * 96.0 / $dpi))
    $scr = [System.Windows.Forms.Screen]::FromHandle($form.Handle)
    $p = [Collections.Generic.Dictionary[string, object]]::new()
    $p['x'] = [int]($b.Left - $scr.WorkingArea.Left); $p['y'] = [int]($b.Top - $scr.WorkingArea.Top)
    $script:WinPos[$scr.DeviceName] = $p
    $d = [Collections.Generic.Dictionary[string, object]]::new()
    $d['w'] = [int]$script:DipW; $d['h'] = [int]$script:DipH; $d['pos'] = $script:WinPos
    $tmp = $script:WinPath + '.tmp'
    [IO.File]::WriteAllText($tmp, $script:Js.Serialize($d), [Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($script:WinPath)) { [IO.File]::Delete($script:WinPath) }
    [IO.File]::Move($tmp, $script:WinPath)
    Write-Log ("window saved $($script:DipW)x$($script:DipH) at $($p['x']),$($p['y']) on $($scr.DeviceName)")
  } catch { Write-Log ('window.json save: ' + $_.Exception.Message) }
}

# Place on the monitor under the mouse: last position on that monitor if known, else centered · clamped to its working area.
function Move-ToMouseMonitor([bool]$force) {
  $m = [System.Windows.Forms.Cursor]::Position
  $scr = [System.Windows.Forms.Screen]::FromPoint($m)
  if (-not $force -and [System.Windows.Forms.Screen]::FromHandle($form.Handle).DeviceName -eq $scr.DeviceName -and $scr.WorkingArea.Contains($form.Bounds)) { return }
  $wa = $scr.WorkingArea
  $dpi = Get-DpiAt $m
  $s = Get-PhysSize $dpi $wa
  Set-MinSize $dpi
  $x = $wa.Left + [int](($wa.Width - $s.Width) / 2); $y = $wa.Top + [int](($wa.Height - $s.Height) / 2)
  if ($script:WinPos.ContainsKey($scr.DeviceName)) {
    $p = $script:WinPos[$scr.DeviceName]
    try { $x = $wa.Left + [int]$p['x']; $y = $wa.Top + [int]$p['y'] } catch { }
  }
  $x = [Math]::Max($wa.Left, [Math]::Min($x, $wa.Right - $s.Width)); $y = [Math]::Max($wa.Top, [Math]::Min($y, $wa.Bottom - $s.Height))
  Set-HubBounds ([System.Drawing.Rectangle]::new($x, $y, $s.Width, $s.Height))
}

# ------------------------------------------------------------------ priority (deferred init runs at BelowNormal)
function Restore-Priority {
  if (-not $script:LowPriority) { return }
  $script:LowPriority = $false
  $ids = [Collections.Generic.HashSet[int]]::new(); [void]$ids.Add($PID)
  try { if ($null -ne $script:SrvProc -and -not $script:SrvProc.HasExited) { [void]$ids.Add($script:SrvProc.Id) } } catch { }
  try { if ($null -ne $script:Cw) { [void]$ids.Add([int]$script:Cw.BrowserProcessId); foreach ($pinfo in $script:Cw.Environment.GetProcessInfos()) { [void]$ids.Add($pinfo.ProcessId) } } } catch { }
  foreach ($id in $ids) { try { $p = [Diagnostics.Process]::GetProcessById($id); $p.PriorityClass = 'Normal'; $p.Dispose() } catch { } }
  Write-Log ("priority restored to Normal ($($ids.Count) pids)")
}

# ------------------------------------------------------------------ server
# inproc  = hub.ps1 runs in a background runspace of this process (shares the .NET runtime; its loop never touches the UI thread)
# process = hub.ps1 runs as a hidden child powershell.exe (URL= read from its stdout)
$script:HubPs1 = [IO.Path]::Combine($o.App, 'server\hub.ps1')
$script:SrvPs = $null; $script:SrvRs = $null; $script:SrvAr = $null; $script:SrvOut = $null
$script:SrvProc = $null; $script:SrvLineTask = $null
$script:UrlTimer = [System.Windows.Forms.Timer]::new(); $script:UrlTimer.Interval = 25
$script:UrlSw = [Diagnostics.Stopwatch]::new()

function Start-Server {
  $script:SrvUrl = $null; $script:SrvOrigin = $null; $script:Token = $null; $script:SrvFailed = $false
  $script:UrlSw.Restart()
  try {
    if ($o.Server -eq 'process') {
      $psExe = [IO.Path]::Combine([Environment]::SystemDirectory, 'WindowsPowerShell\v1.0\powershell.exe')
      $a = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script:HubPs1 + '" -NoBrowser -HostPid ' + $PID + ' -AppRoot "' + $o.App + '" -DataRoot "' + $o.Data + '"'
      $psi = [Diagnostics.ProcessStartInfo]::new($psExe, $a)
      $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
      $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false); $psi.WorkingDirectory = $o.App
      $script:SrvProc = [Diagnostics.Process]::Start($psi)
      $script:SrvLineTask = $script:SrvProc.StandardOutput.ReadLineAsync()
      Write-Log ("server started (process) pid=" + $script:SrvProc.Id)
    } else {
      # Capture the URL= line: hub.ps1 writes it with [Console]::Out (this process has no visible console anyway).
      $script:SrvOut = [IO.StringWriter]::new()
      [Console]::SetOut([IO.TextWriter]::Synchronized($script:SrvOut))
      $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
      $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
      $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
      $rs.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::UseNewThread
      $rs.Open()
      $ps = [PowerShell]::Create(); $ps.Runspace = $rs
      [void]$ps.AddCommand($script:HubPs1).AddParameter('NoBrowser').AddParameter('HostPid', $PID).AddParameter('AppRoot', $o.App).AddParameter('DataRoot', $o.Data)
      $script:SrvRs = $rs; $script:SrvPs = $ps
      $script:SrvAr = $ps.BeginInvoke()
      Write-Log 'server started (in-process runspace)'
    }
  } catch {
    Write-Log ('server start failed: ' + $_.Exception.Message)
    Show-Balloon ('เปิดเซิร์ฟเวอร์ไม่สำเร็จ: ' + $_.Exception.Message) 'Error'
    $script:SrvFailed = $true; return
  }
  $script:UrlTimer.Start()
}

function Get-ServerLine {
  # returns the first meaningful stdout line of the server, or $null if none yet
  if ($o.Server -eq 'process') {
    while ($null -ne $script:SrvLineTask -and $script:SrvLineTask.IsCompleted) {
      $l = $script:SrvLineTask.Result
      if ($null -eq $l) { $script:SrvLineTask = $null; return $null }
      $script:SrvLineTask = $script:SrvProc.StandardOutput.ReadLineAsync()
      $l = $l.Trim(); if ($l.Length -gt 0) { return $l }
    }
    return $null
  }
  $txt = $script:SrvOut.ToString()
  foreach ($l in $txt.Split("`n")) { $l = $l.Trim(); if ($l.StartsWith('URL=') -or $l -eq 'ALREADY_RUNNING') { return $l } }
  return $null
}
function Test-ServerAlive {
  if ($o.Server -eq 'process') { return ($null -ne $script:SrvProc -and -not $script:SrvProc.HasExited) }
  return ($null -ne $script:SrvAr -and -not $script:SrvAr.IsCompleted)
}

$script:UrlTimer.add_Tick({
  try {
    $l = Get-ServerLine
    if ($null -ne $l) {
      if ($l -eq 'ALREADY_RUNNING') {
        $script:UrlTimer.Stop(); $script:SrvFailed = $true
        Write-Log 'server: ALREADY_RUNNING'
        Show-Balloon 'มี WCR Hub อีกตัวใช้ข้อมูลชุดนี้อยู่' 'Warning'; return
      }
      if ($l.StartsWith('URL=')) { $script:UrlTimer.Stop(); Set-ServerUrl $l.Substring(4); return }
      Write-Log ('srv: ' + $l); return
    }
    if (-not (Test-ServerAlive)) {
      $script:UrlTimer.Stop(); $script:SrvFailed = $true
      $err = ''
      try { if ($null -ne $script:SrvPs) { $err = ($script:SrvPs.Streams.Error | ForEach-Object { $_.ToString() }) -join ' | ' } } catch { }
      Write-Log ('server ended before URL ' + $err)
      Show-Balloon 'เปิดเซิร์ฟเวอร์ไม่สำเร็จ · ดู host.log' 'Error'; return
    }
    if ($script:UrlSw.ElapsedMilliseconds -gt 15000) {
      $script:UrlTimer.Stop(); $script:SrvFailed = $true
      Write-Log 'server URL timeout (15 s)'
      Show-Balloon 'เซิร์ฟเวอร์ไม่ตอบใน 15 วินาที · ดู host.log' 'Error'
    }
  } catch { Write-Log ('url timer: ' + $_.Exception.Message) }
})

function Set-ServerUrl([string]$url) {
  $u = $null
  if (-not [Uri]::TryCreate($url, [UriKind]::Absolute, [ref]$u) -or ($u.Host -ne '127.0.0.1' -and $u.Host -ne 'localhost')) { Write-Log ('bad URL from server: ' + $url); return }
  $script:SrvUrl = $url
  $script:SrvOrigin = $u.Scheme + '://' + $u.Authority
  foreach ($kv in $u.Query.TrimStart('?').Split('&')) { if ($kv.StartsWith('t=')) { $script:Token = [Uri]::UnescapeDataString($kv.Substring(2)) } }
  Write-Log ("server URL ready $($script:SrvOrigin) after $($script:UrlSw.ElapsedMilliseconds)ms (private " + (Get-PrivMB) + ')')
  Open-Home
}

function Stop-Server {
  try {
    if ($null -ne $script:SrvOrigin -and $null -ne $script:Token -and (Test-ServerAlive)) {
      try {
        $req = [Net.HttpWebRequest][Net.WebRequest]::Create($script:SrvOrigin + '/api/bye')
        $req.Method = 'POST'; $req.Proxy = $null; $req.Timeout = 1000
        $req.Headers.Add('X-Hub-Token', $script:Token); $req.ContentType = 'text/plain'
        $body = [Text.Encoding]::UTF8.GetBytes('t=' + $script:Token); $req.ContentLength = $body.Length
        $st = $req.GetRequestStream(); $st.Write($body, 0, $body.Length); $st.Close()
        $req.GetResponse().Close()
        Write-Log 'bye sent'
      } catch { Write-Log ('bye failed: ' + $_.Exception.Message) }
    }
    if ($o.Server -eq 'process') {
      if ($null -ne $script:SrvProc) {
        if (-not $script:SrvProc.WaitForExit(2000)) { $script:SrvProc.Kill(); Write-Log 'server killed' } else { Write-Log 'server exited after bye' }
      }
    } elseif ($null -ne $script:SrvPs) {
      if ($script:SrvAr.AsyncWaitHandle.WaitOne(2500)) { Write-Log 'server runspace finished after bye' }
      else { $script:SrvPs.Stop(); Write-Log 'server runspace stopped' }
      try { $script:SrvPs.Dispose(); $script:SrvRs.Dispose() } catch { }
    }
  } catch { Write-Log ('stop server: ' + $_.Exception.Message) }
  $script:SrvPs = $null; $script:SrvRs = $null; $script:SrvProc = $null
}

function Restart-Server {
  Write-Log 'restarting server'
  try {
    if ($null -ne $script:SrvProc -and -not $script:SrvProc.HasExited) { $script:SrvProc.Kill() }
    if ($null -ne $script:SrvPs) { $script:SrvPs.Stop(); $script:SrvPs.Dispose(); $script:SrvRs.Dispose() }
  } catch { }
  $script:SrvPs = $null; $script:SrvRs = $null; $script:SrvProc = $null; $script:NavReady = $false
  Start-Server
}

# ------------------------------------------------------------------ WebView2
function Open-Home {
  if (-not $script:WvReady -or $null -eq $script:SrvUrl) { return }
  $script:NavReady = $false
  $script:Cw.Navigate($script:SrvUrl)
}
function Send-Page([string]$json) {
  try { if ($null -ne $script:Cw -and $script:NavReady) { $script:Cw.PostWebMessageAsJson($json) } } catch { Write-Log ('post failed: ' + $_.Exception.Message) }
}
function Send-State {
  $d = [Collections.Generic.Dictionary[string, object]]::new()
  $d['event'] = 'state'; $d['autostart'] = [bool](Get-Autostart); $d['hotkey'] = [string]$script:HotkeyText; $d['hotkeyOk'] = [bool]$script:Sync.HotkeyOk
  $d['afterOpen'] = [string]$script:AfterOpen
  Send-Page ($script:Js.Serialize($d))
}
function Set-MemoryLow([bool]$low) {
  try {
    if ($null -eq $script:Cw) { return }
    if ($low) { $script:Cw.MemoryUsageTargetLevel = [Microsoft.Web.WebView2.Core.CoreWebView2MemoryUsageTargetLevel]::Low }
    else { $script:Cw.MemoryUsageTargetLevel = [Microsoft.Web.WebView2.Core.CoreWebView2MemoryUsageTargetLevel]::Normal }
  } catch { if (-not $script:MemWarned) { $script:MemWarned = $true; Write-Log ('MemoryUsageTargetLevel unavailable: ' + $_.Exception.Message) } }
}
function Open-External([string]$uri) {
  if ($null -eq $uri) { return }
  if (-not ($uri.StartsWith('http://', 'OrdinalIgnoreCase') -or $uri.StartsWith('https://', 'OrdinalIgnoreCase'))) { return }
  try { [void][Diagnostics.Process]::Start($uri) } catch { }
}

$web.add_CoreWebView2InitializationCompleted({
  param($s, $e)
  try {
    if (-not $e.IsSuccess) {
      Write-Log ('webview init failed: ' + $e.InitializationException)
      if ($e.InitializationException -is [Microsoft.Web.WebView2.Core.WebView2RuntimeNotFoundException]) { Show-Balloon 'ไม่พบ WebView2 Runtime · ติดตั้งจาก Microsoft ก่อน' 'Error' }
      else { Show-Balloon ('เปิดหน้าต่างไม่สำเร็จ: ' + $e.InitializationException.Message) 'Error' }
      return
    }
    $script:Cw = $web.CoreWebView2
    $st = $script:Cw.Settings
    $st.AreDevToolsEnabled = $o.Debug
    $st.AreBrowserAcceleratorKeysEnabled = $o.Debug   # page owns the keys (no F5/F12/Ctrl+P)
    $st.AreDefaultContextMenusEnabled = $o.Debug
    $st.IsStatusBarEnabled = $false; $st.IsZoomControlEnabled = $false
    $st.IsPasswordAutosaveEnabled = $false; $st.IsGeneralAutofillEnabled = $false
    $st.IsWebMessageEnabled = $true
    $script:Cw.add_WebMessageReceived({ param($s2, $e2) try { Invoke-PageMessage $e2 } catch { Write-Log ('message: ' + $_.Exception.Message) } })
    $script:Cw.add_NavigationStarting({
      param($s2, $e2)
      $uri = $e2.Uri
      if ($null -ne $script:SrvOrigin -and ($uri -eq $script:SrvOrigin -or $uri.StartsWith($script:SrvOrigin + '/', 'OrdinalIgnoreCase'))) { return }
      if ($uri.StartsWith('about:', 'OrdinalIgnoreCase')) { return }
      $e2.Cancel = $true; Open-External $uri
    })
    $script:Cw.add_NavigationCompleted({ param($s2, $e2) try { On-NavDone $e2 } catch { Write-Log ('nav: ' + $_.Exception.Message) } })
    $script:Cw.add_NewWindowRequested({ param($s2, $e2) $e2.Handled = $true; Open-External $e2.Uri })
    $script:Cw.add_WindowCloseRequested({ Hide-Hub 'window.close' })
    $script:Cw.add_ProcessFailed({
      param($s2, $e2)
      Write-Log ('webview process failed: ' + $e2.ProcessFailedKind)
      $k = [string]$e2.ProcessFailedKind
      if ($k -eq 'RenderProcessExited' -or $k -eq 'RenderProcessUnresponsive') { Open-Home }
    })
    $script:WvReady = $true
    Write-Log ('webview ready (runtime ' + $script:Cw.Environment.BrowserVersionString + ', private ' + (Get-PrivMB) + ')')
    Open-Home
  } catch { Write-Log ('webview setup: ' + $_.Exception.Message) }
})

function On-NavDone($e) {
  Write-Log ('navigation completed ok=' + $e.IsSuccess + $(if ($e.IsSuccess) { '' } else { ' status=' + $e.WebErrorStatus }))
  if (-not $e.IsSuccess) { return }
  $script:NavReady = $true
  Send-State
  if (-not $script:FirstNav) {
    $script:FirstNav = $true
    Write-Log ('READY (hidden) cold start ' + [int]([DateTime]::Now - $script:ProcStart).TotalMilliseconds + 'ms since process start (script clock ' + $script:Clock.ElapsedMilliseconds + 'ms, private ' + (Get-PrivMB) + ')')
    Restore-Priority
    Initialize-ShowPath
  }
  if ($script:PendingShow) { $script:PendingShow = $false; Show-Hub 'ready' }
  elseif (-not $form.Visible) { Set-MemoryLow $true; Request-Trim }
}

# ------------------------------------------------------------------ page -> host
function Get-Val($d, [string]$k) { if ($d.ContainsKey($k)) { return $d[$k] } return $null }
function Invoke-PageMessage($e) {
  if ($null -eq $script:SrvOrigin -or -not $e.Source.StartsWith($script:SrvOrigin + '/', 'OrdinalIgnoreCase')) { return }
  $d = $null
  try { $d = $script:Js.DeserializeObject($e.WebMessageAsJson) } catch { }
  if ($d -isnot [Collections.Generic.Dictionary[string, object]]) { return }
  $cmd = [string](Get-Val $d 'cmd')
  switch ($cmd) {
    'hide' { Hide-Hub 'page' }
    'minimize' { Minimize-Hub 'page' }
    'opened' { Invoke-AfterOpen }
    'afterOpen' { Set-AfterOpen (Get-Val $d 'value') }
    'drag' { Start-NcDrag 2 }   # HTCAPTION
    'size' { Write-Log ('size request ignored (user-resizable window): ' + $e.WebMessageAsJson) }
    'resize' {
      $ht = @{ l = 10; r = 11; t = 12; tl = 13; tr = 14; b = 15; bl = 16; br = 17 }[[string](Get-Val $d 'edge')]
      if ($null -ne $ht) { Start-NcDrag $ht }
    }
    'quit' { [void]$form.BeginInvoke([Action]{ Exit-Hub 'page' }) }   # not inside the WebView2 event
    'autostart' { Set-Autostart ((Get-Val $d 'on') -eq $true); Send-State }
    'pin' { $script:Pinned = ((Get-Val $d 'on') -eq $true); Write-Log ("pin=$($script:Pinned)") }
    'modal' { $script:Modal = ((Get-Val $d 'on') -eq $true) }
    default { Write-Log ("msg $cmd (" + (Get-MsSinceRequest) + ' since last show request)') }
  }
}

# Move (HTCAPTION) or resize (HTLEFT..HTBOTTOMRIGHT) through the system move/size loop.
function Start-NcDrag([int]$ht) {
  # Only while the physical primary button is still down (else the window follows the mouse until the next click).
  $vk = 1; if ([System.Windows.Forms.SystemInformation]::MouseButtonsSwapped) { $vk = 2 }
  if (($N::GetAsyncKeyState($vk) -band 0x8000) -eq 0) { return }
  [void]$N::ReleaseCapture()
  [void]$N::SendMessage($form.Handle, 0xA1, [IntPtr]$ht, [IntPtr]::Zero)   # WM_NCLBUTTONDOWN
}

# ------------------------------------------------------------------ show / hide
function Set-Foreground {
  $form.Activate()
  $hw = $form.Handle
  $fg = $N::GetForegroundWindow()
  if ($fg -eq $hw) { return }
  # Foreground lock: borrow the foreground thread's input state briefly.
  $ft = $N::GetWindowThreadProcessId($fg, [IntPtr]::Zero); $me = $N::GetCurrentThreadId()
  if ($ft -ne 0 -and $ft -ne $me) {
    [void]$N::AttachThreadInput($me, $ft, $true); [void]$N::BringWindowToTop($hw); [void]$N::SetForegroundWindow($hw); [void]$N::AttachThreadInput($me, $ft, $false)
  } else { [void]$N::SetForegroundWindow($hw) }
}

function Show-Hub([string]$reason) {
  if ($script:Quitting) { return }
  if (-not $script:InitStarted) { $script:PendingShow = $true; Start-Init $false; return }
  if ($script:SrvFailed -or ($null -ne $script:SrvUrl -and -not (Test-ServerAlive))) { $script:PendingShow = $true; Restart-Server; return }
  if (-not $script:NavReady) { $script:PendingShow = $true; return }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $script:Showing = $true   # Activated/Resize during this call must not re-enter Show-Hub
  try {
    $hw = $form.Handle
    # A minimized window keeps its normal position: only place it when coming back from the tray.
    if (-not $form.Visible -and -not $N::IsIconic($hw)) { Move-ToMouseMonitor $false }
    $t1 = $sw.Elapsed.TotalMilliseconds
    Set-MemoryLow $false
    $t2 = $sw.Elapsed.TotalMilliseconds
    if (-not $form.Visible) { $form.Show() }
    Set-AppStyles
    if ($N::IsIconic($hw)) { [void]$N::ShowWindow($hw, 9) }   # SW_RESTORE
    $script:WasMin = $false
    $t3 = $sw.Elapsed.TotalMilliseconds
    Set-Foreground
    [void]$web.Focus()
  } finally { $script:Showing = $false }
  Send-Page '{"event":"shown"}'
  Write-Log ("shown [$reason] " + (Get-MsSinceRequest) + ' after request (place ' + $t1.ToString('0') + ' · mem ' + ($t2 - $t1).ToString('0') + ' · show ' + ($t3 - $t2).ToString('0') + ' · focus+post ' + ($sw.Elapsed.TotalMilliseconds - $t3).ToString('0') + ' ms)')
}

# Minimize to the taskbar (the button stays · a taskbar click, the hotkey, the tray or a second launch restores it).
function Minimize-Hub([string]$reason) {
  if (-not $form.Visible -or $N::IsIconic($form.Handle)) { return }
  Write-Log "minimize [$reason]"
  [void]$N::ShowWindow($form.Handle, 6)   # SW_MINIMIZE (activates the next window)
  Sync-MinState
}
# Track minimized <-> restored whoever caused it (our calls, the taskbar button, Win+D, Aero Shake …).
function Sync-MinState {
  if ($script:Quitting -or -not $form.Visible) { return }
  $min = $N::IsIconic($form.Handle)
  if ($min -and -not $script:WasMin) {
    $script:WasMin = $true
    Send-Page '{"event":"hidden"}'
    Set-MemoryLow $true
    Request-Trim
    Write-Log 'minimized'
  } elseif (-not $min -and $script:WasMin) {
    $script:WasMin = $false
    if (-not $script:Showing) { Set-RequestClock; Show-Hub 'restore' }
  }
}
# Hotkey / tray "toggle off": hide to the tray in "hide" mode, else minimize to the taskbar.
function Send-Away([string]$reason) { if ($script:AfterOpen -eq 'hide') { Hide-Hub $reason } else { Minimize-Hub $reason } }

# Page sent {cmd:'opened'} after a profile opened: apply settings.json "afterOpen" (pinned = stay).
function Invoke-AfterOpen {
  if ($script:Pinned) { Write-Log 'opened (pinned: stay)'; return }
  switch ($script:AfterOpen) {
    'hide' { Hide-Hub 'opened' }
    'stay' { Write-Log 'opened (stay)' }
    default { Minimize-Hub 'opened' }
  }
}
function Set-AfterOpen($v) {
  $m = [string]$v
  if ($script:AfterOpenModes -notcontains $m) { Write-Log ("afterOpen ignored: '$m'"); return }
  $script:AfterOpen = $m
  $form.TopMost = ($m -eq 'hide')
  Write-Log ("afterOpen=$m (TopMost=" + $form.TopMost + ')')
  Save-AfterOpen
  Send-State
}

# Run the show path's code once while hidden (PowerShell compiles a function on first use and P/Invoke stubs are
# built on first call): the first real show then costs about the same as later ones.
function Initialize-ShowPath {
  try {
    $fg = $N::GetForegroundWindow(); [void]$N::GetWindowThreadProcessId($fg, [IntPtr]::Zero); [void]$N::GetCurrentThreadId()
    [void]$N::GetDpiForWindow($form.Handle); [void](Get-DpiAt ([System.Windows.Forms.Cursor]::Position))
    [void](Get-MsSinceRequest); Send-Page '{"event":"warm"}'
    $null = [System.Windows.Forms.Screen]::FromHandle($form.Handle).WorkingArea
  } catch { }
}

function Hide-Hub([string]$reason) {
  if (-not $form.Visible) { return }
  $form.Hide()
  Send-Page '{"event":"hidden"}'
  Set-MemoryLow $true
  Request-Trim
  Write-Log "hidden [$reason]"
}

# A few seconds after hiding: one compacting GC (gives back the heap used by page messages, the server's
# request handling and script compilation) · logs private bytes before/after.
$script:TrimTimer = [System.Windows.Forms.Timer]::new(); $script:TrimTimer.Interval = 4000
$script:TrimTimer.add_Tick({
  $script:TrimTimer.Stop()
  if ($form.Visible -and -not $N::IsIconic($form.Handle)) { return }
  try {
    $p = [Diagnostics.Process]::GetCurrentProcess(); $before = $p.PrivateMemorySize64; $heap = [GC]::GetTotalMemory($false)
    [System.Runtime.GCSettings]::LargeObjectHeapCompactionMode = [System.Runtime.GCLargeObjectHeapCompactionMode]::CompactOnce
    [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
    $p.Refresh()
    Write-Log ('trim: private ' + [int]($before / 1MB) + ' -> ' + [int]($p.PrivateMemorySize64 / 1MB) + ' MB · managed heap ' + [int]($heap / 1MB) + ' -> ' + [int]([GC]::GetTotalMemory($false) / 1MB) + ' MB')
  } catch { Write-Log ('trim: ' + $_.Exception.Message) }
})
function Request-Trim { $script:TrimTimer.Stop(); $script:TrimTimer.Start() }

function Switch-Hub([string]$reason) {
  if ($form.Visible -and -not $N::IsIconic($form.Handle) -and $N::GetForegroundWindow() -eq $form.Handle) { Send-Away $reason } else { Show-Hub $reason }
}

$form.add_Activated({ if ($script:WasMin) { [void]$form.BeginInvoke([Action]{ try { Sync-MinState } catch { Write-Log ('activated: ' + $_.Exception.Message) } }) } })
$form.add_Resize({ if (-not $script:Showing -and $form.IsHandleCreated -and $form.Visible) { [void]$form.BeginInvoke([Action]{ try { Sync-MinState } catch { } }) } })
$form.add_Deactivate({
  $script:LastDeact = [DateTime]::UtcNow
  [void]$form.BeginInvoke([Action]{ try { Sync-MinState } catch { } })   # taskbar-button minimize arrives as a deactivate
  # Only "hide" mode hides on focus loss · "minimize"/"stay" stay a normal window that other apps can cover.
  if ($script:AfterOpen -ne 'hide') { return }
  if ($script:Quitting -or $script:Pinned -or $script:Modal -or $script:Sizing) { return }
  [void]$form.BeginInvoke([Action]{
    try {
      # Ignore activation moving to our own dialogs (e.g. a WebView2 script dialog owned by this window).
      $fg = $N::GetForegroundWindow()
      if ($fg -eq $form.Handle -or ($fg -ne [IntPtr]::Zero -and $N::GetAncestor($fg, 3) -eq $form.Handle)) { return }
      if ($script:AfterOpen -ne 'hide' -or $script:Pinned -or $script:Modal -or $script:Sizing -or -not $form.Visible -or $N::IsIconic($form.Handle)) { return }
      $script:LastAutoHide = [DateTime]::UtcNow
      $fgName = '?'; try { [uint32]$fp = 0; [void]$N::GetWindowThreadProcessId($fg, [ref]$fp); $fgName = [Diagnostics.Process]::GetProcessById([int]$fp).ProcessName } catch { }
      Hide-Hub ('deactivate -> ' + $fgName)
    } catch { Write-Log ('deactivate: ' + $_.Exception.Message) }
  })
})
# Move/resize loop (drag bar or edges): never auto-hide meanwhile · remember size/position when it ends.
$script:Sizing = $false
$form.add_ResizeBegin({ $script:Sizing = $true })
$form.add_ResizeEnd({ $script:Sizing = $false; Set-RoundRegion; Save-WindowState })
$form.add_FormClosing({
  param($s, $e)
  # Alt+F4 hides; real exit only via tray "ออก" / quit message / Windows shutdown.
  if (-not $script:Quitting -and $e.CloseReason -eq [System.Windows.Forms.CloseReason]::UserClosing) { $e.Cancel = $true; Hide-Hub 'close'; return }
  if (-not $script:Quitting) { Exit-Hub ('closing ' + $e.CloseReason) }
})

# ------------------------------------------------------------------ tray
$script:Tray = $null
function Show-Balloon([string]$text, [string]$icon) {
  Write-Log ('balloon: ' + $text)
  try { if ($null -ne $script:Tray) { $script:Tray.ShowBalloonTip(6000, 'WCR Hub', $text, [System.Windows.Forms.ToolTipIcon]$icon) } } catch { }
}
$menu = [System.Windows.Forms.ContextMenuStrip]::new()
$miOpen = [System.Windows.Forms.ToolStripMenuItem]::new('เปิด WCR Hub')
$miOpen.Font = [System.Drawing.Font]::new($miOpen.Font, [System.Drawing.FontStyle]::Bold)
$miOpen.add_Click({ Set-RequestClock; Show-Hub 'menu' })
$miReload = [System.Windows.Forms.ToolStripMenuItem]::new('รีโหลดรายชื่อ')
# Navigate to the token URL again (a plain Reload would lose the token the page removed from the URL).
$miReload.add_Click({ if (-not $script:InitStarted) { Start-Init $false } else { Open-Home } })
$miAuto = [System.Windows.Forms.ToolStripMenuItem]::new('เปิดพร้อม Windows')
$miAuto.add_Click({ Set-Autostart (-not (Get-Autostart)); Send-State })
# "After opening a profile" radio group (persisted to settings.json "afterOpen", synced to the page by {event:'state'})
$miAfter = [System.Windows.Forms.ToolStripMenuItem]::new('หลังเปิดโปรไฟล์')
foreach ($pair in @(@('minimize', 'ย่อลงแถบงาน'), @('hide', 'ซ่อนไปที่ถาด'), @('stay', 'ค้างไว้'))) {
  $mi = [System.Windows.Forms.ToolStripMenuItem]::new($pair[1]); $mi.Tag = $pair[0]
  $mi.add_Click({ param($s, $e) Set-AfterOpen ([string]$s.Tag) })
  [void]$miAfter.DropDownItems.Add($mi)
}
$miQuit = [System.Windows.Forms.ToolStripMenuItem]::new('ออก')
$miQuit.add_Click({ Exit-Hub 'menu' })
[void]$menu.Items.Add($miOpen); [void]$menu.Items.Add($miReload)
[void]$menu.Items.Add([System.Windows.Forms.ToolStripSeparator]::new()); [void]$menu.Items.Add($miAuto); [void]$menu.Items.Add($miAfter)
[void]$menu.Items.Add([System.Windows.Forms.ToolStripSeparator]::new()); [void]$menu.Items.Add($miQuit)
$menu.add_Opening({
  $miAuto.Checked = (Get-Autostart)
  foreach ($mi in $miAfter.DropDownItems) { $mi.Checked = ([string]$mi.Tag -eq $script:AfterOpen) }
})

# ------------------------------------------------------------------ hotkey + signals (background runspace thread)
function Read-HotkeySetting {
  $d = Read-Settings
  if ($null -ne $d -and $d.ContainsKey('hotkey') -and ([string]$d['hotkey']).Length -gt 0) { return [string]$d['hotkey'] }
  return $null
}
function ConvertFrom-Hotkey([string]$s) {
  $mods = 0; $vk = 0
  foreach ($raw in $s.Split('+')) {
    $p = $raw.Trim(); $k = $p.ToLowerInvariant()
    if ($k -eq 'ctrl' -or $k -eq 'control') { $mods = $mods -bor 2 }
    elseif ($k -eq 'alt') { $mods = $mods -bor 1 }
    elseif ($k -eq 'shift') { $mods = $mods -bor 4 }
    elseif ($k -eq 'win') { $mods = $mods -bor 8 }
    else {
      if ($p.Length -eq 1 -and [char]::IsDigit($p[0])) { $p = 'D' + $p }
      try { $vk = [int][System.Windows.Forms.Keys]$p } catch { return $null }
    }
  }
  if ($vk -eq 0 -or $mods -eq 0) { return $null }
  return @($mods, $vk)
}

$script:StopEvt = [Threading.ManualResetEvent]::new($false)
$script:Sync.ShowEvt = $script:ShowEvt; $script:Sync.QuitEvt = $script:QuitEvt; $script:Sync.StopEvt = $script:StopEvt
$script:Sync.HotkeyDone = [Threading.ManualResetEvent]::new($false)
# These delegates run on the UI thread (Control.BeginInvoke), in this script's runspace.
$script:Sync.OnHotkey = [Action]{ try { Switch-Hub 'hotkey' } catch { Write-Log ('hotkey: ' + $_.Exception.Message) } }
$script:Sync.OnShow = [Action]{ try { Show-Hub 'signal' } catch { Write-Log ('signal: ' + $_.Exception.Message) } }
$script:Sync.OnQuit = [Action]{ Exit-Hub 'signal' }

$script:WatchScript = {
  param($sync)
  $N = [WcrHub.Native]
  $sync.HotkeyOk = $N::RegisterHotKey([IntPtr]::Zero, 1, [uint32]($sync.Mods -bor 0x4000), [uint32]$sync.Vk)   # MOD_NOREPEAT
  $sync.HotkeyErr = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  $sync.ThreadId = $N::GetCurrentThreadId()
  [void]$sync.HotkeyDone.Set()
  $handles = [IntPtr[]]@($sync.ShowEvt.SafeWaitHandle.DangerousGetHandle(), $sync.QuitEvt.SafeWaitHandle.DangerousGetHandle(), $sync.StopEvt.SafeWaitHandle.DangerousGetHandle())
  $msg = [Runtime.InteropServices.Marshal]::AllocHGlobal(64)
  try {
    while ($true) {
      $r = $N::MsgWaitForMultipleObjects(3, $handles, $false, [uint32]::MaxValue, 0x80 -bor 0x08)   # QS_HOTKEY | QS_POSTMESSAGE
      if ($r -eq 0) { $sync.ReqTs = [Diagnostics.Stopwatch]::GetTimestamp(); [void]$sync.Form.BeginInvoke($sync.OnShow) }
      elseif ($r -eq 1) { [void]$sync.Form.BeginInvoke($sync.OnQuit) }
      elseif ($r -eq 3) {
        while ($N::PeekMessage($msg, [IntPtr]::Zero, 0, 0, 1)) {
          # MSG (x64): hwnd 0..7 · message 8..11 · wParam 16..23
          if ([Runtime.InteropServices.Marshal]::ReadInt32($msg, 8) -eq 0x0312) {
            $sync.ReqTs = [Diagnostics.Stopwatch]::GetTimestamp()
            [void]$sync.Form.BeginInvoke($sync.OnHotkey)
          }
        }
      }
      else { break }   # 2 = stop · anything else = failure
    }
  } finally {
    if ($sync.HotkeyOk) { [void]$N::UnregisterHotKey([IntPtr]::Zero, 1) }
    [Runtime.InteropServices.Marshal]::FreeHGlobal($msg)
  }
}

function Start-Watcher {
  $cfg = Read-HotkeySetting
  $mv = $null; if ($null -ne $cfg) { $mv = ConvertFrom-Hotkey $cfg }
  if ($null -eq $mv) { $cfg = 'Ctrl+Alt+Space'; $mv = ConvertFrom-Hotkey $cfg }
  $script:HotkeyText = $cfg
  $script:Sync.Mods = $mv[0]; $script:Sync.Vk = $mv[1]; $script:Sync.Form = $form
  # Minimal runspace (no cmdlets needed) · an empty InitialSessionState starts in NoLanguage mode, so set FullLanguage.
  $iss = [System.Management.Automation.Runspaces.InitialSessionState]::Create()
  $iss.LanguageMode = [System.Management.Automation.PSLanguageMode]::FullLanguage
  $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
  $rs.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::UseNewThread
  $rs.Open()
  $ps = [PowerShell]::Create(); $ps.Runspace = $rs
  [void]$ps.AddScript($script:WatchScript).AddArgument($script:Sync)
  $script:WatchPs = $ps; $script:WatchRs = $rs
  $script:WatchAr = $ps.BeginInvoke()
  if (-not $script:Sync.HotkeyDone.WaitOne(3000)) {
    Write-Log ('hotkey thread did not start: ' + $ps.InvocationStateInfo.State + ' ' + $ps.InvocationStateInfo.Reason)
    return
  }
  if ($script:Sync.HotkeyOk) { Write-Log ("hotkey $cfg registered (thread message queue, tid " + $script:Sync.ThreadId + ')') }
  else {
    Write-Log ("hotkey $cfg FAILED (err " + $script:Sync.HotkeyErr + ')')
    Show-Balloon ('คีย์ลัด ' + $cfg + ' ถูกโปรแกรมอื่นใช้อยู่ · คลิกไอคอนที่ถาดแทนได้') 'Warning'
  }
}

# ------------------------------------------------------------------ init / exit
$script:DelayTimer = $null
function Start-Init([bool]$background) {
  if ($script:InitStarted) { return }
  $script:InitStarted = $true
  if ($null -ne $script:DelayTimer) { $script:DelayTimer.Stop(); $script:DelayTimer.Dispose(); $script:DelayTimer = $null }
  if ($background) {
    # Children inherit BelowNormal; Restore-Priority puts everything back to Normal after the first page load.
    try { [Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal'; $script:LowPriority = $true } catch { }
  }
  Write-Log "init start (background=$background)"
  Start-Server
  [void]$web.EnsureCoreWebView2Async($null)
}

$script:Ctx = [System.Windows.Forms.ApplicationContext]::new()
function Exit-Hub([string]$reason) {
  if ($script:Quitting) { return }
  $script:Quitting = $true
  Write-Log "quit [$reason]"
  try { [void]$script:StopEvt.Set() } catch { }
  if ($null -ne $script:Tray) { $script:Tray.Visible = $false; $script:Tray.Dispose() }
  try { $form.Hide() } catch { }
  Stop-Server
  try { $web.Dispose() } catch { }
  Write-Log 'bye'
  $script:Ctx.ExitThread()
}

[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)
[System.Windows.Forms.Application]::add_ThreadException({ param($s, $e) Write-Log ('ui exception: ' + $e.Exception) })

Read-WindowState
$null = $form.Handle      # create the (hidden) window so BeginInvoke works
$null = $web.Handle       # WebView2 needs its own HWND to initialise while hidden
Move-ToMouseMonitor $true

$script:Tray = [System.Windows.Forms.NotifyIcon]::new()
$script:Tray.Icon = Get-HubIcon ([System.Windows.Forms.SystemInformation]::SmallIconSize.Width)
$script:Tray.Text = 'WCR Hub'
$script:Tray.ContextMenuStrip = $menu
$script:Tray.add_MouseClick({
  param($s, $e)
  if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
  Set-RequestClock
  $now = [DateTime]::UtcNow
  # The press on the tray already took the foreground from us, so "was active" = active now or deactivated just before.
  $wasActive = ($N::GetForegroundWindow() -eq $form.Handle) -or (($now - $script:LastDeact).TotalMilliseconds -lt 600)
  if ($form.Visible -and -not $N::IsIconic($form.Handle) -and $wasActive) { Send-Away 'tray' }
  elseif (-not $form.Visible -and ($now - $script:LastAutoHide).TotalMilliseconds -lt 600) { }   # this click just auto-hid us ("hide" mode)
  else { Show-Hub 'tray' }
})
$script:Tray.Visible = $true
Write-Log ('tray ready (private ' + (Get-PrivMB) + '); menu: ' + (($menu.Items | Where-Object { $_ -isnot [System.Windows.Forms.ToolStripSeparator] } | ForEach-Object { $_.Text }) -join ' | '))
Start-Watcher

if (-not $o.Background) { $script:PendingShow = $true }   # normal launch: show as soon as the page is ready
if ($o.Delay -gt 0) {
  Write-Log "deferring init $($o.Delay)s"
  $script:DelayTimer = [System.Windows.Forms.Timer]::new()
  $script:DelayTimer.Interval = $o.Delay * 1000
  $script:DelayTimer.add_Tick({ Start-Init $true })
  $script:DelayTimer.Start()
} else { Start-Init $false }

[System.Windows.Forms.Application]::Run($script:Ctx)

# ------------------------------------------------------------------ teardown
try { if ($null -ne $script:WatchAr) { [void]$script:WatchAr.AsyncWaitHandle.WaitOne(1000); $script:WatchPs.Dispose(); $script:WatchRs.Dispose() } } catch { }
try { $script:Mutex.ReleaseMutex() } catch { }
Write-Log 'exit'
exit 0
