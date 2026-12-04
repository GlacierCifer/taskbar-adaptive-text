# ---------------------------------------------------------------
# lib/Config.ps1 - 配置读写与旧版本迁移
# 由 TaskbarCore.ps1 dot-source 引入，不要单独运行。
# ---------------------------------------------------------------

$CfgFile = Join-Path $Root 'config.json'

function Read-Config {
    # 新模型：text（文字颜色）和 bg（任务栏底色）是两个独立维度
    $default = [pscustomobject]@{ text = 'auto'; bg = 'clear'; color = '#1E3A5F'; alpha = 70; enforce = $false; accent = 'off' }
    if (-not (Test-Path $CfgFile)) { return $default }
    try {
        $j = Get-Content $CfgFile -Raw | ConvertFrom-Json

        # 旧格式（有 mode 字段）优先迁移：它的 text 字段是「白色/黑色」，不能当新格式
        if ($j.mode) {
            $text = 'auto'; $bg = 'clear'
            switch ([string]$j.mode) {
                'dark'   { $text = 'white' }
                'light'  { $text = 'black' }
                'custom' { $text = 'white'; $bg = 'solid'
                           if ([string]$j.text -eq 'black') { $text = 'black' } }
                default  { $text = 'auto' }
            }
            $color = [string]$j.color
            if ($color -notmatch '^#[0-9A-Fa-f]{6}$') { $color = '#000000' }
            return [pscustomobject]@{
                text = $text; bg = $bg; color = $color
                alpha = [int]$j.alpha; enforce = [bool]$j.enforce; accent = 'off'
            }
        }

        if ($j.text -or $j.bg) {
            $cfg = [pscustomobject]@{
                text    = ([string]$j.text).ToLower()
                bg      = ([string]$j.bg).ToLower()
                color   = [string]$j.color
                alpha   = [int]$j.alpha
                enforce = [bool]$j.enforce
                accent  = ([string]$j.accent).ToLower()
            }
            if ($cfg.text -notin @('auto', 'white', 'black')) { $cfg.text = 'auto' }
            if ($cfg.bg -eq 'custom') { $cfg.bg = 'solid' }
            if ($cfg.bg -notin @('normal', 'clear', 'solid', 'blur', 'acrylic')) { $cfg.bg = 'clear' }
            if ($cfg.accent -notin @('follow', 'off')) { $cfg.accent = 'off' }
            if ($cfg.color -notmatch '^#[0-9A-Fa-f]{6}$') { $cfg.color = $default.color }
            return $cfg
        }

    } catch { return $default }
}

function Test-LegacyConfig {
    if (-not (Test-Path $CfgFile)) { return $false }
    try { $j = Get-Content $CfgFile -Raw | ConvertFrom-Json; return [bool]$j.mode } catch { return $false }
}

function Save-Config([string]$Text, [string]$Bg, [string]$Color, [int]$Alpha, [bool]$Enforce = $false, [string]$Accent = 'off') {
    [pscustomobject]@{ text = $Text; bg = $Bg; color = $Color; alpha = $Alpha; enforce = $Enforce; accent = $Accent } |
        ConvertTo-Json -Compress | Set-Content -Path $CfgFile -Encoding utf8
}

function Get-Hex8([string]$rgb, [int]$pct) {
    $rgb = $rgb.TrimStart('#')
    if ($rgb.Length -ne 6) { $rgb = '000000' }
    $al = [int][math]::Round([math]::Max(0, [math]::Min(100, $pct)) * 255 / 100)
    return ('#{0}{1:X2}' -f $rgb.ToUpper(), $al)
}

