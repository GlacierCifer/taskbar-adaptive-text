$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------
# bootstrap.ps1 - online one-click installer
# Downloads a snapshot of the repo and runs install.ps1.
#
# Usage (PowerShell):
#   irm https://cdn.jsdelivr.net/gh/GlacierCifer/taskbar-adaptive-text@main/bootstrap.ps1 | iex
#
# By ZhuSun (GlacierCifer).
# Bugs: report to the author.
# ---------------------------------------------------------------

$repo   = 'GlacierCifer/taskbar-adaptive-text'
$branch = 'main'
$id     = [guid]::NewGuid().ToString('N')
$zip    = Join-Path $env:TEMP ("tba-$id.zip")
$dir    = Join-Path $env:TEMP ("tba-$id")

$cacheBust = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$urls = @(
    "https://codeload.github.com/$repo/zip/refs/heads/$branch`?v=$cacheBust",
    "https://ghfast.top/https://github.com/$repo/archive/refs/heads/$branch.zip`?v=$cacheBust",
    "https://github.com/$repo/archive/refs/heads/$branch.zip`?v=$cacheBust"
)

Write-Host ''
Write-Host 'Taskbar text auto-contrast - online installer'
Write-Host 'Downloading package...'

$ok = $false
foreach ($u in $urls) {
    try {
        Invoke-WebRequest -Uri $u -OutFile $zip -TimeoutSec 120 -UseBasicParsing -Headers @{ 'Cache-Control' = 'no-cache' }
        if ((Get-Item $zip).Length -gt 1000) { $ok = $true; break }
    } catch {
        Write-Host ("  mirror failed: {0}" -f $u)
    }
}
if (-not $ok) {
    Write-Host 'Download failed. Check your network and try again.' -ForegroundColor Red
    exit 1
}

if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
$extracted = $false
try {
    Expand-Archive -LiteralPath $zip -DestinationPath $dir -ErrorAction Stop
    $extracted = $true
} catch {
    # 兜底：某些 PowerShell 5.1 上 Expand-Archive 会因 .NET 重载缺失而失败
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $dir)
        $extracted = $true
    } catch { }
}
if (-not $extracted) {
    Write-Host 'Extract failed.' -ForegroundColor Red
    exit 1
}
$installer = Join-Path $dir ("taskbar-adaptive-text-$branch\install.ps1")
if (-not (Test-Path $installer)) {
    Write-Host 'install.ps1 not found in the downloaded package.' -ForegroundColor Red
    exit 1
}

& $installer

Remove-Item $zip -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host 'Done. The tray icon may be hidden under the "^" arrow - pin it once.' -ForegroundColor Green
