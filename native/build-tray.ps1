# 编译托盘程序（C# 版）
#   用法：pwsh -NoProfile -File native\build-tray.ps1
#   产物：native\TaskbarTray.exe（~260KB，内嵌 app.ico）
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here

$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) {
    $csc = 'C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path $csc)) { throw '找不到 csc.exe（需要 .NET Framework 4.x）' }

$out = Join-Path $here 'TaskbarTray.exe'
$icon = Join-Path $root 'app.ico'
$args = @('/nologo', '/target:winexe', '/r:System.IO.Compression.FileSystem.dll', "/out:$out")
if (Test-Path $icon) { $args += "/win32icon:$icon" }
$args += (Join-Path $here 'TaskbarTray.cs')

& $csc @args
if ($LASTEXITCODE -ne 0) { throw "编译失败（exit $LASTEXITCODE）" }
"OK: $out  ({0:N0} bytes)" -f (Get-Item $out).Length
