<#
.SYNOPSIS  ตัวติดตั้ง WCR Hub (ไม่ต้องใช้ Admin)
.PARAMETER Source       โฟลเดอร์ต้นฉบับ (ค่าเริ่ม = โฟลเดอร์แม่ของ install\)
.PARAMETER Uninstall    ถอนการติดตั้ง (ลบช็อตคัท + app\ · เก็บ data\)
.PARAMETER RemoveData   ใช้คู่กับ -Uninstall : ลบ data\ ด้วย
.PARAMETER NoShortcut   ไม่สร้างช็อตคัท
.PARAMETER InstallRoot  ปลายทาง (ค่าเริ่ม %LOCALAPPDATA%\WCR-Hub) — ไว้เทส
.PARAMETER ShortcutDir  ถ้าระบุ สร้าง .lnk ที่นี่ที่เดียว (ไม่ลง Start Menu/Desktop) — ไว้เทส
.PARAMETER NoAutostart  ไม่ตั้งค่าเปิดพร้อม Windows (HKCU Run)
.PARAMETER NoStart      ติดตั้งเสร็จไม่สั่งเปิดโปรแกรมเบื้องหลัง
.PARAMETER RunName      ชื่อค่าใน HKCU Run (ค่าเริ่ม 'WCR Hub') — ไว้เทส
.PARAMETER NoPasswordPolicy  ไม่ถามเรื่องปิดการบันทึกรหัสผ่านในเบราว์เซอร์ (ค่าเริ่ม = ถามด้วยหน้าต่างเด้ง ถ้ายังไม่ได้ปิด)
.PARAMETER NoSkill      ไม่ลงสกิล /wcr-hub ให้ Claude Code (ค่าเริ่ม = ลง ถ้าเครื่องมี Claude Code)
.PARAMETER SkillDir     โฟลเดอร์สกิล (ค่าเริ่ม %USERPROFILE%\.claude\skills) — ไว้เทส
.PARAMETER OldDataFile  ไฟล์ profiles.json ของสารบัญตัวเก่า (ค่าเริ่ม %LOCALAPPDATA%\chrome-hub\profiles.json)
#>
[CmdletBinding()]
param(
    [string]$Source,
    [switch]$Uninstall,
    [switch]$RemoveData,
    [switch]$NoShortcut,
    [string]$InstallRoot,
    [string]$ShortcutDir,
    [string]$OldDataFile,
    [switch]$NoAutostart,
    [switch]$NoStart,
    [switch]$NoPasswordPolicy,
    [switch]$NoSkill,
    [string]$SkillDir,
    [string]$RunName = 'WCR Hub'
)
$ErrorActionPreference = 'Stop'

if (-not $Source)      { $Source = Split-Path -Parent $PSScriptRoot }
if (-not $InstallRoot) { $InstallRoot = Join-Path $env:LOCALAPPDATA 'WCR-Hub' }
if (-not $SkillDir)    { $SkillDir = Join-Path $env:USERPROFILE '.claude\skills' }
if (-not $OldDataFile) { $OldDataFile = Join-Path $env:LOCALAPPDATA 'chrome-hub\profiles.json' }
$Source      = [IO.Path]::GetFullPath($Source)
$InstallRoot = [IO.Path]::GetFullPath($InstallRoot)
$AppDir      = Join-Path $InstallRoot 'app'
$DataDir     = Join-Path $InstallRoot 'data'
$LnkName     = 'WCR Hub.lnk'
$Utf8NoBom   = New-Object System.Text.UTF8Encoding($false)

function Write-Step([string]$m) { Write-Host "  $m" }
function Write-Warn([string]$m) { Write-Host "  [คำเตือน] $m" -ForegroundColor Yellow }

# ---------- หยุด hub ที่กำลังรัน ----------
function Get-HubCmdArgs { return ('--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "' + (Join-Path $AppDir 'host\WcrHub.ps1') + '"') }
$RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

function Stop-RunningHost {
    $hostPs1 = Join-Path $AppDir 'host\WcrHub.ps1'
    if (-not (Test-Path -LiteralPath $hostPs1)) { return }
    try {
        $q = Start-Process -FilePath (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',('"' + $hostPs1 + '"'),'--quit') -WindowStyle Hidden -PassThru
        if (-not $q.WaitForExit(5000)) { Stop-Process -Id $q.Id -Force -ErrorAction SilentlyContinue; Write-Warn '--quit ใช้เวลาเกิน 5 วิ' }
        else { Write-Step 'ส่งสัญญาณ --quit ให้โปรแกรมที่รันอยู่แล้ว' }
    } catch { Write-Warn "--quit ไม่สำเร็จ: $($_.Exception.Message)" }
}

function Stop-RunningHub {
    $runFile = Join-Path $DataDir 'run.json'
    if (-not (Test-Path -LiteralPath $runFile)) { return }
    try { $run = Get-Content -LiteralPath $runFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-Warn 'อ่าน run.json ไม่ได้ ข้าม'; return }
    $hubPid = 0
    if (-not [int]::TryParse([string]$run.pid, [ref]$hubPid) -or $hubPid -le 0) { return }
    $p = Get-Process -Id $hubPid -ErrorAction SilentlyContinue
    if (-not $p) { Write-Step 'run.json ค้างอยู่ แต่ process ไม่อยู่แล้ว'; return }
    if ($p.ProcessName -notmatch '^(powershell|pwsh)$') { Write-Warn "pid $hubPid ไม่ใช่ powershell ($($p.ProcessName)) — ไม่แตะ"; return }
    Write-Step "หยุด hub ที่กำลังรัน (pid $hubPid)"
    try {
        $req = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:$($run.port)/api/bye")
        $req.Method = 'POST'; $req.ContentType = 'text/plain'; $req.Timeout = 2000
        $bytes = [Text.Encoding]::ASCII.GetBytes("t=$($run.token)")
        $req.ContentLength = $bytes.Length
        $s = $req.GetRequestStream(); $s.Write($bytes, 0, $bytes.Length); $s.Close()
        $resp = $req.GetResponse(); $resp.Close()
    } catch { }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 3000) {
        if (-not (Get-Process -Id $hubPid -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 150
    }
    if (Get-Process -Id $hubPid -ErrorAction SilentlyContinue) {
        Stop-Process -Id $hubPid -Force -ErrorAction SilentlyContinue
        Write-Step "ปิดด้วย Stop-Process pid $hubPid"
    }
}

# ---------- ตำแหน่งช็อตคัท ----------
function Get-ShortcutTargets {
    if ($ShortcutDir) { return ,(Join-Path ([IO.Path]::GetFullPath($ShortcutDir)) $LnkName) }
    $list = @()
    $list += Join-Path ([Environment]::GetFolderPath('Programs')) $LnkName
    $list += Join-Path ([Environment]::GetFolderPath('Desktop')) $LnkName
    return $list
}

function New-HubShortcut([string]$dest, [bool]$hotkey) {
    $destDir = Split-Path -Parent $dest
    if (-not (Test-Path -LiteralPath $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
    $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ('wcrhub-' + [Guid]::NewGuid().ToString('N').Substring(0,8))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    try {
        $tmp = Join-Path $tmpDir 'WCRHub.lnk'
        $sh = New-Object -ComObject WScript.Shell
        $lnk = $sh.CreateShortcut($tmp)
        $lnk.TargetPath = Join-Path $env:WINDIR 'System32\conhost.exe'
        $lnk.Arguments = Get-HubCmdArgs
        $lnk.WorkingDirectory = Join-Path $AppDir 'host'
        if ($hotkey) { $lnk.Hotkey = 'Ctrl+Alt+H' }
        $lnk.Description = 'WCR Hub'
        $ico = Join-Path $AppDir 'brand\wcr-hub.ico'
        if (Test-Path -LiteralPath $ico) { $lnk.IconLocation = "$ico,0" }
        else {
            $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
            if ($edge) { $lnk.IconLocation = "$edge,0" }
            Write-Warn 'ไม่พบ brand\wcr-hub.ico — ใช้ไอคอน Edge แทน'
        }
        $lnk.Save()
        Copy-Item -LiteralPath $tmp -Destination $dest -Force
    } finally {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ---------- แปลงข้อมูลเก่า v1 -> v2 ----------
function Convert-OldProfiles([string]$oldFile) {
    $old = Get-Content -LiteralPath $oldFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $palette = @('#c2410c','#db2777','#2563eb','#16a34a','#7c3aed','#0891b2','#ca8a04','#dc2626','#0d9488','#9333ea','#ea580c','#4f46e5')
    $profiles = [ordered]@{}
    $tags = [ordered]@{}
    $n = 0
    foreach ($prop in $old.PSObject.Properties) {
        $dir = $prop.Name; $o = $prop.Value
        $emails = $null
        $em = [string]$o.email
        if ($em.Trim()) { $emails = @($em -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        $tl = @(([string]$o.tags) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $ul = @(([string]$o.url) -split '\s+' | Where-Object { $_ })
        foreach ($t in $tl) { if (-not $tags.Contains($t)) { $tags[$t] = [ordered]@{ color = $palette[$tags.Count % $palette.Count] } } }
        $profiles["chrome|$dir"] = [ordered]@{ emails = $emails; tags = $tl; urls = $ul; star = $false; group = $null }
        $n++
    }
    $doc = [ordered]@{ version = 2; profiles = $profiles; tags = $tags; groups = @() }
    return @{ json = ($doc | ConvertTo-Json -Depth 8); count = $n }
}

# =====================================================================
$summary = @()
try {
    Write-Host ''
    if ($Uninstall) {
        Write-Host "ถอนการติดตั้ง WCR Hub จาก $InstallRoot"
        Stop-RunningHost
    Stop-RunningHub
        foreach ($l in (Get-ShortcutTargets)) {
            if (Test-Path -LiteralPath $l) { Remove-Item -LiteralPath $l -Force; Write-Step "ลบช็อตคัท $l" }
        }
        if (Get-ItemProperty -Path $RunKey -Name $RunName -ErrorAction SilentlyContinue) { Remove-ItemProperty -Path $RunKey -Name $RunName -ErrorAction SilentlyContinue; Write-Step "ลบค่า Run '$RunName'" }
        if (Test-Path -LiteralPath $AppDir) { Remove-Item -LiteralPath $AppDir -Recurse -Force; Write-Step "ลบ $AppDir" }
        $sk = Join-Path $SkillDir 'wcr-hub'; $skf = Join-Path $sk 'SKILL.md'
        if ((Test-Path -LiteralPath $skf) -and ([IO.File]::ReadAllText($skf) -match 'fusionwcr/wcr-hub')) { Remove-Item -LiteralPath $sk -Recurse -Force; Write-Step "ลบสกิล $sk" }
        if ($RemoveData) {
            if (Test-Path -LiteralPath $DataDir) { Remove-Item -LiteralPath $DataDir -Recurse -Force; Write-Step "ลบ $DataDir" }
            if ((Test-Path -LiteralPath $InstallRoot) -and -not (Get-ChildItem -LiteralPath $InstallRoot -Force)) { Remove-Item -LiteralPath $InstallRoot -Force }
        } else { Write-Step "เก็บข้อมูลผู้ใช้ไว้ที่ $DataDir (ลบด้วย -RemoveData)" }
        Write-Host 'เสร็จ: ถอนเรียบร้อย'
        exit 0
    }

    Write-Host "ติดตั้ง WCR Hub จาก $Source"
    if (-not (Test-Path -LiteralPath (Join-Path $Source 'server'))) { Write-Warn "ไม่พบ $Source\server — ตัวรันจะใช้ไม่ได้" }

    Stop-RunningHost
    Stop-RunningHub

    # แทนที่เฉพาะ app\
    if (Test-Path -LiteralPath $AppDir) { Remove-Item -LiteralPath $AppDir -Recurse -Force }
    New-Item -ItemType Directory -Path $AppDir -Force | Out-Null
    foreach ($d in 'server','web','themes','apps','brand') {
        $src = Join-Path $Source $d
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $AppDir $d) -Recurse -Force; Write-Step "คัดลอก $d" }
        else { Write-Warn "ไม่พบโฟลเดอร์ $d ในต้นฉบับ — ข้าม" }
    }

    # host\ : เฉพาะ WcrHub.ps1, lib\*, README.md (ไม่เอา bin\ / .cs / .exe)
    $hsrc = Join-Path $Source 'host'
    if (Test-Path -LiteralPath $hsrc) {
        $hdst = Join-Path $AppDir 'host'; New-Item -ItemType Directory -Path $hdst -Force | Out-Null
        foreach ($n in 'WcrHub.ps1','README.md') { $s = Join-Path $hsrc $n; if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s -Destination $hdst -Force } else { Write-Warn "ไม่พบ host\$n" } }
        $ls = Join-Path $hsrc 'lib'
        if (Test-Path -LiteralPath $ls) { Copy-Item -LiteralPath $ls -Destination (Join-Path $hdst 'lib') -Recurse -Force } else { Write-Warn 'ไม่พบ host\lib' }
        Write-Step 'คัดลอก host'
    } else { Write-Warn 'ไม่พบโฟลเดอร์ host ในต้นฉบับ — ข้าม' }

    # docs\ : คู่มือให้ Claude ในเครื่องผู้ใช้อ่าน (สกิล /wcr-hub ชี้มาที่นี่)
    $ddst = Join-Path $AppDir 'docs'; New-Item -ItemType Directory -Path $ddst -Force | Out-Null
    foreach ($n in 'CLAUDE.md','DESIGN.md') { $s = Join-Path $Source $n; if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s -Destination $ddst -Force } }

    # สกิล /wcr-hub ให้ Claude Code ในเครื่องนี้ (ทำแอปส่วนตัว · แก้แอป) — ลงเฉพาะเครื่องที่มี Claude Code
    $skill = '(ไม่ได้ลง)'
    $ssrc = Join-Path $Source 'skill\wcr-hub\SKILL.md'
    if (-not $NoSkill -and (Test-Path -LiteralPath $ssrc)) {
        if (Test-Path -LiteralPath (Split-Path -Parent $SkillDir)) {
            try { $sdst = Join-Path $SkillDir 'wcr-hub'; New-Item -ItemType Directory -Path $sdst -Force | Out-Null; Copy-Item -LiteralPath $ssrc -Destination $sdst -Force; $skill = "/wcr-hub → $sdst" }
            catch { Write-Warn "ลงสกิลไม่สำเร็จ: $($_.Exception.Message)" }
        } else { $skill = 'ไม่พบ Claude Code ในเครื่องนี้ — ข้าม' }
    }

    # data\ : สร้างถ้าไม่มี ไม่แตะของเดิม
    if (-not (Test-Path -LiteralPath $DataDir)) { New-Item -ItemType Directory -Path $DataDir -Force | Out-Null }

    # ย้ายข้อมูลเก่า
    $migrated = 0
    $newProfiles = Join-Path $DataDir 'profiles.json'
    if (-not (Test-Path -LiteralPath $newProfiles)) {
        if (Test-Path -LiteralPath $OldDataFile) {
            try {
                $r = Convert-OldProfiles $OldDataFile
                [IO.File]::WriteAllText($newProfiles, $r.json, $Utf8NoBom)
                $migrated = $r.count
                Write-Step "ย้ายข้อมูลเก่า $migrated โปรไฟล์ (ไฟล์เก่าไม่ถูกแตะ)"
            } catch { Write-Warn "แปลงข้อมูลเก่าไม่สำเร็จ: $($_.Exception.Message)" }
        }
    } else { Write-Step 'มี data\profiles.json อยู่แล้ว — ไม่แตะ' }

    # ช็อตคัท
    $made = @()
    if (-not $NoShortcut) {
        foreach ($l in (Get-ShortcutTargets)) {
            try { New-HubShortcut $l ([bool]($ShortcutDir -or ($l -like ([Environment]::GetFolderPath('Programs') + '\*')))); $made += $l } catch { Write-Warn "สร้างช็อตคัท $l ไม่สำเร็จ: $($_.Exception.Message)" }
        }
    }

    # เปิดพร้อม Windows
    $conhost = Join-Path $env:WINDIR 'System32\conhost.exe'
    $autostart = '(ไม่ได้ตั้ง)'
    if (-not $NoAutostart) {
        try { Set-ItemProperty -Path $RunKey -Name $RunName -Value ('"' + $conhost + '" ' + (Get-HubCmdArgs) + ' --background'); $autostart = "HKCU Run '$RunName'" } catch { Write-Warn "ตั้งค่า Run ไม่สำเร็จ: $($_.Exception.Message)" }
    }
    # นโยบายบริษัท: ห้ามบันทึกรหัสผ่านในเบราว์เซอร์ → ถามด้วยหน้าต่างเด้ง (ต้องใช้สิทธิ์ Admin · ข้ามถ้าปิดไว้แล้ว)
    $pwPolicy = '(ไม่ได้ถาม)'
    if (-not $NoPasswordPolicy -and -not $ShortcutDir) {
        $pwOff = $true
        foreach ($b in 'Google\Chrome','Microsoft\Edge') {
            $set = $false
            foreach ($h in 'HKCU:\Software\Policies','HKLM:\SOFTWARE\Policies') { $v = (Get-ItemProperty -Path "$h\$b" -Name PasswordManagerEnabled -ErrorAction SilentlyContinue).PasswordManagerEnabled; if ($v -eq 0) { $set = $true } }
            if (-not $set) { $pwOff = $false }
            $lpId = @{ 'Google\Chrome' = 'hdokiejnpimakedhajhdlcegeplioahd'; 'Microsoft\Edge' = 'bbcinlkgjjkejfdpemiealijmmooekmp' }[$b]; $lp = $false
            foreach ($h in 'HKCU:\Software\Policies','HKLM:\SOFTWARE\Policies') { $fl = "$h\$b\ExtensionInstallForcelist"; if (Test-Path $fl) { $p = Get-ItemProperty $fl; foreach ($n in (Get-Item $fl).GetValueNames()) { if ("$($p.$n)" -like "$lpId;*") { $lp = $true } } } }
            $pinned = $false; foreach ($h in 'HKCU:\Software\Policies','HKLM:\SOFTWARE\Policies') { $es = (Get-ItemProperty -Path "$h\$b" -Name ExtensionSettings -ErrorAction SilentlyContinue).ExtensionSettings; if ($es -and $es.Contains($lpId)) { $pinned = $true } }
            if (-not $lp -or -not $pinned) { $pwOff = $false }
        }
        if ($pwOff) { $pwPolicy = 'ตั้งไว้แล้ว (ปิดเซฟรหัส + LastPass)' }
        else {
            Add-Type -AssemblyName System.Windows.Forms
            $msg = "นโยบายบริษัท: ห้ามบันทึกรหัสผ่านไว้ในเบราว์เซอร์ Chrome / Edge`r`n`r`nใช้ LastPass ของบริษัทแทน`r`n`r`nตั้งค่าเครื่องนี้เลยไหม?`r`n• ปิดการบันทึกรหัสผ่านใน Chrome / Edge (รหัสที่เคยเซฟไว้ยังอยู่)`r`n• ลงส่วนขยาย LastPass ให้ทุกโปรไฟล์อัตโนมัติ + ปักหมุดไอคอนไว้บนแถบเครื่องมือ (ล็อกอิน LastPass ครั้งแรกในแต่ละโปรไฟล์)`r`n• Windows จะขอสิทธิ์ Admin — ถ้าไม่มีสิทธิ์ ให้ IT กดอนุญาต"
            $ans = [System.Windows.Forms.MessageBox]::Show($msg, 'WCR Hub · นโยบายรหัสผ่าน', 'YesNo', 'Information')
            if ($ans -eq 'Yes') {
                $ps = Join-Path $PSScriptRoot 'password-save.ps1'
                try {
                    Start-Process powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$ps`""
                    $ok = (Get-ItemProperty -Path 'HKCU:\Software\Policies\Google\Chrome' -Name PasswordManagerEnabled -ErrorAction SilentlyContinue).PasswordManagerEnabled -eq 0
                    $pwPolicy = if ($ok) { 'ปิดการบันทึกรหัสผ่าน + ลง LastPass แล้ว (เปิดเบราว์เซอร์ใหม่ถึงมีผล)' } else { 'ยังไม่สำเร็จ — ให้ IT รัน install\ปิดการเซฟรหัสผ่าน.cmd' }
                } catch { $pwPolicy = 'ไม่ได้รับสิทธิ์ Admin — ให้ IT รัน install\ปิดการเซฟรหัสผ่าน.cmd'; Write-Warn $pwPolicy }
            } else { $pwPolicy = 'ผู้ใช้เลือกไม่ปิด' }
        }
    }

    # เปิดโปรแกรมให้เห็นหน้าต่างเลย (หลังถามนโยบาย จะได้ไม่ซ้อนกัน) · เปิดเครื่องครั้งต่อไปค่อยซ่อนที่ถาด
    $started = 'ไม่ได้เปิด'
    if (-not $NoStart) {
        if (Test-Path -LiteralPath (Join-Path $AppDir 'host\WcrHub.ps1')) {
            Start-Process -FilePath $conhost -ArgumentList (Get-HubCmdArgs) -WindowStyle Hidden; $started = 'เปิดหน้าต่างแล้ว'
        } else { Write-Warn 'ไม่มี host\WcrHub.ps1 — ไม่เปิดโปรแกรม' }
    }

    Write-Host ''
    Write-Host 'สรุป'
    Write-Host "  เปิดพร้อม Windows: $autostart · $started"
    Write-Host "  เรียกหน้าต่าง    : Ctrl+Alt+Space · หรือไอคอน WCR Hub บนเดสก์ท็อป / ถาดมุมขวาล่าง"
    Write-Host "  ติดตั้งที่      : $InstallRoot"
    Write-Host "  สกิล Claude     : $skill"
    Write-Host '  ทำแอปส่วนตัว/แก้แอป: เปิด Claude Code แล้วพิมพ์ /wcr-hub'
    Write-Host "  รหัสผ่านในเบราว์เซอร์: $pwPolicy"
    Write-Host "  ย้ายข้อมูลเก่า  : $migrated โปรไฟล์"
    if ($made.Count) { foreach ($l in $made) { Write-Host "  ช็อตคัท        : $l" } } else { Write-Host '  ช็อตคัท        : (ไม่ได้สร้าง)' }
    exit 0
} catch {
    Write-Host "ล้มเหลว: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
