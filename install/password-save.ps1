<#
  นโยบายบริษัทเรื่องรหัสผ่านใน Chrome + Edge
  1. ปิดการเซฟรหัสใหม่ในเบราว์เซอร์ (PasswordManagerEnabled = 0)
  2. ลงส่วนขยาย LastPass ให้ทุกโปรไฟล์อัตโนมัติ (ExtensionInstallForcelist) + ปักหมุดบนแถบเครื่องมือ (ExtensionSettings) — ข้ามด้วย -NoLastPass
  - ค่าเริ่มต้น = ผู้ใช้ Windows คนนี้ (HKCU) · -AllUsers = ทั้งเครื่อง (HKLM) · ทั้งสองแบบต้องใช้สิทธิ์ Admin (Windows ล็อกคีย์ Policies)
  - รหัสที่เซฟไว้แล้วยังอยู่ · มีผลหลังปิดแล้วเปิดเบราว์เซอร์ใหม่
  - -Revert = ลบเฉพาะค่าที่สคริปต์นี้ใส่ (รายการส่วนขยายอื่นไม่แตะ) · ลบคีย์ทิ้งเฉพาะถ้าว่างหลังลบ
  ใช้: powershell -NoProfile -ExecutionPolicy Bypass -File password-save.ps1 [-Revert] [-AllUsers] [-NoLastPass] [-BackupDir <โฟลเดอร์>]
#>
param([switch]$Revert, [switch]$AllUsers, [switch]$NoLastPass, [string]$BackupDir)
$ErrorActionPreference = 'Stop'
$hive = if ($AllUsers) { 'HKLM:\SOFTWARE\Policies' } else { 'HKCU:\Software\Policies' }
$regHive = if ($AllUsers) { 'HKLM\SOFTWARE\Policies' } else { 'HKCU\Software\Policies' }
$name = 'PasswordManagerEnabled'
# LastPass จากร้านส่วนขยายทางการของแต่ละเบราว์เซอร์
$cfg = [ordered]@{
  'Chrome' = @{ key = 'Google\Chrome';  lp = 'hdokiejnpimakedhajhdlcegeplioahd;https://clients2.google.com/service/update2/crx'; pin = @{ toolbar_pin = 'force_pinned' } }
  'Edge'   = @{ key = 'Microsoft\Edge'; lp = 'bbcinlkgjjkejfdpemiealijmmooekmp;https://edge.microsoft.com/extensionwebstorebase/v1/crx'; pin = @{ toolbar_state = 'force_shown' } }
}
# ปักหมุดไอคอน LastPass บนแถบเครื่องมือ: นโยบาย ExtensionSettings (ค่า JSON) · รวมกับของเดิม ไม่ทับรายการส่วนขยายอื่น
function Set-LpPin($path, $id, $pin, [bool]$remove) {
  $cur = (Get-ItemProperty -Path $path -Name 'ExtensionSettings' -ErrorAction SilentlyContinue).ExtensionSettings
  $o = @{}
  if ($cur) { $j = $cur | ConvertFrom-Json; foreach ($p in $j.PSObject.Properties) { $o[$p.Name] = $p.Value } }
  if ($remove) { $o.Remove($id) } else { $o[$id] = $pin }
  if ($o.Count -eq 0) { Remove-ItemProperty -Path $path -Name 'ExtensionSettings' -ErrorAction SilentlyContinue }
  else { New-ItemProperty -Path $path -Name 'ExtensionSettings' -PropertyType String -Value ($o | ConvertTo-Json -Depth 5 -Compress) -Force | Out-Null }
}
function Test-LpPin($path, $id) {
  $cur = (Get-ItemProperty -Path $path -Name 'ExtensionSettings' -ErrorAction SilentlyContinue).ExtensionSettings
  if (-not $cur) { return $false }
  return [bool](($cur | ConvertFrom-Json).PSObject.Properties.Name -contains $id)
}

function Read-Pw($path) {
  if (-not (Test-Path $path)) { return '(ไม่มี)' }
  $v = (Get-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue).$name
  if ($null -eq $v) { '(ไม่มี)' } else { "$v" }
}
function Find-Lp($fl, $entry) {
  if (-not (Test-Path $fl)) { return $null }
  $p = Get-ItemProperty -Path $fl
  foreach ($n in (Get-Item $fl).GetValueNames()) { if ("$($p.$n)" -eq $entry) { return $n } }
  return $null
}
function Remove-IfEmpty($path) {
  if (Test-Path $path) { $k = Get-Item $path; if ($k.ValueCount -eq 0 -and $k.SubKeyCount -eq 0) { Remove-Item $path } }
}

$rows = @()
foreach ($b in $cfg.Keys) {
  $path = Join-Path $hive $cfg[$b].key
  $fl = Join-Path $path 'ExtensionInstallForcelist'
  $entry = $cfg[$b].lp
  $pwBefore = Read-Pw $path
  $lpBefore = if (Find-Lp $fl $entry) { 'ลงอัตโนมัติ' } else { '(ไม่มี)' }
  if ($BackupDir -and (Test-Path $path)) {
    New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
    & reg.exe export "$regHive\$($cfg[$b].key)" (Join-Path $BackupDir ("policy-$b-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.reg')) /y | Out-Null
  }
  if ($Revert) {
    if (Test-Path $path) { Remove-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue }
    $n = Find-Lp $fl $entry; if ($n) { Remove-ItemProperty -Path $fl -Name $n }
    if (Test-Path $path) { Set-LpPin $path ($entry.Split(';')[0]) $null $true }
    Remove-IfEmpty $fl; Remove-IfEmpty $path
  } else {
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    New-ItemProperty -Path $path -Name $name -PropertyType DWord -Value 0 -Force | Out-Null
    if (-not $NoLastPass -and -not (Find-Lp $fl $entry)) {
      if (-not (Test-Path $fl)) { New-Item -Path $fl -Force | Out-Null }
      $used = @((Get-Item $fl).GetValueNames()); $i = 1; while ($used -contains "$i") { $i++ }   # ช่องว่างถัดไป ไม่ทับรายการเดิม
      New-ItemProperty -Path $fl -Name "$i" -PropertyType String -Value $entry -Force | Out-Null
    }
    if (-not $NoLastPass) { Set-LpPin $path ($entry.Split(';')[0]) $cfg[$b].pin $false }
  }
  $rows += [pscustomobject]@{ 'เบราว์เซอร์' = $b; 'ปิดเซฟรหัส เดิม' = $pwBefore; 'ใหม่' = (Read-Pw $path); 'LastPass เดิม' = $lpBefore; 'ใหม่ ' = $(if (Find-Lp $fl $entry) { 'ลงอัตโนมัติ' } else { '(ไม่มี)' }) + $(if (Test-LpPin $path ($entry.Split(';')[0])) { ' + ปักหมุด' } else { '' }) }
}
$rows | Format-Table -AutoSize | Out-String -Width 200
if ($Revert) { 'ย้อนกลับแล้ว: เซฟรหัสได้ตามเดิม · เลิกบังคับลง LastPass (ปิดแล้วเปิดเบราว์เซอร์ใหม่)' } else { 'เสร็จ: ปิดการเซฟรหัสใหม่ · LastPass จะลงเองในทุกโปรไฟล์หลังเปิดเบราว์เซอร์ใหม่ · ล็อกอิน LastPass ครั้งแรกในแต่ละโปรไฟล์' }
