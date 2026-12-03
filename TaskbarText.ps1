$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Drawing

# ---------------------------------------------------------------
# TaskbarText.ps1 - 任务栏文字明暗自适应（第三方插件）
#
# Windows 的任务栏文字颜色只有白/黑两档，绑定在“Windows 模式”上：
#   SystemUsesLightTheme = 0 -> 深色模式 -> 白字
#   SystemUsesLightTheme = 1 -> 浅色模式 -> 黑字
# 本脚本取当前壁纸底部一条（任务栏压住的那一段）的平均亮度，
# 壁纸变化时自动切档。只在切换时动作，不常驻干预其它设置。
#
# 作者：竺笋（GlacierCifer）
# 有 bug 请反馈给作者，与 TranslucentTB 原作者无关。
# ---------------------------------------------------------------

$Root      = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogFile   = Join-Path $Root 'TaskbarText.log'
$PidFile   = Join-Path $Root 'TaskbarText.pid'
$Threshold = 140      # 亮度阈值 0-255：低于 -> 白字；高于 -> 黑字
$Interval  = 5        # 秒，检查当前壁纸是否变化的间隔
$BandRatio = 0.03     # 取壁纸底部 3%（1600px 屏约等于 48px 任务栏）
$Persist   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$Desktop   = 'HKCU:\Control Panel\Desktop'

# 单实例保护：已有监听在跑就直接退出
$others = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'"
$others = $others | Where-Object { $_.CommandLine -like '*TaskbarText.ps1*' -and $_.ProcessId -ne $PID }
if ($others) { exit }

$PID | Out-File -FilePath $PidFile -Encoding ascii -Force

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class TbTextNative {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, IntPtr wParam,
        string lParam, uint flags, uint timeout, out IntPtr result);
}
"@

function Write-Log([string]$msg) {
    try {
        if ((Test-Path $LogFile) -and ((Get-Item $LogFile).Length -gt 200KB)) {
            Remove-Item $LogFile -Force
        }
        ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) |
            Out-File -FilePath $LogFile -Append -Encoding utf8
    } catch { }
}

# --------------------------------------------------------------- 壁纸来源

function Get-MotionAppPath {
    # MotionWallpaper 在跑时，其进程目录就是程序目录（含 Config\Wallpapers）
    $p = Get-Process 'motionwallpaper-agent', 'MotionWallpaper' -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($p -and $p.Path) {
        $d = Split-Path $p.Path -Parent
        if (Test-Path (Join-Path $d 'Config\runtime.json')) { return $d }
    }
    return $null
}

function Get-ActiveMediaId([string]$appPath) {
    $rt = Join-Path $appPath 'Config\runtime.json'
    if (-not (Test-Path $rt)) { return $null }
    try {
        $j = Get-Content $rt -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($j.activeMediaId) { return [string]$j.activeMediaId }
        foreach ($d in $j.displayStates) {
            if ($d.mediaId -and $d.state -eq 'applied') { return [string]$d.mediaId }
        }
    } catch { }
    return $null
}

function Get-MediaFolder([string]$appPath, [string]$mediaId) {
    $groups = Join-Path $appPath 'Wallpapers\Groups'
    if (-not (Test-Path $groups)) { return $null }
    foreach ($g in (Get-ChildItem $groups -Directory)) {
        $v = Join-Path $g.FullName ('Videos\' + $mediaId)
        if (Test-Path $v) { return $v }
    }
    return $null
}

function Get-TargetSource {
    $app = Get-MotionAppPath
    if ($app) {
        $id = Get-ActiveMediaId $app
        if ($id) {
            $dir = Get-MediaFolder $app $id
            if ($dir) {
                $poster = Join-Path $dir 'poster.png'
                if (Test-Path $poster) {
                    return @{ Kind = ('motion:' + $id); Path = $poster }
                }
            }
        }
    }
    $wp = (Get-ItemProperty -Path $Desktop -Name WallPaper -ErrorAction SilentlyContinue).WallPaper
    if ($wp -and (Test-Path $wp)) {
        $stamp = (Get-Item $wp).LastWriteTimeUtc.Ticks
        return @{ Kind = ('desktop:' + $wp + ':' + $stamp); Path = $wp }
    }
    return $null
}

function Get-BandLuminance([string]$path) {
    $img = $null; $bmp = $null
    try {
        $img = [System.Drawing.Image]::FromFile($path)
        $bmp = New-Object System.Drawing.Bitmap $img
        $bandH = [Math]::Max(2, [int]($bmp.Height * $BandRatio))
        $stepX = [Math]::Max(1, [int]($bmp.Width / 160))
        $sum = 0.0; $n = 0
        for ($y = $bmp.Height - $bandH; $y -lt $bmp.Height; $y += 2) {
            for ($x = 0; $x -lt $bmp.Width; $x += $stepX) {
                $p = $bmp.GetPixel($x, $y)
                $sum += 0.299 * $p.R + 0.587 * $p.G + 0.114 * $p.B
                $n++
            }
        }
        if ($n -eq 0) { return $null }
        return $sum / $n
    } catch {
        return $null
    } finally {
        if ($bmp) { $bmp.Dispose() }
        if ($img) { $img.Dispose() }
    }
}

function Set-TextMode([string]$mode) {
    $target = 1
    if ($mode -eq 'white') { $target = 0 }
    $cur = (Get-ItemProperty -Path $Persist -Name SystemUsesLightTheme -ErrorAction SilentlyContinue).SystemUsesLightTheme
    if ($null -ne $cur -and [int]$cur -eq $target) { return $false }
    Set-ItemProperty -Path $Persist -Name SystemUsesLightTheme -Value $target
    $r = [IntPtr]::Zero
    [TbTextNative]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [IntPtr]::Zero,
        'ImmersiveColorSet', 2, 2000, [ref]$r) | Out-Null
    return $true
}

function Invoke-Evaluation {
    $src = Get-TargetSource
    if (-not $src) { return $null }
    $lum = Get-BandLuminance $src.Path
    if ($null -eq $lum) { return $null }
    $mode = 'black'
    if ($lum -lt $Threshold) { $mode = 'white' }
    $changed = Set-TextMode $mode
    Write-Log ('kind={0} lum={1:N1} mode={2} applied={3}' -f $src.Kind, $lum, $mode, $changed)
    return $src.Kind
}

Write-Log 'watcher started (third-party add-on by 竺笋 / GlacierCifer)'
$lastKind = $null
while ($true) {
    try {
        $src = Get-TargetSource
        if ($src -and $src.Kind -ne $lastKind) {
            $lastKind = Invoke-Evaluation
        }
    } catch {
        Write-Log ('error: ' + $_.Exception.Message)
    }
    Start-Sleep -Seconds $Interval
}
