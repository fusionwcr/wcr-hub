param([string]$Svg = (Join-Path $PSScriptRoot 'logo.svg'), [string]$Out = (Join-Path $PSScriptRoot 'wcr-hub.ico'), [int[]]$Sizes = @(16,24,32,48,64,256))
Add-Type -AssemblyName System.Drawing
$chrome = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
$tmp = Join-Path $env:TEMP ('wcrico_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $tmp | Out-Null
$svgUri = ([uri](Resolve-Path $Svg).Path).AbsoluteUri
$pngs = @()
foreach ($n in $Sizes) {
  $html = Join-Path $tmp "s$n.html"
  Set-Content $html -Encoding UTF8 "<!doctype html><html><body style='margin:0;background:transparent'><img src='$svgUri' width='$n' height='$n' style='display:block'></body></html>"
  $big = Join-Path $tmp "b$n.png"
  $p = Start-Process $chrome -Wait -PassThru -WindowStyle Hidden -ArgumentList '--headless=new','--disable-gpu',"--user-data-dir=$tmp\hl",'--window-size=600,600','--default-background-color=00000000',"--screenshot=$big",([uri]$html).AbsoluteUri
  $src = [System.Drawing.Bitmap]::new($big)
  $dst = $src.Clone([System.Drawing.Rectangle]::new(0,0,$n,$n), [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $f = Join-Path $tmp "i$n.png"; $dst.Save($f, [System.Drawing.Imaging.ImageFormat]::Png)
  $src.Dispose(); $dst.Dispose()
  $pngs += ,@($n, [System.IO.File]::ReadAllBytes($f))
}
$ms = [System.IO.MemoryStream]::new(); $bw = [System.IO.BinaryWriter]::new($ms)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$pngs.Count)
$off = 6 + 16 * $pngs.Count
foreach ($e in $pngs) {
  $n = $e[0]; $b = $e[1]; $d = if ($n -ge 256) { 0 } else { $n }
  $bw.Write([byte]$d); $bw.Write([byte]$d); $bw.Write([byte]0); $bw.Write([byte]0)
  $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$b.Length); $bw.Write([uint32]$off)
  $off += $b.Length
}
foreach ($e in $pngs) { $bw.Write($e[1]) }
$bw.Flush(); [System.IO.File]::WriteAllBytes($Out, $ms.ToArray())
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "OK $Out ($($pngs.Count) sizes: $($Sizes -join ','))"