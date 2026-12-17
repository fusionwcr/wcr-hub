<#
  ปิด/เปิด การเซฟรหัสผ่านใหม่ใน Chrome + Edge (นโยบาย PasswordManagerEnabled = 0)
  - ค่าเริ่มต้น = ผู้ใช้ Windows คนนี้ (HKCU) ไม่ต้อง Admin · -AllUsers = ทั้งเครื่อง (HKLM ต้อง Admin)
  - รหัสที่เซฟไว้แล้วยังอยู่และยังกรอกอัตโนมัติได้ · มีผลหลังปิดแล้วเปิดเบราว์เซอร์ใหม่
  - -Revert = ลบค่านี้ออก (กลับเป็นแบบเดิม) · ลบคีย์ทิ้งเฉพาะถ้าว่างเปล่าหลังลบ
  ใช้: powershell -NoProfile -ExecutionPolicy Bypass -File password-save.ps1 [-Revert] [-AllUsers] [-BackupDir <โฟลเดอร์>]
#>
param([switch]$Revert, [switch]$AllUsers, [string]$BackupDir)
$ErrorActionPreference = 'Stop'
$hive = if ($AllUsers) { 'HKLM:\SOFTWARE\Policies' } else { 'HKCU:\Software\Policies' }
$regHive = if ($AllUsers) { 'HKLM\SOFTWARE\Policies' } else { 'HKCU\Software\Policies' }
$keys = [ordered]@{ 'Chrome' = 'Google\Chrome'; 'Edge' = 'Microsoft\Edge' }
$name = 'PasswordManagerEnabled'

function Read-Val($path) {
  if (-not (Test-Path $path)) { return '(ไม่มีคีย์)' }
  $v = (Get-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue).$name
  if ($null -eq $v) { '(ไม่มีค่า)' } else { "$v" }
}

$rows = @()
foreach ($b in $keys.Keys) {
  $path = Join-Path $hive $keys[$b]
  $before = Read-Val $path
  if ($BackupDir -and (Test-Path $path)) {
    New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
    $f = Join-Path $BackupDir ("policy-$b-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.reg')
    & reg.exe export "$regHive\$($keys[$b])" $f /y | Out-Null
  }
  if ($Revert) {
    if (Test-Path $path) {
      Remove-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue
      $k = Get-Item $path
      if ($k.ValueCount -eq 0 -and $k.SubKeyCount -eq 0) { Remove-Item $path }
    }
  } else {
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    New-ItemProperty -Path $path -Name $name -PropertyType DWord -Value 0 -Force | Out-Null
  }
  $rows += [pscustomobject]@{ 'เบราว์เซอร์' = $b; 'คีย์' = "$regHive\$($keys[$b])"; 'เดิม' = $before; 'ใหม่' = (Read-Val $path) }
}
$rows | Format-Table -AutoSize | Out-String -Width 200
if ($Revert) { 'เปิดให้เซฟรหัสได้ตามเดิมแล้ว (ปิดแล้วเปิดเบราว์เซอร์ใหม่)' } else { 'ปิดการเซฟรหัสใหม่แล้ว · รหัสเดิมยังอยู่ · มีผลหลังปิดแล้วเปิดเบราว์เซอร์ใหม่' }
