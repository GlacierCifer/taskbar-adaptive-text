# ---------------------------------------------------------------
# lib/Accent.ps1 - 重点色跟随壁纸（模仿 Wallpaper Engine 的做法）
#
# 流程：取壁纸主色 -> 写 Windows 重点色注册表 -> 广播重绘
#   HKCU\Software\Microsoft\Windows\DWM\AccentColor            （ARGB，0xAARRGGBB）
#   HKCU\Software\Microsoft\Windows\DWM\ColorizationColor     （ARGB，0xC4RRGGBB）
#   HKCU\Software\Microsoft\Windows\DWM\ColorizationAfterglow （同上）
#   HKCU\...\Explorer\Accent\AccentColorMenu / StartColorMenu （ARGB）
#   HKCU\...\Explorer\Accent\AccentPalette                    （8 段色板，BGRA）
#
# 取色优先用「屏幕上的壁纸层」（WorkerW 窗口，WE / 动态壁纸 / 静态壁纸都一样），
# 抓不到才退回壁纸文件。
# 色板是按基色做明度渐变生成的近似值（微软自己的算法没公开），主要影响开始菜单磁贴底色。
#
# 由 TaskbarCore.ps1 dot-source 引入，不要单独运行。
# ---------------------------------------------------------------

$DwmKey = 'HKCU:\Software\Microsoft\Windows\DWM'
$AccKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent'

$script:lastAccentRgb = $null
$script:lastAccentTag = $null

function Get-BitmapMainColor([System.Drawing.Bitmap]$Bmp) {
    # 返回 0xRRGGBB；缩略图 + 定长数组做颜色统计（不用哈希表，PS 5.1 在函数里会出幺蛾子）
    $small = $null
    try {
        $w = 96
        $h = [Math]::Max(1, [int]($w * $Bmp.Height / [Math]::Max(1, $Bmp.Width)))
        if ($h -gt 120) { $h = 120 }
        $small = New-Object System.Drawing.Bitmap $Bmp, $w, $h

        $n = 2048
        $cnt = New-Object 'double[]' $n
        $sumR = New-Object 'double[]' $n
        $sumG = New-Object 'double[]' $n
        $sumB = New-Object 'double[]' $n
        $sumS = New-Object 'double[]' $n
        $sumL = New-Object 'double[]' $n

        for ($y = 0; $y -lt $h; $y++) {
            for ($x = 0; $x -lt $w; $x++) {
                $p = $small.GetPixel($x, $y)
                $max = [Math]::Max($p.R, [Math]::Max($p.G, $p.B))
                $min = [Math]::Min($p.R, [Math]::Min($p.G, $p.B))
                $sat = 0.0
                if ($max -gt 0) { $sat = ($max - $min) / [double]$max }
                $light = ($p.R + $p.G + $p.B) / 765.0
                $weight = 1.0
                if ($light -lt 0.06 -or $light -gt 0.94) { $weight = 0.15 }

                $idx = ([int]($p.R / 32) -shl 6) -bor ([int]($p.G / 32) -shl 3) -bor [int]($p.B / 32)
                $cnt[$idx] += $weight
                $sumR[$idx] += $p.R * $weight
                $sumG[$idx] += $p.G * $weight
                $sumB[$idx] += $p.B * $weight
                $sumS[$idx] += $sat * $weight
                $sumL[$idx] += $light * $weight
            }
        }

        $bestIdx = -1
        $bestScore = -1.0
        for ($i = 0; $i -lt $n; $i++) {
            if ($cnt[$i] -le 0) { continue }
            $sat = $sumS[$i] / $cnt[$i]
            $light = $sumL[$i] / $cnt[$i]
            $score = $cnt[$i] * (0.25 + $sat) * (1.0 - [Math]::Abs($light - 0.5) * 0.6)
            if ($score -gt $bestScore) { $bestScore = $score; $bestIdx = $i }
        }
        if ($bestIdx -lt 0) { return $null }

        $r = [int][Math]::Round($sumR[$bestIdx] / $cnt[$bestIdx])
        $g = [int][Math]::Round($sumG[$bestIdx] / $cnt[$bestIdx])
        $b = [int][Math]::Round($sumB[$bestIdx] / $cnt[$bestIdx])
        if ([Math]::Max($r, [Math]::Max($g, $b)) -lt 48) {
            # 画面几乎全黑：给一个中性深蓝，别写纯黑
            return 0x1E3A5F
        }
        return ([int]$r * 65536 + [int]$g * 256 + [int]$b)
    } catch {
        return $null
    } finally {
        if ($small) { $small.Dispose() }
    }
}

function Get-ImageMainColor([string]$Path) {
    $img = $null
    $bmp = $null
    try {
        $img = [System.Drawing.Image]::FromFile($Path)
        $bmp = New-Object System.Drawing.Bitmap $img
        return (Get-BitmapMainColor $bmp)
    } catch {
        return $null
    } finally {
        if ($bmp) { $bmp.Dispose() }
        if ($img) { $img.Dispose() }
    }
}

function Get-WallpaperLayerColor {
    # 直接从屏幕上的壁纸层（Progman 下的 WorkerW）取色：WE / Motion / 静态壁纸都适用
    if (-not ('DeskBandNative' -as [type])) { return $null }
    $pm = [DeskBandNative]::Find('Progman')
    if ($pm -eq [IntPtr]::Zero) { return $null }
    $layer = [IntPtr]::Zero
    for ($c = [DeskBandNative]::GetWindow($pm, 5); $c -ne [IntPtr]::Zero; $c = [DeskBandNative]::GetWindow($c, 2)) {
        if ([DeskBandNative]::Cls($c) -eq 'WorkerW') { $layer = $c; break }
    }
    if ($layer -eq [IntPtr]::Zero) { $layer = $pm }

    $r = New-Object DeskBandNative+WR
    [void][DeskBandNative]::GetWindowRect($layer, [ref]$r)
    $w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
    if ($w -lt 200 -or $h -lt 200) { return $null }

    $bmp = $null
    try {
        # 只取 1/4 分辨率，快
        $bmp = New-Object System.Drawing.Bitmap ([int]($w / 4)), ([int]($h / 4))
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $g.GetHdc()
        try {
            if (-not [DeskBandNative]::PrintWindow($layer, $hdc, 2)) { return $null }
        } finally {
            $g.ReleaseHdc($hdc)
            $g.Dispose()
        }
        return (Get-BitmapMainColor $bmp)
    } catch {
        return $null
    } finally {
        if ($bmp) { $bmp.Dispose() }
    }
}

function New-AccentPalette([int]$Rgb) {
    # 8 段 BGRA：明度从亮到暗，第 8 段 alpha=0（Windows 的惯例）
    $r = ($Rgb -shr 16) -band 0xFF
    $g = ($Rgb -shr 8) -band 0xFF
    $b = $Rgb -band 0xFF
    $factors = @(1.0, 0.82, 0.70, 0.58, 0.46, 0.34, 0.22)
    $bytes = New-Object System.Collections.Generic.List[byte]
    foreach ($f in $factors) {
        # 色板每组 4 字节是 R,G,B,A（写反了会变成另一个颜色）
        $bytes.Add([byte][Math]::Min(255, [Math]::Round($r * $f)))
        $bytes.Add([byte][Math]::Min(255, [Math]::Round($g * $f)))
        $bytes.Add([byte][Math]::Min(255, [Math]::Round($b * $f)))
        $bytes.Add([byte]255)
    }
    $bytes.Add([byte][Math]::Min(255, [Math]::Round($r * 1.15)))
    $bytes.Add([byte][Math]::Min(255, [Math]::Round($g * 1.15)))
    $bytes.Add([byte][Math]::Min(255, [Math]::Round($b * 1.15)))
    $bytes.Add([byte]0)
    return $bytes.ToArray()
}

function Set-WindowsAccent([int]$Rgb) {
    try {
        $r = ($Rgb -shr 16) -band 0xFF
        $g = ($Rgb -shr 8) -band 0xFF
        $b = $Rgb -band 0xFF

        # Windows 把这些 DWord 都按 ARGB（0xAARRGGBB）读，写成 ABGR 会变成另一个颜色
        $argb = [int](0xFF000000 -bor ($r -shl 16) -bor ($g -shl 8) -bor $b)
        Set-ItemProperty -Path $DwmKey -Name 'AccentColor' -Value $argb -Type DWord -ErrorAction SilentlyContinue

        $colorization = [int](0xC4000000 -bor ($r -shl 16) -bor ($g -shl 8) -bor $b)
        Set-ItemProperty -Path $DwmKey -Name 'ColorizationColor' -Value $colorization -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $DwmKey -Name 'ColorizationAfterglow' -Value $colorization -Type DWord -ErrorAction SilentlyContinue

        Set-ItemProperty -Path $AccKey -Name 'AccentColorMenu' -Value $argb -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $AccKey -Name 'StartColorMenu' -Value $argb -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $AccKey -Name 'AccentPalette' -Value (New-AccentPalette $Rgb) -Type Binary -ErrorAction SilentlyContinue

        $r2 = [IntPtr]::Zero
        [void][TbStyleNative]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [IntPtr]::Zero,
            'ImmersiveColorSet', 2, 2000, [ref]$r2)
        [void][TbStyleNative]::SendMessageTimeout([IntPtr]0xffff, 0x0320, [IntPtr]$argb,
            [IntPtr]::Zero, 2, 2000, [ref]$r2)
        # 关键：让开始菜单/外壳重读强调色（只广播前两条时 Start 不会刷新）
        [void][TbStyleNative]::SendMessageTimeout([IntPtr]0xffff, 0x031A,
            [IntPtr]::Zero, [IntPtr]::Zero, 2, 2000, [ref]$r2)
        return $true
    } catch {
        return $false
    }
}

function Get-WallpaperSchemeColor([string]$Path) {
    # 壁纸引擎（WE）的重点色来源：壁纸项目里作者定义的 schemecolor（0..1 的 RGB 浮点）
    # 位置：<壁纸目录>\project.json 的 general.properties.schemecolor.value
    if (-not $Path) { return $null }
    $dir = Split-Path -Parent $Path
    for ($i = 0; $i -lt 3 -and $dir; $i++) {
        $pj = Join-Path $dir 'project.json'
        if (Test-Path $pj) {
            try {
                $j = Get-Content $pj -Raw | ConvertFrom-Json
                $sc = $j.general.properties.schemecolor
                if ($sc -and $sc.value) {
                    $parts = ([string]$sc.value) -split '\s+'
                    if ($parts.Count -ge 3) {
                        $r = [int][Math]::Round([double]$parts[0] * 255)
                        $g = [int][Math]::Round([double]$parts[1] * 255)
                        $b = [int][Math]::Round([double]$parts[2] * 255)
                        $r = [Math]::Max(0, [Math]::Min(255, $r))
                        $g = [Math]::Max(0, [Math]::Min(255, $g))
                        $b = [Math]::Max(0, [Math]::Min(255, $b))
                        if (($r + $g + $b) -gt 12) {
                            return ([int]$r * 65536 + [int]$g * 256 + [int]$b)
                        }
                    }
                }
            } catch { }
        }
        $dir = Split-Path -Parent $dir
    }
    return $null
}

function Update-WallpaperAccent {
    # 壁纸主色 -> 系统重点色。
    # 不做「同一张壁纸只算一次」的缓存（换壁纸时 source 标识可能不变），
    # 而是每次重算，颜色和上次差得够多才写注册表，避免每 10 秒刷一次。
    $src = Get-TargetSource
    if (-not $src) { return $null }

    # 1) 壁纸自带的配色（和壁纸引擎一致）2) 屏幕壁纸层主色 3) 壁纸文件主色
    $rgb = Get-WallpaperSchemeColor $src.Path
    $fromScheme = $null -ne $rgb
    if ($null -eq $rgb) { $rgb = Get-WallpaperLayerColor }
    if ($null -eq $rgb -and $src.Path -and (Test-Path $src.Path)) {
        $rgb = Get-ImageMainColor $src.Path
    }
    if ($null -eq $rgb) { return $null }

    if ($null -ne $script:lastAccentRgb) {
        $dr = [Math]::Abs((($rgb -shr 16) -band 0xFF) - (($script:lastAccentRgb -shr 16) -band 0xFF))
        $dg = [Math]::Abs((($rgb -shr 8) -band 0xFF) - (($script:lastAccentRgb -shr 8) -band 0xFF))
        $db = [Math]::Abs(($rgb -band 0xFF) - ($script:lastAccentRgb -band 0xFF))
        if (($dr + $dg + $db) -lt 24) { return $script:lastAccentRgb }
    }

    if (Set-WindowsAccent $rgb) {
        $script:lastAccentRgb = $rgb
        $script:lastAccentTag = $src.Kind
        try {
            Add-Content (Join-Path $env:TEMP 'textcolor-eval.log') -Value ('  accent rgb={0:X6} from {1}{2}' -f $rgb, $src.Kind, $(if ($fromScheme) { ' (schemecolor)' } else { '' }))
        } catch { }
        return $rgb
    }
    return $null
}
