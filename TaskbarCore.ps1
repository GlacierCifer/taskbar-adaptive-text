# ---------------------------------------------------------------
# TaskbarCore.ps1 - 共享核心（被托盘与面板 dot-source）
#
# 作者：竺笋（GlacierCifer）
# 第三方插件。有 bug 请反馈给作者，与 TranslucentTB 原作者无关。
#
# 约定：调用方需先定义 $Root（脚本所在目录）再 dot-source 本文件。
# ---------------------------------------------------------------

$CfgFile   = Join-Path $Root 'config.json'
$Persist   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$Desktop   = 'HKCU:\Control Panel\Desktop'
$Threshold = 140      # 亮度阈值 0-255：低于 -> 白字；高于 -> 黑字
$BandRatio = 0.03     # 取壁纸底部 3%（1600px 屏约等于 48px 任务栏）
$Credit    = '第三方插件功能 · 有 Bug 请找 竺笋（GlacierCifer）· 与 TranslucentTB 原作者无关'

# TranslucentTB 定位（MSIX 版本）
$pkgDir = Get-ChildItem "$env:LOCALAPPDATA\Packages" -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like '*TranslucentTB*' } | Select-Object -First 1
$Pfn   = $null
$TbCfg = $null
if ($pkgDir) {
    $Pfn   = $pkgDir.Name
    $TbCfg = Join-Path $pkgDir.FullName 'RoamingState\settings.json'
}

if (-not ('TbStyleNative' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class TbStyleNative {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, string l, uint f, uint t, out IntPtr r);
}
"@
}

# ------------------------------------------------ 文字颜色（Windows 模式）

function Set-TextMode([string]$mode) {          # 'white' | 'black'
    $target = 1
    if ($mode -eq 'white') { $target = 0 }
    $cur = (Get-ItemProperty -Path $Persist -Name SystemUsesLightTheme -ErrorAction SilentlyContinue).SystemUsesLightTheme
    if ($null -ne $cur -and [int]$cur -eq $target) { return }
    Set-ItemProperty -Path $Persist -Name SystemUsesLightTheme -Value $target
    $r = [IntPtr]::Zero
    [TbStyleNative]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [IntPtr]::Zero,
        'ImmersiveColorSet', 2, 2000, [ref]$r) | Out-Null
}

# ------------------------------------------------ TranslucentTB 底色

function Get-TbColor {
    if (-not $TbCfg -or -not (Test-Path $TbCfg)) { return $null }
    $raw = Get-Content $TbCfg -Raw
    $m = [regex]::Match($raw, '(?s)"desktop_appearance"\s*:\s*\{.*?"color"\s*:\s*"([^"]*)"')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Stop-Tb {
    Get-Process TranslucentTB -ErrorAction SilentlyContinue | Stop-Process -Force
    $i = 0
    while ((Get-Process TranslucentTB -ErrorAction SilentlyContinue) -and $i -lt 20) {
        Start-Sleep -Milliseconds 150; $i++
    }
}

function Start-Tb {
    if (-not $Pfn) { return }
    Start-Process 'explorer.exe' -ArgumentList ("shell:AppsFolder\{0}!TranslucentTB" -f $Pfn)
    $i = 0
    while (-not (Get-Process TranslucentTB -ErrorAction SilentlyContinue) -and $i -lt 24) {
        Start-Sleep -Milliseconds 250; $i++
    }
}

function Set-TbColor([string]$argb8) {
    if (-not $TbCfg -or -not (Test-Path $TbCfg)) { return }
    if (-not $argb8) { $argb8 = '#00000000' }
    if ((Get-TbColor) -ieq $argb8) { return }
    Stop-Tb
    $raw = Get-Content $TbCfg -Raw
    $pattern = '(?s)("desktop_appearance"\s*:\s*\{.*?"accent"\s*:\s*")[^"]*(",\s*"color"\s*:\s*")[^"]*(")'
    $new = [regex]::Replace($raw, $pattern, {
        param($m)
        $m.Groups[1].Value + 'clear' + $m.Groups[2].Value + $argb8 + $m.Groups[3].Value
    })
    Set-Content -Path $TbCfg -Value $new -Encoding utf8 -NoNewline
    Start-Tb
}

# ------------------------------------------------ 配置

function Read-Config {
    # 新模型：text（文字颜色）和 bg（任务栏底色）是两个独立维度
    $default = [pscustomobject]@{ text = 'auto'; bg = 'clear'; color = '#1E3A5F'; alpha = 70; enforce = $false }
    if (-not (Test-Path $CfgFile)) { return $default }
    try {
        $j = Get-Content $CfgFile -Raw | ConvertFrom-Json

        # 旧格式（有 mode 字段）优先迁移：它的 text 字段是「白色/黑色」，不能当新格式
        if ($j.mode) {
            $text = 'auto'; $bg = 'clear'
            switch ([string]$j.mode) {
                'dark'   { $text = 'white' }
                'light'  { $text = 'black' }
                'custom' { $text = 'white'; $bg = 'custom'
                           if ([string]$j.text -eq 'black') { $text = 'black' } }
                default  { $text = 'auto' }
            }
            $color = [string]$j.color
            if ($color -notmatch '^#[0-9A-Fa-f]{6}$') { $color = '#000000' }
            return [pscustomobject]@{
                text = $text; bg = $bg; color = $color
                alpha = [int]$j.alpha; enforce = [bool]$j.enforce
            }
        }

        if ($j.text -or $j.bg) {
            $cfg = [pscustomobject]@{
                text    = ([string]$j.text).ToLower()
                bg      = ([string]$j.bg).ToLower()
                color   = [string]$j.color
                alpha   = [int]$j.alpha
                enforce = [bool]$j.enforce
            }
            if ($cfg.text -notin @('auto', 'white', 'black')) { $cfg.text = 'auto' }
            if ($cfg.bg -notin @('clear', 'custom')) { $cfg.bg = 'clear' }
            if ($cfg.color -notmatch '^#[0-9A-Fa-f]{6}$') { $cfg.color = $default.color }
            return $cfg
        }

    } catch { return $default }
}

function Test-LegacyConfig {
    if (-not (Test-Path $CfgFile)) { return $false }
    try { $j = Get-Content $CfgFile -Raw | ConvertFrom-Json; return [bool]$j.mode } catch { return $false }
}

function Save-Config([string]$Text, [string]$Bg, [string]$Color, [int]$Alpha, [bool]$Enforce = $false) {
    [pscustomobject]@{ text = $Text; bg = $Bg; color = $Color; alpha = $Alpha; enforce = $Enforce } |
        ConvertTo-Json -Compress | Set-Content -Path $CfgFile -Encoding utf8
}

function Get-Hex8([string]$rgb, [int]$pct) {
    $rgb = $rgb.TrimStart('#')
    if ($rgb.Length -ne 6) { $rgb = '000000' }
    $al = [int][math]::Round([math]::Max(0, [math]::Min(100, $pct)) * 255 / 100)
    return ('#{0}{1:X2}' -f $rgb.ToUpper(), $al)
}

# ------------------------------------------------ 壁纸来源与亮度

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

function Get-WallpaperEngineInstall {
    # 壁纸引擎：优先从运行中的进程定位，其次扫 Steam 库
    $p = Get-Process 'wallpaper32', 'wallpaper64', 'wallpaper_engine' -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($p -and $p.Path) {
        $d = Split-Path $p.Path -Parent
        if (Test-Path (Join-Path $d 'config.json')) { return $d }
    }
    $steamRoots = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Steam'),
        (Join-Path $env:ProgramFiles 'Steam'),
        'D:\Steam', 'C:\Steam'
    ) | Where-Object { $_ -and (Test-Path $_) }
    foreach ($s in $steamRoots) {
        $vdf = Join-Path $s 'steamapps\libraryfolders.vdf'
        if (-not (Test-Path $vdf)) { continue }
        foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) {
            $lib = $m.Groups[1].Value -replace '\\\\', '\'
            $we = Join-Path $lib 'steamapps\common\wallpaper_engine'
            if (Test-Path (Join-Path $we 'config.json')) { return $we }
        }
    }
    return $null
}

function Get-WallpaperEngineSource {
    $we = Get-WallpaperEngineInstall
    if (-not $we) { return $null }
    $cfg = Join-Path $we 'config.json'
    if (-not (Test-Path $cfg)) { return $null }
    try { $j = Get-Content $cfg -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { return $null }

    $prof = $null
    foreach ($prop in $j.PSObject.Properties) {
        if ($prop.Name -eq '?installdirectory') { continue }
        $v = $prop.Value
        if ($v -and $v.general -and $v.general.wallpaperconfig -and $v.general.wallpaperconfig.selectedwallpapers) {
            $prof = $v; break
        }
    }
    if (-not $prof) { return $null }

    $sel = $prof.general.wallpaperconfig.selectedwallpapers
    $keys = @($sel.PSObject.Properties.Name)
    if ($keys.Count -eq 0) { return $null }
    $mon = if ($keys -contains 'Monitor0') { 'Monitor0' } else { $keys[0] }
    $file = $sel.$mon.file
    if (-not $file) { return $null }

    $dir = Split-Path ($file -replace '/', '\') -Parent
    foreach ($n in 'preview.jpg', 'preview.png', 'preview.gif', 'preview.webp') {
        $p = Join-Path $dir $n
        if (Test-Path $p) { return @{ Kind = ('we:' + $file); Path = $p } }
    }
    return $null
}

function Get-TargetSource {
    # 壁纸引擎在跑就优先用它（它自己画壁纸层，不经过系统壁纸）
    if (Get-Process 'wallpaper32', 'wallpaper64', 'wallpaper_engine' -ErrorAction SilentlyContinue) {
        $we = Get-WallpaperEngineSource
        if ($we) { return $we }
    }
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

function Get-AutoTextMode {
    $src = Get-TargetSource
    if (-not $src) { return $null }
    $lum = Get-BandLuminance $src.Path
    if ($null -eq $lum) { return $null }
    $mode = 'black'
    if ($lum -lt $Threshold) { $mode = 'white' }
    return $mode
}

# ------------------------------------------------ 时钟/托盘区域的实时亮度

if (-not ('DeskBandNative' -as [type])) {
    Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class DeskBandNative {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out WR r);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, ref int pid);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    public struct WR { public int Left, Top, Right, Bottom; }
    public static string Cls(IntPtr h) { var sb = new StringBuilder(256); GetClassName(h, sb, 256); return sb.ToString(); }
    public static IntPtr Find(string cls) {
        IntPtr f = IntPtr.Zero;
        EnumWindows((h, l) => { if (Cls(h) == cls) { f = h; return false; } return true; }, IntPtr.Zero);
        return f;
    }
}
"@
}

function Get-ShellExplorerProcess {
    # 任务栏窗口属于哪个 explorer 进程（= 当前的 shell），崩溃监测用
    $tb = [DeskBandNative]::FindWindow('Shell_TrayWnd', $null)
    if ($tb -eq [IntPtr]::Zero) { return $null }
    $procId = 0
    [void][DeskBandNative]::GetWindowThreadProcessId($tb, [ref]$procId)
    if ($procId -le 0) { return $null }
    return (Get-Process -Id $procId -ErrorAction SilentlyContinue)
}

function Get-ClockBandLuminance {
    # 抓"壁纸层窗口"（Progman 下的 WorkerW），取任务栏右侧（时钟/托盘）背后那条的平均亮度。
    # 好处：不受窗口遮挡、不含桌面图标，量到的就是文字底下真实的底。
    $pm = [DeskBandNative]::Find('Progman')
    if ($pm -eq [IntPtr]::Zero) { return $null }
    $layer = [IntPtr]::Zero
    for ($c = [DeskBandNative]::GetWindow($pm, 5); $c -ne [IntPtr]::Zero; $c = [DeskBandNative]::GetWindow($c, 2)) {
        if ([DeskBandNative]::Cls($c) -eq 'WorkerW') { $layer = $c; break }
    }
    if ($layer -eq [IntPtr]::Zero) { $layer = $pm }

    $tb = [DeskBandNative]::FindWindow('Shell_TrayWnd', $null)
    if ($tb -eq [IntPtr]::Zero) { return $null }
    $tr = New-Object DeskBandNative+WR
    [DeskBandNative]::GetWindowRect($tb, [ref]$tr) | Out-Null
    if (($tr.Bottom - $tr.Top) -lt 20) { return $null }   # 任务栏自动隐藏时放弃

    $lr = New-Object DeskBandNative+WR
    [DeskBandNative]::GetWindowRect($layer, [ref]$lr) | Out-Null
    $w = $lr.Right - $lr.Left; $h = $lr.Bottom - $lr.Top
    if ($w -le 0 -or $h -le 0) { return $null }

    $img = $null
    try {
        $img = New-Object System.Drawing.Bitmap $w, $h
        $g = [System.Drawing.Graphics]::FromImage($img)
        $hdc = $g.GetHdc()
        $ok = $false
        try { $ok = [DeskBandNative]::PrintWindow($layer, $hdc, 2) }
        finally { $g.ReleaseHdc($hdc); $g.Dispose() }
        if (-not $ok) { return $null }

        # 任务栏右侧 360px、上下各留边，避开任务栏自身的图标行
        $x0 = [Math]::Max(1, ($tr.Right - $tr.Left) - 360)
        $x1 = [Math]::Min($w - 2, ($tr.Right - $tr.Left) - 12)
        $y0 = [Math]::Max(1, $tr.Top + 4)
        $y1 = [Math]::Min($h - 2, $tr.Bottom - 6)
        if ($x1 -le $x0 -or $y1 -le $y0) { return $null }

        $rect = New-Object System.Drawing.Rectangle 0, 0, $w, $h
        $data = $img.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                              [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        try {
            $stride = $data.Stride
            $buf = New-Object byte[] ($stride * $h)
            [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $buf, 0, $buf.Length)
            $sum = 0.0; $n = 0
            for ($y = $y0; $y -le $y1; $y += 2) {
                $row = $y * $stride
                for ($x = $x0; $x -le $x1; $x += 4) {
                    $i = $row + $x * 4
                    $sum += 0.299 * $buf[$i + 2] + 0.587 * $buf[$i + 1] + 0.114 * $buf[$i]
                    $n++
                }
            }
            if ($n -eq 0) { return $null }
            return $sum / $n
        } finally { $img.UnlockBits($data) }
    } catch {
        return $null
    } finally {
        if ($img) { $img.Dispose() }
    }
}

# ------------------------------------------------ 应用模式

function Test-ClockMod {
    # Windhawk 的 Taskbar Clock Customization 是否已安装（装了就能独立控制时钟文字色）
    return (Test-Path 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization\Settings')
}

function Get-TaskbarBandLuminance {
    # 截任务栏那条，取"中位亮度"当文字背后的底色（避开图标行，用中位数抗干扰）
    $tb = [DeskBandNative]::FindWindow('Shell_TrayWnd', $null)
    if ($tb -eq [IntPtr]::Zero) { return $null }
    $tr = New-Object DeskBandNative+WR
    [DeskBandNative]::GetWindowRect($tb, [ref]$tr) | Out-Null
    $w = $tr.Right - $tr.Left; $h = $tr.Bottom - $tr.Top
    if ($w -lt 400 -or $h -lt 24) { return $null }

    $bmp = New-Object System.Drawing.Bitmap $w, $h
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try { $g.CopyFromScreen($tr.Left, $tr.Top, 0, 0, (New-Object System.Drawing.Size $w, $h)) }
        finally { $g.Dispose() }

        $vals = New-Object 'System.Collections.Generic.List[int]'
        $y0 = [Math]::Max(3, [int]($h * 0.18))
        $y1 = [Math]::Max($y0, [int]($h * 0.42))
        # 只采样右端（时钟/托盘那一块），避免半亮半暗的壁纸把中位数带偏
        $xStart = [Math]::Max(240, $w - 700)
        $xEnd = $w - 20
        for ($y = $y0; $y -le $y1; $y += 2) {
            for ($x = $xStart; $x -lt $xEnd; $x += 4) {
                $c = $bmp.GetPixel($x, $y)
                $vals.Add([int](0.299 * $c.R + 0.587 * $c.G + 0.114 * $c.B))
            }
        }
        if ($vals.Count -eq 0) { return $null }
        $arr = $vals.ToArray()
        [Array]::Sort($arr)
        return [double]$arr[[int]($arr.Length / 2)]
    } catch {
        return $null
    } finally {
        $bmp.Dispose()
    }
}

function Test-TaskbarClock {
    # 用 UI 自动化确认任务栏里还有时钟（任务栏被样式搞空时，这里会读不到）
    try {
        Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes -ErrorAction SilentlyContinue
        $tb = [DeskBandNative]::FindWindow('Shell_TrayWnd', $null)
        if ($tb -eq [IntPtr]::Zero) { return $false }
        $root = [System.Windows.Automation.AutomationElement]::FromHandle($tb)
        $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants,
                             [System.Windows.Automation.Condition]::TrueCondition)
        foreach ($e in $all) {
            $n = $e.Current.Name
            if ($n -and $n -match '\d{1,2}[:：]\d{2}') { return $true }
        }
        return $false
    } catch {
        return $true   # 检测失败时不要误触发修复
    }
}
function Invoke-ElevatedHelper([string[]]$ExtraArgs) {
    # 以管理员身份拉起一次性助手（HKLM 需要提权），改完即退
    $helper = Join-Path $Root 'TaskbarTextColor.ps1'
    if (-not (Test-Path $helper)) { return $false }
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
              '-File', ('"' + $helper + '"')) + $ExtraArgs
    try {
        Start-Process 'powershell.exe' -Verb RunAs -WindowStyle Hidden -ArgumentList $args | Out-Null
        return $true
    } catch {
        return $false
    }
}

function Set-ClockModColor([string]$Color = '', [switch]$ClockOnly, [switch]$DisableStyler) {
    $extra = @()
    if ($Color) { $extra += @('-Color', $Color) }
    if ($ClockOnly) { $extra += '-ClockOnly' }
    if ($DisableStyler) { $extra += '-DisableStyler' }
    return (Invoke-ElevatedHelper $extra)
}

# ------------------------------------------------ 托盘图标取色（自研 Windhawk mod）

$TrayColorFile = Join-Path $Root 'tray-color.txt'
$TaskbarBgFile = Join-Path $Root 'taskbar-bg.txt'
$TrayModKey    = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-tray-colors'

function Test-TrayMod {
    # 自研 mod 是否已安装（没装就只控时钟，不影响其他功能）
    return (Test-Path $TrayModKey)
}

function Get-TrayModState {
    # 0 = 启用，1 = 禁用，$null = 未安装
    if (-not (Test-Path $TrayModKey)) { return $null }
    try { return [int](Get-ItemProperty $TrayModKey -Name Disabled -ErrorAction Stop).Disabled }
    catch { return 1 }
}

function Set-TrayModEnabled([bool]$Enabled) {
    $flag = '-DisableTrayMod'
    if ($Enabled) { $flag = '-EnableTrayMod' }
    return (Invoke-ElevatedHelper @($flag))
}

function Set-TrayColorFile([string]$Hex) {
    # 托盘图标颜色走文件：换颜色不需要管理员，也就不用每次换壁纸都弹提权
    if ($Hex -notmatch '^#[0-9A-Fa-f]{6}$') { return $false }
    $Hex = $Hex.ToUpper()
    try {
        $cur = ''
        if (Test-Path $TrayColorFile) { $cur = (Get-Content $TrayColorFile -Raw -ErrorAction SilentlyContinue) }
        if ($cur) { $cur = $cur.Trim() }
        if ($cur -ieq $Hex) { return $true }
        Set-Content -Path $TrayColorFile -Value $Hex -NoNewline -Encoding ascii
        return $true
    } catch { return $false }
}

# ------------------------------------------------ 自研取色 DLL（不依赖 Windhawk）

if (-not ('TaInjector' -as [type])) {
    Add-Type @"
using System;
using System.Text;
using System.Diagnostics;
using System.Runtime.InteropServices;
public class TaInjector {
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr VirtualAllocEx(IntPtr h, IntPtr addr, int size, uint type, uint protect);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool WriteProcessMemory(IntPtr h, IntPtr addr, byte[] buf, int size, out IntPtr written);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateRemoteThread(IntPtr h, IntPtr attr, int stack, IntPtr start, IntPtr param, uint flags, out IntPtr tid);
    [DllImport("kernel32.dll")] static extern IntPtr GetProcAddress(IntPtr module, string name);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
    [DllImport("kernel32.dll")] static extern IntPtr WaitForSingleObject(IntPtr h, int ms);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, ref int pid);

    public static int ShellPid() {
        IntPtr h = FindWindow("Shell_TrayWnd", null);
        if (h == IntPtr.Zero) return 0;
        int pid = 0;
        GetWindowThreadProcessId(h, ref pid);
        return pid;
    }

    public static bool IsLoaded(int pid, string moduleName) {
        try {
            using (Process p = Process.GetProcessById(pid)) {
                foreach (ProcessModule m in p.Modules) {
                    if (string.Equals(m.ModuleName, moduleName, StringComparison.OrdinalIgnoreCase)) return true;
                }
            }
        } catch { }
        return false;
    }

    public static string Inject(int pid, string dllPath) {
        IntPtr hp = OpenProcess(0x0002 | 0x0008 | 0x0010 | 0x0020 | 0x0400, false, pid);
        if (hp == IntPtr.Zero) return "OpenProcess failed " + Marshal.GetLastWin32Error();
        try {
            byte[] path = Encoding.Unicode.GetBytes(dllPath + "\0");
            IntPtr mem = VirtualAllocEx(hp, IntPtr.Zero, path.Length, 0x1000, 0x04);
            if (mem == IntPtr.Zero) return "VirtualAllocEx failed " + Marshal.GetLastWin32Error();
            IntPtr written;
            if (!WriteProcessMemory(hp, mem, path, path.Length, out written)) return "WriteProcessMemory failed " + Marshal.GetLastWin32Error();
            IntPtr load = GetProcAddress(GetModuleHandle("kernel32.dll"), "LoadLibraryW");
            IntPtr tid;
            IntPtr th = CreateRemoteThread(hp, IntPtr.Zero, 0, load, mem, 0, out tid);
            if (th == IntPtr.Zero) return "CreateRemoteThread failed " + Marshal.GetLastWin32Error();
            WaitForSingleObject(th, 5000);
            CloseHandle(th);
            return "ok";
        } finally {
            CloseHandle(hp);
        }
    }
}
"@ -ErrorAction SilentlyContinue
}

$NativeDll      = Join-Path $Root 'TaskbarColors.dll'
$NativeFailFile = Join-Path $Root 'native-failed.flag'

function Test-NativeColors {
    return ((Test-Path $NativeDll) -and -not (Test-Path $NativeFailFile))
}

function Install-NativeColors {
    # 把自研 DLL 注进当前的 shell explorer；已经注入过就跳过
    if (-not (Test-NativeColors)) { return $false }
    $spid = [TaInjector]::ShellPid()
    if ($spid -le 0) { return $false }
    if ([TaInjector]::IsLoaded($spid, 'TaskbarColors.dll')) { return $true }
    $r = [TaInjector]::Inject($spid, $NativeDll)
    try { Add-Content (Join-Path $env:TEMP 'textcolor-helper.log') -Value ((Get-Date -Format 'HH:mm:ss') + " native inject pid=$spid -> $r") } catch { }
    return ($r -eq 'ok')
}

function Set-TaskbarBgFile([string]$Argb8) {
    # 任务栏底色：#RRGGBBAA（和 TB 的 settings.json 同格式）。#00000000 = 全透明。
    if ($Argb8 -notmatch '^#[0-9A-Fa-f]{8}$') { return $false }
    $Argb8 = $Argb8.ToUpper()
    try {
        $cur = ''
        if (Test-Path $TaskbarBgFile) { $cur = (Get-Content $TaskbarBgFile -Raw -ErrorAction SilentlyContinue) }
        if ($cur) { $cur = $cur.Trim() }
        if ($cur -ieq $Argb8) { return $true }
        Set-Content -Path $TaskbarBgFile -Value $Argb8 -NoNewline -Encoding ascii
        return $true
    } catch { return $false }
}

function Get-TbStartupKey {
    # TranslucentTB 的 MSIX 启动任务状态（0=禁用 1=用户禁用 2=启用 3=策略禁用）
    $root = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
    $pkg = Get-ChildItem $root -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -like '*TranslucentTB*' } | Select-Object -First 1
    if (-not $pkg) { return $null }
    foreach ($sub in (Get-ChildItem $pkg.PSPath -ErrorAction SilentlyContinue)) {
        if ((Get-Item $sub.PSPath -ErrorAction SilentlyContinue).Property -contains 'State') { return $sub.PSPath }
    }
    return $null
}

function Set-TbStartupState([int]$State) {
    $key = Get-TbStartupKey
    if (-not $key) { return $false }
    try {
        Set-ItemProperty -Path $key -Name 'State' -Value $State -Type DWord -ErrorAction Stop
        return $true
    } catch { return $false }
}

function Apply-TextColor([string]$Desired) {
    # 颜色唯一出口：自研 DLL（优先）或 Windhawk mod 都读同一个颜色文件。
    # 两个都没有时才退：时钟 mod -> 系统深浅色。
    if (-not $Desired) { return }
    $hex = '#FFFFFF'
    if ($Desired -eq 'black') { $hex = '#000000' }
    Set-TrayColorFile $hex | Out-Null
    $loaded = $false
    if (Test-NativeColors) {
        try { $loaded = [TaInjector]::IsLoaded([TaInjector]::ShellPid(), 'TaskbarColors.dll') } catch { }
    }
    if ($loaded -or (Test-TrayMod)) { return }
    if (Test-ClockMod) {
        Set-ClockModColor $hex | Out-Null
        return
    }
    Set-TextMode $Desired
}
function Apply-Background([string]$Bg, [string]$Color, [int]$Alpha) {
    # 任务栏底色：custom 用配置色 + 透明度，其余全透明
    if ($Bg -eq 'custom') { Set-TaskbarBgFile (Get-Hex8 $Color $Alpha) | Out-Null }
    else { Set-TaskbarBgFile '#00000000' | Out-Null }
}

function Get-DesiredTextColor([string]$TextMode) {
    # 面板用：按文件源判断（托盘的自适应会用更准的实时截图）
    if ($TextMode -eq 'white') { return 'white' }
    if ($TextMode -eq 'black') { return 'black' }
    $tm = Get-AutoTextMode
    if ($tm) { return $tm }
    return 'white'
}

function Apply-Settings {
    # 从 config.json 读一遍并全部应用（面板和托盘共用）
    $cfg = Read-Config
    Apply-Background $cfg.bg $cfg.color ([int]$cfg.alpha)
    Apply-TextColor (Get-DesiredTextColor $cfg.text)
    return $cfg
}