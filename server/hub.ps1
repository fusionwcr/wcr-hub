<#
  WCR Hub — server/hub.ps1  (Windows PowerShell 5.1 · ไฟล์เดียว)
  launcher + HTTP server เล็กบน 127.0.0.1 → เปิด Edge --app → ปิดหน้าต่างแล้ว server ดับเอง
  สเปก: ../DESIGN.md ข้อ 3–8, 12–14, 17

  hub.ps1 [-AppRoot <dir>] [-DataRoot <dir>] [-NoBrowser] [-Port <n>] [-DryRun] [-HostPid <n>]
  -HostPid = โหมดหน้าต่างลอย (§16): WcrHub.exe อ่านบรรทัด URL= จาก stdout · server ดับเมื่อ host หาย
  ทดสอบ fallback แบบ TcpListener: ตั้ง env WCRHUB_FORCE_TCP=1 ก่อนรัน
  ทดสอบสร้าง/ลบโปรไฟล์กับ user-data-dir ชั่วคราว: env WCRHUB_CHROME_USERDATA / WCRHUB_EDGE_USERDATA = โฟลเดอร์ (DESIGN §18)
  โฟลเดอร์ user-data-dir เพิ่มเติม (บอท): data\extra-dirs.json + /api/extra-dirs* (DESIGN §21 · อ่าน/เปิดได้อย่างเดียว · ค้นหา+เพิ่มเองเบื้องหลัง · 🗑 ย้ายทั้งโฟลเดอร์ลงถังขยะ)
  ทดสอบค้นหาโฟลเดอร์บอท: env WCRHUB_SCAN_ROOT = โฟลเดอร์ที่จะสแกนแทน %LOCALAPPDATA%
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
$script:DefaultUd = @{ chrome = [string]$script:Browsers.chrome.UserData; edge = [string]$script:Browsers.edge.UserData }
# ทดสอบเท่านั้น: ชี้ server ไปที่ user-data-dir ชั่วคราว (DESIGN §18) · ตั้งแล้วทุกการเปิด browser จะใส่ --user-data-dir ให้ด้วย
# → ไม่มีทางเผลอเปิด/แก้ Chrome/Edge จริงระหว่างเทส
$script:UdOverride = @{}
foreach ($ov in @(@('chrome', 'WCRHUB_CHROME_USERDATA'), @('edge', 'WCRHUB_EDGE_USERDATA'))) {
  $ovv = [Environment]::GetEnvironmentVariable($ov[1])
  if ($ovv) {
    $ovFull = [IO.Path]::GetFullPath($ovv).TrimEnd('\')
    $script:Browsers[$ov[0]].UserData = $ovFull; $script:UdOverride[$ov[0]] = $ovFull
    Write-HubLog ("TEST override " + $ov[0] + " user-data=" + $ovFull)
  }
}
function Get-UdArgs([string]$bn) {
  if ($script:UdOverride.ContainsKey($bn)) { return , ([string[]]@('--user-data-dir="' + $script:UdOverride[$bn] + '"')) }
  return , ([string[]]@())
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
  # pw = จำนวนรหัสที่เซฟต่อโปรไฟล์ (DESIGN §19): { "<โฟลเดอร์โปรไฟล์>": { m: ลายเซ็นไฟล์, c: จำนวน, a: บัญชี } } · ตัวเลขเท่านั้น ไม่มีเว็บ/ชื่อผู้ใช้
  if (-not ($c['pw'] -is [Collections.IDictionary])) { $c['pw'] = $script:DictType::new() }
  $script:Cache = $c
}
function Save-Cache {
  if (-not $script:CacheDirty) { return }
  try { Write-AtomicText $script:CachePath (ConvertTo-HubJson $script:Cache) $false; $script:CacheDirty = $false }
  catch { Write-HubLog ('cache save failed: ' + $_.Exception.Message) }
}

# =====================================================================
#  โฟลเดอร์ user-data-dir เพิ่มเติม — Chrome/Edge ของบอทที่เปิดด้วย --user-data-dir ของตัวเอง (DESIGN §21)
#  - ทะเบียนอยู่ data\extra-dirs.json · server เขียนเองเท่านั้น (ผ่าน /api/extra-dirs ที่ตรวจทุกช่อง)
#    ไม่เก็บใน settings.json เพราะหน้าเว็บ/host เขียน settings.json ทั้งก้อนโดยไม่ตรวจ และ path นี้ไปอยู่ใน argument ตอนเปิด browser
#  - อ่านอย่างเดียว (Local State · Preferences · สำเนา Login Data) · ห้ามเขียนอะไรลงโฟลเดอร์เหล่านี้
#  - source key ของโปรไฟล์ = '<browser>@<id>' (id = sha1 ของ path เต็มตัวพิมพ์เล็ก 10 ตัวแรก) → key = '<browser>@<id>|<dir>'
#    โฟลเดอร์หลักยังเป็น 'chrome' / 'edge' → key 'chrome|Profile 4' เหมือนเดิมทุกตัว
# =====================================================================
$script:ExtraPath = [IO.Path]::Combine($DataRoot, 'extra-dirs.json')
$script:ExtraMax = 20
$script:ExtraIdRx = '^[0-9a-f]{10}\z'
$script:Extra = $null
$script:ExtraById = @{}
$script:ExtraAuto = $true                                            # เพิ่มบอทใหม่อัตโนมัติ (ค่าเริ่ม = เปิด)
$script:ExtraIgnored = [System.Collections.Generic.List[string]]::new()   # path ที่ผู้ใช้เอาออก (✕/ลบทิ้ง) → auto-add ไม่เพิ่มกลับ
$script:IgnoredMax = 200
$script:LabelBad = [regex]::new('[\p{Cc}]')

function Get-ExtraId([string]$full) {
  $sha = [System.Security.Cryptography.SHA1]::Create()
  try { $hb = $sha.ComputeHash($script:Utf8.GetBytes($full.ToLowerInvariant())) } finally { $sha.Dispose() }
  return ([BitConverter]::ToString($hb, 0, 5).Replace('-', '').ToLowerInvariant())
}
# path ที่ผู้ใช้ส่งมา → path เต็ม (ไม่มี \ ท้าย) หรือ $null ถ้ารูปแบบไม่ผ่าน · ต้องเป็นไดรฟ์ในเครื่อง (ไม่รับ \\server\share) อย่างน้อย 1 ชั้น
function ConvertTo-ExtraPath([string]$raw) {
  if ($null -eq $raw) { return $null }
  $t = [Environment]::ExpandEnvironmentVariables($raw.Trim().Trim('"').Trim())
  if ($t.Length -lt 4 -or $t.Length -gt 260 -or $t.Contains('"') -or $script:LabelBad.IsMatch($t)) { return $null }
  if (-not [regex]::IsMatch($t, '^[A-Za-z]:\\')) { return $null }
  try { $full = [IO.Path]::GetFullPath($t).TrimEnd('\') } catch { return $null }
  if ($full.Length -lt 4 -or -not [regex]::IsMatch($full, '^[A-Za-z]:\\[^\\]')) { return $null }
  return $full
}
function Test-UnderPath([string]$full, [string]$root) {
  $r = $root.TrimEnd('\')
  return ([string]::Equals($full, $r, [StringComparison]::OrdinalIgnoreCase) -or $full.StartsWith($r + '\', [StringComparison]::OrdinalIgnoreCase))
}
# โฟลเดอร์หลักของ Chrome/Edge (ของจริง + ที่ชี้ทดสอบ) และทุกอย่างใต้ data\ ของ WCR Hub = ห้ามเพิ่มเป็นโฟลเดอร์บอท
function Test-ProtectedUd([string]$full) {
  foreach ($d in @($script:DefaultUd.chrome, $script:DefaultUd.edge, $script:Browsers.chrome.UserData, $script:Browsers.edge.UserData)) {
    if ([string]::Equals($full, ([string]$d).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { return $true }
  }
  return (Test-UnderPath $full $DataRoot)
}
# ชื่อเริ่มต้น: ชื่อโฟลเดอร์ท้าย · ถ้าเป็นชื่อกลางๆ (User Data · chrome-profile · data …) ใช้ชื่อโฟลเดอร์แม่ (เช่น my-bot\chrome-profile → my-bot)
function Get-ExtraLabel([string]$full) {
  $seg = $full.Split([char[]]@([char]'\'), [StringSplitOptions]::RemoveEmptyEntries)
  $lb = [string]$seg[$seg.Count - 1]
  if ($seg.Count -ge 3 -and [regex]::IsMatch($lb, '(?i)^(user ?data|.*profile.*|chrome|edge|msedge|data|browser|userdata|ud)$')) { $lb = [string]$seg[$seg.Count - 2] }
  if ($lb.Length -gt 40) { $lb = $lb.Substring(0, 40) }
  return $lb
}
function Get-DisplayPath([string]$full) {
  foreach ($pr in @(@($env:LOCALAPPDATA, '%LOCALAPPDATA%'), @($env:USERPROFILE, '%USERPROFILE%'))) {
    if ($pr[0] -and (Test-UnderPath $full $pr[0])) { return $pr[1] + $full.Substring(([string]$pr[0]).TrimEnd('\').Length) }
  }
  return $full
}
function Test-ExtraLabel($v) { return ($v -is [string] -and $v.Trim().Length -ge 1 -and $v.Trim().Length -le 40 -and -not $script:LabelBad.IsMatch($v)) }

function Update-ExtraIndex {
  $script:ExtraById = @{}
  foreach ($x in $script:Extra) { $script:ExtraById[[string]$x.id] = $x }
}
function Initialize-Extra {
  if ($null -ne $script:Extra) { return }
  $list = [System.Collections.Generic.List[object]]::new()
  $o = $null
  if ([IO.File]::Exists($script:ExtraPath)) {
    try { Initialize-Json; $o = $script:Js.DeserializeObject((Read-SharedText $script:ExtraPath)) } catch { Write-HubLog 'bad extra-dirs.json' }
  }
  $ids = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  if ($o -is [Collections.IDictionary] -and $o['items'] -is [Collections.IList]) {
    foreach ($x in $o['items']) {
      if ($list.Count -ge $script:ExtraMax) { break }
      if (-not ($x -is [Collections.IDictionary])) { continue }
      $full = ConvertTo-ExtraPath ([string]$x['path'])
      $xb = [string]$x['browser']
      if ($null -eq $full -or ($xb -cne 'chrome' -and $xb -cne 'edge') -or (Test-ProtectedUd $full)) { continue }
      $xid = Get-ExtraId $full
      if (-not $ids.Add($xid)) { continue }
      $lb = $x['label']; if (-not (Test-ExtraLabel $lb)) { $lb = Get-ExtraLabel $full }
      $list.Add([ordered]@{ id = $xid; label = ([string]$lb).Trim(); path = $full; browser = $xb })
    }
  }
  $script:ExtraAuto = $true
  $script:ExtraIgnored.Clear()
  if ($o -is [Collections.IDictionary]) {
    if ($o['auto'] -is [bool]) { $script:ExtraAuto = [bool]$o['auto'] }
    if ($o['ignored'] -is [Collections.IList] -and -not ($o['ignored'] -is [string])) {
      $igIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
      foreach ($ig in $o['ignored']) {
        if ($script:ExtraIgnored.Count -ge $script:IgnoredMax) { break }
        if (-not ($ig -is [string])) { continue }
        $igFull = ConvertTo-ExtraPath $ig
        if ($null -ne $igFull -and $igIds.Add((Get-ExtraId $igFull))) { $script:ExtraIgnored.Add($igFull) }
      }
    }
  }
  $script:Extra = $list
  Update-ExtraIndex
}
function Save-Extra {
  $arr = [System.Collections.Generic.List[object]]::new()
  foreach ($x in $script:Extra) { $arr.Add([ordered]@{ id = [string]$x.id; label = [string]$x.label; path = [string]$x.path; browser = [string]$x.browser }) }
  Write-AtomicText $script:ExtraPath (ConvertTo-HubJson ([ordered]@{ version = 1; auto = [bool]$script:ExtraAuto; items = $arr.ToArray(); ignored = [string[]]$script:ExtraIgnored.ToArray() })) $false
  Update-ExtraIndex
  $script:ProfMemo = @{ Sig = $null; Json = $null }
  $script:Pw.Dirty = $true
}
# รายการที่ไม่ให้ auto-add เพิ่มกลับ (เทียบด้วย id = path ตัวพิมพ์เล็ก)
function Find-ExtraIgnored([string]$xid) {
  for ($i = 0; $i -lt $script:ExtraIgnored.Count; $i++) { if ((Get-ExtraId $script:ExtraIgnored[$i]) -ceq $xid) { return $i } }
  return -1
}
function Add-ExtraIgnored([string]$full) {
  if ((Find-ExtraIgnored (Get-ExtraId $full)) -ge 0) { return }
  if ($script:ExtraIgnored.Count -ge $script:IgnoredMax) { $script:ExtraIgnored.RemoveAt(0) }
  $script:ExtraIgnored.Add($full)
}
function Remove-ExtraIgnored([string]$xid) {
  $ix = Find-ExtraIgnored $xid
  if ($ix -ge 0) { $script:ExtraIgnored.RemoveAt($ix); return $true }
  return $false
}
function Get-ExtraIgnoredOut {
  $out = [System.Collections.Generic.List[object]]::new()
  foreach ($igp in $script:ExtraIgnored) {
    $gb = 'chrome'; if ($igp.IndexOf('edge', [StringComparison]::OrdinalIgnoreCase) -ge 0) { $gb = 'edge' }
    $out.Add([ordered]@{ id = [string](Get-ExtraId $igp); path = [string]$igp; display = [string](Get-DisplayPath $igp); label = [string](Get-ExtraLabel $igp); browser = $gb; exists = [bool][IO.Directory]::Exists($igp) })
  }
  return , ($out.ToArray())
}
# คำตอบมาตรฐานของ /api/extra-dirs* : { ok?, items, auto, ignored, ...เพิ่มเติม }
function New-ExtraResp($more) {
  Initialize-Extra
  $o = [ordered]@{}
  if ($null -ne $more) { foreach ($k in $more.Keys) { $o[$k] = $more[$k] } }
  $o.items = (Get-ExtraOut); $o.auto = [bool]$script:ExtraAuto; $o.ignored = (Get-ExtraIgnoredOut)
  $nt = Get-BotNotice
  if ($null -ne $nt) { $o.botNotice = $nt }
  return (New-JsonObjResp 200 $o)
}
# source key → @{ Sk; Bn; UserData; Src } · ไม่รู้จัก = $null
function Resolve-Source([string]$sk) {
  if ($sk -ceq 'chrome' -or $sk -ceq 'edge') { return @{ Sk = $sk; Bn = $sk; UserData = [string]$script:Browsers[$sk].UserData; Src = $null } }
  $rm = [regex]::Match([string]$sk, '^(chrome|edge)@([0-9a-f]{10})\z')
  if (-not $rm.Success) { return $null }
  Initialize-Extra
  $x = $script:ExtraById[$rm.Groups[2].Value]
  if ($null -eq $x -or [string]$x.browser -cne $rm.Groups[1].Value) { return $null }
  return @{ Sk = [string]$sk; Bn = [string]$x.browser; UserData = [string]$x.path; Src = $x }
}
function Get-SourceKeys {
  Initialize-Extra
  $l = [System.Collections.Generic.List[string]]::new()
  $l.Add('chrome'); $l.Add('edge')
  foreach ($x in $script:Extra) { $l.Add([string]$x.browser + '@' + [string]$x.id) }
  return , ($l.ToArray())
}
# รายการสำหรับหน้าเว็บ (boot + คำตอบของ /api/extra-dirs) · profiles = จำนวนใน info_cache (-1 = หาโฟลเดอร์/Local State ไม่เจอ)
function Get-ExtraOut {
  Initialize-Extra
  $out = [System.Collections.Generic.List[object]]::new()
  foreach ($x in $script:Extra) {
    $n = -1
    try { $ls = Get-LocalState ([string]$x.browser + '@' + [string]$x.id); if ($null -ne $ls) { $n = [int]$ls.Dirs.Count } } catch { }
    $out.Add([ordered]@{ id = [string]$x.id; label = [string]$x.label; path = [string]$x.path; display = [string](Get-DisplayPath ([string]$x.path)); browser = [string]$x.browser; profiles = [int]$n })
  }
  return , ($out.ToArray())
}
# อ่าน Local State ของโฟลเดอร์ใดๆ (อ่านอย่างเดียว) → @{ Ok; N; Names; Mtime } · ไม่มีไฟล์ = $null
function Read-UdInfo([string]$ud) {
  $fi = [System.IO.FileInfo]::new([IO.Path]::Combine($ud, 'Local State'))
  if (-not $fi.Exists) { return $null }
  $mt = [long]([DateTimeOffset]::new($fi.LastWriteTimeUtc)).ToUnixTimeMilliseconds()
  Initialize-Json
  $o = $null
  try { $o = $script:Js.DeserializeObject((Read-SharedText $fi.FullName)) } catch { return @{ Ok = $false; N = 0; Names = @(); Mtime = $mt } }
  $ic = $null
  if ($o -is [Collections.IDictionary] -and $o['profile'] -is [Collections.IDictionary]) { $ic = $o['profile']['info_cache'] }
  if (-not ($ic -is [Collections.IDictionary])) { return @{ Ok = $false; N = 0; Names = @(); Mtime = $mt } }
  $names = [System.Collections.Generic.List[string]]::new()
  foreach ($k in $ic.Keys) { if ($names.Count -ge 3) { break }; $pv = $ic[$k]; if ($pv -is [Collections.IDictionary] -and $pv['name']) { $names.Add([string]$pv['name']) } else { $names.Add([string]$k) } }
  return @{ Ok = $true; N = [int]$ic.Count; Names = $names.ToArray(); Mtime = $mt }
}

# POST /api/extra-dirs { path, browser?, label? } → { ok, id, items }
function Invoke-ExtraAdd($req) {
  $j = Read-BodyJson $req
  if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
  $o = $j.Obj
  if (-not ($o -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
  if (-not ($o['path'] -is [string])) { return (New-ErrResp 400 'ต้องใส่ที่อยู่โฟลเดอร์') }
  $full = ConvertTo-ExtraPath $o['path']
  if ($null -eq $full) { return (New-ErrResp 400 'ที่อยู่โฟลเดอร์ไม่ถูกต้อง (ต้องเป็นแบบ C:\...\ชื่อโฟลเดอร์ บนเครื่องนี้)') }
  # วางที่อยู่ไฟล์ Local State มา → ใช้โฟลเดอร์ของมัน
  if ([IO.Path]::GetFileName($full) -ieq 'Local State' -and [IO.File]::Exists($full)) { $full = [IO.Path]::GetDirectoryName($full).TrimEnd('\') }
  if (Test-ProtectedUd $full) { return (New-ErrResp 400 'นี่คือโฟลเดอร์หลักของ Chrome/Edge (หรือของ WCR Hub) — มีในรายการอยู่แล้ว ไม่ต้องเพิ่ม') }
  if (-not [IO.Directory]::Exists($full)) { return (New-ErrResp 400 'ไม่พบโฟลเดอร์นี้') }
  $info = Read-UdInfo $full
  if ($null -eq $info) {
    $par = [IO.Path]::GetDirectoryName($full)
    if ($par -and [IO.File]::Exists([IO.Path]::Combine($par, 'Local State'))) { return (New-ErrResp 400 'นี่คือโฟลเดอร์โปรไฟล์ข้างใน — ให้เลือกโฟลเดอร์แม่ (ที่มีไฟล์ Local State) แทน') }
    return (New-ErrResp 400 'โฟลเดอร์นี้ไม่มีไฟล์ Local State — ต้องเป็นโฟลเดอร์ที่บอทใส่ใน --user-data-dir')
  }
  if (-not $info.Ok) { return (New-ErrResp 400 'อ่านไฟล์ Local State ในโฟลเดอร์นี้ไม่ได้') }
  Initialize-Extra
  $xid = Get-ExtraId $full
  if ($script:ExtraById.ContainsKey($xid)) { return (New-ErrResp 409 'เพิ่มโฟลเดอร์นี้ไว้แล้ว') }
  if ($script:Extra.Count -ge $script:ExtraMax) { return (New-ErrResp 400 "เพิ่มได้สูงสุด $($script:ExtraMax) โฟลเดอร์") }
  $xb = $o['browser']
  if ($null -eq $xb) { $xb = 'chrome'; if ($full.IndexOf('edge', [StringComparison]::OrdinalIgnoreCase) -ge 0) { $xb = 'edge' } }
  elseif (-not ($xb -is [string]) -or ($xb -cne 'chrome' -and $xb -cne 'edge')) { return (New-ErrResp 400 'browser ต้องเป็น chrome หรือ edge') }
  $lb = $o['label']
  if ($null -eq $lb) { $lb = Get-ExtraLabel $full }
  elseif (-not (Test-ExtraLabel $lb)) { return (New-ErrResp 400 'ชื่อเรียกต้องยาว 1–40 ตัว') }
  $item = [ordered]@{ id = $xid; label = ([string]$lb).Trim(); path = $full; browser = [string]$xb }
  $script:Extra.Add($item)
  [void](Remove-ExtraIgnored $xid)   # เพิ่มกลับเอง = เลิกข้าม
  Save-Extra
  Write-HubLog ("extra-dir add $xid ($xb, $($info.N) profiles)")
  return (New-ExtraResp ([ordered]@{ ok = $true; id = $xid }))
}
# PUT /api/extra-dirs/<id> { label?, browser? } · DELETE /api/extra-dirs/<id> (เอาออกจากรายการเท่านั้น · ไม่แตะโฟลเดอร์)
function Invoke-ExtraItem($req, [string]$xid) {
  if (-not [regex]::IsMatch($xid, $script:ExtraIdRx)) { return (New-ErrResp 400 'id ไม่ถูกต้อง') }
  Initialize-Extra
  $x = $script:ExtraById[$xid]
  if ($null -eq $x) { return (New-ErrResp 404 'ไม่พบโฟลเดอร์นี้ในรายการ') }
  if ($req.Method -eq 'DELETE') {
    Remove-ExtraEntry $x
    Write-HubLog "extra-dir remove $xid (ignored for auto-add)"
    return (New-ExtraResp ([ordered]@{ ok = $true }))
  }
  if ($req.Method -ne 'PUT') { return (New-ErrResp 405 'method ไม่รองรับ') }
  $j = Read-BodyJson $req
  if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
  $o = $j.Obj
  if (-not ($o -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
  $nl = $o['label']; $nb = $o['browser']
  if ($null -ne $nl -and -not (Test-ExtraLabel $nl)) { return (New-ErrResp 400 'ชื่อเรียกต้องยาว 1–40 ตัว') }
  if ($null -ne $nb -and (-not ($nb -is [string]) -or ($nb -cne 'chrome' -and $nb -cne 'edge'))) { return (New-ErrResp 400 'browser ต้องเป็น chrome หรือ edge') }
  if ($null -ne $nl) { $x.label = ([string]$nl).Trim() }
  if ($null -ne $nb) { $x.browser = [string]$nb }
  Save-Extra
  Write-HubLog "extra-dir update $xid"
  return (New-ExtraResp ([ordered]@{ ok = $true }))
}
# เอาออกจากทะเบียน + จดลงรายการข้าม (auto-add ไม่เพิ่มกลับ) + ล้างแคช Local State ของโฟลเดอร์นั้น · ไม่แตะไฟล์ของบอท
function Remove-ExtraEntry($x) {
  [void]$script:Extra.Remove($x)
  Add-ExtraIgnored ([string]$x.path)
  Save-Extra
  $lsp = [IO.Path]::Combine([string]$x.path, 'Local State')
  $script:LsMem.Remove($lsp)
  Initialize-Cache; if ($script:Cache['ls'].ContainsKey($lsp)) { [void]$script:Cache['ls'].Remove($lsp); $script:CacheDirty = $true; Save-Cache }
}

# ค้นหาโฟลเดอร์บอท (§21) — ทำเบื้องหลังใน runspace แยก: ~15 วิหลังเปิด server · กด 🔄/F5 (ไม่ถี่กว่านาทีละครั้ง) · กด "ค้นหา"
#  จำกัดเวลา ~5 วิ · โฟลเดอร์ที่อ่านไม่ได้ข้ามเงียบ · ผลใหม่ + เปิด "เพิ่มอัตโนมัติ" = เพิ่มเข้าทะเบียนเอง (ยกเว้นที่ผู้ใช้เอาออก)
#  1) โฟลเดอร์ใต้ %LOCALAPPDATA% ลึกไม่เกิน 3 ชั้นที่มีไฟล์ Local State (ไม่ลงไปในโฟลเดอร์ที่เจอแล้ว · ไม่ตาม junction)
#  2) --user-data-dir ของ chrome.exe / msedge.exe ตัวหลัก (ไม่มี --type=) ที่รันอยู่ — นอก LOCALAPPDATA ก็ได้
#  ตัดทิ้ง: โฟลเดอร์หลัก · data\ ของ WCR Hub · LOCALAPPDATA\Temp · EBWebView · Microsoft\Copilot · ชื่อชั้นที่ดูเป็นของชั่วคราว/เทส
#  (+ ไม่สแกน Packages (แอป Store) และโฟลเดอร์ของ browser ค่ายอื่น/รุ่น Beta — เปิดด้วย chrome.exe/msedge.exe ไม่ได้)
$script:SugJunkRx = [regex]::new('(?i)(tmp|temp|probe|shot|lighthouse|playwright|headless)|^(cdp-|ct-)')
$script:SugVendorRx = [regex]::new('(?i)^(BraveSoftware|Vivaldi|Opera Software|Yandex|Chromium|CentBrowser|Comodo|Packages|CrashDumps)$')
$script:SugChannelRx = [regex]::new('(?i)^(Chrome|Edge) (Beta|Dev|SxS|Canary)$')
function Test-SugSkipName([string]$name, [int]$depth, [string]$parentName) {
  if ($script:SugJunkRx.IsMatch($name) -or $name -ieq 'EBWebView') { return $true }
  if ($depth -eq 1 -and $script:SugVendorRx.IsMatch($name)) { return $true }
  if ($depth -eq 2 -and $parentName -ieq 'Microsoft' -and $name -ieq 'Copilot') { return $true }
  if ($depth -eq 2 -and $script:SugChannelRx.IsMatch($name)) { return $true }
  return $false
}
# ใช้กับ path จาก process ที่รันอยู่ (อาจอยู่นอก LOCALAPPDATA) · ตรวจทุกชั้นหลังราก (LOCALAPPDATA / USERPROFILE / ไดรฟ์)
function Test-SugSkipPath([string]$full) {
  if (Test-ProtectedUd $full) { return $true }
  $la = ([string]$env:LOCALAPPDATA).TrimEnd('\'); $up = ([string]$env:USERPROFILE).TrimEnd('\')
  $rel = $full.Substring(3); $base = 0
  if ($la -and (Test-UnderPath $full $la)) { $rel = $full.Substring([Math]::Min($full.Length, $la.Length + 1)); $base = 1 }
  elseif ($up -and (Test-UnderPath $full $up)) { $rel = $full.Substring([Math]::Min($full.Length, $up.Length + 1)) }
  $seg = $rel.Split([char[]]@([char]'\'), [StringSplitOptions]::RemoveEmptyEntries)
  $prev = ''
  for ($i = 0; $i -lt $seg.Count; $i++) {
    $d = 99; if ($base -eq 1) { $d = $i + 1 }
    if (Test-SugSkipName ([string]$seg[$i]) $d $prev) { return $true }
    $prev = [string]$seg[$i]
  }
  return $false
}
# ---------- ค้นหาเบื้องหลัง (DESIGN §21 · runspace แยก) ----------
#  สแกนดิสก์/WMI ใน runspace ของตัวเอง → server ตอบ request ได้ตลอด (เดิมบล็อก 1–5 วิ)
#  ส่งเข้า = $cfg (ข้อความ + regex ที่อ่านอย่างเดียว) · runspace คืน hashtable ก้อนใหม่ → main loop รับผลตอน IsCompleted แล้วทำต่อเองทั้งหมด
#  ไม่มีตัวแปรใช้ร่วมกันระหว่าง 2 thread · runspace เปิดตอนเริ่มค้น ปิดเมื่อเสร็จ (ไม่ค้าง RAM)
#  ฟังก์ชันที่ runspace ใช้ = สำเนาข้อความของฟังก์ชันชุดเดียวกับ server (ไม่มีโค้ดซ้ำ)
$script:SugFnNames = @('Test-UnderPath', 'ConvertTo-ExtraPath', 'Test-ProtectedUd', 'Test-SugSkipName', 'Test-SugSkipPath', 'Get-UdFromCmd', 'Read-SharedText', 'Initialize-Json', 'Read-UdInfo')
$script:SugWorker = {
  $script:Utf8 = [System.Text.UTF8Encoding]::new($false)
  $script:Js = $null
  $script:LabelBad = $cfg.LabelBad; $script:SugJunkRx = $cfg.JunkRx; $script:SugVendorRx = $cfg.VendorRx; $script:SugChannelRx = $cfg.ChannelRx
  $script:DefaultUd = @{ chrome = $cfg.DefChrome; edge = $cfg.DefEdge }
  $script:Browsers = @{ chrome = @{ UserData = $cfg.UdChrome }; edge = @{ UserData = $cfg.UdEdge } }
  $DataRoot = $cfg.DataRoot
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $scanMs = 3800; $allMs = 5000
  $cands = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
  $truncated = $false; $scanned = 0
  $notes = [System.Collections.Generic.List[string]]::new()
  # 2) --user-data-dir ของ process ที่รันอยู่ก่อน (เร็ว · รู้ browser แน่นอน)
  foreach ($pn in @('chrome', 'edge')) {
    $exeName = 'chrome'; if ($pn -eq 'edge') { $exeName = 'msedge' }
    $procs = [Diagnostics.Process]::GetProcessesByName($exeName); $cnt = $procs.Count; foreach ($p in $procs) { $p.Dispose() }
    if ($cnt -eq 0) { continue }
    try {
      [void][Reflection.Assembly]::Load('System.Management, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a')
      $q = [System.Management.ManagementObjectSearcher]::new("SELECT CommandLine FROM Win32_Process WHERE Name='$exeName.exe'")
      try {
        foreach ($mo in $q.Get()) {
          $cmd = [string]$mo['CommandLine']; $mo.Dispose()
          if (-not $cmd -or $cmd.IndexOf(' --type=', [StringComparison]::OrdinalIgnoreCase) -ge 0) { continue }
          $u = Get-UdFromCmd $cmd
          if (-not $u) { continue }
          $full = ConvertTo-ExtraPath $u
          if ($null -eq $full -or (Test-SugSkipPath $full)) { continue }
          if ($cfg.ProcRoot -and -not (Test-UnderPath $full $cfg.ProcRoot)) { continue }   # ทดสอบ: เฉพาะใต้รากที่ชี้
          if (-not $cands.ContainsKey($full)) { $cands[$full] = @{ Browser = $pn; Running = $true } } else { $cands[$full].Running = $true }
        }
      } finally { $q.Dispose() }
    } catch { $notes.Add('process scan failed ' + $_.Exception.Message) }
  }
  # 1) สแกนใต้ LOCALAPPDATA (BFS 3 ชั้น)
  $root = [string]$cfg.Root
  if ($root -and [IO.Directory]::Exists($root)) {
    $level = [System.Collections.Generic.List[object]]::new()
    $level.Add(@([IO.DirectoryInfo]::new($root), ''))
    for ($depth = 1; $depth -le 3 -and $level.Count -gt 0 -and -not $truncated; $depth++) {
      $next = [System.Collections.Generic.List[object]]::new()
      foreach ($pair in $level) {
        if ($sw.ElapsedMilliseconds -gt $scanMs) { $truncated = $true; break }
        $children = $null
        try { $children = @($pair[0].GetDirectories()) } catch { continue }
        foreach ($c in $children) {
          $scanned++
          if (($c.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
          if (Test-SugSkipName $c.Name $depth ([string]$pair[1])) { continue }
          $full = $c.FullName.TrimEnd('\')
          if (Test-UnderPath $full $DataRoot) { continue }
          $hasLs = $false
          try { $hasLs = [IO.File]::Exists([IO.Path]::Combine($full, 'Local State')) } catch { }
          if ($hasLs) {
            if (-not (Test-ProtectedUd $full) -and -not $cands.ContainsKey($full)) {
              $gb = 'chrome'; if ($full.IndexOf('edge', [StringComparison]::OrdinalIgnoreCase) -ge 0) { $gb = 'edge' }
              $cands[$full] = @{ Browser = $gb; Running = $false }
            }
            continue   # ไม่ลงไปในโฟลเดอร์ user-data-dir (ข้างในเป็นโปรไฟล์ ไม่ใช่ user-data-dir ซ้อน)
          }
          if ($depth -lt 3) { $next.Add(@($c, $c.Name)) }
        }
        if ($truncated) { break }
      }
      $level = $next
    }
  }
  # เรียงตามเวลาแก้ Local State ล่าสุดก่อน แล้วอ่านจำนวนโปรไฟล์ทีละตัว (ไม่มีโปรไฟล์ = ข้าม)
  $rows = [System.Collections.Generic.List[object]]::new()
  foreach ($k in $cands.Keys) {
    $mt = [long]0
    try { $mt = [IO.File]::GetLastWriteTimeUtc([IO.Path]::Combine($k, 'Local State')).Ticks } catch { }
    $rows.Add(@($k, $mt))
  }
  $rows.Sort([Comparison[object]] { param($a, $b) ([long]$b[1]).CompareTo([long]$a[1]) })
  $items = [System.Collections.Generic.List[object]]::new()
  foreach ($r in $rows) {
    if ($items.Count -ge [int]$cfg.MaxItems) { break }
    if ($sw.ElapsedMilliseconds -gt $allMs) { $truncated = $true; break }
    $full = [string]$r[0]; $cv = $cands[$full]
    $info = $null
    try { $info = Read-UdInfo $full } catch { }
    if ($null -eq $info -or -not $info.Ok -or $info.N -lt 1) { continue }
    $items.Add(@{ Path = $full; Browser = [string]$cv.Browser; Running = [bool]$cv.Running; N = [int]$info.N; Names = [string[]]$info.Names; Mtime = [long]$info.Mtime })
  }
  @{ Items = $items.ToArray(); Scanned = [int]$scanned; Candidates = [int]$cands.Count; Ms = [long]$sw.ElapsedMilliseconds; Truncated = [bool]$truncated; Notes = $notes.ToArray() }
}

# สถานะการค้น · ใช้จาก main thread เท่านั้น
$script:SugInitialMs = 15000      # ค้นอัตโนมัติครั้งแรก ~15 วิหลังเปิด server
$script:SugThrottleMs = 60000     # ค้นอัตโนมัติ (กด 🔄/F5) ไม่ถี่กว่านาทีละครั้ง
$script:SugFreshMs = 10000        # กด "ค้นหา" ซ้ำภายใน 10 วิ = ใช้ผลเดิม
$script:SugMaxShow = 15
$script:SugRoot = ([string]$env:LOCALAPPDATA).TrimEnd('\'); $script:SugProcRoot = $null
# ทดสอบเท่านั้น: WCRHUB_SCAN_ROOT = สแกนใต้โฟลเดอร์นี้แทน %LOCALAPPDATA% · process ที่รันอยู่นับเฉพาะ path ใต้โฟลเดอร์นี้ (ไม่ดึงบอทจริงเข้ามา)
$sugRootOv = [Environment]::GetEnvironmentVariable('WCRHUB_SCAN_ROOT')
if ($sugRootOv) { $script:SugRoot = [IO.Path]::GetFullPath($sugRootOv).TrimEnd('\'); $script:SugProcRoot = $script:SugRoot; Write-HubLog ('TEST override scan root=' + $script:SugRoot) }
$script:Sug = @{ Phase = 'idle'; Rs = $null; Ps = $null; H = $null; Why = $null; Want = $null; LastStart = [long]-1; InitDone = $false; Result = $null; Notice = $null; Text = $null; Sw = $null }

# ขอให้ค้น · $auto = มาจากระบบ (เปิดโปรแกรม/รีโหลด): ต้องเปิด "เพิ่มอัตโนมัติ" + ห่างครั้งก่อน ≥ 60 วิ
function Request-SugScan([string]$why, [bool]$auto) {
  $sg = $script:Sug
  if ($sg.Phase -ne 'idle' -or $null -ne $sg.Want) { return }
  if ($auto) {
    Initialize-Extra
    if (-not $script:ExtraAuto) { return }
    if ($sg.LastStart -ge 0 -and ($script:T0.ElapsedMilliseconds - $sg.LastStart) -lt $script:SugThrottleMs) {
      Write-HubLog ("auto-scan skipped ($why): last scan " + [int](($script:T0.ElapsedMilliseconds - $sg.LastStart) / 1000) + 's ago'); return
    }
  }
  $sg.Want = $why
}
function Stop-SugRunspace {
  $sg = $script:Sug
  if ($null -ne $sg.Ps) { try { $sg.Ps.Dispose() } catch { }; $sg.Ps = $null }
  if ($null -ne $sg.Rs) { try { $sg.Rs.Dispose() } catch { }; $sg.Rs = $null }
  $sg.H = $null; $sg.Phase = 'idle'
}
function Start-SugScan {
  $sg = $script:Sug
  $sg.Why = $sg.Want; $sg.Want = $null
  $sg.LastStart = $script:T0.ElapsedMilliseconds; $sg.Sw = [Diagnostics.Stopwatch]::StartNew()
  try {
    if ($null -eq $sg.Text) {
      $tb = [System.Text.StringBuilder]::new()
      [void]$tb.Append("param(`$cfg)`n")
      foreach ($fn in $script:SugFnNames) { [void]$tb.Append("function $fn {`n").Append($ExecutionContext.InvokeCommand.GetCommand($fn, [Management.Automation.CommandTypes]::Function).Definition).Append("`n}`n") }
      [void]$tb.Append($script:SugWorker.ToString())
      $sg.Text = $tb.ToString()
    }
    $sg.Rs = [runspacefactory]::CreateRunspace([System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2())
    $sg.Rs.OpenAsync()   # เปิดบน thread อื่น · main loop เช็คสถานะรอบถัดไป
    $sg.Phase = 'opening'
  } catch { Write-HubLog ('suggest: runspace failed ' + $_.Exception.Message); Stop-SugRunspace }
}
function Invoke-SugBegin {
  $sg = $script:Sug
  $cfg = @{
    Root = $script:SugRoot; ProcRoot = $script:SugProcRoot; DataRoot = $DataRoot; MaxItems = 40
    DefChrome = [string]$script:DefaultUd.chrome; DefEdge = [string]$script:DefaultUd.edge
    UdChrome = [string]$script:Browsers.chrome.UserData; UdEdge = [string]$script:Browsers.edge.UserData
    LabelBad = $script:LabelBad; JunkRx = $script:SugJunkRx; VendorRx = $script:SugVendorRx; ChannelRx = $script:SugChannelRx
  }
  $sg.Ps = [powershell]::Create(); $sg.Ps.Runspace = $sg.Rs
  [void]$sg.Ps.AddScript($sg.Text).AddArgument($cfg)
  $sg.H = $sg.Ps.BeginInvoke()
  $sg.Phase = 'running'
}
function Complete-SugScan {
  $sg = $script:Sug
  $res = $null
  try {
    $out = $sg.Ps.EndInvoke($sg.H)
    if ($out.Count -gt 0) { $res = $out[$out.Count - 1]; if ($res -is [psobject]) { $res = $res.psobject.BaseObject } }
    foreach ($er in $sg.Ps.Streams.Error) { Write-HubLog ('suggest(bg) error: ' + $er.ToString()) }
  } catch { Write-HubLog ('suggest(bg) failed: ' + $_.Exception.Message) }
  $wall = [long]0; if ($null -ne $sg.Sw) { $wall = $sg.Sw.ElapsedMilliseconds }
  Stop-SugRunspace
  $now = [long][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  if (-not ($res -is [hashtable])) { $sg.Result = @{ Items = @(); Scanned = 0; Candidates = 0; Ms = $wall; Truncated = $false; At = $now; Failed = $true }; return }
  foreach ($nt in @($res.Notes)) { Write-HubLog ('suggest(bg): ' + $nt) }
  $sg.Result = @{ Items = @($res.Items); Scanned = [int]$res.Scanned; Candidates = [int]$res.Candidates; Ms = [long]$res.Ms; Truncated = [bool]$res.Truncated; At = $now; Failed = $false }
  Write-HubLog ("suggest(bg/$($sg.Why)): $($res.Scanned) dirs, $($res.Candidates) candidates, $(@($res.Items).Count) usable, scan $($res.Ms)ms, wall ${wall}ms, truncated=$($res.Truncated)")
  Initialize-Extra
  if ($script:ExtraAuto) { Invoke-AutoAdd }
}
# ชื่อป้ายของบอทที่เพิ่มเอง: แบบเดียวกับ Get-ExtraLabel · ชนกับป้ายที่มีอยู่ (เช่น my-bot\chrome-profile กับ my-bot\chrome-profile-2)
#  → "<แม่>/<ชื่อโฟลเดอร์>" · ยังชน → เติม " 2", " 3" … (ผู้ใช้แก้ป้ายเองได้ทีหลัง)
function Get-AutoLabel([string]$full) {
  $taken = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($x in $script:Extra) { [void]$taken.Add(([string]$x.label).Trim()) }
  $lb = Get-ExtraLabel $full
  if (-not $taken.Contains($lb)) { return $lb }
  $leaf = [IO.Path]::GetFileName($full); $par = [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($full))
  if ($leaf -ine $lb -and $par) { $lb = $par + '/' + $leaf }
  if ($lb.Length -gt 40) { $lb = $lb.Substring(0, 40) }
  $base = $lb; $n = 2
  while ($taken.Contains($lb) -and $n -lt 100) { $sfx = ' ' + $n; $lb = $base.Substring(0, [Math]::Min($base.Length, 40 - $sfx.Length)) + $sfx; $n++ }
  return $lb
}
# เพิ่มทุกโฟลเดอร์ที่ค้นเจอ (ยังไม่อยู่ในทะเบียน · ไม่อยู่ในรายการข้าม) · ครบ 20 = ข้ามที่เหลือ (log)
function Invoke-AutoAdd {
  $sg = $script:Sug
  $added = [System.Collections.Generic.List[string]]::new(); $capSkip = 0
  foreach ($it in $sg.Result.Items) {
    $full = [string]$it.Path
    if (Test-ProtectedUd $full) { continue }
    $xid = Get-ExtraId $full
    if ($script:ExtraById.ContainsKey($xid) -or (Find-ExtraIgnored $xid) -ge 0) { continue }
    if (-not [IO.Directory]::Exists($full)) { continue }
    if ($script:Extra.Count -ge $script:ExtraMax) { $capSkip++; continue }
    $item = [ordered]@{ id = $xid; label = [string](Get-AutoLabel $full); path = $full; browser = [string]$it.Browser }
    $script:Extra.Add($item); $script:ExtraById[$xid] = $item; $added.Add($xid)
  }
  if ($capSkip -gt 0) { Write-HubLog "auto-add: $capSkip skipped (max $($script:ExtraMax) dirs)" }
  if ($added.Count -eq 0) { return }
  Save-Extra
  Write-HubLog ("auto-add: $($added.Count) added (" + ($added -join ',') + ')')
  if ($null -eq $sg.Notice) { $sg.Notice = [System.Collections.Generic.List[string]]::new() }
  foreach ($a in $added) { if (-not $sg.Notice.Contains($a)) { $sg.Notice.Add($a) } }
}
# แจ้งหน้าเว็บว่า auto-add เพิ่มบอทใหม่ · ส่งครั้งเดียว (ไปกับ boot / profiles / ping / extra-dirs ที่ถามมาก่อน) แล้วล้าง
function Get-BotNotice {
  $sg = $script:Sug
  if ($null -eq $sg.Notice -or $sg.Notice.Count -eq 0) { return $null }
  $ids = $sg.Notice; $sg.Notice = $null
  Initialize-Extra
  $keep = [System.Collections.Generic.List[string]]::new(); $labels = [System.Collections.Generic.List[string]]::new()
  foreach ($nid in $ids) { $x = $script:ExtraById[$nid]; if ($null -ne $x) { $keep.Add($nid); $labels.Add([string]$x.label) } }
  if ($keep.Count -eq 0) { return $null }
  return @{ n = [int]$keep.Count; ids = [string[]]$keep.ToArray(); labels = [string[]]$labels.ToArray(); items = (Get-ExtraOut) }
}
# เรียกจาก loop หลักทุกรอบ · คืนเวลารอ (ms) ของรอบถัดไป
function Invoke-SugIdle {
  $sg = $script:Sug
  if ($sg.Phase -eq 'opening') {
    $st = [string]$sg.Rs.RunspaceStateInfo.State
    if ($st -eq 'Opened') { Invoke-SugBegin; return 100 }
    if ($st -eq 'Broken' -or $st -eq 'Closed') { Write-HubLog ('suggest: runspace ' + $st + ' ' + $sg.Rs.RunspaceStateInfo.Reason); Stop-SugRunspace; return 1000 }
    return 50
  }
  if ($sg.Phase -eq 'running') {
    if ($sg.H.IsCompleted) { Complete-SugScan; return 50 }
    return 100
  }
  if (-not $sg.InitDone -and $script:T0.ElapsedMilliseconds -ge $script:SugInitialMs) { $sg.InitDone = $true; Request-SugScan 'start' $true }
  if ($null -ne $sg.Want) { Start-SugScan; return 50 }
  return 1000
}
# GET /api/extra-dirs/suggest[?fresh=1] — ผลล่าสุดจากการค้นเบื้องหลัง · ยังไม่มี/fresh เก่ากว่า 10 วิ = เริ่มค้น → { pending:true } (หน้าเว็บถามซ้ำ)
function Get-SuggestResp($req) {
  $fresh = [regex]::IsMatch([string]$req.Raw, '[?&]fresh=1(?:&|#|\z)')
  $sg = $script:Sug
  if ($sg.Phase -eq 'idle' -and $null -eq $sg.Want) {
    $age = [long]::MaxValue
    if ($null -ne $sg.Result) { $age = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [long]$sg.Result.At }
    if ($null -eq $sg.Result -or ($fresh -and $age -gt $script:SugFreshMs)) { Request-SugScan 'manual' $false }
  }
  if ($sg.Phase -ne 'idle' -or $null -ne $sg.Want) { return (New-ExtraResp ([ordered]@{ pending = $true })) }
  Initialize-Extra
  $list = [System.Collections.Generic.List[object]]::new()
  foreach ($it in $sg.Result.Items) {
    if ($list.Count -ge $script:SugMaxShow) { break }
    $full = [string]$it.Path; $xid = Get-ExtraId $full
    $list.Add([ordered]@{
        id = $xid; path = $full; display = [string](Get-DisplayPath $full); browser = [string]$it.Browser; label = [string](Get-ExtraLabel $full)
        profiles = [int]$it.N; names = [string[]]$it.Names; modified = [long]$it.Mtime; running = [bool]$it.Running
        added = [bool]$script:ExtraById.ContainsKey($xid); ignored = [bool]((Find-ExtraIgnored $xid) -ge 0)
      })
  }
  $r = $sg.Result
  return (New-ExtraResp ([ordered]@{ pending = $false; sug = [ordered]@{ items = $list.ToArray(); scanned = [int]$r.Scanned; candidates = [int]$r.Candidates; ms = [long]$r.Ms; truncated = [bool]$r.Truncated; failed = [bool]$r.Failed; at = [long]$r.At } }))
}

# คืน @{ M; Entries; Dirs; UserData } หรือ $null ถ้าไม่มี Local State
# แคช 2 ชั้น: หน่วยความจำ + cache.json · คีย์ = path + LastWriteTimeUtc (+ขนาด) — ไม่เปลี่ยน = ไม่ parse ซ้ำ
# $bn = แหล่งโปรไฟล์ (source key): 'chrome' / 'edge' (โฟลเดอร์หลัก) หรือ '<browser>@<id>' (โฟลเดอร์เพิ่มเติม/บอท · DESIGN §21)
function Get-LocalState([string]$bn) {
  $b = Resolve-Source $bn
  if ($null -eq $b) { return $null }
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
        if (-not $gaia -and $b.Bn -eq 'edge') { $gaia = ([string]$p['edge_account_first_name'] + ' ' + [string]$p['edge_account_last_name']).Trim() }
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
  foreach ($sk in (Get-SourceKeys)) {
    $ls = $null
    try { $ls = Get-LocalState $sk } catch { Write-HubLog ("local state $sk failed: " + $_.Exception.Message) }
    if ($null -eq $ls) { continue }
    $srcInfo = Resolve-Source $sk
    [void]$sig.Append($sk).Append('=').Append($ls.M).Append(';')
    if ($null -ne $srcInfo.Src) { [void]$sig.Append($srcInfo.Src.label).Append(';') }
    foreach ($e in $ls.Entries) {
      if ($null -ne $srcInfo.Src -and -not (Test-SafeDirName ([string]$e['dir']))) { continue }   # โฟลเดอร์บอท: key แปลก = ข้าม
      $pp = [IO.Path]::Combine($ls.UserData, [string]$e['dir'], 'Preferences')
      $fi = [System.IO.FileInfo]::new($pp)
      $pm = ''
      if ($fi.Exists) { $pm = [string]$fi.LastWriteTimeUtc.Ticks + ':' + $fi.Length }
      [void]$sig.Append($pm).Append(';')
      $work.Add(@($sk, $e, $pp, $pm, $srcInfo))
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
    $si = $w[4]
    $po = [ordered]@{
      key = "$bn|$dir"; browser = [string]$si.Bn; dir = $dir; name = [string]$e['name']; color = [string]$e['color']
      lastUsed = [long]$e['lastUsed']; autoEmails = $emails.ToArray(); gaiaName = [string]$e['gaiaName']
    }
    # โปรไฟล์จากโฟลเดอร์เพิ่มเติม/บอท (§21): key = "<browser>@<id>|<dir>" · UI ใช้ src ทำป้าย 🤖
    if ($null -ne $si.Src) { $po.src = [ordered]@{ id = [string]$si.Src.id; label = [string]$si.Src.label } }
    $out.Add($po)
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
  [void]$sb.Append(',"extraDirs":').Append($script:Js.Serialize((Get-ExtraOut)))
  $bnt = Get-BotNotice
  if ($null -ne $bnt) { [void]$sb.Append(',"botNotice":').Append($script:Js.Serialize($bnt)) }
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

# ตรวจ { browser, dir, src? } (DESIGN §4, §21) → @{ Obj; Bn; Dir; Src } หรือ @{ Resp = <400> }
# src = id ของโฟลเดอร์บอท (§21) · ยอมรับเฉพาะ $allowExtra (เปิดโปรไฟล์) — ลบโปรไฟล์/ลบรหัส/หน้าตั้งค่า ห้ามแตะโฟลเดอร์บอท
function Read-ProfileTarget($req, [bool]$allowExtra) {
  $j = Read-BodyJson $req
  if (-not $j.Ok) { return @{ Resp = (New-ErrResp 400 $j.Err) } }
  $o = $j.Obj
  if (-not ($o -is [Collections.IDictionary])) { return @{ Resp = (New-ErrResp 400 'ต้องเป็น object') } }
  $bn = $o['browser']; $dir = $o['dir']; $src = $o['src']
  if (-not ($bn -is [string]) -or ($bn -cne 'chrome' -and $bn -cne 'edge')) { return @{ Resp = (New-ErrResp 400 'browser ต้องเป็น chrome หรือ edge') } }
  if (-not ($dir -is [string]) -or $dir.Length -eq 0 -or $dir.Length -gt 100 -or $dir.Contains('"') -or $dir.StartsWith('-')) { return @{ Resp = (New-ErrResp 400 'dir ไม่ถูกต้อง') } }
  $sk = [string]$bn; $srcItem = $null
  if ($null -ne $src) {
    if (-not $allowExtra) { return @{ Resp = (New-ErrResp 400 'โปรไฟล์ของบอท/โฟลเดอร์อื่น ทำแบบนี้จาก WCR Hub ไม่ได้ (เปิดได้อย่างเดียว)') } }
    if (-not ($src -is [string]) -or -not [regex]::IsMatch($src, $script:ExtraIdRx)) { return @{ Resp = (New-ErrResp 400 'src ไม่ถูกต้อง') } }
    $sk = [string]$bn + '@' + $src
    $si = Resolve-Source $sk
    if ($null -eq $si) { return @{ Resp = (New-ErrResp 400 'ไม่พบโฟลเดอร์นี้ในรายการ (หรือ browser ไม่ตรง)') } }
    if (-not (Test-SafeDirName $dir)) { return @{ Resp = (New-ErrResp 400 'dir ไม่ถูกต้อง') } }
    $srcItem = $si.Src
  }
  $ls = Get-LocalState $sk
  if ($null -eq $ls -or -not $ls.Dirs.Contains($dir)) { return @{ Resp = (New-ErrResp 400 'ไม่พบโปรไฟล์นี้'); Bn = [string]$bn; NotFound = ($null -eq $srcItem) } }
  return @{ Obj = $o; Bn = [string]$bn; Dir = [string]$dir; Src = $srcItem }
}

function Invoke-Open($req) {
  $t = Read-ProfileTarget $req $true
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
  $what = "open $bn|$dir"
  if ($null -ne $t.Src) {
    # โฟลเดอร์บอท (§21): path มาจากทะเบียนที่ server ตรวจแล้ว (ไม่มี " · ไม่มี \ ท้าย) · ไม่ใช่จาก body
    $argList.Add('--user-data-dir="' + [string]$t.Src.path + '"')
    $what = "open $bn@$($t.Src.id)|$dir"
  } else {
    $argList.AddRange((Get-UdArgs $bn))
  }
  $argList.Add('--profile-directory="' + $dir + '"')
  foreach ($u in $ul) { $argList.Add('"' + $u + '"') }
  $arr = $argList.ToArray()
  [void](Invoke-Launch $exe $arr $what)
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
  $argList.AddRange((Get-UdArgs $bn))
  $argList.Add('--profile-directory="' + $dir + '"')
  if ($script:SettingsOnCmdLine) { $argList.Add('"' + $page + '"') }
  $arr = $argList.ToArray()
  [void](Invoke-Launch $exe $arr "open-settings $bn|$dir")
  return (New-LaunchResp $exe $arr ([ordered]@{ page = $page; direct = [bool]$script:SettingsOnCmdLine }))
}

# สร้างโปรไฟล์ใหม่ (DESIGN §13 + §18)
#  { browser, name, color? }  → "named": จองโฟลเดอร์ Profile N ใหม่ + เขียน Preferences ตั้งชื่อ/สีไว้ก่อน แล้วเปิด
#                                ทดลองแล้ว Chrome 158 / Edge 159 รับชื่อ+สีจาก Preferences ตอนโหลดโปรไฟล์ที่ยังไม่อยู่ใน Local State
#                                (ทั้งตอน browser ปิดอยู่และรันอยู่) → ไม่มี "คนที่ 1" โผล่อีก
#  { browser:"chrome", mode:"picker" } → เปิดหน้า "เลือกโปรไฟล์" ของ Chrome เอง (มีปุ่ม Add → หน้าตั้งชื่อ+ธีมของ Chrome)
#                                ได้เฉพาะ Chrome ที่เปิด "Show on startup" ไว้ (profile.show_picker_on_startup ≠ false) · Edge ไม่มีทางเปิดจาก command line
#  { browser }                  → แบบเดิม (เปิด --profile-directory ว่าง → browser ตั้งชื่อเอง) · เก็บไว้ให้ UI เก่า
$script:NameBad = [regex]::new('[\p{Cc}  ]')
function Get-NextProfileDir([string]$bn) {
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
  # โฟลเดอร์ใน trash ของ hub ก็นับ (กันเลขซ้ำกับโปรไฟล์ที่ลบไปแล้วยังกู้คืนได้)
  if ([IO.Directory]::Exists($script:TrashDir)) {
    foreach ($d in [IO.Directory]::GetDirectories($script:TrashDir, "$bn-Profile_*")) {
      $mm = [regex]::Match([IO.Path]::GetFileName($d), '^[a-z]+-Profile_(\d{1,6})-')
      if ($mm.Success) { $n = [int]$mm.Groups[1].Value; if ($n -gt $max) { $max = $n } }
    }
  }
  return ('Profile ' + ($max + 1))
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
  $mode = $o['mode']
  if ($null -ne $mode -and -not ($mode -is [string] -and ($mode -ceq 'picker' -or $mode -ceq 'named'))) { return (New-ErrResp 400 'mode ต้องเป็น picker หรือ named') }

  if ($mode -ceq 'picker') {
    if ($bn -cne 'chrome') { return (New-ErrResp 400 'Edge ไม่มีหน้าเลือกโปรไฟล์ที่เปิดจากภายนอกได้') }
    # หน้า picker ขึ้นเมื่อเปิด chrome.exe เปล่าๆ (ไม่มี --profile-directory / URL) และ Chrome เปิด "Show on startup" ไว้
    $lsPath = [IO.Path]::Combine($script:Browsers[$bn].UserData, 'Local State')
    $pickerOn = $true
    try { if ([regex]::IsMatch((Read-SharedText $lsPath), '"show_picker_on_startup"\s*:\s*false')) { $pickerOn = $false } } catch { }
    if (-not $pickerOn) {
      Initialize-Json
      return (New-JsonResp 409 ($script:Js.Serialize([ordered]@{ error = 'Chrome ปิด "แสดงหน้าเลือกโปรไฟล์ตอนเปิด" ไว้ → ใช้แบบตั้งชื่อใน WCR Hub แทน'; pickerOff = $true })))
    }
    $arr = [string[]](Get-UdArgs $bn)
    [void](Invoke-Launch $exe $arr "new-profile picker $bn")
    return (New-LaunchResp $exe $arr ([ordered]@{ mode = 'picker' }))
  }

  $name = $o['name']; $color = $o['color']
  if ($null -eq $name -and $mode -cne 'named') {
    # แบบเดิม (ไม่มีชื่อ)
    $dir = Get-NextProfileDir $bn
    $arr = [string[]]((Get-UdArgs $bn) + @('--profile-directory="' + $dir + '"'))
    [void](Invoke-Launch $exe $arr "new-profile $bn|$dir")
    return (New-LaunchResp $exe $arr ([ordered]@{ key = "$bn|$dir"; dir = $dir; mode = 'plain' }))
  }
  if (-not ($name -is [string])) { return (New-ErrResp 400 'ต้องใส่ชื่อโปรไฟล์') }
  $name = $name.Trim()
  if ($name.Length -eq 0 -or $name.Length -gt 60 -or $script:NameBad.IsMatch($name)) { return (New-ErrResp 400 'ชื่อโปรไฟล์ต้องยาว 1–60 ตัว และไม่มีอักขระควบคุม') }
  $argb = $null
  if ($null -ne $color) {
    if (-not ($color -is [string]) -or -not [regex]::IsMatch($color, '^#[0-9a-fA-F]{6}\z')) { return (New-ErrResp 400 'สีต้องเป็น #rrggbb') }
    # สี → int ARGB มีเครื่องหมาย (แบบที่ Chrome/Edge เก็บ)
    $argb = [long](4278190080 + [Convert]::ToInt32($color.Substring(1), 16)) - 4294967296
  }
  $dir = Get-NextProfileDir $bn
  $ud = $script:Browsers[$bn].UserData
  $pdir = [IO.Path]::Combine($ud, $dir)
  $ls = Get-LocalState $bn
  if ([IO.Directory]::Exists($pdir) -or ($null -ne $ls -and $ls.Dirs.Contains($dir))) { return (New-ErrResp 409 'โฟลเดอร์โปรไฟล์ถูกใช้แล้ว ลองใหม่อีกครั้ง') }
  # Preferences ขั้นต่ำ — คีย์ที่ทดลองแล้วว่า browser รับ (ดู DESIGN §18)
  $pref = [ordered]@{ profile = [ordered]@{ name = $name; using_default_name = $false } }
  if ($null -ne $argb) {
    if ($bn -ceq 'chrome') {
      $pref.browser = [ordered]@{ theme = [ordered]@{ user_color2 = $argb; color_variant2 = 1; follows_system_colors = $false } }
      $pref.extensions = [ordered]@{ theme = [ordered]@{ id = 'user_color_theme_id' } }
    } else {
      $pref.autogenerated = [ordered]@{ theme = [ordered]@{ color = $argb } }
      $pref.extensions = [ordered]@{ theme = [ordered]@{ id = 'autogenerated_theme_id' } }
    }
  }
  $prefJson = ConvertTo-HubJson $pref
  $arr = [string[]]((Get-UdArgs $bn) + @('--profile-directory="' + $dir + '"'))
  if ($DryRun) {
    Write-HubLog ("DRYRUN new-profile named $bn|$dir would write " + $pdir + '\Preferences ' + $prefJson)
  } else {
    # สร้างเฉพาะในโฟลเดอร์ใหม่ที่ยังไม่มี · CreateNew = ถ้ามีไฟล์อยู่แล้ว (ชนกันพอดี) ล้มเลย ไม่เขียนทับ
    $dinfo = [IO.Directory]::CreateDirectory($pdir)
    try {
      $fs = [IO.FileStream]::new([IO.Path]::Combine($pdir, 'Preferences'), [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $pb = $script:Utf8.GetBytes($prefJson); $fs.Write($pb, 0, $pb.Length) } finally { $fs.Dispose() }
    } catch {
      Write-HubLog ('new-profile prefs write failed: ' + $_.Exception.Message)
      try { if (@([IO.Directory]::GetFileSystemEntries($pdir)).Count -eq 0) { [IO.Directory]::Delete($pdir) } } catch { }
      return (New-ErrResp 409 'สร้างโฟลเดอร์โปรไฟล์ไม่สำเร็จ ลองใหม่อีกครั้ง')
    }
    Write-HubLog ("new-profile named $bn|$dir prefs written")
  }
  [void](Invoke-Launch $exe $arr "new-profile named $bn|$dir")
  $extra = [ordered]@{ key = "$bn|$dir"; dir = $dir; name = $name; mode = 'named' }
  if ($null -ne $color) { $extra.color = $color.ToLowerInvariant() }
  if ($DryRun) { $extra.prefs = $prefJson }
  return (New-LaunchResp $exe $arr $extra)
}

# =====================================================================
#  ลบ / กู้คืนโปรไฟล์ (DESIGN §18) — ทำได้เฉพาะตอน browser นั้น "ปิดสนิท"
#  Chrome/Edge ถือ Local State ไว้ในหน่วยความจำแล้วเขียนทับตอนรัน → แก้ตอนรัน = ถูกเขียนทับ/พัง
# =====================================================================
$script:TrashDir = [IO.Path]::Combine($DataRoot, 'trash')
$script:TrashIdRx = '^(pw-|bot-)?(chrome|edge)-[A-Za-z0-9_.-]{1,80}-\d{8}-\d{6}(-\d{1,3})?\z'   # pw- = สำรองไฟล์รหัสที่เซฟ (ข้อ 20) · bot- = โฟลเดอร์บอททั้งก้อน (ข้อ 21)
$script:TrashDays = 30
$script:PwTrashDays = 7     # สำรองรหัสที่เซฟ (มีรหัสที่เข้ารหัสอยู่ข้างใน) → เก็บสั้นกว่า
function Get-TrashDays($m, [string]$tid) { if ($tid.StartsWith('pw-') -or ($m -is [Collections.IDictionary] -and [string]$m['kind'] -ceq 'pw')) { return $script:PwTrashDays }; return $script:TrashDays }
$script:ProcName = @{ chrome = 'chrome'; edge = 'msedge' }
$script:MgmtLoaded = $false

function New-JsonObjResp([int]$status, $obj) { return (New-JsonResp $status (ConvertTo-HubJson $obj)) }

# ค่า --user-data-dir จาก command line (รองรับ --user-data-dir="x y" · "--user-data-dir=x y" · --user-data-dir=x)
function Get-UdFromCmd([string]$cmd) {
  $i = $cmd.IndexOf('--user-data-dir=', [StringComparison]::OrdinalIgnoreCase)
  if ($i -lt 0) { return $null }
  $s = $i + 16
  if ($i -gt 0 -and $cmd[$i - 1] -eq '"') { $e = $cmd.IndexOf('"', $s); if ($e -lt 0) { $e = $cmd.Length }; return $cmd.Substring($s, $e - $s) }
  if ($s -lt $cmd.Length -and $cmd[$s] -eq '"') { $e = $cmd.IndexOf('"', $s + 1); if ($e -lt 0) { $e = $cmd.Length }; return $cmd.Substring($s + 1, $e - $s - 1) }
  $e = $cmd.IndexOf(' ', $s); if ($e -lt 0) { $e = $cmd.Length }
  return $cmd.Substring($s, $e - $s)
}
function Test-SamePath([string]$a, [string]$b) {
  try { $a = [IO.Path]::GetFullPath($a.Trim()).TrimEnd('\') } catch { return $false }
  return [string]::Equals($a, $b.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
}
# pid ของ process หลัก (ไม่มี --type=) ที่ใช้ user-data-dir เดียวกับที่ hub ดูแล
# ไม่สน process ที่ใช้ user-data-dir อื่น (บอท · หน้าต่าง WCR Hub) · msedgewebview2 ชื่อไม่ตรงอยู่แล้ว
# อ่าน command line ไม่ได้ (สิทธิ์ต่าง) → ถือว่ารันอยู่ (ปลอดภัยไว้ก่อน)
function Get-BrowserMainPids([string]$bn) {
  $name = $script:ProcName[$bn]
  $ps = [Diagnostics.Process]::GetProcessesByName($name)
  $cnt = $ps.Count
  foreach ($p in $ps) { $p.Dispose() }
  if ($cnt -eq 0) { return , ([int[]]@()) }
  if (-not $script:MgmtLoaded) { [void][Reflection.Assembly]::Load('System.Management, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a'); $script:MgmtLoaded = $true }
  $ud = [string]$script:Browsers[$bn].UserData; $def = [string]$script:DefaultUd[$bn]
  $out = [System.Collections.Generic.List[int]]::new()
  $q = [System.Management.ManagementObjectSearcher]::new("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='$name.exe'")
  try {
    foreach ($mo in $q.Get()) {
      $cmd = [string]$mo['CommandLine']; $procId = [int]$mo['ProcessId']
      $mo.Dispose()
      if (-not $cmd) { $out.Add($procId); continue }
      if ($cmd.IndexOf(' --type=', [StringComparison]::OrdinalIgnoreCase) -ge 0) { continue }
      $u = Get-UdFromCmd $cmd
      if ($null -eq $u) { if ([string]::Equals($def, $ud, [StringComparison]::OrdinalIgnoreCase)) { $out.Add($procId) } }
      elseif (Test-SamePath $u $ud) { $out.Add($procId) }
    }
  } finally { $q.Dispose() }
  return , ($out.ToArray())
}
function Test-BrowserRunning([string]$bn) { return ((Get-BrowserMainPids $bn).Count -gt 0) }
function New-RunningResp([string]$bn) {
  $label = 'Chrome'; if ($bn -ceq 'edge') { $label = 'Edge' }
  return (New-JsonObjResp 409 ([ordered]@{ error = "ปิด $label ทุกหน้าต่างก่อน แล้วลองอีกครั้ง"; running = $true; browser = $bn }))
}

# dir ต้องเป็นชื่อโฟลเดอร์ชั้นเดียวใต้ User Data (กัน path หลุด แม้ key จะมาจาก Local State)
function Test-SafeDirName([string]$dir) {
  if (-not $dir -or $dir.Length -gt 100 -or $dir -eq '.' -or $dir -eq '..') { return $false }
  if ($dir.IndexOfAny([char[]]'\/:*?"<>|') -ge 0 -or $script:NameBad.IsMatch($dir)) { return $false }
  return $true
}

function Read-LocalStateObj([string]$bn) {
  $path = [IO.Path]::Combine($script:Browsers[$bn].UserData, 'Local State')
  if (-not [IO.File]::Exists($path)) { throw 'ไม่พบ Local State' }
  Initialize-Json
  $o = $script:Js.DeserializeObject((Read-SharedText $path))
  if (-not ($o -is [Collections.IDictionary]) -or -not ($o['profile'] -is [Collections.IDictionary]) -or -not ($o['profile']['info_cache'] -is [Collections.IDictionary])) { throw 'Local State รูปแบบไม่ถูกต้อง' }
  return @{ Path = $path; Obj = $o }
}
# เขียน Local State แบบ atomic (UTF-8 ไม่มี BOM) · ตรวจว่า parse กลับได้ก่อนเขียน
function Write-LocalStateObj([string]$path, $obj) {
  $json = $script:Js.Serialize($obj)
  $chk = $script:Js.DeserializeObject($json)
  if (-not ($chk['profile']['info_cache'] -is [Collections.IDictionary])) { throw 'serialize Local State ผิดพลาด' }
  $tmp = $path + '.wcrhub-tmp'
  [IO.File]::WriteAllText($tmp, $json, $script:Utf8)
  try { [IO.File]::Replace($tmp, $path, [NullString]::Value) }
  catch { [IO.File]::Copy($tmp, $path, $true); [IO.File]::Delete($tmp) }
}
function Get-ArrayWithout($arr, [string]$v) {
  $l = [System.Collections.Generic.List[object]]::new()
  if ($arr -is [Collections.IList] -and -not ($arr -is [string])) { foreach ($x in $arr) { if (-not ($x -is [string] -and $x -ceq $v)) { $l.Add($x) } } }
  return , ($l.ToArray())
}
function Get-DirStats([string]$d) {
  $n = 0; [long]$sz = 0
  foreach ($f in [IO.Directory]::EnumerateFiles($d, '*', [IO.SearchOption]::AllDirectories)) { $n++; $sz += ([IO.FileInfo]::new($f)).Length }
  return @{ N = $n; S = $sz }
}
# ย้ายโฟลเดอร์ (ไดรฟ์เดียวกัน = rename ทันที) · ข้ามไดรฟ์ = คัดลอก → เทียบจำนวนไฟล์+ขนาด → ค่อยลบต้นทาง
function Move-DirSafe([string]$src, [string]$dst) {
  $sr = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($src)); $dr = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($dst))
  if ([string]::Equals($sr, $dr, [StringComparison]::OrdinalIgnoreCase)) { [IO.Directory]::Move($src, $dst); return 'move' }
  $a = Get-DirStats $src
  foreach ($d in [IO.Directory]::GetDirectories($src, '*', [IO.SearchOption]::AllDirectories)) { [void][IO.Directory]::CreateDirectory($dst + $d.Substring($src.Length)) }
  [void][IO.Directory]::CreateDirectory($dst)
  foreach ($f in [IO.Directory]::GetFiles($src, '*', [IO.SearchOption]::AllDirectories)) { [IO.File]::Copy($f, $dst + $f.Substring($src.Length), $false) }
  $b = Get-DirStats $dst
  if ($a.N -ne $b.N -or $a.S -ne $b.S) { try { [IO.Directory]::Delete($dst, $true) } catch { }; throw "คัดลอกไม่ครบ ($($a.N)/$($a.S) → $($b.N)/$($b.S))" }
  [IO.Directory]::Delete($src, $true)
  return 'copy'
}

function Get-DataObj {
  Initialize-Json
  $o = $script:Js.DeserializeObject((Get-DataText))
  if (-not ($o -is [Collections.IDictionary])) { $o = $script:Js.DeserializeObject($script:DefaultData) }
  if (-not ($o['profiles'] -is [Collections.IDictionary])) { $o['profiles'] = $script:DictType::new() }
  return $o
}

# POST /api/delete-profile { browser, dir, force? }
function Invoke-DeleteProfile($req) {
  $t = Read-ProfileTarget $req
  if ($t.Resp) {
    # โปรไฟล์ที่เพิ่งสร้างตอน browser รันอยู่ยังไม่ถูกเขียนลง Local State → ตอบว่า "ปิด browser ก่อน" แทน "ไม่พบ"
    if ($t.NotFound -and (Test-BrowserRunning $t.Bn)) { return (New-RunningResp $t.Bn) }
    return $t.Resp
  }
  $bn = $t.Bn; $dir = $t.Dir; $key = "$bn|$dir"
  if (-not (Test-SafeDirName $dir)) { return (New-ErrResp 400 'dir ไม่ถูกต้อง') }
  $ud = [string]$script:Browsers[$bn].UserData
  $pdir = [IO.Path]::Combine($ud, $dir)
  if (-not [string]::Equals([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($pdir)), $ud, [StringComparison]::OrdinalIgnoreCase)) { return (New-ErrResp 400 'dir ไม่ถูกต้อง') }
  # Default = โปรไฟล์แรกของ browser มักมีข้อมูลหลัก → ต้องส่ง force:true มาด้วย (UI เตือนหนักกว่า)
  if ($dir -ceq 'Default' -and -not ($t.Obj['force'] -is [bool] -and $t.Obj['force'])) {
    return (New-JsonObjResp 409 ([ordered]@{ error = 'นี่คือโปรไฟล์หลัก (Default) ของ browser — ยืนยันอีกครั้งถ้าจะลบจริง'; needForce = $true }))
  }
  if (Test-BrowserRunning $bn) { return (New-RunningResp $bn) }
  $ls = Read-LocalStateObj $bn
  $ic = $ls.Obj['profile']['info_cache']
  if (-not $ic.ContainsKey($dir)) { return (New-ErrResp 400 'ไม่พบโปรไฟล์นี้') }
  if ($ic.Count -le 1) { return (New-ErrResp 400 'ลบโปรไฟล์สุดท้ายของ browser ไม่ได้') }

  $stamp = [DateTime]::Now.ToString('yyyyMMdd-HHmmss')
  $safe = [regex]::Replace($dir, '[^A-Za-z0-9_.-]', '_'); if ($safe.Length -gt 60) { $safe = $safe.Substring(0, 60) }
  $tid = "$bn-$safe-$stamp"; $k = 1
  while ([IO.Directory]::Exists([IO.Path]::Combine($script:TrashDir, $tid))) { $k++; $tid = "$bn-$safe-$stamp-$k" }
  $tpath = [IO.Path]::Combine($script:TrashDir, $tid)
  $hasFolder = [IO.Directory]::Exists($pdir)

  $prof = $ls.Obj['profile']
  $order = $prof['profiles_order']; $orderIdx = -1
  if ($order -is [Collections.IList]) { for ($i = 0; $i -lt $order.Count; $i++) { if ([string]$order[$i] -ceq $dir) { $orderIdx = $i; break } } }
  $entry = $ic[$dir]
  $data = Get-DataObj
  $notes = $null
  if ($data['profiles'].ContainsKey($key)) { $notes = $data['profiles'][$key] }

  if ($DryRun) {
    Write-HubLog ("DRYRUN delete-profile $key → $tpath (folder=$hasFolder)")
    return (New-JsonObjResp 200 ([ordered]@{ ok = $true; dryRun = $true; key = $key; trashId = $tid; trashPath = $tpath; moveFrom = $pdir; folder = $hasFolder; hubNotes = ($null -ne $notes) }))
  }

  [void][IO.Directory]::CreateDirectory($tpath)
  # 1) สำรอง Local State ทั้งไฟล์ (ไบต์ต่อไบต์) + meta สำหรับกู้คืน
  [IO.File]::Copy($ls.Path, [IO.Path]::Combine($tpath, 'LocalState.json'), $false)
  $meta = [ordered]@{
    v = 1; trashId = $tid; browser = $bn; dir = $dir; key = $key; name = [string]$entry['name']
    deletedAt = [long]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()); userData = $ud
    folder = $hasFolder; orderIndex = $orderIdx; wasLastUsed = ([string]$prof['last_used'] -ceq $dir)
    infoCache = $entry; hubNotes = $notes
  }
  Write-AtomicText ([IO.Path]::Combine($tpath, 'meta.json')) (ConvertTo-HubJson $meta) $false
  # 2) ย้ายโฟลเดอร์โปรไฟล์ (ก่อนแก้ Local State · ย้ายไม่ได้ = ยังไม่มีอะไรเปลี่ยน)
  $how = 'none'
  if ($hasFolder) {
    if (Test-BrowserRunning $bn) { [IO.Directory]::Delete($tpath, $true); return (New-RunningResp $bn) }
    try { $how = Move-DirSafe $pdir ([IO.Path]::Combine($tpath, 'profile')) }
    catch {
      Write-HubLog ("delete-profile move failed $key : " + $_.Exception.Message)
      try { [IO.Directory]::Delete($tpath, $true) } catch { }
      return (New-ErrResp 409 'ย้ายโฟลเดอร์โปรไฟล์ไม่ได้ (มีโปรแกรมเปิดไฟล์อยู่?) — ปิด browser แล้วลองใหม่')
    }
  }
  # 3) แก้ Local State: เอา key ออกจาก info_cache / profiles_order / last_active_profiles · last_used ชี้ไปโปรไฟล์อื่น
  try {
    [void]$ic.Remove($dir)
    if ($prof.ContainsKey('profiles_order')) { $prof['profiles_order'] = Get-ArrayWithout $prof['profiles_order'] $dir }
    if ($prof.ContainsKey('last_active_profiles')) { $prof['last_active_profiles'] = Get-ArrayWithout $prof['last_active_profiles'] $dir }
    $vg = $ls.Obj['variations_google_groups']
    if ($vg -is [Collections.IDictionary] -and $vg.ContainsKey($dir)) { [void]$vg.Remove($dir) }
    if ([string]$prof['last_used'] -ceq $dir) {
      $nu = $null
      foreach ($x in @($prof['profiles_order'])) { if ($x -is [string] -and $ic.ContainsKey($x)) { $nu = $x; break } }
      if (-not $nu) { foreach ($x in $ic.Keys) { $nu = [string]$x; break } }
      $prof['last_used'] = $nu
    }
    Write-LocalStateObj $ls.Path $ls.Obj
  } catch {
    Write-HubLog ("delete-profile local state failed $key : " + $_.Exception.Message + ' → rollback')
    if ($how -ne 'none') { try { [void](Move-DirSafe ([IO.Path]::Combine($tpath, 'profile')) $pdir) } catch { Write-HubLog ('ROLLBACK FAILED: ' + $_.Exception.Message) } }
    try { [IO.File]::Copy([IO.Path]::Combine($tpath, 'LocalState.json'), $ls.Path, $true) } catch { }
    return (New-ErrResp 500 'แก้ Local State ไม่สำเร็จ — คืนค่าเดิมแล้ว')
  }
  # 4) โน้ตของ hub (profiles.json) — เก็บไว้ใน meta แล้ว เอาออกจากไฟล์
  if ($null -ne $notes) {
    [void]$data['profiles'].Remove($key)
    Write-AtomicText ([IO.Path]::Combine($DataRoot, 'profiles.json')) (ConvertTo-HubJson $data) $true
  }
  Write-HubLog ("delete-profile $key → trash $tid ($how)")
  return (New-JsonObjResp 200 ([ordered]@{ ok = $true; key = $key; trashId = $tid; trashPath = $tpath }))
}

function Read-TrashMeta([string]$tid) {
  if (-not ($tid -is [string]) -or -not [regex]::IsMatch($tid, $script:TrashIdRx)) { return $null }
  $tp = [IO.Path]::Combine($script:TrashDir, $tid)
  $mp = [IO.Path]::Combine($tp, 'meta.json')
  if (-not [IO.File]::Exists($mp)) { return $null }
  Initialize-Json
  try { $m = $script:Js.DeserializeObject((Read-SharedText $mp)) } catch { return $null }
  if (-not ($m -is [Collections.IDictionary])) { return $null }
  return @{ Path = $tp; M = $m }
}

# POST /api/restore-profile { trashId }
function Invoke-RestoreProfile($req) {
  $j = Read-BodyJson $req
  if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
  if (-not ($j.Obj -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
  $tm = Read-TrashMeta $j.Obj['trashId']
  if ($null -eq $tm) { return (New-ErrResp 404 'ไม่พบรายการในถังขยะ') }
  $m = $tm.M
  if ([string]$m['kind'] -ceq 'pw') { return (Invoke-RestorePasswords $tm) }   # รายการรหัสที่เซฟ (ข้อ 20)
  if ([string]$m['kind'] -ceq 'bot') { return (Invoke-RestoreBot $tm) }       # โฟลเดอร์บอททั้งก้อน (ข้อ 21)
  $bn = [string]$m['browser']; $dir = [string]$m['dir']; $key = "$bn|$dir"
  if (($bn -cne 'chrome' -and $bn -cne 'edge') -or -not (Test-SafeDirName $dir) -or -not ($m['infoCache'] -is [Collections.IDictionary])) { return (New-ErrResp 400 'ข้อมูลในถังขยะเสีย') }
  $ud = [string]$script:Browsers[$bn].UserData
  if (-not [string]::Equals([string]$m['userData'], $ud, [StringComparison]::OrdinalIgnoreCase)) { return (New-ErrResp 409 'รายการนี้มาจากที่เก็บข้อมูล browser อื่น กู้คืนที่นี่ไม่ได้') }
  $pdir = [IO.Path]::Combine($ud, $dir)
  $src = [IO.Path]::Combine($tm.Path, 'profile')
  $hasFolder = [IO.Directory]::Exists($src)
  if (Test-BrowserRunning $bn) { return (New-RunningResp $bn) }
  $ls = Read-LocalStateObj $bn
  $ic = $ls.Obj['profile']['info_cache']
  if ($ic.ContainsKey($dir) -or [IO.Directory]::Exists($pdir)) { return (New-ErrResp 409 "มีโปรไฟล์โฟลเดอร์ '$dir' อยู่แล้ว กู้คืนทับไม่ได้") }
  if ($DryRun) {
    Write-HubLog ("DRYRUN restore-profile $key from " + $tm.Path)
    return (New-JsonObjResp 200 ([ordered]@{ ok = $true; dryRun = $true; key = $key; dir = $dir; moveFrom = $src; moveTo = $pdir; folder = $hasFolder }))
  }
  $how = 'none'
  if ($hasFolder) {
    try { $how = Move-DirSafe $src $pdir }
    catch { Write-HubLog ("restore move failed $key : " + $_.Exception.Message); return (New-ErrResp 409 'ย้ายโฟลเดอร์กลับไม่ได้ — ลองใหม่อีกครั้ง') }
  }
  try {
    $prof = $ls.Obj['profile']
    $ic[$dir] = $m['infoCache']
    $ord = [System.Collections.Generic.List[object]]::new()
    if ($prof['profiles_order'] -is [Collections.IList]) { foreach ($x in $prof['profiles_order']) { if (-not ($x -is [string] -and $x -ceq $dir)) { $ord.Add($x) } } }
    $at = -1; try { $at = [int]$m['orderIndex'] } catch { }
    if ($at -lt 0 -or $at -gt $ord.Count) { $at = $ord.Count }
    $ord.Insert($at, $dir)
    $prof['profiles_order'] = $ord.ToArray()
    Write-LocalStateObj $ls.Path $ls.Obj
  } catch {
    Write-HubLog ("restore local state failed $key : " + $_.Exception.Message + ' → rollback')
    if ($how -ne 'none') { try { [void](Move-DirSafe $pdir $src) } catch { Write-HubLog ('ROLLBACK FAILED: ' + $_.Exception.Message) } }
    return (New-ErrResp 500 'แก้ Local State ไม่สำเร็จ — คืนค่าเดิมแล้ว')
  }
  $notes = $m['hubNotes']
  if ($notes -is [Collections.IDictionary]) {
    $data = Get-DataObj
    if (-not $data['profiles'].ContainsKey($key)) {
      $data['profiles'][$key] = $notes
      Write-AtomicText ([IO.Path]::Combine($DataRoot, 'profiles.json')) (ConvertTo-HubJson $data) $true
    }
  }
  try { [IO.Directory]::Delete($tm.Path, $true) } catch { Write-HubLog ('trash item delete failed: ' + $_.Exception.Message) }
  Write-HubLog ("restore-profile $key ($how)")
  return (New-JsonObjResp 200 ([ordered]@{ ok = $true; key = $key; dir = $dir }))
}

# =====================================================================
#  ลบโฟลเดอร์บอททั้งก้อน (DESIGN §21) — บอทที่สร้างผิด · ย้าย user-data-dir ทั้งโฟลเดอร์ลงถังขยะของ hub (30 วัน · กู้คืนได้)
#  path มาจากทะเบียนเท่านั้น (body ส่งแค่ id) · โฟลเดอร์หลัก Chrome/Edge / ใต้ data\ / โฟลเดอร์ที่ครอบ hub/โฟลเดอร์หลัก = ไม่ยอม
#  ไม่ยอมตอนมี chrome.exe/msedge.exe ตัวหลัก (ไม่มี --type=) ที่ใช้ --user-data-dir นี้รันอยู่ · อ่าน command line ไม่ได้ = ถือว่าใช้อยู่
# =====================================================================
function Test-CmdUsesUd([string]$cmd, [string]$full) {
  if (-not $cmd) { return $true }
  if ($cmd.IndexOf(' --type=', [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $false }
  $u = Get-UdFromCmd $cmd
  if ($null -eq $u) { return $false }
  return (Test-SamePath $u $full)
}
function Test-UdInUse([string]$full) {
  foreach ($bn in @('chrome', 'edge')) {
    $name = $script:ProcName[$bn]
    $procs = [Diagnostics.Process]::GetProcessesByName($name); $cnt = $procs.Count; foreach ($p in $procs) { $p.Dispose() }
    if ($cnt -eq 0) { continue }
    if (-not $script:MgmtLoaded) { [void][Reflection.Assembly]::Load('System.Management, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a'); $script:MgmtLoaded = $true }
    $q = [System.Management.ManagementObjectSearcher]::new("SELECT CommandLine FROM Win32_Process WHERE Name='$name.exe'")
    try {
      foreach ($mo in $q.Get()) {
        $cmd = [string]$mo['CommandLine']; $mo.Dispose()
        if (Test-CmdUsesUd $cmd $full) { return $true }
      }
    } finally { $q.Dispose() }
  }
  return $false
}
# โฟลเดอร์ที่ห้ามย้ายทั้งก้อน: โฟลเดอร์หลัก/ใต้ data\ (Test-ProtectedUd) + โฟลเดอร์ที่ครอบ hub/โฟลเดอร์หลัก/LOCALAPPDATA/USERPROFILE + ตื้นกว่า 2 ชั้น
function Test-BotDirUnsafe([string]$full) {
  if (Test-ProtectedUd $full) { return $true }
  if ($full.Split([char[]]@([char]'\'), [StringSplitOptions]::RemoveEmptyEntries).Count -lt 3) { return $true }
  foreach ($d in @($DataRoot, $AppRoot, $script:DefaultUd.chrome, $script:DefaultUd.edge, $script:Browsers.chrome.UserData, $script:Browsers.edge.UserData, $env:LOCALAPPDATA, $env:USERPROFILE, $env:APPDATA)) {
    if ($d -and (Test-UnderPath ([string]$d).TrimEnd('\') $full)) { return $true }
  }
  return $false
}
function New-BotRunningResp($x) {
  return (New-JsonObjResp 409 ([ordered]@{ error = 'มี Chrome/Edge ของบอทนี้เปิดอยู่ — ปิดทุกหน้าต่างของบอทนี้ก่อน แล้วลองอีกครั้ง'; running = $true; browser = [string]$x.browser }))
}
# POST /api/delete-bot { id } → { ok, trashId, items, auto, ignored }
function Invoke-DeleteBot($req) {
  $j = Read-BodyJson $req
  if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
  if (-not ($j.Obj -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
  $xid = $j.Obj['id']
  if (-not ($xid -is [string]) -or -not [regex]::IsMatch($xid, $script:ExtraIdRx)) { return (New-ErrResp 400 'id ไม่ถูกต้อง') }
  Initialize-Extra
  $x = $script:ExtraById[$xid]
  if ($null -eq $x) { return (New-ErrResp 404 'ไม่พบโฟลเดอร์นี้ในรายการ') }
  $full = [string]$x.path
  if (Test-BotDirUnsafe $full) { return (New-ErrResp 400 'โฟลเดอร์นี้ลบจาก WCR Hub ไม่ได้') }
  if (-not [IO.Directory]::Exists($full)) { return (New-ErrResp 400 'ไม่พบโฟลเดอร์นี้ในเครื่องแล้ว — กด ✕ เอาออกจากรายการแทน') }
  if (Test-UdInUse $full) { return (New-BotRunningResp $x) }
  $n = 0; try { $info = Read-UdInfo $full; if ($null -ne $info) { $n = [int]$info.N } } catch { }
  $stamp = [DateTime]::Now.ToString('yyyyMMdd-HHmmss')
  $tid = "bot-$($x.browser)-$xid-$stamp"; $k = 1
  while ([IO.Directory]::Exists([IO.Path]::Combine($script:TrashDir, $tid))) { $k++; $tid = "bot-$($x.browser)-$xid-$stamp-$k" }
  $tpath = [IO.Path]::Combine($script:TrashDir, $tid)
  if ($DryRun) {
    Write-HubLog ("DRYRUN delete-bot $xid → $tpath")
    return (New-JsonObjResp 200 ([ordered]@{ ok = $true; dryRun = $true; id = $xid; trashId = $tid; trashPath = $tpath; moveFrom = $full; profiles = $n }))
  }
  [void][IO.Directory]::CreateDirectory($tpath)
  $meta = [ordered]@{
    v = 1; kind = 'bot'; trashId = $tid; id = $xid; browser = [string]$x.browser; label = [string]$x.label; name = [string]$x.label
    path = $full; dir = ''; key = ''; profiles = $n; deletedAt = [long]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
  }
  Write-AtomicText ([IO.Path]::Combine($tpath, 'meta.json')) (ConvertTo-HubJson $meta) $false
  if (Test-UdInUse $full) { try { [IO.Directory]::Delete($tpath, $true) } catch { }; return (New-BotRunningResp $x) }
  $how = 'none'
  try { $how = Move-DirSafe $full ([IO.Path]::Combine($tpath, 'ud')) }
  catch {
    Write-HubLog ("delete-bot move failed $xid : " + $_.Exception.Message)
    try { [IO.Directory]::Delete($tpath, $true) } catch { }
    return (New-JsonObjResp 409 ([ordered]@{ error = 'ย้ายโฟลเดอร์ไม่ได้ (มีโปรแกรมเปิดไฟล์ในโฟลเดอร์นี้อยู่?) — ปิด Chrome/Edge ของบอทนี้แล้วลองใหม่'; running = $true; browser = [string]$x.browser }))
  }
  Remove-ExtraEntry $x   # เอาออกจากทะเบียน + รายการข้าม (auto-add ไม่เพิ่มกลับ)
  Write-HubLog ("delete-bot $xid → trash $tid ($how)")
  return (New-ExtraResp ([ordered]@{ ok = $true; id = $xid; trashId = $tid }))
}
# กู้โฟลเดอร์บอทคืนที่เดิม (มีอะไรอยู่ที่เดิมแล้ว = ไม่ทับ) แล้วลงทะเบียนกลับ
function Invoke-RestoreBot($tm) {
  $m = $tm.M
  $full = ConvertTo-ExtraPath ([string]$m['path'])
  $xb = [string]$m['browser']
  $src = [IO.Path]::Combine($tm.Path, 'ud')
  if ($null -eq $full -or ($xb -cne 'chrome' -and $xb -cne 'edge') -or -not [IO.Directory]::Exists($src)) { return (New-ErrResp 400 'ข้อมูลในถังขยะเสีย') }
  if (Test-BotDirUnsafe $full) { return (New-ErrResp 400 'กู้คืนไปที่นี่ไม่ได้') }
  if ([IO.Directory]::Exists($full) -or [IO.File]::Exists($full)) { return (New-ErrResp 409 ("มีโฟลเดอร์อยู่ที่ " + (Get-DisplayPath $full) + " แล้ว — กู้คืนทับไม่ได้")) }
  Initialize-Extra
  $xid = Get-ExtraId $full
  if (-not $script:ExtraById.ContainsKey($xid) -and $script:Extra.Count -ge $script:ExtraMax) { return (New-ErrResp 400 "รายการบอทเต็ม $($script:ExtraMax) โฟลเดอร์ — เอาออกก่อน 1 ตัว") }
  if ($DryRun) {
    Write-HubLog ("DRYRUN restore-bot $xid from " + $tm.Path)
    return (New-JsonObjResp 200 ([ordered]@{ ok = $true; dryRun = $true; id = $xid; moveFrom = $src; moveTo = $full }))
  }
  $how = 'none'
  try {
    $par = [IO.Path]::GetDirectoryName($full)
    if ($par) { [void][IO.Directory]::CreateDirectory($par) }
    $how = Move-DirSafe $src $full
  } catch { Write-HubLog ("restore-bot move failed $xid : " + $_.Exception.Message); return (New-ErrResp 409 'ย้ายโฟลเดอร์กลับไม่ได้ — ลองใหม่อีกครั้ง') }
  if (-not $script:ExtraById.ContainsKey($xid)) {
    $lb = $m['label']; if (-not (Test-ExtraLabel $lb)) { $lb = Get-ExtraLabel $full }
    $script:Extra.Add([ordered]@{ id = $xid; label = ([string]$lb).Trim(); path = $full; browser = $xb })
  }
  [void](Remove-ExtraIgnored $xid)
  Save-Extra
  try { [IO.Directory]::Delete($tm.Path, $true) } catch { Write-HubLog ('trash item delete failed: ' + $_.Exception.Message) }
  Write-HubLog ("restore-bot $xid ($how)")
  return (New-ExtraResp ([ordered]@{ ok = $true; id = $xid; key = $null }))
}

# GET /api/trash → { items: [ { trashId, browser, dir, key, name, deletedAt, expiresAt } ] } ใหม่สุดก่อน
function Get-TrashJson {
  $items = [System.Collections.Generic.List[object]]::new()
  if ([IO.Directory]::Exists($script:TrashDir)) {
    foreach ($d in [IO.Directory]::GetDirectories($script:TrashDir)) {
      $tm = Read-TrashMeta ([IO.Path]::GetFileName($d))
      if ($null -eq $tm) { continue }
      $m = $tm.M; $da = [long]0; try { $da = [long]$m['deletedAt'] } catch { }
      $tid = [IO.Path]::GetFileName($d); $days = Get-TrashDays $m $tid
      $it = [ordered]@{ trashId = $tid; type = 'profile'; browser = [string]$m['browser']; dir = [string]$m['dir']; key = [string]$m['key']; name = [string]$m['name']; deletedAt = $da; expiresAt = [long]($da + [long]$days * 86400000) }
      if ([string]$m['kind'] -ceq 'pw') { $it.type = 'pw'; $n = 0; try { $n = [int]$m['count'] } catch { }; $it.count = $n; $it.all = [bool]$m['all'] }
      if ([string]$m['kind'] -ceq 'bot') { $it.type = 'bot'; $n = 0; try { $n = [int]$m['profiles'] } catch { }; $it.count = $n; $it.path = [string](Get-DisplayPath ([string]$m['path'])) }
      $items.Add($it)
    }
  }
  $items.Sort([Comparison[object]] { param($x, $y) ([long]$y['deletedAt']).CompareTo([long]$x['deletedAt']) })
  return (ConvertTo-HubJson ([ordered]@{ items = $items.ToArray() }))
}

# ล้างถังขยะหมดอายุ (โปรไฟล์ 30 วัน · สำรองรหัสที่เซฟ 7 วัน) — เรียกครั้งเดียวตอน server ว่าง (ไม่อยู่ในเส้นทางเปิดโปรแกรม)
$script:TrashSweepDone = $false
function Clear-OldTrash {
  $script:TrashSweepDone = $true
  if (-not [IO.Directory]::Exists($script:TrashDir)) { return }
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  foreach ($d in [IO.Directory]::GetDirectories($script:TrashDir)) {
    $tid = [IO.Path]::GetFileName($d)
    if (-not [regex]::IsMatch($tid, $script:TrashIdRx)) { continue }   # ไม่ใช่ของ hub → ไม่แตะ
    $da = $null
    $tm = Read-TrashMeta $tid
    $mm = $null; if ($null -ne $tm) { $mm = $tm.M }
    $cut = $now - [long](Get-TrashDays $mm $tid) * 86400000   # โปรไฟล์ 30 วัน · รหัสที่เซฟ 7 วัน
    if ($null -ne $tm) { try { $da = [long]$tm.M['deletedAt'] } catch { } }
    if ($null -eq $da) { $da = ([DateTimeOffset]([IO.Directory]::GetCreationTimeUtc($d))).ToUnixTimeMilliseconds() }
    if ($da -ge $cut) { continue }
    if ($DryRun) { Write-HubLog "DRYRUN trash expire $tid"; continue }
    try { [IO.Directory]::Delete($d, $true); Write-HubLog "trash expired → deleted $tid" } catch { Write-HubLog ("trash expire failed $tid : " + $_.Exception.Message) }
  }
}

# =====================================================================
#  รหัสผ่านที่เซฟในโปรไฟล์ (DESIGN §19) — ให้เจ้าของเห็นว่าโปรไฟล์ไหนเซฟรหัสไว้ กี่อัน บัญชีอะไร
#  ความเป็นส่วนตัว (ห้ามหย่อน):
#  - SELECT เฉพาะ origin_url, signon_realm, username_value, date_last_used, times_used
#  - คอลัมน์ password_value ไม่เคยถูกอ่านเข้าโค้ดของ hub ไม่อยู่ใน SELECT ใดๆ · ไม่มีโค้ดถอดรหัสใดๆ (กู้คืนแบบรวม §20 = SQLite คัดลอกทั้งแถวจากไฟล์สำรองเองภายใน)
#  - เว็บ/ชื่อผู้ใช้ อยู่ในหน่วยความจำชั่วคราวตอนตอบ ?key= เท่านั้น — ไม่ลง hub.log ไม่ลง cache.json/profiles.json
#  - browser ถือไฟล์ไว้ → คัดลอกไป data\tmp\ (FileShare.ReadWrite) → อ่านสำเนาแบบ read-only → ลบสำเนาทันที (finally)
#  SQLite: C:\Windows\System32\winsqlite3.dll (มากับ Windows) ผ่าน P/Invoke สั้นๆ (§16b) · คอมไพล์ครั้งแรก ~0.4 วิ นอกเส้นทางเปิดโปรแกรม
#  สแกนตอนว่าง: เริ่มเมื่อไม่มี request (นอกจาก ping/passwords) ≥ 2 วิ · ทำทีละโปรไฟล์ · มี request เข้ามา = พักจนว่าง ≥ 250 ms
#  สแกนเฉพาะโปรไฟล์ที่ไฟล์เปลี่ยน (เวลาแก้ไข+ขนาด) · /api/profiles (รีโหลด) = ตรวจใหม่
# =====================================================================
$script:PwTmpDir = [IO.Path]::Combine($DataRoot, 'tmp')
$script:PwSqlBase = 'SELECT origin_url, signon_realm, username_value, date_last_used, times_used'
# คอลัมน์ที่ 6 = แถวนี้ซิงก์ขึ้นบัญชีอยู่ไหม (มี storage_key = id ใน sync_entities_metadata · browser ล้างตารางนี้เองเมื่อไม่ได้ซิงก์)
$script:PwSql = $script:PwSqlBase + ', id IN (SELECT storage_key FROM sync_entities_metadata) FROM logins WHERE blacklisted_by_user = 0'
$script:PwSqlOld = $script:PwSqlBase + ', 0 FROM logins WHERE blacklisted_by_user = 0'   # ไฟล์ที่ไม่มีตาราง sync
$script:PwFiles = @(@('Login Data', 'local'), @('Login Data For Account', 'account'))
$script:Pw = @{
  Items = $script:DictType::new()          # "chrome|Profile 4" → @{ count; accounts }
  Queue = [System.Collections.Generic.Queue[object]]::new()
  Failed = @{}                             # โฟลเดอร์โปรไฟล์ → ลายเซ็นไฟล์ที่อ่านไม่ได้ (ไม่ลองซ้ำจนกว่าไฟล์จะเปลี่ยน)
  Dirty = $true; ScannedAt = [long]0; Unavailable = $false; Loaded = $false
  PassSw = $null; PassN = 0; PassAll = 0; PassBusyMs = [long]0
}
$script:PwBusySw = [Diagnostics.Stopwatch]::StartNew()   # เวลาตั้งแต่ request ล่าสุด (ไม่นับ ping / passwords)

function Initialize-PwSqlite {
  if ($script:Pw.Loaded) { return (-not $script:Pw.Unavailable) }
  $script:Pw.Loaded = $true
  try {
    if (-not ('WcrHub.Sqlite' -as [type])) {
      Add-Type -Namespace WcrHub -Name Sqlite -MemberDefinition @'
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)] public static extern int sqlite3_open_v2(byte[] filename, out IntPtr db, int flags, IntPtr vfs);
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall, CharSet = CharSet.Unicode)] public static extern int sqlite3_prepare16_v2(IntPtr db, string sql, int nByte, out IntPtr stmt, IntPtr tail);
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)] public static extern int sqlite3_step(IntPtr stmt);
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)] public static extern IntPtr sqlite3_column_text16(IntPtr stmt, int col);
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)] public static extern long sqlite3_column_int64(IntPtr stmt, int col);
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)] public static extern int sqlite3_finalize(IntPtr stmt);
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)] public static extern int sqlite3_close_v2(IntPtr db);
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)] public static extern int sqlite3_changes(IntPtr db);
[DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)] public static extern IntPtr sqlite3_errmsg16(IntPtr db);
'@
    }
    # ลบสำเนาที่ค้างจากรอบก่อน (เช่น server ถูกปิดกลางคัน) — แตะเฉพาะไฟล์ชื่อ pw-*.db ของเราเอง
    if ([IO.Directory]::Exists($script:PwTmpDir)) {
      foreach ($f in [IO.Directory]::GetFiles($script:PwTmpDir, 'pw-*.db*')) { try { [IO.File]::Delete($f) } catch { } }
    }
    return $true
  } catch {
    $script:Pw.Unavailable = $true
    Write-HubLog ('pw: sqlite unavailable: ' + $_.Exception.Message)
    return $false
  }
}

function Get-PwFileSig([string]$path) {
  $fi = [System.IO.FileInfo]::new($path)
  if (-not $fi.Exists) { return '-' }
  return [string]$fi.LastWriteTimeUtc.Ticks + ':' + $fi.Length
}

# เว็บที่แสดง = host ของ origin_url · android://<hash>@<แพ็กเกจ>/ → "android: <แพ็กเกจ>" · อื่นๆ = signon_realm
function Get-PwSite([string]$origin, [string]$realm) {
  if ($realm.StartsWith('android://')) {
    $at = $realm.IndexOf('@')
    if ($at -gt 0) { return 'android: ' + $realm.Substring($at + 1).TrimEnd('/') }
    return $realm
  }
  foreach ($s in @($origin, $realm)) {
    $u = $null
    if ($s -and [Uri]::TryCreate($s, [UriKind]::Absolute, [ref]$u) -and ($u.Scheme -eq 'https' -or $u.Scheme -eq 'http') -and $u.Host) { return $u.Host }
  }
  if ($realm) { return $realm }
  return $origin
}

# อ่าน 1 ไฟล์ (สำเนา) → เติมลง $acc: Dictionary "realm\nusername" → @{ site; username; lastUsed; timesUsed; store }
# คืน $true = อ่านสำเร็จ (ไม่มีไฟล์ = สำเร็จ ได้ 0)
function Read-PwFile([string]$path, [string]$store, $acc) {
  if (-not [IO.File]::Exists($path)) { return $true }
  [void][IO.Directory]::CreateDirectory($script:PwTmpDir)
  $tmp = [IO.Path]::Combine($script:PwTmpDir, 'pw-' + [Guid]::NewGuid().ToString('N') + '.db')
  $db = [IntPtr]::Zero; $st = [IntPtr]::Zero
  try {
    $src = [System.IO.FileStream]::new($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
      $dst = [System.IO.FileStream]::new($tmp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $src.CopyTo($dst) } finally { $dst.Dispose() }
    } finally { $src.Dispose() }
    $rc = [WcrHub.Sqlite]::sqlite3_open_v2($script:Utf8.GetBytes($tmp + [char]0), [ref]$db, 1, [IntPtr]::Zero)   # 1 = SQLITE_OPEN_READONLY
    if ($rc -ne 0) { throw "open rc=$rc" }
    $rc = [WcrHub.Sqlite]::sqlite3_prepare16_v2($db, $script:PwSql, -1, [ref]$st, [IntPtr]::Zero)
    if ($rc -ne 0) { $st = [IntPtr]::Zero; $rc = [WcrHub.Sqlite]::sqlite3_prepare16_v2($db, $script:PwSqlOld, -1, [ref]$st, [IntPtr]::Zero) }
    if ($rc -ne 0) { throw "prepare rc=$rc" }
    $n = 0
    while ($n -lt 200000) {
      $rc = [WcrHub.Sqlite]::sqlite3_step($st)
      if ($rc -eq 101) { break }                 # SQLITE_DONE
      if ($rc -ne 100) { throw "step rc=$rc" }   # SQLITE_ROW
      $n++
      $origin = [string][Runtime.InteropServices.Marshal]::PtrToStringUni([WcrHub.Sqlite]::sqlite3_column_text16($st, 0))
      $realm = [string][Runtime.InteropServices.Marshal]::PtrToStringUni([WcrHub.Sqlite]::sqlite3_column_text16($st, 1))
      $user = [string][Runtime.InteropServices.Marshal]::PtrToStringUni([WcrHub.Sqlite]::sqlite3_column_text16($st, 2))
      $lu = [WcrHub.Sqlite]::sqlite3_column_int64($st, 3)
      $tu = [WcrHub.Sqlite]::sqlite3_column_int64($st, 4)
      $sy = ([WcrHub.Sqlite]::sqlite3_column_int64($st, 5) -ne 0) -or ($store -ceq 'account')
      # date_last_used = ไมโครวินาทีนับจาก 1601-01-01 (เวลาของ Chrome) → ms แบบ Unix
      $luMs = [long]0
      if ($lu -gt 11644473600000000) { $luMs = [long][Math]::Floor($lu / 1000) - 11644473600000 }
      $k = $realm + "`n" + $user
      $e = $acc[$k]
      if ($null -eq $e) {
        $acc[$k] = @{ site = (Get-PwSite $origin $realm); realm = $realm; username = $user; lastUsed = $luMs; timesUsed = [long]$tu; store = $store; sync = $sy }
      } else {
        # รายการเดียวกันอยู่ทั้งในเครื่องและในบัญชี Google/Microsoft → นับครั้งเดียว
        if ($e.store -ne $store) { $e.store = 'both' }
        if ($sy) { $e.sync = $true }
        if ($luMs -gt $e.lastUsed) { $e.lastUsed = $luMs }
        if ($tu -gt $e.timesUsed) { $e.timesUsed = [long]$tu }
      }
    }
    return $true
  } finally {
    if ($st -ne [IntPtr]::Zero) { [void][WcrHub.Sqlite]::sqlite3_finalize($st) }
    if ($db -ne [IntPtr]::Zero) { [void][WcrHub.Sqlite]::sqlite3_close_v2($db) }
    foreach ($f in @($tmp, ($tmp + '-journal'), ($tmp + '-wal'), ($tmp + '-shm'))) { try { if ([IO.File]::Exists($f)) { [IO.File]::Delete($f) } } catch { } }
  }
}

# อ่านทั้ง 2 ไฟล์ของโปรไฟล์ → Dictionary ของรายการ (ไม่ซ้ำ) · โยน exception ถ้าอ่านไม่ได้
function Read-PwProfile([string]$profDir) {
  $acc = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
  foreach ($pf in $script:PwFiles) { [void](Read-PwFile ([IO.Path]::Combine($profDir, $pf[0])) $pf[1] $acc) }
  return , $acc
}
function Get-PwCounts($acc) {
  $users = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($e in $acc.Values) { if ($e.username) { [void]$users.Add([string]$e.username) } }
  return [ordered]@{ count = [int]$acc.Count; accounts = [int]$users.Count }
}
function Set-PwItem([string]$key, [string]$profDir, [string]$sig, $counts) {
  # สร้าง dict ใหม่ (ค่าที่ออกจาก function ถูกห่อ PSObject → Serialize เพี้ยน)
  $script:Pw.Items[$key] = [ordered]@{ count = [int]$counts.count; accounts = [int]$counts.accounts }
  Initialize-Cache
  $script:Cache['pw'][$profDir] = [ordered]@{ m = $sig; c = [int]$counts.count; a = [int]$counts.accounts }
  $script:CacheDirty = $true
}

# รอบตรวจ: เทียบลายเซ็นไฟล์ทุกโปรไฟล์ (เร็ว · stat อย่างเดียว) → ไม่เปลี่ยนใช้ตัวเลขในแคช · เปลี่ยน → ใส่คิวอ่านทีละตัว
function Start-PwPass {
  $script:Pw.Dirty = $false
  if (-not (Initialize-PwSqlite)) { return }
  Initialize-Cache
  $pc = $script:Cache['pw']
  $script:Pw.Queue.Clear()
  $seenKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $seenDirs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $all = 0
  # ทุกแหล่ง รวมโฟลเดอร์บอท (§21 · อ่านสำเนาอย่างเดียวเหมือนโฟลเดอร์หลัก)
  foreach ($bn in (Get-SourceKeys)) {
    $ls = $null
    try { $ls = Get-LocalState $bn } catch { }
    if ($null -eq $ls) { continue }
    foreach ($e in $ls.Entries) {
      $dir = [string]$e['dir']
      if (-not (Test-SafeDirName $dir)) { continue }
      $key = "$bn|$dir"; $all++
      $profDir = [IO.Path]::Combine($ls.UserData, $dir)
      [void]$seenKeys.Add($key); [void]$seenDirs.Add($profDir)
      $sig = (Get-PwFileSig ([IO.Path]::Combine($profDir, 'Login Data'))) + '|' + (Get-PwFileSig ([IO.Path]::Combine($profDir, 'Login Data For Account')))
      $c = $pc[$profDir]
      if ($c -is [Collections.IDictionary] -and [string]$c['m'] -ceq $sig) {
        $script:Pw.Items[$key] = [ordered]@{ count = [int]$c['c']; accounts = [int]$c['a'] }
      } elseif ($script:Pw.Failed[$profDir] -ceq $sig) {
        [void]$script:Pw.Items.Remove($key)
      } else {
        $script:Pw.Queue.Enqueue(@($key, $profDir, $sig))
      }
    }
  }
  foreach ($k in @($script:Pw.Items.Keys)) { if (-not $seenKeys.Contains($k)) { [void]$script:Pw.Items.Remove($k) } }
  foreach ($d in @($pc.Keys)) { if (-not $seenDirs.Contains($d)) { [void]$pc.Remove($d); $script:CacheDirty = $true } }
  $script:Pw.PassSw = [Diagnostics.Stopwatch]::StartNew(); $script:Pw.PassN = $script:Pw.Queue.Count; $script:Pw.PassAll = $all; $script:Pw.PassBusyMs = [long]0
  if ($script:Pw.Queue.Count -eq 0) { Complete-PwPass }
}
function Complete-PwPass {
  $script:Pw.ScannedAt = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  Save-Cache
  $ms = 0; if ($null -ne $script:Pw.PassSw) { $ms = $script:Pw.PassSw.ElapsedMilliseconds }
  # log แค่จำนวนโปรไฟล์และเวลา (ไม่มีเว็บ/ชื่อผู้ใช้/จำนวนรหัส)
  Write-HubLog ("pw scan: $($script:Pw.PassAll) profiles, $($script:Pw.PassN) read, work $($script:Pw.PassBusyMs)ms, wall ${ms}ms")
  $script:Pw.PassSw = $null
}
function Step-PwQueue {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $w = $script:Pw.Queue.Dequeue()
  try {
    $acc = Read-PwProfile $w[1]
    Set-PwItem $w[0] $w[1] $w[2] (Get-PwCounts $acc)
    $acc.Clear()
    $script:Pw.Failed.Remove($w[1])
  } catch {
    $script:Pw.Failed[$w[1]] = $w[2]
    # อ่านไม่ได้ (ไฟล์ล็อกแน่น/รูปแบบเปลี่ยน) → ไม่มีตัวเลขของโปรไฟล์นี้ในรอบนี้ · log เฉพาะ key + ข้อความ error
    [void]$script:Pw.Items.Remove($w[0])
    Write-HubLog ('pw read failed ' + $w[0] + ': ' + $_.Exception.Message)
  }
  $script:Pw.PassBusyMs += $sw.ElapsedMilliseconds
  if ($script:Pw.Queue.Count -eq 0) { Complete-PwPass }
}
# เรียกจาก loop หลักทุกรอบ · คืนเวลารอ (ms) ของรอบถัดไป
function Invoke-PwIdle {
  if ($script:Pw.Unavailable) { return 1000 }
  $busy = $script:PwBusySw.ElapsedMilliseconds
  if ($script:Pw.Queue.Count -gt 0) {
    if ($busy -lt 250) { return 100 }
    try { Step-PwQueue } catch { Write-HubLog ('pw step failed: ' + $_.Exception.Message) }
    return 5
  }
  if ($script:Pw.Dirty) {
    if ($busy -lt 2000) { return [int][Math]::Min(1000, 2010 - $busy) }
    try { Start-PwPass } catch { Write-HubLog ('pw pass failed: ' + $_.Exception.Message) }
    return 5
  }
  return 1000
}

# GET /api/passwords → { items:{ key:{count,accounts} }, scannedAt, pending }
# GET /api/passwords?key=chrome|Profile 4 → { key, items:[ { site, realm, username, lastUsed, timesUsed, store, sync } ] } เรียงตามเว็บ
#   realm = signon_realm (ใช้ระบุรายการตอนลบ) · sync = อยู่ในบัญชี Google/Microsoft (ไฟล์ For Account หรือแถวที่ซิงก์อยู่)
function Get-PasswordsResp($req) {
  $qm = [regex]::Match([string]$req.Raw, '[?&]key=([^&#]*)')
  if (-not $qm.Success) {
    $o = [ordered]@{ items = $script:Pw.Items; scannedAt = [long]$script:Pw.ScannedAt; pending = [bool]($script:Pw.Dirty -or $script:Pw.Queue.Count -gt 0) }
    if ($script:Pw.Unavailable) { $o.unavailable = $true; $o.pending = $false }
    return (New-JsonObjResp 200 $o)
  }
  $key = $null
  try { $key = [Uri]::UnescapeDataString($qm.Groups[1].Value.Replace('+', ' ')) } catch { return (New-ErrResp 400 'key ไม่ถูกต้อง') }
  $bar = $key.IndexOf('|')
  if ($bar -le 0) { return (New-ErrResp 400 'key ไม่ถูกต้อง') }
  $bn = $key.Substring(0, $bar); $dir = $key.Substring($bar + 1)
  # $bn = source key: chrome / edge / <browser>@<id> (โฟลเดอร์บอท §21 · ดูได้อย่างเดียว)
  if ($null -eq (Resolve-Source $bn)) { return (New-ErrResp 400 'browser ต้องเป็น chrome หรือ edge') }
  if (-not (Test-SafeDirName $dir)) { return (New-ErrResp 400 'dir ไม่ถูกต้อง') }
  $ls = Get-LocalState $bn
  if ($null -eq $ls -or -not $ls.Dirs.Contains($dir)) { return (New-ErrResp 400 'ไม่พบโปรไฟล์นี้') }
  if (-not (Initialize-PwSqlite)) { return (New-ErrResp 503 'อ่านข้อมูลรหัสผ่านไม่ได้บนเครื่องนี้') }
  $profDir = [IO.Path]::Combine($ls.UserData, $dir)
  $sig = (Get-PwFileSig ([IO.Path]::Combine($profDir, 'Login Data'))) + '|' + (Get-PwFileSig ([IO.Path]::Combine($profDir, 'Login Data For Account')))
  try { $acc = Read-PwProfile $profDir } catch { Write-HubLog ('pw read failed ' + $key + ': ' + $_.Exception.Message); return (New-ErrResp 500 'อ่านรายการไม่สำเร็จ ลองใหม่อีกครั้ง') }
  Set-PwItem $key $profDir $sig (Get-PwCounts $acc)
  $list = [System.Collections.Generic.List[object]]::new()
  foreach ($e in $acc.Values) { $list.Add([ordered]@{ site = [string]$e.site; realm = [string]$e.realm; username = [string]$e.username; lastUsed = [long]$e.lastUsed; timesUsed = [long]$e.timesUsed; store = [string]$e.store; sync = [bool]$e.sync }) }
  $acc.Clear()
  $cmpI = [StringComparer]::OrdinalIgnoreCase
  $list.Sort([Comparison[object]] { param($x, $y) $r = $cmpI.Compare([string]$x['site'], [string]$y['site']); if ($r -eq 0) { $r = $cmpI.Compare([string]$x['username'], [string]$y['username']) }; $r })
  return (New-JsonObjResp 200 ([ordered]@{ key = $key; items = $list.ToArray() }))
}

# =====================================================================
#  ลบรหัสที่เซฟ + เลิกทำ (DESIGN §20) — ทำได้เฉพาะตอน browser นั้น "ปิดสนิท" (กติกาเดียวกับลบโปรไฟล์ §18)
#  - ระบุแถวด้วย signon_realm + username_value (SELECT id, signon_realm, username_value เท่านั้น) · ไม่อ่านคอลัมน์รหัสผ่านเลย
#  - ลบแถวที่อ้างถึง id เดียวกัน: password_notes / insecure_credentials (parent_id) · logins_edge_extended (id, Edge)
#    sync_entities_metadata (storage_key = id) · breached (Edge: url+username ที่ไม่เหลือ login ใช้ชื่อนั้นแล้ว)
#  - ไม่แตะแถว "ไม่ต้องเซฟเว็บนี้" (blacklisted_by_user = 1) · ทำใน transaction · secure_delete · integrity_check ต้อง ok
#  - ก่อนเขียน: คัดลอกไฟล์ (+ -journal/-wal/-shm) ไป trash\pw-<browser>-<dir>-<เวลา>\ เก็บ 7 วัน
#  - log แค่ key + จำนวน (ไม่มีเว็บ/ชื่อผู้ใช้)
# =====================================================================
$script:PwSide = @('', '-journal', '-wal', '-shm')

function Open-PwDb([string]$path, [int]$flags) {
  $db = [IntPtr]::Zero
  $rc = [WcrHub.Sqlite]::sqlite3_open_v2($script:Utf8.GetBytes($path + [char]0), [ref]$db, $flags, [IntPtr]::Zero)
  if ($rc -ne 0) { if ($db -ne [IntPtr]::Zero) { [void][WcrHub.Sqlite]::sqlite3_close_v2($db) }; throw "open rc=$rc" }
  return $db
}
function Get-PwErr($db) { try { return [string][Runtime.InteropServices.Marshal]::PtrToStringUni([WcrHub.Sqlite]::sqlite3_errmsg16($db)) } catch { return '' } }
# รันคำสั่งที่ไม่คืนแถว → จำนวนแถวที่เปลี่ยน
function Invoke-PwExec($db, [string]$sql) {
  $st = [IntPtr]::Zero
  $rc = [WcrHub.Sqlite]::sqlite3_prepare16_v2($db, $sql, -1, [ref]$st, [IntPtr]::Zero)
  if ($rc -ne 0) { throw ("sql rc=$rc " + (Get-PwErr $db)) }
  try {
    do { $rc = [WcrHub.Sqlite]::sqlite3_step($st) } while ($rc -eq 100)
    if ($rc -ne 101) { throw ("sql step rc=$rc " + (Get-PwErr $db)) }
  } finally { [void][WcrHub.Sqlite]::sqlite3_finalize($st) }
  return [int][WcrHub.Sqlite]::sqlite3_changes($db)
}
# คืนแถวเป็น string[] (ข้อความทุกคอลัมน์)
function Get-PwRows($db, [string]$sql, [int]$ncol) {
  $out = [System.Collections.Generic.List[object]]::new()
  $st = [IntPtr]::Zero
  $rc = [WcrHub.Sqlite]::sqlite3_prepare16_v2($db, $sql, -1, [ref]$st, [IntPtr]::Zero)
  if ($rc -ne 0) { throw ("sql rc=$rc " + (Get-PwErr $db)) }
  try {
    while ($true) {
      $rc = [WcrHub.Sqlite]::sqlite3_step($st)
      if ($rc -eq 101) { break }
      if ($rc -ne 100) { throw ("sql step rc=$rc " + (Get-PwErr $db)) }
      $r = [string[]]::new($ncol)
      for ($i = 0; $i -lt $ncol; $i++) { $r[$i] = [string][Runtime.InteropServices.Marshal]::PtrToStringUni([WcrHub.Sqlite]::sqlite3_column_text16($st, $i)) }
      $out.Add($r)
    }
  } finally { [void][WcrHub.Sqlite]::sqlite3_finalize($st) }
  return , $out
}
function ConvertTo-SqlText([string]$s) { return "'" + $s.Replace("'", "''") + "'" }
function Get-PwTables($db, [string]$schema) {
  $h = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($r in (Get-PwRows $db "SELECT name FROM $schema.sqlite_master WHERE type = 'table'" 1)) { [void]$h.Add($r[0]) }
  return , $h
}
function Test-PwIntegrity($db) {
  $r = Get-PwRows $db 'PRAGMA integrity_check' 1
  if ($r.Count -ne 1 -or $r[0][0] -cne 'ok') { throw 'integrity_check ไม่ผ่าน' }
}
# id ของแถวที่ตรงเงื่อนไข (all = ทุกแถวที่ไม่ใช่ "ไม่ต้องเซฟ" · ไม่งั้น realm+"\n"+username อยู่ใน $sel)
function Get-PwTargetIds($db, [bool]$all, $sel) {
  $ids = [System.Collections.Generic.List[long]]::new()
  $users = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($r in (Get-PwRows $db 'SELECT id, signon_realm, username_value FROM logins WHERE blacklisted_by_user = 0' 3)) {
    if ($all -or $sel.Contains($r[1] + "`n" + $r[2])) { $ids.Add([long]$r[0]); [void]$users.Add($r[2]) }
  }
  return @{ Ids = $ids; Users = $users }
}
# ลบใน 1 ไฟล์ (browser ปิดแล้ว → เปิดไฟล์จริงแบบอ่าน-เขียน) → @{ N; Ids; Synced }
function Remove-PwRowsInFile([string]$path, [bool]$all, $sel) {
  $db = Open-PwDb $path 2   # 2 = SQLITE_OPEN_READWRITE (ไม่สร้างไฟล์ใหม่) · มี -journal ค้าง = SQLite ย้อนให้เองตอนเปิด
  try {
    [void](Invoke-PwExec $db 'PRAGMA secure_delete = ON')   # เขียนทับข้อมูลที่ลบด้วย 0 (ไม่เหลือในหน้าว่างของไฟล์)
    [void](Invoke-PwExec $db 'BEGIN IMMEDIATE')
    try {
      $t = Get-PwTargetIds $db $all $sel
      $synced = 0; $n = 0
      if ($t.Ids.Count -gt 0) {
        $in = '(' + ($t.Ids -join ',') + ')'   # ตัวเลขจาก SQLite เอง
        $tabs = Get-PwTables $db 'main'
        if ($tabs.Contains('password_notes')) { [void](Invoke-PwExec $db "DELETE FROM password_notes WHERE parent_id IN $in") }
        if ($tabs.Contains('insecure_credentials')) { [void](Invoke-PwExec $db "DELETE FROM insecure_credentials WHERE parent_id IN $in") }
        if ($tabs.Contains('logins_edge_extended')) { [void](Invoke-PwExec $db "DELETE FROM logins_edge_extended WHERE id IN $in") }
        if ($tabs.Contains('sync_entities_metadata')) { $synced = Invoke-PwExec $db "DELETE FROM sync_entities_metadata WHERE storage_key IN $in" }
        $n = Invoke-PwExec $db "DELETE FROM logins WHERE id IN $in"
        if ($tabs.Contains('breached') -and $t.Users.Count -gt 0) {
          $ul = ($t.Users | ForEach-Object { ConvertTo-SqlText $_ }) -join ','
          [void](Invoke-PwExec $db "DELETE FROM breached WHERE username IN ($ul) AND NOT EXISTS (SELECT 1 FROM logins l WHERE l.blacklisted_by_user = 0 AND l.username_value = breached.username)")
        }
      }
      [void](Invoke-PwExec $db 'COMMIT')
    } catch {
      try { [void](Invoke-PwExec $db 'ROLLBACK') } catch { }
      throw
    }
    Test-PwIntegrity $db
    return @{ N = $n; Ids = $t.Ids.ToArray(); Synced = $synced }
  } finally { [void][WcrHub.Sqlite]::sqlite3_close_v2($db) }
}
# นับแบบอ่านอย่างเดียว (ก่อนสร้างสำรอง · ไม่มีอะไรตรง = ไม่ต้องเขียนอะไร)
function Get-PwMatchCount([string]$path, [bool]$all, $sel) {
  $db = Open-PwDb $path 1
  try { return (Get-PwTargetIds $db $all $sel).Ids.Count } finally { [void][WcrHub.Sqlite]::sqlite3_close_v2($db) }
}
function Copy-PwFileSet([string]$fromDir, [string]$toDir, [string]$base) {
  foreach ($sx in $script:PwSide) {
    $f = [IO.Path]::Combine($fromDir, $base + $sx)
    if ([IO.File]::Exists($f)) { [IO.File]::Copy($f, [IO.Path]::Combine($toDir, $base + $sx), $true) }
  }
}
# คืนไฟล์จากสำรองแบบไบต์ต่อไบต์ (ลบ -journal/-wal/-shm ปัจจุบันก่อน → ได้สภาพเดียวกับตอนสำรองเป๊ะ)
function Restore-PwFileSet([string]$bakDir, [string]$profDir, [string]$base) {
  foreach ($sx in $script:PwSide) {
    if ($sx -eq '') { continue }
    $f = [IO.Path]::Combine($profDir, $base + $sx)
    if ([IO.File]::Exists($f)) { [IO.File]::Delete($f) }
  }
  Copy-PwFileSet $bakDir $profDir $base
}
function Update-PwCount([string]$key, [string]$profDir) {
  $sig = (Get-PwFileSig ([IO.Path]::Combine($profDir, 'Login Data'))) + '|' + (Get-PwFileSig ([IO.Path]::Combine($profDir, 'Login Data For Account')))
  $acc = Read-PwProfile $profDir
  $c = Get-PwCounts $acc; $acc.Clear()
  Set-PwItem $key $profDir $sig $c
  Save-Cache
  return $c
}

# POST /api/delete-passwords { browser, dir, all:true } | { browser, dir, items:[ { realm, username } ] }
#   → { ok, key, deleted, trashId, count, accounts, synced } · browser รันอยู่ = 409 { running:true }
function Invoke-DeletePasswords($req) {
  $t = Read-ProfileTarget $req
  if ($t.Resp) { if ($t.NotFound -and (Test-BrowserRunning $t.Bn)) { return (New-RunningResp $t.Bn) }; return $t.Resp }
  $bn = $t.Bn; $dir = $t.Dir; $key = "$bn|$dir"; $o = $t.Obj
  if (-not (Test-SafeDirName $dir)) { return (New-ErrResp 400 'dir ไม่ถูกต้อง') }
  $all = ($o['all'] -is [bool] -and $o['all'])
  $sel = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  if (-not $all) {
    $its = $o['items']
    if (-not ($its -is [Collections.IList]) -or $its -is [string] -or $its.Count -lt 1 -or $its.Count -gt 500) { return (New-ErrResp 400 'items ต้องเป็น array 1–500 รายการ (หรือส่ง all:true)') }
    foreach ($x in $its) {
      if (-not ($x -is [Collections.IDictionary]) -or -not ($x['realm'] -is [string]) -or -not ($x['username'] -is [string]) -or $x['realm'].Length -lt 1 -or $x['realm'].Length -gt 2048 -or $x['username'].Length -gt 2048) { return (New-ErrResp 400 'รายการไม่ถูกต้อง (ต้องมี realm + username)') }
      [void]$sel.Add($x['realm'] + "`n" + $x['username'])
    }
  }
  if (-not (Initialize-PwSqlite)) { return (New-ErrResp 503 'แก้ข้อมูลรหัสผ่านไม่ได้บนเครื่องนี้') }
  if (Test-BrowserRunning $bn) { return (New-RunningResp $bn) }
  $ud = [string]$script:Browsers[$bn].UserData
  $profDir = [IO.Path]::Combine($ud, $dir)
  $files = [System.Collections.Generic.List[string]]::new(); $match = 0
  try {
    foreach ($pf in $script:PwFiles) {
      $fp = [IO.Path]::Combine($profDir, $pf[0])
      if (-not [IO.File]::Exists($fp)) { continue }
      $mc = Get-PwMatchCount $fp $all $sel
      if ($mc -gt 0) { $files.Add($pf[0]); $match += $mc }
    }
  } catch { Write-HubLog ("delete-passwords read failed $key : " + $_.Exception.Message); return (New-ErrResp 409 'อ่านไฟล์รหัสผ่านไม่ได้ (มีโปรแกรมเปิดอยู่?) — ปิด browser แล้วลองใหม่') }
  if ($match -eq 0) { return (New-JsonObjResp 200 ([ordered]@{ ok = $true; key = $key; deleted = 0; trashId = $null })) }

  $stamp = [DateTime]::Now.ToString('yyyyMMdd-HHmmss')
  $safe = [regex]::Replace($dir, '[^A-Za-z0-9_.-]', '_'); if ($safe.Length -gt 60) { $safe = $safe.Substring(0, 60) }
  $tid = "pw-$bn-$safe-$stamp"; $k = 1
  while ([IO.Directory]::Exists([IO.Path]::Combine($script:TrashDir, $tid))) { $k++; $tid = "pw-$bn-$safe-$stamp-$k" }
  $tpath = [IO.Path]::Combine($script:TrashDir, $tid)
  if ($DryRun) {
    Write-HubLog ("DRYRUN delete-passwords $key : $match rows → $tid")
    return (New-JsonObjResp 200 ([ordered]@{ ok = $true; dryRun = $true; key = $key; deleted = [int]$match; trashId = $tid; files = $files.ToArray() }))
  }
  $pname = ''
  $ls = Get-LocalState $bn
  if ($null -ne $ls) { foreach ($e in $ls.Entries) { if ([string]$e['dir'] -ceq $dir) { $pname = [string]$e['name']; break } } }
  # 1) สำรองไฟล์ก่อนเขียนครั้งแรก
  $bak = [IO.Path]::Combine($tpath, 'files')
  [void][IO.Directory]::CreateDirectory($bak)
  $meta = [ordered]@{ v = 1; kind = 'pw'; trashId = $tid; browser = $bn; dir = $dir; key = $key; name = $pname; userData = $ud
    deletedAt = [long]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()); all = [bool]$all; count = 0; files = $files.ToArray(); ids = [ordered]@{}; after = [ordered]@{}; done = $false }
  try {
    foreach ($f in $files) { Copy-PwFileSet $profDir $bak $f }
    Write-AtomicText ([IO.Path]::Combine($tpath, 'meta.json')) (ConvertTo-HubJson $meta) $false
  } catch {
    Write-HubLog ("delete-passwords backup failed $key : " + $_.Exception.Message)
    try { [IO.Directory]::Delete($tpath, $true) } catch { }
    return (New-ErrResp 500 'สำรองไฟล์ไม่สำเร็จ — ยังไม่ได้ลบอะไร')
  }
  if (Test-BrowserRunning $bn) { try { [IO.Directory]::Delete($tpath, $true) } catch { }; return (New-RunningResp $bn) }
  # 2) ลบทีละไฟล์ · พัง = คืนทุกไฟล์จากสำรอง
  $total = 0; $synced = 0
  try {
    foreach ($f in $files) {
      $r = Remove-PwRowsInFile ([IO.Path]::Combine($profDir, $f)) $all $sel
      $total += $r.N; $synced += $r.Synced
      if ($f -ceq 'Login Data For Account') { $synced += $r.N }
      $meta.ids[$f] = $r.Ids
      $meta.after[$f] = Get-PwFileSig ([IO.Path]::Combine($profDir, $f))
    }
  } catch {
    Write-HubLog ("delete-passwords failed $key : " + $_.Exception.Message + ' → restore files')
    foreach ($f in $files) { try { Restore-PwFileSet $bak $profDir $f } catch { Write-HubLog ('RESTORE FAILED: ' + $_.Exception.Message) } }
    try { [IO.Directory]::Delete($tpath, $true) } catch { }
    return (New-ErrResp 500 'ลบไม่สำเร็จ — คืนไฟล์เดิมแล้ว ไม่มีอะไรหาย')
  }
  $meta.count = [int]$total; $meta.done = $true
  Write-AtomicText ([IO.Path]::Combine($tpath, 'meta.json')) (ConvertTo-HubJson $meta) $false
  $c = Update-PwCount $key $profDir
  Write-HubLog ("delete-passwords $key : $total rows (all=$all) → trash $tid")
  return (New-JsonObjResp 200 ([ordered]@{ ok = $true; key = $key; deleted = [int]$total; trashId = $tid; count = [int]$c.count; accounts = [int]$c.accounts; synced = ($synced -gt 0) }))
}

# กู้แบบรวม (ไฟล์ถูกแก้หลังลบ เช่น เปิด browser ไปแล้ว): ใส่แถวที่ลบกลับจากไฟล์สำรอง ไม่ทับของใหม่
#   INSERT OR IGNORE … SELECT <คอลัมน์ที่มีทั้ง 2 ฝั่ง> — SQLite คัดลอกแถวกันเองภายใน ค่าไม่ผ่านตัวแปรของ hub
#   ไม่คืน sync_entities_metadata (browser ซิงก์ใหม่ให้เองถ้าโปรไฟล์ซิงก์อยู่) · ไม่คืน breached (Edge ตรวจใหม่เอง)
function Merge-PwRowsFromBackup([string]$live, [string]$bakFile, $ids) {
  $db = Open-PwDb $live 2
  try {
    [void](Invoke-PwExec $db ('ATTACH DATABASE ' + (ConvertTo-SqlText $bakFile) + ' AS bak'))
    try {
      [void](Invoke-PwExec $db 'BEGIN IMMEDIATE')
      try {
        $in = '(' + ((@($ids) | ForEach-Object { [long]$_ }) -join ',') + ')'
        $tm = Get-PwTables $db 'main'; $tb = Get-PwTables $db 'bak'
        $n = 0
        foreach ($spec in @(@('logins', "id IN $in"), @('password_notes', "parent_id IN $in"), @('insecure_credentials', "parent_id IN $in"), @('logins_edge_extended', "id IN $in"))) {
          $tn = $spec[0]
          if (-not ($tm.Contains($tn) -and $tb.Contains($tn))) { continue }
          $cm = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
          foreach ($r in (Get-PwRows $db "PRAGMA main.table_info($tn)" 2)) { [void]$cm.Add($r[1]) }
          $cols = [System.Collections.Generic.List[string]]::new()
          foreach ($r in (Get-PwRows $db "PRAGMA bak.table_info($tn)" 2)) { if ($cm.Contains($r[1])) { $cols.Add('"' + $r[1].Replace('"', '""') + '"') } }
          if ($cols.Count -eq 0) { continue }
          $cl = $cols -join ','
          $w = $spec[1]
          if ($tn -cne 'logins') { $w = $w.Replace(' IN ', ' IN (SELECT id FROM main.logins WHERE id IN ') + ')' }
          $c = Invoke-PwExec $db "INSERT OR IGNORE INTO main.$tn ($cl) SELECT $cl FROM bak.$tn WHERE $w"
          if ($tn -ceq 'logins') { $n = $c }
        }
        [void](Invoke-PwExec $db 'COMMIT')
      } catch { try { [void](Invoke-PwExec $db 'ROLLBACK') } catch { }; throw }
    } finally { try { [void](Invoke-PwExec $db 'DETACH DATABASE bak') } catch { } }
    Test-PwIntegrity $db
    return $n
  } finally { [void][WcrHub.Sqlite]::sqlite3_close_v2($db) }
}

# POST /api/restore-passwords { trashId } (หรือ /api/restore-profile ที่เป็นรายการ pw) → { ok, key, restored, mode:"file"|"merge", count, accounts }
#   ไฟล์ยังเหมือนตอนลบเสร็จ = คืนไฟล์ทั้งไฟล์ (สภาพเดิมเป๊ะ) · ไฟล์เปลี่ยนไปแล้ว = รวมแถวที่ลบกลับเข้าไป (ของใหม่ไม่หาย)
function Invoke-RestorePasswords($tm) {
  $m = $tm.M
  $bn = [string]$m['browser']; $dir = [string]$m['dir']; $key = "$bn|$dir"
  if (($bn -cne 'chrome' -and $bn -cne 'edge') -or -not (Test-SafeDirName $dir) -or -not ($m['files'] -is [Collections.IList]) -or -not ($m['done'] -is [bool] -and $m['done'])) { return (New-ErrResp 400 'ข้อมูลในถังขยะเสีย') }
  $ud = [string]$script:Browsers[$bn].UserData
  if (-not [string]::Equals([string]$m['userData'], $ud, [StringComparison]::OrdinalIgnoreCase)) { return (New-ErrResp 409 'รายการนี้มาจากที่เก็บข้อมูล browser อื่น กู้คืนที่นี่ไม่ได้') }
  $ls = Get-LocalState $bn
  $profDir = [IO.Path]::Combine($ud, $dir)
  if ($null -eq $ls -or -not $ls.Dirs.Contains($dir) -or -not [IO.Directory]::Exists($profDir)) { return (New-ErrResp 409 'ไม่พบโปรไฟล์นี้แล้ว (ถูกลบ?) — กู้โปรไฟล์คืนก่อน แล้วค่อยกู้รหัส') }
  if (-not (Initialize-PwSqlite)) { return (New-ErrResp 503 'แก้ข้อมูลรหัสผ่านไม่ได้บนเครื่องนี้') }
  if (Test-BrowserRunning $bn) { return (New-RunningResp $bn) }
  $bak = [IO.Path]::Combine($tm.Path, 'files')
  $files = @(); foreach ($f in $m['files']) { if ($f -ceq 'Login Data' -or $f -ceq 'Login Data For Account') { $files += [string]$f } }
  foreach ($f in $files) { if (-not [IO.File]::Exists([IO.Path]::Combine($bak, $f))) { return (New-ErrResp 400 'ไฟล์สำรองหาย กู้คืนไม่ได้') } }
  $same = $true
  foreach ($f in $files) { if ((Get-PwFileSig ([IO.Path]::Combine($profDir, $f))) -cne [string]$m['after'][$f]) { $same = $false } }
  if ($DryRun) { return (New-JsonObjResp 200 ([ordered]@{ ok = $true; dryRun = $true; key = $key; mode = $(if ($same) { 'file' } else { 'merge' }) })) }
  $restored = 0; $mode = 'merge'
  if ($same) {
    # ไม่มีใครแตะไฟล์หลังลบ → คืนทั้งไฟล์ (รวม sync metadata เดิม = สภาพก่อนลบเป๊ะ)
    $mode = 'file'
    $hold = [IO.Path]::Combine($tm.Path, 'undo-hold')
    [void][IO.Directory]::CreateDirectory($hold)
    foreach ($f in $files) { Copy-PwFileSet $profDir $hold $f }
    try { foreach ($f in $files) { Restore-PwFileSet $bak $profDir $f } }
    catch {
      Write-HubLog ("restore-passwords file failed $key : " + $_.Exception.Message)
      foreach ($f in $files) { try { Restore-PwFileSet $hold $profDir $f } catch { } }
      try { [IO.Directory]::Delete($hold, $true) } catch { }
      return (New-ErrResp 500 'กู้คืนไม่สำเร็จ — ไฟล์ยังเป็นแบบหลังลบ')
    }
    $restored = [int]$m['count']
  } else {
    foreach ($f in $files) {
      $ids = $m['ids'][$f]
      if (-not ($ids -is [Collections.IList]) -or $ids.Count -eq 0) { continue }
      $live = [IO.Path]::Combine($profDir, $f)
      if (-not [IO.File]::Exists($live)) { Copy-PwFileSet $bak $profDir $f; $restored += $ids.Count; continue }   # ไฟล์หายไป (browser สร้างใหม่ไม่ทัน) → คืนทั้งไฟล์
      try { $restored += (Merge-PwRowsFromBackup $live ([IO.Path]::Combine($bak, $f)) $ids) }
      catch { Write-HubLog ("restore-passwords merge failed $key : " + $_.Exception.Message); return (New-ErrResp 500 'กู้คืนไม่สำเร็จ (รูปแบบไฟล์เปลี่ยน?) — ไฟล์ปัจจุบันไม่ถูกแก้') }
    }
  }
  try { [IO.Directory]::Delete($tm.Path, $true) } catch { Write-HubLog ('trash item delete failed: ' + $_.Exception.Message) }
  $c = Update-PwCount $key $profDir
  Write-HubLog ("restore-passwords $key : $restored rows ($mode)")
  return (New-JsonObjResp 200 ([ordered]@{ ok = $true; key = $key; restored = [int]$restored; mode = $mode; count = [int]$c.count; accounts = [int]$c.accounts }))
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
      $script:Pw.Dirty = $true   # รีโหลด = ตรวจไฟล์รหัสผ่านใหม่ตอนว่าง (§19)
      # ผู้ใช้กด 🔄/F5 (?user=1) = ค้นบอทใหม่เบื้องหลัง (§21 · ไม่ถี่กว่านาทีละครั้ง · ปิด "เพิ่มอัตโนมัติ" = ไม่ค้น)
      if ([regex]::IsMatch([string]$req.Raw, '[?&]user=1(?:&|#|\z)')) { Request-SugScan 'reload' $true }
      $pj = '{"profiles":' + (Get-ProfilesJson)
      $bnt = Get-BotNotice
      if ($null -ne $bnt) { $pj += ',"botNotice":' + $script:Js.Serialize($bnt) }
      return (New-JsonResp 200 ($pj + '}'))
    }
    '/api/passwords' {
      if ($m -ne 'GET') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Get-PasswordsResp $req)
    }
    '/api/ping' {
      if ($m -ne 'GET') { return (New-ErrResp 405 'method ไม่รองรับ') }
      $bnt = Get-BotNotice
      if ($null -ne $bnt) { return (New-JsonObjResp 200 ([ordered]@{ ok = $true; botNotice = $bnt })) }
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
    '/api/browser-running' {
      if ($m -ne 'GET') { return (New-ErrResp 405 'method ไม่รองรับ') }
      $qm = [regex]::Match([string]$req.Raw, '[?&]browser=(chrome|edge)(?:&|#|\z)')
      if (-not $qm.Success) { return (New-ErrResp 400 'browser ต้องเป็น chrome หรือ edge') }
      $bq = $qm.Groups[1].Value
      return (New-JsonObjResp 200 ([ordered]@{ browser = $bq; running = [bool](Test-BrowserRunning $bq) }))
    }
    '/api/delete-profile' {
      if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Invoke-DeleteProfile $req)
    }
    '/api/restore-profile' {
      if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Invoke-RestoreProfile $req)
    }
    '/api/delete-passwords' {
      if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Invoke-DeletePasswords $req)
    }
    '/api/restore-passwords' {
      if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
      $j = Read-BodyJson $req
      if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
      if (-not ($j.Obj -is [Collections.IDictionary])) { return (New-ErrResp 400 'ต้องเป็น object') }
      $tm = Read-TrashMeta $j.Obj['trashId']
      if ($null -eq $tm -or [string]$tm.M['kind'] -cne 'pw') { return (New-ErrResp 404 'ไม่พบรายการในถังขยะ') }
      return (Invoke-RestorePasswords $tm)
    }
    '/api/extra-dirs' {
      # โฟลเดอร์ user-data-dir เพิ่มเติม/บอท (§21): GET รายการ · POST { path, browser?, label? } เพิ่ม
      if ($m -eq 'GET') { return (New-ExtraResp $null) }
      if ($m -eq 'POST') { return (Invoke-ExtraAdd $req) }
      return (New-ErrResp 405 'method ไม่รองรับ')
    }
    '/api/extra-dirs/suggest' {
      if ($m -ne 'GET') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Get-SuggestResp $req)
    }
    '/api/extra-dirs/auto' {
      # PUT { on: bool } — เพิ่มบอทใหม่อัตโนมัติ เปิด/ปิด (เก็บใน extra-dirs.json) · เปิด = ค้นทันที
      if ($m -ne 'PUT') { return (New-ErrResp 405 'method ไม่รองรับ') }
      $j = Read-BodyJson $req
      if (-not $j.Ok) { return (New-ErrResp 400 $j.Err) }
      if (-not ($j.Obj -is [Collections.IDictionary]) -or -not ($j.Obj['on'] -is [bool])) { return (New-ErrResp 400 'on ต้องเป็น true/false') }
      Initialize-Extra
      $script:ExtraAuto = [bool]$j.Obj['on']
      Save-Extra
      Write-HubLog "extra-dir auto=$($script:ExtraAuto)"
      if ($script:ExtraAuto) { Request-SugScan 'toggle' $false }
      return (New-ExtraResp ([ordered]@{ ok = $true }))
    }
    '/api/delete-bot' {
      if ($m -ne 'POST') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (Invoke-DeleteBot $req)
    }
    '/api/trash' {
      if ($m -ne 'GET') { return (New-ErrResp 405 'method ไม่รองรับ') }
      return (New-JsonResp 200 (Get-TrashJson))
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

  $mx = [regex]::Match($path, '^/api/extra-dirs/([^/]*)\z')
  if ($mx.Success) { return (Invoke-ExtraItem $req $mx.Groups[1].Value) }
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
  # สแกนรหัสผ่าน (§19) รอให้ว่าง — ไม่นับ ping และการถามผล /api/passwords (หน้าเว็บถามซ้ำระหว่างรอ)
  $rr = [string]$req.Raw
  if (-not ($rr.StartsWith('/api/passwords') -or $rr.StartsWith('/api/ping'))) { $script:PwBusySw.Restart() }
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
$script:Reason = @{ 200 = 'OK'; 204 = 'No Content'; 400 = 'Bad Request'; 403 = 'Forbidden'; 404 = 'Not Found'; 405 = 'Method Not Allowed'; 409 = 'Conflict'; 413 = 'Payload Too Large'; 500 = 'Internal Server Error' }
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
  # ล้างถังขยะโปรไฟล์ที่เกิน 30 วัน: ครั้งเดียว หลังเปิดมาแล้ว ≥5 วิ และว่างอยู่ ≥2 วิ (ไม่อยู่ในเส้นทางเปิดโปรแกรม)
  if (-not $script:TrashSweepDone -and $script:T0.ElapsedMilliseconds -ge 5000 -and $script:LastReqSw.ElapsedMilliseconds -ge 2000) {
    try { Clear-OldTrash } catch { Write-HubLog ('trash sweep failed: ' + $_.Exception.Message) }
  }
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
    $warmSw = [Diagnostics.Stopwatch]::StartNew()   # ห้ามชื่อ $pw: ชนกับ $script:Pw (ไม่สนตัวพิมพ์) ในโหมด host
    try { [void](Get-BootJson); Write-HubLog ("prewarm boot $($warmSw.ElapsedMilliseconds)ms (profiles $($script:LastScanMs)ms)") } catch { Write-HubLog ('prewarm failed: ' + $_.Exception.Message) }
    # วิ่งผ่านเส้นทาง request จริง 2 ครั้ง (static + api) ให้ PS compile ไว้ก่อน → request แรกของหน้าเว็บไม่ต้องรอ ~150 ms
    try {
      foreach ($fake in @(@{ Raw = '/'; Token = $null }, @{ Raw = '/api/ping'; Token = $script:Token })) {
        [void](Invoke-Safe @{ Method = 'GET'; Raw = $fake.Raw; Host = $script:AllowedHosts[0]; Origin = $null; Token = $fake.Token; Loopback = $true; Body = $null; TooBig = $false })
      }
      Write-HubLog ("prewarm total $($warmSw.ElapsedMilliseconds)ms")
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
  # สแกนรหัสผ่านที่เซฟ (§19) ทำเป็นชิ้นเล็กระหว่างรอบ เฉพาะตอนว่าง → รอบรอสั้นลงเฉพาะตอนมีงานค้าง
  $waitMs = 1000
  while (-not $script:Quit) {
    [void](Invoke-Round $waitMs)
    Test-ShouldQuit
    $waitMs = 1000
    if (-not $script:Quit) { try { $waitMs = Invoke-PwIdle } catch { Write-HubLog ('pw idle failed: ' + $_.Exception.Message); $waitMs = 1000 } }
    # ค้นหาโฟลเดอร์บอทเบื้องหลัง (§21): เริ่ม/รับผลจาก runspace · ตัวสแกนไม่อยู่บน thread นี้
    if (-not $script:Quit) { try { $waitMs = [Math]::Min($waitMs, (Invoke-SugIdle)) } catch { Write-HubLog ('suggest idle failed: ' + $_.Exception.Message); Stop-SugRunspace } }
  }
  # ก่อนออก: ทำ request ที่ส่งมาแล้วให้จบ (เช่น keepalive PUT /api/data ที่มาพร้อม bye) — รอเพิ่มทีละ 200 ms สูงสุด ~2 วิ
  for ($k = 0; $k -lt 10; $k++) { if (-not (Invoke-Round 200)) { break } }
} finally {
  Write-HubLog ('shutdown: ' + $script:QuitReason)
  # ค้นหาค้างอยู่ → สั่งหยุดแบบไม่รอ (exit ปิด thread ของ runspace ให้เอง) · ไม่ได้ค้น → ปิด runspace ตามปกติ
  try { if ($script:Sug.Phase -eq 'running') { [void]$script:Sug.Ps.BeginStop($null, $null) } elseif ($script:Sug.Phase -eq 'idle') { Stop-SugRunspace } } catch { }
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
