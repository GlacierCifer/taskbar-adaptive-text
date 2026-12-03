$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------
# bootstrap.ps1 - online one-click installer
# Downloads a snapshot of the repo and runs install.ps1.
#
# Usage (PowerShell):
#   irm https://cdn.jsdelivr.net/gh/GlacierCifer/taskbar-adaptive-text@main/bootstrap.ps1 | iex
#
# Third-party add-on by ZhuSun (GlacierCifer).
# Bugs: report to the author, NOT to the TranslucentTB maintainer.
# ---------------------------------------------------------------

$repo   = 'GlacierCifer/taskbar-adaptive-text'
$branch = 'main'
$id     = [guid]::NewGuid().ToString('N')
$zip    = Join-Path $env:TEMP ("tba-$id.zip")
$dir    = Join-Path $env:TEMP ("tba-$id")

$urls = @(
    "https://ghfast.top/https://github.com/$repo/archive/refs/heads/$branch.zip",
    "https://codeload.github.com/$repo/zip/refs/heads/$branch",
    "https://github.com/$repo/archive/refs/heads/$branch.zip"
)

Write-Host ''
Write-Host 'Taskbar text auto-contrast - online installer'
Write-Host 'Downloading package...'

$ok = $false
foreach ($u in $urls) {
    try {
        Invoke-WebRequest -Uri $u -OutFile $zip -TimeoutSec 120 -UseBasicParsing
        if ((Get-Item $zip).Length -gt 1000) { $ok = $true; break }
    } catch {
        Write-Host ("  mirror failed: {0}" -f $u)
    }
}
if (-not $ok) {
    Write-Host 'Download failed. Check your network and try again.' -ForegroundColor Red
    exit 1
}

Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
$installer = Join-Path $dir ("taskbar-adaptive-text-$branch\install.ps1")
if (-not (Test-Path $installer)) {
    Write-Host 'install.ps1 not found in the downloaded package.' -ForegroundColor Red
    exit 1
}

& $installer

Remove-Item $zip -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host 'Done. The tray icon may be hidden under the "^" arrow - pin it once.' -ForegroundColor Green
