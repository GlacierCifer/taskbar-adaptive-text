# ---------------------------------------------------------------
# lib/Sampling.ps1 - 壁纸来源、亮度采样、文字颜色判定
# 由 TaskbarCore.ps1 dot-source 引入，不要单独运行。
# ---------------------------------------------------------------

$Desktop   = 'HKCU:\Control Panel\Desktop'
$Threshold = 140      # 亮度阈值 0-255：低于 -> 白字；高于 -> 黑字
$BandRatio = 0.03     # 取壁纸底部 3%（1600px 屏约等于 48px 任务栏）


# ---------------------------------------------------------------- 采样加速
# PowerShell 里逐像素 GetPixel 很慢（每轮 5000+ 次），把缩略图和统计挪进 C#。
if (-not ('TaSampler' -as [type])) {
    Add-Type -ReferencedAssemblies System.Drawing @"
using System;
using System.Drawing;
using System.Drawing.Imaging;

public static class TaSampler
{
    // 把图缩到 96 宽再算「主色」，返回 0xRRGGBB；全黑等极端情况返回 -1
    public static int MainColor(Bitmap src)
    {
        int w = 96;
        int h = Math.Max(1, (int)((long)w * src.Height / Math.Max(1, src.Width)));
        if (h > 120) h = 120;
        using (var small = new Bitmap(src, w, h))
        {
            int n = 2048;
            double[] cnt = new double[n], sr = new double[n], sg = new double[n], sb = new double[n], ss = new double[n], sl = new double[n];
            var rect = new Rectangle(0, 0, w, h);
            BitmapData data = small.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int stride = data.Stride;
                byte[] buf = new byte[stride * h];
                System.Runtime.InteropServices.Marshal.Copy(data.Scan0, buf, 0, buf.Length);
                for (int y = 0; y < h; y++)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x++)
                    {
                        int i = row + x * 4;
                        int b = buf[i], g = buf[i + 1], r = buf[i + 2];
                        int max = Math.Max(r, Math.Max(g, b));
                        int min = Math.Min(r, Math.Min(g, b));
                        double sat = max > 0 ? (max - min) / (double)max : 0.0;
                        double light = (r + g + b) / 765.0;
                        double weight = (light < 0.06 || light > 0.94) ? 0.15 : 1.0;
                        int idx = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5);
                        cnt[idx] += weight;
                        sr[idx] += r * weight; sg[idx] += g * weight; sb[idx] += b * weight;
                        ss[idx] += sat * weight; sl[idx] += light * weight;
                    }
                }
            }
            finally { small.UnlockBits(data); }

            int best = -1; double bestScore = -1;
            for (int i = 0; i < n; i++)
            {
                if (cnt[i] <= 0) continue;
                double sat = ss[i] / cnt[i], light = sl[i] / cnt[i];
                double score = cnt[i] * (0.25 + sat) * (1.0 - Math.Abs(light - 0.5) * 0.6);
                if (score > bestScore) { bestScore = score; best = i; }
            }
            if (best < 0) return -1;
            int rr = (int)Math.Round(sr[best] / cnt[best]);
            int gg = (int)Math.Round(sg[best] / cnt[best]);
            int bb = (int)Math.Round(sb[best] / cnt[best]);
            if (Math.Max(rr, Math.Max(gg, bb)) < 48) return -1;
            return (rr << 16) | (gg << 8) | bb;
        }
    }

    // 区域里深色像素多还是浅色多：返回 true 表示深色占多数（该用白字）
    public static bool DarkMajority(Bitmap src, int x0, int x1, int y0, int y1, int stepX, int stepY)
    {
        int dark = 0, light = 0;
        var rect = new Rectangle(0, 0, src.Width, src.Height);
        BitmapData data = src.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            int stride = data.Stride;
            byte[] buf = new byte[stride * src.Height];
            System.Runtime.InteropServices.Marshal.Copy(data.Scan0, buf, 0, buf.Length);
            if (x1 > src.Width) x1 = src.Width;
            if (y1 > src.Height) y1 = src.Height;
            for (int y = Math.Max(0, y0); y < y1; y += stepY)
            {
                int row = y * stride;
                for (int x = Math.Max(0, x0); x < x1; x += stepX)
                {
                    int i = row + x * 4;
                    int lum = (30 * buf[i + 2] + 59 * buf[i + 1] + 11 * buf[i]) / 100;
                    if (lum < 128) dark++; else light++;
                }
            }
        }
        finally { src.UnlockBits(data); }
        return dark >= light;
    }

    // 便宜的画面签名：抽样 24 个点，颜色有变化签名就变
    public static ulong Signature(Bitmap src, int x0, int x1, int y0, int y1)
    {
        ulong hash = 1469598103934665603UL;
        int n = 24;
        for (int k = 0; k < n; k++)
        {
            int x = x0 + (int)((long)(x1 - x0) * k / Math.Max(1, n - 1));
            int y = (y0 + y1) / 2;
            if (x >= src.Width) x = src.Width - 1;
            if (y >= src.Height) y = src.Height - 1;
            Color c = src.GetPixel(x, y);
            hash = (hash ^ (ulong)(c.R << 16 | c.G << 8 | c.B)) * 1099511628211UL;
            y = y0 + (int)((long)(y1 - y0) * k / Math.Max(1, n - 1));
            c = src.GetPixel(x, y);
            hash = (hash ^ (ulong)(c.R << 16 | c.G << 8 | c.B)) * 1099511628211UL;
        }
        return hash;
    }
}
"@
}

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

function Get-TaskbarMajorityMode {
    # 按「被文字压住的区域里，深色和浅色谁占的面积多」判断：深色多 -> 白字
    $tb = [DeskBandNative]::FindWindow('Shell_TrayWnd', $null)
    if ($tb -eq [IntPtr]::Zero) { return $null }
    $tr = New-Object DeskBandNative+WR
    [void][DeskBandNative]::GetWindowRect($tb, [ref]$tr)
    $w = $tr.Right - $tr.Left; $h = $tr.Bottom - $tr.Top
    if ($w -lt 400 -or $h -lt 24) { return $null }

    $bmp = New-Object System.Drawing.Bitmap $w, $h
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try { $g.CopyFromScreen($tr.Left, $tr.Top, 0, 0, (New-Object System.Drawing.Size $w, $h)) }
        finally { $g.Dispose() }
        $xFrom = [Math]::Max(120, $w - 520)
        $y0 = [Math]::Max(3, [int]($h * 0.18))
        $y1 = [Math]::Max($y0, [int]($h * 0.42))
        if ([TaSampler]::DarkMajority($bmp, $xFrom, $w - 12, $y0, $y1, 3, 2)) { return 'white' }
        return 'black'
    } catch {
        return $null
    } finally {
        $bmp.Dispose()
    }
}

function Get-TaskbarState {
    # 一次截图同时得到「画面指纹」和「深色/浅色多数」，省掉重复截屏
    $tb = [DeskBandNative]::FindWindow('Shell_TrayWnd', $null)
    if ($tb -eq [IntPtr]::Zero) { return $null }
    $tr = New-Object DeskBandNative+WR
    [void][DeskBandNative]::GetWindowRect($tb, [ref]$tr)
    $w = $tr.Right - $tr.Left; $h = $tr.Bottom - $tr.Top
    if ($w -lt 400 -or $h -lt 24) { return $null }
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try { $g.CopyFromScreen($tr.Left, $tr.Top, 0, 0, (New-Object System.Drawing.Size $w, $h)) }
        finally { $g.Dispose() }

        $xFrom = [Math]::Max(120, $w - 560)
        $y0 = [Math]::Max(3, [int]($h * 0.18))
        $y1 = [Math]::Max($y0, [int]($h * 0.42))
        $sig = [TaSampler]::Signature($bmp, $xFrom, $w - 12, $y0, $y1)
        $voteFrom = [Math]::Max(120, $w - 520)
        $vote = 'black'
        if ([TaSampler]::DarkMajority($bmp, $voteFrom, $w - 12, $y0, $y1, 3, 2)) { $vote = 'white' }
        return @{ signature = $sig; mode = $vote }
    } catch {
        return $null
    } finally {
        $bmp.Dispose()
    }
}

function Get-TaskbarProbe {
    # 便宜的画面指纹（24 个点）：没变就让调用方直接跳过后续统计
    $tb = [DeskBandNative]::FindWindow('Shell_TrayWnd', $null)
    if ($tb -eq [IntPtr]::Zero) { return $null }
    $tr = New-Object DeskBandNative+WR
    [void][DeskBandNative]::GetWindowRect($tb, [ref]$tr)
    $w = $tr.Right - $tr.Left; $h = $tr.Bottom - $tr.Top
    if ($w -lt 400 -or $h -lt 24) { return $null }
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try { $g.CopyFromScreen($tr.Left, $tr.Top, 0, 0, (New-Object System.Drawing.Size $w, $h)) }
        finally { $g.Dispose() }
        return [TaSampler]::Signature($bmp, [Math]::Max(120, $w - 560), $w - 12,
            [Math]::Max(3, [int]($h * 0.18)), [Math]::Max(4, [int]($h * 0.42)))
    } catch {
        return $null
    } finally {
        $bmp.Dispose()
    }
}
function Get-DesiredTextModes([string]$TextMode, [string]$KnownMode = '') {
    # 返回 @{ clock = 'white'|'black'; tray = ... }；判不出来返回 $null
    if ($TextMode -eq 'white') { return @{ clock = 'white'; tray = 'white' } }
    if ($TextMode -eq 'black') { return @{ clock = 'black'; tray = 'black' } }

    if ($KnownMode) { return @{ clock = $KnownMode; tray = $KnownMode } }

    $mode = Get-TaskbarMajorityMode
    if ($mode) { return @{ clock = $mode; tray = $mode } }

    # 退化：整条任务栏中位数
    $lum = Get-TaskbarBandLuminance
    if ($null -eq $lum) { $lum = Get-ClockBandLuminance }
    if ($null -eq $lum) {
        $src = Get-TargetSource
        if ($src) { $lum = Get-BandLuminance $src.Path }
    }
    if ($null -eq $lum) { return $null }
    $m = 'white'
    if ($lum -ge $Threshold) { $m = 'black' }
    return @{ clock = $m; tray = $m }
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

function Get-ShellExplorerProcess {
    # 任务栏窗口属于哪个 explorer 进程（= 当前的 shell），崩溃监测用
    $tb = [DeskBandNative]::FindWindow('Shell_TrayWnd', $null)
    if ($tb -eq [IntPtr]::Zero) { return $null }
    $procId = 0
    [void][DeskBandNative]::GetWindowThreadProcessId($tb, [ref]$procId)
    if ($procId -le 0) { return $null }
    return (Get-Process -Id $procId -ErrorAction SilentlyContinue)
}

function Get-DesiredTextColor([string]$TextMode) {
    # 兼容旧调用：只返回时钟那个颜色
    $modes = Get-DesiredTextModes $TextMode
    if (-not $modes) { return $null }
    return $modes.clock
}

