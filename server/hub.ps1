<#
  WCR Hub — server/hub.ps1  (Windows PowerShell 5.1 · ไฟล์เดียว)
  launcher + HTTP server เล็กบน 127.0.0.1 → เปิด Edge --app → ปิดหน้าต่างแล้ว server ดับเอง
  สเปก: ../DESIGN.md ข้อ 3–8, 12–14, 17

  hub.ps1 [-AppRoot <dir>] [-DataRoot <dir>] [-NoBrowser] [-Port <n>] [-DryRun] [-HostPid <n>]
  -HostPid = โหมดหน้าต่างลอย (§16): WcrHub.exe อ่านบรรทัด URL= จาก stdout · server ดับเมื่อ host หาย
  ทดสอบ fallback แบบ TcpListener: ตั้ง env WCRHUB_FORCE_TCP=1 ก่อนรัน
#>
[CmdletBinding()]
param(
  [string]$AppRoot,
  [string]$DataRoot,
  [switch]$NoBrowser,
  [int]$Port = 0,
  [switch]$DryRun,
  [int]$HostPid = 0
)

$ErrorActionPreference = 'Stop'
$script:T0 = [Diagnostics.Stopwatch]::StartNew()
# โหมด host (DESIGN §16): WcrHub.exe เป็นคนเปิด server → ไม่เปิด Edge · พิมพ์ URL= ลง stdout
# ปิดตัวเมื่อ host pid หาย หรือ /api/bye ที่มี token ใน header เท่านั้น (ไม่ดู ping · ไม่รับ bye แบบ body)
$script:HostMode = ($HostPid -gt 0)
if ($script:HostMode) { $NoBrowser = [switch]$true }
$script:Version = '1.0.0'
# ความเร็ว: ห้ามเรียก cmdlet จากโมดูล Utility/Management (New-Object, Join-Path, Add-Type, Start-Process, Get-Process ...)
# ในเส้นทางเปิดโปรแกรม/ตอบ request — PS 5.1 โหลดโมดูลครั้งแรกกิน 50–160 ms · ใช้ [Type]::new() และ .NET ตรงๆ แทน
$script:Utf8 = [System.Text.UTF8Encoding]::new($false)
$script:Utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
$script:MaxBody = 2MB
$script:IdRx = '^[a-z0-9-]{1,40}\z'
$script:UrlRx = '^https?://[^\s"]+\z'

# ---------- paths ----------
if (-not $AppRoot) { $AppRoot = [IO.Path]::GetDirectoryName($PSScriptRoot) }
if (-not $DataRoot) { $DataRoot = [IO.Path]::Combine($env:LOCALAPPDATA, 'WCR-Hub\data') }
$AppRoot = [IO.Path]::GetFullPath($AppRoot).TrimEnd('\')
$DataRoot = [IO.Path]::GetFullPath($DataRoot).TrimEnd('\')
[void][IO.Directory]::CreateDirectory($DataRoot)
$script:RunPath = [IO.Path]::Combine($DataRoot, 'run.json')
$script:LogPath = [IO.Path]::Combine($DataRoot, 'hub.log')
$script:EdgeDir = [IO.Path]::Combine($DataRoot, 'edge')

# ---------- log (ทับทุกครั้งที่เปิด · ไม่เกิน ~200 บรรทัด) ----------
# ก่อนพิมพ์ URL/เปิด Edge แค่เก็บในหน่วยความจำ (ไม่แตะดิสก์) → Initialize-Log ค่อยเขียนทีเดียว
$script:LogLines = [System.Collections.Generic.List[string]]::new()
$script:LogReady = $false
function Write-HubLog([string]$msg) {
  $line = [DateTime]::Now.ToString('HH:mm:ss.fff') + ' +' + $script:T0.ElapsedMilliseconds + 'ms ' + $msg
  $script:LogLines.Add($line)
  if (-not $script:LogReady) { return }
  try {
    if ($script:LogLines.Count -gt 200) {
      $script:LogLines.RemoveRange(0, 100)
      [IO.File]::WriteAllText($script:LogPath, ([string]::Join("`r`n", $script:LogLines.ToArray()) + "`r`n"), [System.Text.UTF8Encoding]::new($true))
    } else {
      [IO.File]::AppendAllText($script:LogPath, $line + "`r`n", $script:Utf8)
    }
  } catch { }
}
function Initialize-Log {
  # BOM → Notepad/PS 5.1 อ่านไทยถูก
  try { [IO.File]::WriteAllText($script:LogPath, ([string]::Join("`r`n", $script:LogLines.ToArray()) + "`r`n"), [System.Text.UTF8Encoding]::new($true)) } catch { }
  $script:LogReady = $true
}

# ---------- 1. single instance ----------
function Test-OtherInstance {
  if (-not [IO.File]::Exists($script:RunPath)) { return $false }
  try {
    $rt = [IO.File]::ReadAllText($script:RunPath)
    $mp = [regex]::Match($rt, '"pid"\s*:\s*(\d+)')
    if (-not $mp.Success) { return $false }
    $otherPid = [int]$mp.Groups[1].Value
    if ($otherPid -eq $PID) { return $false }
    $p = $null
    try { $p = [System.Diagnostics.Process]::GetProcessById($otherPid) } catch { return $false }
    if ($p.ProcessName -ne 'powershell' -and $p.ProcessName -ne 'pwsh') { return $false }
    $ms = [regex]::Match($rt, '"started"\s*:\s*(\d+)')
    if ($ms.Success) {
      # กัน pid ถูกนำกลับมาใช้ซ้ำ: เวลาเริ่ม process ต้องตรงกับที่จดไว้
      try {
        $diff = [Math]::Abs($p.StartTime.ToUniversalTime().Ticks - [long]$ms.Groups[1].Value)
        if ($diff -gt 20000000) { return $false }
      } catch { }
    }
    return $true
  } catch { return $false }
}

if (Test-OtherInstance) {
  if ($NoBrowser) {
    # รวม host mode: host อ่านบรรทัดนี้แล้วจัดการเอง
    [Console]::Out.WriteLine('ALREADY_RUNNING'); [Console]::Out.Flush()
  }
  else {
    try { $wsh = [Activator]::CreateInstance([Type]::GetTypeFromProgID('WScript.Shell')); [void]$wsh.AppActivate('WCR Hub') } catch { }
  }
  exit 0
}

$script:HostProc = $null
if ($script:HostMode) {
  # ถือ handle ของ host ไว้ → HasExited เชื่อได้แม้ pid ถูกนำกลับมาใช้ซ้ำ
  try { $script:HostProc = [System.Diagnostics.Process]::GetProcessById($HostPid) }
  catch { Write-HubLog "host pid $HostPid not found — exit"; Initialize-Log; exit 1 }
}

# ---------- 2. port + token ----------
$rb = [byte[]]::new(32)
$rng = [System.Security.Cryptography.RNGCryptoServiceProvider]::new()
$rng.GetBytes($rb); $rng.Dispose()
$script:Token = [BitConverter]::ToString($rb).Replace('-', '').ToLowerInvariant()

# ---------- 3. listener (HttpListener 127.0.0.1 → localhost → TcpListener) ----------
$script:Http = $null; $script:TcpSock = $null; $script:Mode = $null; $script:UrlHost = '127.0.0.1'
$fixedPort = ($Port -gt 0)
for ($attempt = 0; $attempt -lt 3 -and -not $script:Mode; $attempt++) {
  if (-not $fixedPort) {
    # พอร์ตว่าง: TcpListener 127.0.0.1:0 → อ่านพอร์ต → ปิด
    $tl = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $tl.Start(); $Port = $tl.LocalEndpoint.Port; $tl.Stop()
  }
  if ($env:WCRHUB_FORCE_TCP -ne '1') {
    foreach ($h in @('127.0.0.1', 'localhost')) {
      $hl = [System.Net.HttpListener]::new()
      $hl.Prefixes.Add("http://${h}:$Port/")
      $hl.IgnoreWriteExceptions = $true
      try { $hl.Start(); $script:Http = $hl; $script:Mode = "HttpListener($h)"; $script:UrlHost = $h; break }
      catch { Write-HubLog ("HttpListener $h failed: " + $_.Exception.Message); try { $hl.Close() } catch { } }
    }
  }
  if (-not $script:Mode) {
    try {
      $s = [System.Net.Sockets.Socket]::new([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.SocketType]::Stream, [System.Net.Sockets.ProtocolType]::Tcp)
      $s.Bind([System.Net.IPEndPoint]::new([System.Net.IPAddress]::Loopback, $Port))
      $s.Listen(64)
      $script:TcpSock = $s; $script:Mode = 'TcpListener'; $script:UrlHost = '127.0.0.1'
    } catch { Write-HubLog ("TcpListener failed: " + $_.Exception.Message) }
  }
  if ($fixedPort) { break }
}
if (-not $script:Mode) { Write-HubLog 'no listener — exit'; Initialize-Log; exit 1 }
$script:Port = $Port
$script:BaseUrl = "http://$($script:UrlHost):$Port"
$appUrl = $script:BaseUrl + '/?t=' + $script:Token

# ---------- 4. พิมพ์ URL (NoBrowser/host) หรือเปิด Edge — ให้เร็วที่สุด แล้วค่อยทำอย่างอื่น ----------
$script:ExeCache = @{}
function Find-BrowserExe([string]$bn) {
  if ($script:ExeCache.ContainsKey($bn)) { return $script:ExeCache[$bn] }
  if ($bn -eq 'edge') {
    $c = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe")
  } else {
    $c = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe")
  }
  $found = $null
  foreach ($p in $c) { if ($p -and [IO.File]::Exists($p)) { $found = [string]$p; break } }
  $script:ExeCache[$bn] = $found
  return $found
}

$script:EdgeProc = $null; $script:BrowserProc = $null; $script:BrowserResolved = $false
$script:LaunchSw = $null
if ($NoBrowser) {
  [Console]::Out.WriteLine('URL=' + $appUrl); [Console]::Out.Flush()
  $script:BrowserResolved = $true
  Write-HubLog ("URL printed (script+$($script:T0.ElapsedMilliseconds)ms) mode=$($script:Mode) port=$Port")
} else {
  $edgeExe = Find-BrowserExe 'edge'
  if ($edgeExe) {
    $edgeArgs = '--app="' + $appUrl + '" --user-data-dir="' + $script:EdgeDir + '" --no-first-run --no-default-browser-check --disable-extensions --disable-sync --disable-features=Translate,msEdgeTranslate,msEdgeTranslateUI --lang=th --window-size=1120,760'
    $psi = [System.Diagnostics.ProcessStartInfo]::new($edgeExe, $edgeArgs)
    $psi.UseShellExecute = $true
    $tLaunch = $script:T0.ElapsedMilliseconds
    $script:EdgeProc = [System.Diagnostics.Process]::Start($psi)
    $script:LaunchSw = [Diagnostics.Stopwatch]::StartNew()
    Write-HubLog ("edge launch call at script+${tLaunch}ms pid=" + $script:EdgeProc.Id + " mode=$($script:Mode) port=$Port")
  } else {
    Write-HubLog 'msedge.exe not found'
    $script:BrowserResolved = $true
  }
}

# ---------- 5. หลังจากนี้ไม่เร่งแล้ว: log + run.json ----------
$started = [Diagnostics.Process]::GetCurrentProcess().StartTime
# (log บรรทัดแรกเลื่อนมาไว้ตรงนี้ — ครั้งแรกที่เรียก Write-HubLog กิน ~40 ms ใน PS 5.1)
Write-HubLog ("start pid=$PID app=$AppRoot data=$DataRoot dryRun=$([bool]$DryRun) noBrowser=$([bool]$NoBrowser) hostPid=$HostPid")
Write-HubLog ("process start → now: $([int]([DateTime]::Now - $started).TotalMilliseconds)ms")
Initialize-Log
$script:AllowedHosts = @("127.0.0.1:$Port", "localhost:$Port")
$script:AllowedOrigins = @("http://127.0.0.1:$Port", "http://localhost:$Port")

function Write-AtomicText([string]$path, [string]$text, [bool]$keepBak) {
  $dir = [IO.Path]::GetDirectoryName($path)
  if (-not [IO.Directory]::Exists($dir)) { [void][IO.Directory]::CreateDirectory($dir) }
  $tmp = $path + '.tmp'
  [IO.File]::WriteAllText($tmp, $text, $script:Utf8)
  if ([IO.File]::Exists($path)) {
    $bak = [NullString]::Value
    if ($keepBak) { $bak = $path + '.bak' }
    try { [IO.File]::Replace($tmp, $path, $bak) }
    catch {
      if ($keepBak) { [IO.File]::Copy($path, $path + '.bak', $true) }
      [IO.File]::Copy($tmp, $path, $true)
      [IO.File]::Delete($tmp)
    }
  } else {
    [IO.File]::Move($tmp, $path)
  }
}

$runText = '{"pid":' + $PID + ',"port":' + $Port + ',"token":"' + $script:Token + '","started":' + $started.ToUniversalTime().Ticks + ',"mode":"' + $script:Mode + '"}'
Write-AtomicText $script:RunPath $runText $false

# =====================================================================
#  helpers (ทุกอย่างด้านล่างโหลดตอนต้องใช้ — ไม่มี Add-Type compile)
# =====================================================================
$script:Js = $null
function Initialize-Json {
  if ($null -ne $script:Js) { return }
  # Assembly.Load แทน Add-Type (Add-Type เป็น cmdlet โมดูล Utility → โหลดครั้งแรก ~150 ms)
  [void][System.Reflection.Assembly]::Load('System.Web.Extensions, Version=4.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35')
  $j = [System.Web.Script.Serialization.JavaScriptSerializer]::new()
  $j.MaxJsonLength = [int]::MaxValue
  $j.RecursionLimit = 256
  $script:Js = $j
}
function ConvertTo-HubJson($obj) { Initialize-Json; return $script:Js.Serialize($obj) }

function Read-SharedText([string]$path) {
  $fs = [System.IO.FileStream]::new($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
  try { $sr = [System.IO.StreamReader]::new($fs, $script:Utf8, $true); return $sr.ReadToEnd() }
  finally { $fs.Dispose() }
}

# อ่านไฟล์ JSON แล้วคืน "ข้อความดิบ" ถ้า parse ผ่าน (และเป็น object ถ้า $mustObject) · ไม่งั้น $null
function Read-JsonText([string]$path, [bool]$mustObject) {
  if (-not [IO.File]::Exists($path)) { return $null }
  try {
    $t = Read-SharedText $path
    Initialize-Json
    $o = $script:Js.DeserializeObject($t)
    if ($mustObject -and -not ($o -is [Collections.IDictionary])) { return $null }
    return [string]$t.Trim()
  } catch { Write-HubLog ("bad json: $path"); return $null }
}

function Test-Token([string]$s) {
  # เทียบแบบ constant-time (วนครบความยาว token เสมอ ไม่หยุดตอนเจอตัวแรกที่ต่าง)
  if ($null -eq $s) { $s = '' }
  $a = $script:Token
  $d = $a.Length -bxor $s.Length
  for ($i = 0; $i -lt $a.Length; $i++) {
    $c = 0
    if ($i -lt $s.Length) { $c = [int]$s[$i] }
    $d = $d -bor ([int]$a[$i] -bxor $c)
  }
  return ($d -eq 0)
}

function Test-Id([string]$s) { return ($null -ne $s -and [regex]::IsMatch($s, $script:IdRx)) }

function New-Resp([int]$status, [string]$type, [byte[]]$body) { return @{ S = $status; T = $type; B = $body } }
function New-JsonResp([int]$status, [string]$json) { return (New-Resp $status 'application/json; charset=utf-8' $script:Utf8.GetBytes($json)) }
function New-ErrResp([int]$status, [string]$msg) {
  Initialize-Json
  $r = New-JsonResp $status ($script:Js.Serialize(@{ error = $msg }))
  if ($status -eq 405) { $r.A = 'GET, HEAD, POST, PUT, DELETE' }
  return $r
}
$script:OkJson = '{"ok":true}'

function Get-BodyText($req) {
  if ($null -eq $req.Body -or $req.Body.Length -eq 0) { return '' }
  try { $t = $script:Utf8Strict.GetString($req.Body) } catch { return $null }
  if ($t.Length -gt 0 -and $t[0] -eq [char]0xFEFF) { $t = $t.Substring(1) }
  return $t
}
# parse body JSON → @{ Ok; Obj; Text; Err }
function Read-BodyJson($req) {
  $t = Get-BodyText $req
  if ($null -eq $t) { return @{ Ok = $false; Err = 'body ไม่ใช่ UTF-8' } }
  if ($t.Trim().Length -eq 0) { return @{ Ok = $false; Err = 'body ว่าง' } }
  Initialize-Json
  try { $o = $script:Js.DeserializeObject($t) } catch { return @{ Ok = $false; Err = 'JSON ไม่ถูกต้อง' } }
  return @{ Ok = $true; Obj = $o; Text = [string]$t.Trim() }
}

# =====================================================================
#  profiles (Local State + Preferences) + cache.json
#  หมายเหตุ PS 5.1: ค่าที่ออกจาก function ถูกห่อเป็น PSObject → ใส่ลง dictionary ที่จะ Serialize ต้อง cast [string]/[long] ทุกครั้ง
# =====================================================================
$script:Browsers = @{
  chrome = @{ Name = 'chrome'; UserData = [IO.Path]::Combine($env:LOCALAPPDATA, 'Google\Chrome\User Data') }
  edge   = @{ Name = 'edge';   UserData = [IO.Path]::Combine($env:LOCALAPPDATA, 'Microsoft\Edge\User Data') }
}
$script:CachePath = [IO.Path]::Combine($DataRoot, 'cache.json')
$script:Cache = $null; $script:CacheDirty = $false
$script:LsMem = @{}
$script:ProfMemo = @{ Sig = $null; Json = $null }
$script:RxAcct = [regex]::new('"account_info"\s*:\s*\[')
$script:RxBalanced = [regex]::new('\G\[(?>"(?:[^"\\]|\\.)*"|[^\[\]"]+|(?<o>\[)|(?<-o>\]))*(?(o)(?!))\]', [Text.RegularExpressions.RegexOptions]::None, [TimeSpan]::FromSeconds(2))
$script:RxEmail = [regex]::new('"email"\s*:\s*"([^"]+)"')
$script:Palette = @('#2563eb', '#db2777', '#16a34a', '#d97706', '#7c3aed', '#0891b2', '#dc2626', '#65a30d', '#c2410c', '#0d9488', '#9333ea', '#4f46e5')
$script:DictType = [System.Collections.Generic.Dictionary[string, object]]

function Initialize-Cache {
  if ($null -ne $script:Cache) { return }
  $c = $null
  if ([IO.File]::Exists($script:CachePath)) {
    try { Initialize-Json; $c = $script:Js.DeserializeObject((Read-SharedText $script:CachePath)) } catch { $c = $null }
  }
  if (-not ($c -is [Collections.IDictionary]) -or [string]$c['v'] -ne '1') { $c = $script:DictType::new(); $c['v'] = 1 }
  if (-not ($c['ls'] -is [Collections.IDictionary])) { $c['ls'] = $script:DictType::new() }
  if (-not ($c['pf'] -is [Collections.IDictionary])) { $c['pf'] = $script:DictType::new() }
  $script:Cache = $c
}
function Save-Cache {
  if (-not $script:CacheDirty) { return }
  try { Write-AtomicText $script:CachePath (ConvertTo-HubJson $script:Cache) $false; $script:CacheDirty = $false }
  catch { Write-HubLog ('cache save failed: ' + $_.Exception.Message) }
}

# คืน @{ M; Entries; Dirs; UserData } หรือ $null ถ้าไม่มี Local State
# แคช 2 ชั้น: หน่วยความจำ + cache.json · คีย์ = path + LastWriteTimeUtc (+ขนาด) — ไม่เปลี่ยน = ไม่ parse ซ้ำ
function Get-LocalState([string]$bn) {
  $b = $script:Browsers[$bn]
  $path = [IO.Path]::Combine($b.UserData, 'Local State')
  $fi = [System.IO.FileInfo]::new($path)
  if (-not $fi.Exists) { $script:LsMem.Remove($path); return $null }
  $m = [string]$fi.LastWriteTimeUtc.Ticks + ':' + $fi.Length
  $mem = $script:LsMem[$path]
  if ($null -ne $mem -and $mem.M -eq $m) { return $mem }
  Initialize-Cache
  $entries = $null
  $c = $script:Cache['ls'][$path]
  if ($c -is [Collections.IDictionary] -and [string]$c['m'] -eq $m -and $c['e'] -is [Collections.IList]) {
    $entries = $c['e']
  } else {
    Initialize-Json
    $o = $null
    try { $o = $script:Js.DeserializeObject((Read-SharedText $path)) } catch { Write-HubLog "bad Local State: $bn" }
    $ic = $null
    if ($o -is [Collections.IDictionary] -and $o['profile'] -is [Collections.IDictionary]) { $ic = $o['profile']['info_cache'] }
    $list = [System.Collections.Generic.List[object]]::new()
    if ($ic -is [Collections.IDictionary]) {
      foreach ($k in @($ic.Keys)) {
        $p = $ic[$k]
        if (-not ($p -is [Collections.IDictionary])) { continue }
        $name = [string]$p['name']
        # สี: profile_highlight_color → default_avatar_fill_color (int ARGB มีเครื่องหมาย → เอา RGB) → hash ชื่อ
        $color = $null
        foreach ($ck in @('profile_highlight_color', 'default_avatar_fill_color')) {
          $cv = $p[$ck]
          if ($null -ne $cv -and -not ($cv -is [string])) {
            try { $color = '#' + ([long]$cv -band 0xFFFFFF).ToString('x6'); break } catch { }
          }
        }
        if (-not $color) {
          $h = 0
          foreach ($ch in ($name + $k).ToCharArray()) { $h = ($h * 31 + [int]$ch) % 2147483647 }
          $color = $script:Palette[$h % $script:Palette.Count]
        }
        $lu = [long]0
        if ($null -ne $p['active_time']) { try { $lu = [long][Math]::Round([double]$p['active_time'] * 1000) } catch { $lu = [long]0 } }
        $gaia = [string]$p['gaia_name']
        if (-not $gaia -and $bn -eq 'edge') { $gaia = ([string]$p['edge_account_first_name'] + ' ' + [string]$p['edge_account_last_name']).Trim() }
        $list.Add([ordered]@{ dir = [string]$k; name = $name; color = [string]$color; lastUsed = $lu; userName = [string]$p['user_name']; gaiaName = [string]$gaia })
      }
    }
    $entries = $list.ToArray()
    $script:Cache['ls'][$path] = [ordered]@{ m = $m; e = $entries }
    $script:CacheDirty = $true
  }
  $dirs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($e in $entries) { [void]$dirs.Add([string]$e['dir']) }
  $mem = @{ M = $m; Entries = $entries; Dirs = $dirs; UserData = [string]$b.UserData }
  $script:LsMem[$path] = $mem
  return $mem
}

# คืน JSON array ของ profile ทั้งหมด (Chrome + Edge)
# อีเมลจาก Preferences: หา "account_info":[ → ตัดถึง ] ที่ปิดคู่ (regex balancing group) → regex "email" · ห้าม parse ทั้งก้อน
# ลายเซ็น (stamp ของทุกไฟล์) ไม่เปลี่ยน → คืน JSON เดิมทันที
function Get-ProfilesJson {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  Initialize-Cache
  $pf = $script:Cache['pf']
  $sig = [System.Text.StringBuilder]::new()
  $work = [System.Collections.Generic.List[object]]::new()
  foreach ($bn in @('chrome', 'edge')) {
    $ls = $null
    try { $ls = Get-LocalState $bn } catch { Write-HubLog ("local state $bn failed: " + $_.Exception.Message) }
    if ($null -eq $ls) { continue }
    [void]$sig.Append($bn).Append('=').Append($ls.M).Append(';')
    foreach ($e in $ls.Entries) {
      $pp = [IO.Path]::Combine($ls.UserData, [string]$e['dir'], 'Preferences')
      $fi = [System.IO.FileInfo]::new($pp)
      $pm = ''
      if ($fi.Exists) { $pm = [string]$fi.LastWriteTimeUtc.Ticks + ':' + $fi.Length }
      [void]$sig.Append($pm).Append(';')
      $work.Add(@($bn, $e, $pp, $pm))
    }
  }
  $sigs = $sig.ToString()
  if ($script:ProfMemo.Sig -eq $sigs) { $script:LastScanMs = $sw.ElapsedMilliseconds; $script:LastScanHit = $true; return $script:ProfMemo.Json }

  $out = [System.Collections.Generic.List[object]]::new()
  $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($w in $work) {
    $bn = $w[0]; $e = $w[1]; $pp = $w[2]; $pm = $w[3]
    $dir = [string]$e['dir']
    [void]$seen.Add($pp)
    $prefEmails = $null
    if ($pm) {
      $c = $pf[$pp]
      if ($c -is [Collections.IDictionary] -and [string]$c['m'] -eq $pm -and $c['e'] -is [Collections.IList]) { $prefEmails = $c['e'] }
      else {
        $found = [System.Collections.Generic.List[string]]::new()
        try {
          $text = Read-SharedText $pp
          $ma = $script:RxAcct.Match($text)
          if ($ma.Success) {
            $sl = $script:RxBalanced.Match($text, $ma.Index + $ma.Length - 1)
            if ($sl.Success) { foreach ($em in $script:RxEmail.Matches($sl.Value)) { $found.Add($em.Groups[1].Value) } }
          }
        } catch { Write-HubLog ('pref read failed: ' + $pp + ' ' + $_.Exception.Message) }
        $prefEmails = $found.ToArray()
        $pf[$pp] = [ordered]@{ m = $pm; e = $prefEmails }
        $script:CacheDirty = $true
      }
    }
    $emails = [System.Collections.Generic.List[string]]::new()
    $un = [string]$e['userName']
    if ($un) { $emails.Add($un) }
    if ($null -ne $prefEmails) {
      foreach ($x in $prefEmails) {
        $xs = [string]$x
        if (-not $xs) { continue }
        $dupe = $false
        foreach ($y in $emails) { if ([string]::Equals($y, $xs, [StringComparison]::OrdinalIgnoreCase)) { $dupe = $true; break } }
        if (-not $dupe) { $emails.Add($xs) }
      }
    }
    $out.Add([ordered]@{
        key = "$bn|$dir"; browser = [string]$bn; dir = $dir; name = [string]$e['name']; color = [string]$e['color']
        lastUsed = [long]$e['lastUsed']; autoEmails = $emails.ToArray(); gaiaName = [string]$e['gaiaName']
      })
  }
  # ล้างแคช Preferences ของโปรไฟล์ที่หายไปแล้ว
  foreach ($k in @($pf.Keys)) { if (-not $seen.Contains($k)) { [void]$pf.Remove($k); $script:CacheDirty = $true } }
  Save-Cache
  Initialize-Json
  $json = $script:Js.Serialize($out)
  $script:ProfMemo = @{ Sig = $sigs; Json = $json }
  $script:LastScanMs = $sw.ElapsedMilliseconds; $script:LastScanHit = $false
  return $json
}

# =====================================================================
#  themes / apps / data / settings
# =====================================================================
$script:DefaultData = '{"version":2,"profiles":{},"tags":{},"groups":[]}'
$script:DefaultSettings = '{"theme":"light","sort":"last","sortDir":-1,"starsFirst":true,"browser":"all","view":"list"}'

function Get-JsonFiles([string]$dir) {
  if (-not [IO.Directory]::Exists($dir)) { return , ([string[]]@()) }
  return , ([IO.Directory]::GetFiles($dir, '*.json'))
}
function Test-BuiltinTheme([string]$id) { return [IO.File]::Exists(([IO.Path]::Combine($AppRoot, "themes\$id.json"))) }

function Get-ThemeList {
  Initialize-Json
  $list = [System.Collections.Generic.List[object]]::new()
  $ids = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($pair in @(@(([IO.Path]::Combine($AppRoot, 'themes')), $true), @(([IO.Path]::Combine($DataRoot, 'themes')), $false))) {
    foreach ($f in (Get-JsonFiles $pair[0])) {
      $id = [IO.Path]::GetFileNameWithoutExtension($f)
      if (-not (Test-Id $id) -or $ids.Contains($id)) { continue }
      try {
        $o = $script:Js.DeserializeObject((Read-SharedText $f))
        if (-not ($o -is [Collections.IDictionary])) { continue }
        $o['id'] = $id; $o['builtin'] = $pair[1]
        $list.Add($o); [void]$ids.Add($id)
      } catch { Write-HubLog "bad theme: $f" }
    }
  }
  return , $list
}

function Get-AppList {
  Initialize-Json
  $list = [System.Collections.Generic.List[object]]::new()
  $ids = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($pair in @(@(([IO.Path]::Combine($AppRoot, 'apps')), $true), @(([IO.Path]::Combine($DataRoot, 'apps')), $false))) {
    if (-not [IO.Directory]::Exists($pair[0])) { continue }
    foreach ($d in [IO.Directory]::GetDirectories($pair[0])) {
      $id = [IO.Path]::GetFileName($d)
      if (-not (Test-Id $id) -or $ids.Contains($id)) { continue }
      $f = [IO.Path]::Combine($d, 'app.json')
      if (-not [IO.File]::Exists($f)) { continue }
      try {
        $o = $script:Js.DeserializeObject((Read-SharedText $f))
        if (-not ($o -is [Collections.IDictionary])) { continue }
        $ord = 1000.0
        if ($null -ne $o['order']) { try { $ord = [double]$o['order'] } catch { } }
        $nm = [string]$o['name']; if (-not $nm) { $nm = [string]$id }
        $list.Add([ordered]@{ id = [string]$id; name = $nm; icon = [string]$o['icon']; order = [double]$ord; builtin = [bool]$pair[1] })
        [void]$ids.Add($id)
      } catch { Write-HubLog "bad app: $f" }
    }
  }
  $list.Sort([Comparison[object]] { param($x, $y) ([double]$x['order']).CompareTo([double]$y['order']) })
  return , $list
}

function Get-DataText {
  $p = [IO.Path]::Combine($DataRoot, 'profiles.json')
  $t = Read-JsonText $p $true
  if ($null -eq $t) { $t = Read-JsonText ($p + '.bak') $true; if ($null -ne $t) { Write-HubLog 'profiles.json broken → using .bak' } }
  if ($null -eq $t) { $t = $script:DefaultData }
  return $t
}
function Get-SettingsText {
  $t = Read-JsonText ([IO.Path]::Combine($DataRoot, 'settings.json')) $true
  if ($null -eq $t) { $t = $script:DefaultSettings }
  return $t
}

function Get-BootJson {
  $bsw = [Diagnostics.Stopwatch]::StartNew()
  Initialize-Json
  $prof = Get-ProfilesJson
  $pms = $bsw.ElapsedMilliseconds
  # browser ใช้ได้ = มี exe และมี Local State
  $br = [ordered]@{}
  foreach ($bn in @('chrome', 'edge')) { $br[$bn] = ($null -ne (Find-BrowserExe $bn)) -and [IO.File]::Exists([IO.Path]::Combine($script:Browsers[$bn].UserData, 'Local State')) }
  $sb = [System.Text.StringBuilder]::new()
  [void]$sb.Append('{"version":').Append($script:Js.Serialize($script:Version))
  [void]$sb.Append(',"dryRun":').Append($script:Js.Serialize([bool]$DryRun))
  [void]$sb.Append(',"browsers":').Append($script:Js.Serialize($br))
  [void]$sb.Append(',"profiles":').Append($prof)
  [void]$sb.Append(',"data":').Append((Get-DataText))
  [void]$sb.Append(',"settings":').Append((Get-SettingsText))
  [void]$sb.Append(',"themes":').Append($script:Js.Serialize((Get-ThemeList)))
  [void]$sb.Append(',"apps":').Append($script:Js.Serialize((Get-AppList)))
  [void]$sb.Append('}')
  Write-HubLog ("boot built $($bsw.ElapsedMilliseconds)ms (profiles ${pms}ms, memo=$($script:LastScanHit))")
  return $sb.ToString()
}

# =====================================================================
#  launching browsers (/api/open · /api/new-profile)
# =====================================================================
function Invoke-Launch([string]$exe, [string[]]$argList, [string]$what) {
  if ($DryRun) {
    Write-HubLog ("DRYRUN $what : $exe " + ($argList -join ' '))
    return @{ dry = $true }
  }
  # = Start-Process -FilePath $exe -ArgumentList $argList (ShellExecute · arg เป็น array ต่อด้วยช่องว่าง) แต่ไม่ต้องโหลดโมดูล cmdlet
  $psi = [System.Diagnostics.ProcessStartInfo]::new($exe, [string]::Join(' ', $argList))
  $psi.UseShellExecute = $true
  $pr = [System.Diagnostics.Process]::Start($psi)
  if ($null -ne $pr) { $pr.Dispose() }
  Write-HubLog ("launch $what : " + ($argList -join ' '))
  return @{ dry = $false }
}
function New-LaunchResp([string]$exe, [string[]]$argList, $extra) {
  $o = [ordered]@{ ok = $true }
  if ($DryRun) { $o.dryRun = $true; $o.exe = $exe; $o.args = $argList }
  if ($null -ne $extra) { foreach ($k in $extra.Keys) { $o[$k] = $extra[$k] } }
  return (New-JsonResp 200 (ConvertTo-HubJson $o))
}

# ตรวจ { browser, dir } (DESIGN §4) → @{ Obj; Bn; Dir } หรือ @{ Resp = <400> }
function Read-ProfileTarget($req) {
  $j = Read-BodyJson $req
  if (-not $j.Ok) { return @{ Resp = (New-ErrResp 400 $j.Err) } }
  $o = $j.Obj
  if (-not ($o -is [Collections.IDictionary])) { return @{ Resp = (New-ErrResp 400 'ต้องเป็น object') } }
  $bn = $o['browser']; $dir = $o['dir']
  if (-not ($bn -is [string]) -or ($bn -cne 'chrome' -and $bn -cne 'edge')) { return @{ Resp = (New-ErrResp 400 'browser ต้องเป็น chrome หรือ edge') } }
  if (-not ($dir -is [string]) -or $dir.Length -eq 0 -or $dir.Length -gt 100 -or $dir.Contains('"') -or $dir.StartsWith('-')) { return @{ Resp = (New-ErrResp 400 'dir ไม่ถูกต้อง') } }
  $ls = Get-LocalState $bn
  if ($null -eq $ls -or -not $ls.Dirs.Contains($dir)) { return @{ Resp = (New-ErrResp 400 'ไม่พบโปรไฟล์นี้') } }
  return @{ Obj = $o; Bn = [string]$bn; Dir = [string]$dir }
}

function Invoke-Open($req) {
  $t = Read-ProfileTarget $req
  if ($t.Resp) { return $t.Resp }
  $bn = $t.Bn; $dir = $t.Dir; $urls = $t.Obj['urls']
  $ul = [System.Collections.Generic.List[string]]::new()
  if ($null -ne $urls) {
    if ($urls -is [string] -or -not ($urls -is [Collections.IList])) { return (New-ErrResp 400 'urls ต้องเป็น array') }
    if ($urls.Count -gt 10) { return (New-ErrResp 400 'ลิงก์ได้สูงสุด 10 อัน') }
    foreach ($u in $urls) {
      if (-not ($u -is [string]) -or $u.Length -gt 2048 -or -not [regex]::IsMatch($u, $script:UrlRx)) { return (New-ErrResp 400 'ลิงก์ไม่ถูกต้อง (ต้องขึ้นต้น http:// หรือ https://)') }
      $ul.Add($u)
    }
  }
  $exe = Find-BrowserExe $bn
  if (-not $exe) { return (New-ErrResp 400 'ไม่ได้ติดตั้ง browser นี้') }
  $argList = [System.Collections.Generic.List[string]]::new()
  $argList.Add('--profile-directory="' + $dir + '"')
  foreach ($u in $ul) { $argList.Add('"' + $u + '"') }
  $arr = $argList.ToArray()
  [void](Invoke-Launch $exe $arr "open $bn|$dir")
  return (New-LaunchResp $exe $arr $null)
}

# หน้าเปลี่ยนชื่อโปรไฟล์ของ browser (DESIGN §17) — สตริงตายตัวฝั่ง server · ไม่รับ URL จาก client
# ทดลองจริง 2026-12-16 (Chrome 158 / Edge 159, user-data-dir ชั่วคราว): ส่ง chrome:// / edge:// ทาง command line
# ทั้งตอนเปิดใหม่และตอน browser รันอยู่ → browser ทิ้ง URL เปิดแค่แท็บใหม่ → เปิดเฉพาะโปรไฟล์ แล้วหน้าเว็บบอกทางไปเอง
$script:SettingsPage = @{ chrome = 'chrome://settings/manageProfile'; edge = 'edge://settings/profiles' }
$script:SettingsOnCmdLine = $false   # วันไหน browser ยอมรับแล้วค่อยเปลี่ยนเป็น $true
function Invoke-OpenSettings($req) {
  $t = Read-ProfileTarget $req
  if ($t.Resp) { return $t.Resp }
  $bn = $t.Bn; $dir = $t.Dir
  $exe = Find-BrowserExe $bn
  if (-not $exe) { return (New-ErrResp 400 'ไม่ได้ติดตั้ง browser นี้') }
  $page = [string]$script:SettingsPage[$bn]
  $argList = [System.Collections.Generic.List[string]]::new()
  $argList.Add('--profile-directory="' + $dir + '"')
  if ($script:SettingsOnCmdLine) { $argList.Add('"' + $page + '"') }
  $arr = $argList.ToArray()
  [void](Invoke-Launch $exe $arr "open-settings $bn|$dir")
  return (New-LaunchResp $exe $arr ([ordered]@{ page = $page; direct = [bool]$script:SettingsOnCmdLine }))
}

function Invoke-NewProfile($req) {
  $j = Read-BodyJson $req
  if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
  $o = $j.Obj
  if (-not ($o -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
  $bn = $o['browser']
  if (-not ($bn -is [string]) -or ($bn -cne 'chrome' -and $bn -cne 'edge')) { return (New-ErrResp 400 'browser ต้องเป็น chrome หรือ edge') }
  $exe = Find-BrowserExe $bn
  if (-not $exe) { return (New-ErrResp 400 'ไม่ได้ติดตั้ง browser นี้') }
  $ud = $script:Browsers[$bn].UserData
  $max = 0
  $ls = Get-LocalState $bn
  if ($null -ne $ls) {
    foreach ($d in $ls.Dirs) { $mm = [regex]::Match($d, '^Profile (\d{1,6})\z'); if ($mm.Success) { $n = [int]$mm.Groups[1].Value; if ($n -gt $max) { $max = $n } } }
  }
  if ([IO.Directory]::Exists($ud)) {
    foreach ($d in [IO.Directory]::GetDirectories($ud, 'Profile *')) {
      $mm = [regex]::Match([IO.Path]::GetFileName($d), '^Profile (\d{1,6})\z')
      if ($mm.Success) { $n = [int]$mm.Groups[1].Value; if ($n -gt $max) { $max = $n } }
    }
  }
  $dir = 'Profile ' + ($max + 1)
  $arr = [string[]]@('--profile-directory="' + $dir + '"')
  [void](Invoke-Launch $exe $arr "new-profile $bn|$dir")
  return (New-LaunchResp $exe $arr ([ordered]@{ key = "$bn|$dir"; dir = $dir }))
}

# =====================================================================
#  API router
# =====================================================================
$script:LastActivity = [Diagnostics.Stopwatch]::StartNew()
$script:ByeSw = $null; $script:ByeGraceMs = 1500
$script:Quit = $false; $script:QuitReason = ''
$script:HostCheckSw = [Diagnostics.Stopwatch]::StartNew()
$script:LastReqSw = [Diagnostics.Stopwatch]::StartNew(); $script:GcPending = $true

function Invoke-Api($req, [string]$path) {
  $m = $req.Method
  if ($path -ceq '/api/bye') {
    if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
    $ok = Test-Token $req.Token
    if ($ok -and $script:HostMode) {
      # host สั่งออก → ปิดทันที (ไม่มีช่วงผ่อนผัน)
      $script:ByeSw = [Diagnostics.Stopwatch]::StartNew(); $script:ByeGraceMs = 0; Write-HubLog 'bye (header token, host mode)'
      return (New-JsonResp 200 $script:OkJson)
    }
    if (-not $ok -and -not $script:HostMode) {
      # sendBeacon ใส่ header ไม่ได้ → รับ token จาก body "t=<token>" (เฉพาะ path นี้)
      $t = Get-BodyText $req
      if ($null -ne $t) { $t = $t.Trim(); if ($t.StartsWith('t=')) { $ok = Test-Token $t.Substring(2) } }
    }
    if (-not $ok) { return (New-ErrResp 403 'token ไม่ถูกต้อง') }
    if ($null -eq $script:ByeSw) { $script:ByeSw = [Diagnostics.Stopwatch]::StartNew(); Write-HubLog 'bye received' }
    return (New-JsonResp 200 $script:OkJson)
  }
  if (-not (Test-Token $req.Token)) { return (New-ErrResp 403 'token ไม่ถูกต้อง') }
  $script:LastActivity.Restart()
  # bye จาก sendBeacon ตอนรีโหลดหน้า: ถ้าหน้ากลับมาเรียก API ภายใน 1.5 วิ → ยกเลิกการปิด
  # นับเฉพาะ GET (หน้าที่รีโหลดจะเรียก /api/boot) · PUT/POST ไม่นับ เพราะ keepalive PUT /api/data มักส่งมาพร้อม bye ตอนปิดหน้าต่าง
  if ($null -ne $script:ByeSw -and $script:ByeGraceMs -gt 0 -and $m -eq 'GET') { $script:ByeSw = $null; Write-HubLog 'bye cancelled (page came back)' }

  switch -CaseSensitive ($path) {
    '/api/boot' {
      if ($m -ne 'GET') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (New-JsonResp 200 (Get-BootJson))
    }
    '/api/profiles' {
      if ($m -ne 'GET') { return (New-ErrResp 405 'method ไม่รองรับ') }
      Initialize-Json
      return (New-JsonResp 200 ('{"profiles":' + (Get-ProfilesJson) + '}'))
    }
    '/api/ping' {
      if ($m -ne 'GET') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (New-JsonResp 200 $script:OkJson)
    }
    '/api/open' {
      if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Invoke-Open $req)
    }
    '/api/new-profile' {
      if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Invoke-NewProfile $req)
    }
    '/api/open-settings' {
      if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Invoke-OpenSettings $req)
    }
    '/api/data' {
      if ($m -ne 'PUT') { return (New-ErrResp 405 'method ไม่รองรับ') }
      $j = Read-BodyJson $req
      if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
      $o = $j.Obj
      if (-not ($o -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
      if ($o.ContainsKey('profiles') -and -not ($o['profiles'] -is [Collections.IDictionary])) { return (New-ErrResp 400 'profiles ต้องเป็น object') }
      if ($o.ContainsKey('tags') -and -not ($o['tags'] -is [Collections.IDictionary])) { return (New-ErrResp 400 'tags ต้องเป็น object') }
      if ($o.ContainsKey('groups') -and ($o['groups'] -is [string] -or -not ($o['groups'] -is [Collections.IList]))) { return (New-ErrResp 400 'groups ต้องเป็น array') }
      # alias (ชื่อที่แสดงใน WCR Hub · DESIGN §17) = null หรือข้อความ ≤ 80 ตัว
      if ($o['profiles'] -is [Collections.IDictionary]) {
        foreach ($pv in $o['profiles'].Values) {
          if (-not ($pv -is [Collections.IDictionary]) -or -not $pv.ContainsKey('alias')) { continue }
          $al = $pv['alias']
          if ($null -ne $al -and (-not ($al -is [string]) -or $al.Length -gt 80)) { return (New-ErrResp 400 'ชื่อที่แสดง (alias) ต้องเป็นข้อความไม่เกิน 80 ตัว หรือ null') }
        }
      }
      Write-AtomicText ([IO.Path]::Combine($DataRoot, 'profiles.json')) $j.Text $true
      return (New-JsonResp 200 $script:OkJson)
    }
    '/api/settings' {
      if ($m -ne 'PUT') { return (New-ErrResp 405 'method ไม่รองรับ') }
      $j = Read-BodyJson $req
      if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
      if (-not ($j.Obj -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
      Write-AtomicText ([IO.Path]::Combine($DataRoot, 'settings.json')) $j.Text $false
      return (New-JsonResp 200 $script:OkJson)
    }
  }

  $mt = [regex]::Match($path, '^/api/(themes|store)/([^/]*)\z')
  if ($mt.Success) {
    $kind = $mt.Groups[1].Value
    $id = $mt.Groups[2].Value
    if (-not (Test-Id $id)) { return (New-ErrResp 400 'id ต้องเป็น a-z 0-9 - (1–40 ตัว)') }
    if ($kind -eq 'themes') {
      $f = [IO.Path]::Combine($DataRoot, "themes\$id.json")
      if ($m -eq 'PUT') {
        if (Test-BuiltinTheme $id) { return (New-ErrResp 400 'ชื่อซ้ำกับธีมติดเครื่อง') }
        $j = Read-BodyJson $req
        if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
        $o = $j.Obj
        if (-not ($o -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
        # body ปกติ = { id, name, radius, tagStrength, decoration, colors } · id ตรงกับ path → เก็บตามที่ส่งมา
        if ([string]$o['id'] -ceq $id -and -not $o.ContainsKey('builtin')) { Write-AtomicText $f $j.Text $false }
        else {
          $o['id'] = $id
          if ($o.ContainsKey('builtin')) { [void]$o.Remove('builtin') }
          Write-AtomicText $f (ConvertTo-HubJson $o) $false
        }
        return (New-JsonResp 200 $script:OkJson)
      }
      if ($m -eq 'DELETE') {
        if (Test-BuiltinTheme $id) { return (New-ErrResp 400 'ธีมติดเครื่องลบไม่ได้') }
        if (-not [IO.File]::Exists($f)) { return (New-ErrResp 404 'ไม่พบธีมนี้') }
        [IO.File]::Delete($f)
        return (New-JsonResp 200 $script:OkJson)
      }
      return (New-ErrResp 405 'method ไม่รองรับ')
    }
    # store
    $f = [IO.Path]::Combine($DataRoot, "store\$id.json")
    if ($m -eq 'GET') {
      $t = Read-JsonText $f $false
      if ($null -eq $t) { $t = 'null' }
      return (New-JsonResp 200 $t)
    }
    if ($m -eq 'PUT') {
      $j = Read-BodyJson $req
      if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
      Write-AtomicText $f $j.Text $false
      return (New-JsonResp 200 $script:OkJson)
    }
    return (New-ErrResp 405 'method ไม่รองรับ')
  }
  return (New-ErrResp 404 'ไม่พบ API นี้')
}

# =====================================================================
#  static files
# =====================================================================
$script:Mime = @{
  '.html' = 'text/html; charset=utf-8'; '.htm' = 'text/html; charset=utf-8'; '.css' = 'text/css; charset=utf-8'
  '.js' = 'text/javascript; charset=utf-8'; '.mjs' = 'text/javascript; charset=utf-8'; '.json' = 'application/json; charset=utf-8'
  '.svg' = 'image/svg+xml'; '.png' = 'image/png'; '.ico' = 'image/x-icon'; '.woff2' = 'font/woff2'; '.woff' = 'font/woff'
  '.jpg' = 'image/jpeg'; '.jpeg' = 'image/jpeg'; '.gif' = 'image/gif'; '.webp' = 'image/webp'; '.txt' = 'text/plain; charset=utf-8'
}

# คืน full path ถ้าอยู่ใต้ root และมีไฟล์ · '' = ไม่มี · '!' = ผิดกติกา (หลุด root)
function Resolve-UnderRoot([string]$root, [string]$rel) {
  if ($rel.IndexOf([char]0) -ge 0 -or $rel.Contains(':')) { return '!' }
  $rootFull = [IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
  try { $full = [IO.Path]::GetFullPath([IO.Path]::Combine($rootFull, $rel.Replace('/', '\').TrimStart('\'))) } catch { return '!' }
  if (-not $full.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) { return '!' }
  if ([IO.File]::Exists($full)) { return $full }
  return ''
}

function Invoke-Static($req, [string]$path) {
  if ($req.Method -ne 'GET' -and $req.Method -ne 'HEAD') { return (New-ErrResp 405 'method ไม่รองรับ') }
  $cands = [System.Collections.Generic.List[object]]::new()
  if ($path -eq '/') { $cands.Add(@(([IO.Path]::Combine($AppRoot, 'web')), 'index.html')) }
  elseif ($path -eq '/favicon.ico') { $cands.Add(@(([IO.Path]::Combine($AppRoot, 'brand')), 'wcr-hub.ico')) }
  elseif ($path.StartsWith('/web/')) { $cands.Add(@(([IO.Path]::Combine($AppRoot, 'web')), $path.Substring(5))) }
  elseif ($path.StartsWith('/brand/')) { $cands.Add(@(([IO.Path]::Combine($AppRoot, 'brand')), $path.Substring(7))) }
  elseif ($path.StartsWith('/themes/deco/')) {
    $n = $path.Substring(13)
    if (-not [regex]::IsMatch($n, '^[A-Za-z0-9_-]{1,60}\.svg\z')) { return (New-ErrResp 404 'ไม่พบไฟล์') }
    $cands.Add(@(([IO.Path]::Combine($DataRoot, 'themes\deco')), $n))
    $cands.Add(@(([IO.Path]::Combine($AppRoot, 'themes\deco')), $n))
  }
  elseif ($path.StartsWith('/apps/')) {
    $mm = [regex]::Match($path, '^/apps/([^/]+)/(.*)\z')
    if (-not $mm.Success -or -not (Test-Id $mm.Groups[1].Value)) { return (New-ErrResp 404 'ไม่พบไฟล์') }
    $id = $mm.Groups[1].Value; $rest = $mm.Groups[2].Value
    if ($rest -eq '') { $rest = 'index.html' }
    $cands.Add(@(([IO.Path]::Combine($AppRoot, "apps\$id")), $rest))
    $cands.Add(@(([IO.Path]::Combine($DataRoot, "apps\$id")), $rest))
  }
  else { return (New-ErrResp 404 'ไม่พบไฟล์') }

  foreach ($c in $cands) {
    $full = Resolve-UnderRoot $c[0] $c[1]
    if ($full -eq '!') { Write-HubLog ('blocked path: ' + $path); return (New-ErrResp 403 'ไม่อนุญาต') }
    if ($full) {
      $ext = [IO.Path]::GetExtension($full).ToLowerInvariant()
      $type = $script:Mime[$ext]; if (-not $type) { $type = 'application/octet-stream' }
      return (New-Resp 200 $type ([IO.File]::ReadAllBytes($full)))
    }
  }
  return (New-ErrResp 404 'ไม่พบไฟล์')
}

# =====================================================================
#  request pipeline (ใช้ร่วมกันทั้ง HttpListener และ TcpListener)
#  $req = @{ Method; Raw; Host; Origin; Token; Loopback; Body; TooBig }
# =====================================================================
function Invoke-Request($req) {
  if (-not $req.Loopback) { return (New-ErrResp 403 'ไม่อนุญาต') }
  $hh = $req.Host
  if ($null -eq $hh -or -not ($script:AllowedHosts -contains $hh)) { return (New-ErrResp 403 'Host ไม่ถูกต้อง') }
  if ($null -ne $req.Origin -and -not ($script:AllowedOrigins -contains $req.Origin)) { return (New-ErrResp 403 'Origin ไม่ถูกต้อง') }
  if ($req.Method -eq 'OPTIONS') { return (New-ErrResp 405 'method ไม่รองรับ') }
  if ($req.TooBig) { return (New-ErrResp 413 'ข้อมูลใหญ่เกิน 2 MB') }
  $raw = $req.Raw
  if (-not $raw -or -not $raw.StartsWith('/')) { return (New-ErrResp 400 'URL ไม่ถูกต้อง') }
  $q = $raw.IndexOf('?'); if ($q -ge 0) { $raw = $raw.Substring(0, $q) }
  $h = $raw.IndexOf('#'); if ($h -ge 0) { $raw = $raw.Substring(0, $h) }
  try { $path = [Uri]::UnescapeDataString($raw) } catch { return (New-ErrResp 400 'URL ไม่ถูกต้อง') }
  if ($path.StartsWith('/api/')) { return (Invoke-Api $req $path) }
  return (Invoke-Static $req $path)
}

function Invoke-Safe($req) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $script:LastReqSw.Restart(); $script:GcPending = $true
  try { $resp = Invoke-Request $req }
  catch {
    Write-HubLog ('ERROR ' + $req.Method + ' ' + $_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
    $resp = New-ErrResp 500 'เกิดข้อผิดพลาดใน server'
  }
  $p = $req.Raw; if ($p) { $qi = $p.IndexOf('?'); if ($qi -ge 0) { $p = $p.Substring(0, $qi) + '?…' } }
  Write-HubLog ('{0} {1} → {2} ({3}ms)' -f $req.Method, $p, $resp.S, $sw.ElapsedMilliseconds)
  return $resp
}

$script:ExtraHeaders = @(
  @('Cache-Control', 'no-cache'), @('X-Content-Type-Options', 'nosniff'),
  @('Referrer-Policy', 'no-referrer'), @('X-Frame-Options', 'SAMEORIGIN')
)

# ---------- HttpListener ----------
function Invoke-HlContext($ctx) {
  $r = $ctx.Request
  $req = @{
    Method = $r.HttpMethod; Raw = $r.RawUrl
    Host = $r.Headers['Host']; Origin = $r.Headers['Origin']; Token = $r.Headers['X-Hub-Token']
    Loopback = ($null -ne $r.RemoteEndPoint -and [System.Net.IPAddress]::IsLoopback($r.RemoteEndPoint.Address))
    Body = $null; TooBig = $false
  }
  if ($r.HasEntityBody) {
    if ($r.ContentLength64 -gt $script:MaxBody) { $req.TooBig = $true }
    else {
      $ms = [System.IO.MemoryStream]::new()
      $buf = [byte[]]::new(65536)
      $st = $r.InputStream
      while ($true) {
        $n = $st.Read($buf, 0, $buf.Length)
        if ($n -le 0) { break }
        $ms.Write($buf, 0, $n)
        if ($ms.Length -gt $script:MaxBody) { $req.TooBig = $true; break }
      }
      $req.Body = $ms.ToArray()
    }
  }
  $resp = Invoke-Safe $req
  $o = $ctx.Response
  try {
    $o.StatusCode = $resp.S
    if ($resp.T) { $o.ContentType = $resp.T }
    foreach ($eh in $script:ExtraHeaders) { $o.AddHeader($eh[0], $eh[1]) }
    if ($resp.A) { $o.AddHeader('Allow', $resp.A) }
    $b = $resp.B; if ($null -eq $b) { $b = [byte[]]::new(0) }
    $o.ContentLength64 = $b.Length
    if ($req.Method -ne 'HEAD' -and $b.Length -gt 0) { $o.OutputStream.Write($b, 0, $b.Length) }
  } catch { } finally { try { $o.Close() } catch { } }
}

# ---------- TcpListener fallback (HTTP/1.1 ขั้นต่ำ · Connection: close · Socket.Select ไม่กิน CPU) ----------
$script:Reason = @{ 200 = 'OK'; 204 = 'No Content'; 400 = 'Bad Request'; 403 = 'Forbidden'; 404 = 'Not Found'; 405 = 'Method Not Allowed'; 413 = 'Payload Too Large'; 500 = 'Internal Server Error' }
$script:Latin1 = [Text.Encoding]::GetEncoding(28591)

function Send-TcpResp($sock, $resp, [bool]$head) {
  try {
    $b = $resp.B; if ($null -eq $b) { $b = [byte[]]::new(0) }
    $sb = [System.Text.StringBuilder]::new()
    $rs = $script:Reason[[int]$resp.S]; if (-not $rs) { $rs = 'Status' }
    [void]$sb.Append("HTTP/1.1 $($resp.S) $rs`r`n")
    if ($resp.T) { [void]$sb.Append("Content-Type: $($resp.T)`r`n") }
    [void]$sb.Append("Content-Length: $($b.Length)`r`nConnection: close`r`n")
    foreach ($eh in $script:ExtraHeaders) { [void]$sb.Append($eh[0] + ': ' + $eh[1] + "`r`n") }
    if ($resp.A) { [void]$sb.Append('Allow: ' + $resp.A + "`r`n") }
    [void]$sb.Append("`r`n")
    $hb = $script:Latin1.GetBytes($sb.ToString())
    [void]$sock.Send($hb)
    if (-not $head -and $b.Length -gt 0) { [void]$sock.Send($b) }
  } catch { }
}
function Close-TcpClient($clients, $c) {
  try { $c.S.Shutdown([System.Net.Sockets.SocketShutdown]::Both) } catch { }
  try { $c.S.Close() } catch { }
  $clients.Remove($c)
}
# คืน $true ถ้าจบ request แล้ว (ตอบแล้ว ปิดได้)
function Test-TcpRequest($c) {
  $data = $c.M.ToArray()
  $headLen = [Math]::Min($data.Length, 16384)
  $headStr = $script:Latin1.GetString($data, 0, $headLen)
  $he = $headStr.IndexOf("`r`n`r`n")
  if ($he -lt 0) {
    if ($data.Length -ge 16384) { Send-TcpResp $c.S (New-ErrResp 400 'header ใหญ่เกิน') $false; return $true }
    return $false
  }
  $lines = $headStr.Substring(0, $he).Split([string[]]@("`r`n"), [StringSplitOptions]::None)
  $rl = $lines[0].Split(' ')
  if ($rl.Count -ne 3 -or -not $rl[2].StartsWith('HTTP/1.')) { Send-TcpResp $c.S (New-ErrResp 400 'request ไม่ถูกต้อง') $false; return $true }
  $hd = @{}; $dup = $false
  for ($i = 1; $i -lt $lines.Count; $i++) {
    $ci = $lines[$i].IndexOf(':')
    if ($ci -le 0) { continue }
    $k = $lines[$i].Substring(0, $ci).Trim(); $v = $lines[$i].Substring($ci + 1).Trim()
    if ($hd.ContainsKey($k)) { if ($k -eq 'Host') { $dup = $true } } else { $hd[$k] = $v }
  }
  if ($dup -or $hd.ContainsKey('Transfer-Encoding')) { Send-TcpResp $c.S (New-ErrResp 400 'request ไม่ถูกต้อง') $false; return $true }
  $cl = 0
  if ($hd.ContainsKey('Content-Length')) { if (-not [long]::TryParse($hd['Content-Length'], [ref]$cl) -or $cl -lt 0) { Send-TcpResp $c.S (New-ErrResp 400 'Content-Length ไม่ถูกต้อง') $false; return $true } }
  $req = @{ Method = $rl[0]; Raw = $rl[1]; Host = $hd['Host']; Origin = $hd['Origin']; Token = $hd['X-Hub-Token']; Loopback = $true; Body = $null; TooBig = $false }
  if ($cl -gt $script:MaxBody) { $req.TooBig = $true }
  else {
    $bodyStart = $he + 4
    if ($data.Length -lt $bodyStart + $cl) { return $false }
    if ($cl -gt 0) { $req.Body = [byte[]]::new($cl); [Array]::Copy($data, $bodyStart, $req.Body, 0, $cl) }
  }
  $resp = Invoke-Safe $req
  Send-TcpResp $c.S $resp ($req.Method -eq 'HEAD')
  return $true
}

# =====================================================================
#  shutdown conditions
# =====================================================================
function Test-ShouldQuit {
  # ว่างเกิน 3 วิหลัง request ล่าสุด → เก็บขยะครั้งเดียว (คืน RAM จากการ parse JSON) · ไม่ทำซ้ำจนกว่าจะมี request ใหม่
  if ($script:GcPending -and $script:LastReqSw.ElapsedMilliseconds -ge 3000) { $script:GcPending = $false; [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect() }
  if ($null -ne $script:ByeSw -and $script:ByeSw.ElapsedMilliseconds -ge $script:ByeGraceMs) { $script:Quit = $true; $script:QuitReason = 'bye'; return }
  if ($script:HostMode) {
    # host mode: ดูแค่ host pid (ทุก ~2 วิ) · ไม่ดู ping
    if ($script:HostCheckSw.ElapsedMilliseconds -ge 2000) {
      $script:HostCheckSw.Restart()
      $gone = $true
      try { $gone = $script:HostProc.HasExited } catch { $gone = $true }
      if ($gone) { $script:Quit = $true; $script:QuitReason = 'host-exit' }
    }
    return
  }
  if (-not $script:BrowserResolved -and $null -ne $script:LaunchSw -and $script:LaunchSw.ElapsedMilliseconds -ge 2000) {
    $script:BrowserResolved = $true
    try {
      if ($null -ne $script:EdgeProc -and -not $script:EdgeProc.HasExited) {
        $script:BrowserProc = $script:EdgeProc
        Write-HubLog ('watching edge pid=' + $script:BrowserProc.Id + ' (launched process)')
      } else {
        # Edge ส่งต่อให้ process เดิมของ user-data-dir นี้ → หาด้วย CIM
        $needle = '--user-data-dir="' + $script:EdgeDir + '"'
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" -ErrorAction SilentlyContinue)) {
          $cmd = [string]$p.CommandLine
          if ($cmd.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 -and $cmd.IndexOf('--type=') -lt 0) {
            $script:BrowserProc = [System.Diagnostics.Process]::GetProcessById([int]$p.ProcessId)
            Write-HubLog ('watching edge pid=' + $p.ProcessId + ' (found via CIM)')
            break
          }
        }
        if ($null -eq $script:BrowserProc) { Write-HubLog 'edge browser process not found — rely on bye/ping' }
      }
    } catch { Write-HubLog ('edge watch failed: ' + $_.Exception.Message) }
  }
  if ($null -ne $script:BrowserProc) {
    $gone = $true
    try { $gone = $script:BrowserProc.HasExited } catch { $gone = $true }
    if ($gone) { $script:Quit = $true; $script:QuitReason = 'edge-exit'; return }
  }
  if ($script:LastActivity.Elapsed.TotalSeconds -ge 180) { $script:Quit = $true; $script:QuitReason = 'no-ping-3min'; return }
}

# =====================================================================
#  main loop
# =====================================================================
try {
  # อุ่นแคชโปรไฟล์ระหว่างที่ Edge กำลังเปิด (Edge ใช้เวลาเปิดนานกว่านี้มาก) — ไม่ทำก่อนสั่งเปิด Edge
  if ($null -ne $script:EdgeProc -or $script:HostMode) {
    # เรียก Get-BootJson ทิ้งหนึ่งรอบ = JIT ตัวอ่าน JSON (~90 ms ครั้งแรก) + compile ทุกฟังก์ชัน + เติมแคช → /api/boot จริงตอบในไม่กี่ ms
    $pw = [Diagnostics.Stopwatch]::StartNew()
    try { [void](Get-BootJson); Write-HubLog ("prewarm boot $($pw.ElapsedMilliseconds)ms (profiles $($script:LastScanMs)ms)") } catch { Write-HubLog ('prewarm failed: ' + $_.Exception.Message) }
    # วิ่งผ่านเส้นทาง request จริง 2 ครั้ง (static + api) ให้ PS compile ไว้ก่อน → request แรกของหน้าเว็บไม่ต้องรอ ~150 ms
    try {
      foreach ($fake in @(@{ Raw = '/'; Token = $null }, @{ Raw = '/api/ping'; Token = $script:Token })) {
        [void](Invoke-Safe @{ Method = 'GET'; Raw = $fake.Raw; Host = $script:AllowedHosts[0]; Origin = $null; Token = $fake.Token; Loopback = $true; Body = $null; TooBig = $false })
      }
      Write-HubLog ("prewarm total $($pw.ElapsedMilliseconds)ms")
    } catch { Write-HubLog ('prewarm req failed: ' + $_.Exception.Message) }
  }

  # รอบรับ request 1 รอบ (รอไม่เกิน $waitMs) · คืน $true ถ้ามี request เข้ามา
  if ($null -ne $script:Http) {
    $script:Ar = $script:Http.BeginGetContext($null, $null)
    function Invoke-Round([int]$waitMs) {
      if (-not $script:Ar.AsyncWaitHandle.WaitOne($waitMs)) { return $false }
      $ctx = $null
      try { $ctx = $script:Http.EndGetContext($script:Ar) } catch { Write-HubLog ('EndGetContext: ' + $_.Exception.Message) }
      $script:Ar = $script:Http.BeginGetContext($null, $null)
      if ($null -ne $ctx) { Invoke-HlContext $ctx }
      return $true
    }
  } else {
    $script:Clients = [System.Collections.ArrayList]::new()
    $script:TcpBuf = [byte[]]::new(65536)
    function Invoke-Round([int]$waitMs) {
      $clients = $script:Clients
      $check = [System.Collections.ArrayList]::new()
      [void]$check.Add($script:TcpSock)
      foreach ($c in $clients) { [void]$check.Add($c.S) }
      [System.Net.Sockets.Socket]::Select($check, $null, $null, $waitMs * 1000)
      $any = ($check.Count -gt 0)
      foreach ($s in @($check)) {
        if ([object]::ReferenceEquals($s, $script:TcpSock)) {
          try { $ns = $script:TcpSock.Accept(); [void]$clients.Add(@{ S = $ns; M = ([System.IO.MemoryStream]::new()); W = [Diagnostics.Stopwatch]::StartNew() }) } catch { }
          continue
        }
        $c = $null
        foreach ($x in $clients) { if ([object]::ReferenceEquals($x.S, $s)) { $c = $x; break } }
        if ($null -eq $c) { continue }
        $n = 0
        try { $n = $s.Receive($script:TcpBuf) } catch { $n = 0 }
        if ($n -le 0) { Close-TcpClient $clients $c; continue }
        $c.M.Write($script:TcpBuf, 0, $n)
        if ($c.M.Length -gt ($script:MaxBody + 32768)) {
          Send-TcpResp $c.S (New-ErrResp 413 'ข้อมูลใหญ่เกิน 2 MB') $false; Close-TcpClient $clients $c; continue
        }
        $done = $false
        try { $done = Test-TcpRequest $c } catch { Write-HubLog ('tcp error: ' + $_.Exception.Message); $done = $true }
        if ($done) { Close-TcpClient $clients $c }
      }
      # เชื่อมต่อค้าง (preconnect ที่ไม่ส่งอะไร) เกิน 15 วิ → ปิด
      foreach ($c in @($clients)) { if ($c.W.ElapsedMilliseconds -gt 15000) { Close-TcpClient $clients $c } }
      return $any
    }
  }

  # วนหลัก: รอทีละ ≤1 วิ (ไม่กิน CPU ตอนว่าง) แล้วเช็คเงื่อนไขปิด
  while (-not $script:Quit) {
    [void](Invoke-Round 1000)
    Test-ShouldQuit
  }
  # ก่อนออก: ทำ request ที่ส่งมาแล้วให้จบ (เช่น keepalive PUT /api/data ที่มาพร้อม bye) — รอเพิ่มทีละ 200 ms สูงสุด ~2 วิ
  for ($k = 0; $k -lt 10; $k++) { if (-not (Invoke-Round 200)) { break } }
} finally {
  Write-HubLog ('shutdown: ' + $script:QuitReason)
  try { if ($null -ne $script:Http) { $script:Http.Stop(); $script:Http.Close() } } catch { }
  try { if ($null -ne $script:TcpSock) { $script:TcpSock.Close() } } catch { }
  try {
    if ([IO.File]::Exists($script:RunPath)) {
      $rt = [IO.File]::ReadAllText($script:RunPath)
      if ($rt -match ('"pid"\s*:\s*' + $PID + '\b')) { [IO.File]::Delete($script:RunPath) }
    }
  } catch { }
}
exit 0
