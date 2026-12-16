<#
  WCR Hub — host\build.ps1  (Windows PowerShell 5.1)
  คอมไพล์ host\WcrHub.cs → WcrHub.exe ด้วย csc.exe ที่มากับ Windows (.NET Framework 4.x · ไม่ต้องมี Visual Studio/dotnet)
  แล้วคัดลอก DLL ของ WebView2 3 ตัวไปไว้ข้าง exe · ตัวติดตั้งเรียกไฟล์นี้บนเครื่องผู้ใช้แต่ละคน

  build.ps1 [-OutDir <dir>]     ค่าเริ่ม = host\bin\
  exit code 0 = สำเร็จ · อื่นๆ = ล้ม (ข้อความ error ของ csc พิมพ์ออก stdout)
#>
[CmdletBinding()]
param([string]$OutDir)

$ErrorActionPreference = 'Stop'
$hostDir = $PSScriptRoot
$appRoot = Split-Path -Parent $hostDir
if (-not $OutDir) { $OutDir = Join-Path $hostDir 'bin' }
$OutDir = [IO.Path]::GetFullPath($OutDir)

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { Write-Output "ERROR: ไม่พบ csc.exe ที่ $csc"; exit 2 }

$lib = Join-Path $hostDir 'lib'
$core = Join-Path $lib 'Microsoft.Web.WebView2.Core.dll'
$winforms = Join-Path $lib 'Microsoft.Web.WebView2.WinForms.dll'
$loader = Join-Path $lib 'WebView2Loader.dll'
$src = Join-Path $hostDir 'WcrHub.cs'
$manifest = Join-Path $hostDir 'app.manifest'
$ico = Join-Path $appRoot 'brand\wcr-hub.ico'
foreach ($f in @($core, $winforms, $loader, $src, $manifest)) {
  if (-not (Test-Path -LiteralPath $f)) { Write-Output "ERROR: ไม่พบไฟล์ $f"; exit 3 }
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$exe = Join-Path $OutDir 'WcrHub.exe'

$cscArgs = @(
  '/nologo', '/target:winexe', '/platform:x64', '/optimize+', '/codepage:65001', '/warn:3',
  "/out:$exe",
  "/win32manifest:$manifest",
  "/reference:$core", "/reference:$winforms",
  '/reference:System.dll', '/reference:System.Core.dll', '/reference:System.Drawing.dll',
  '/reference:System.Windows.Forms.dll', '/reference:System.Web.Extensions.dll'
)
if (Test-Path -LiteralPath $ico) { $cscArgs += "/win32icon:$ico" } else { Write-Output "WARN: ไม่พบ $ico (exe จะใช้ไอคอนปกติ)" }
$cscArgs += $src

$sw = [Diagnostics.Stopwatch]::StartNew()
$out = & $csc $cscArgs 2>&1
$code = $LASTEXITCODE
$out | ForEach-Object { Write-Output ([string]$_) }
if ($code -ne 0) { Write-Output "ERROR: csc ล้ม (exit $code)"; exit $code }

foreach ($f in @($core, $winforms, $loader)) { Copy-Item -LiteralPath $f -Destination $OutDir -Force }
Write-Output ("OK: {0} ({1:N0} bytes) - {2} ms" -f $exe, (Get-Item -LiteralPath $exe).Length, $sw.ElapsedMilliseconds)
exit 0
