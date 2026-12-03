param(
    [switch]$Apply,
    [string]$Mode = '',
    [string]$Color = '#000000',
    [int]$Alpha = 60,
    [string]$Text = 'white'
)

$ErrorActionPreference = 'SilentlyContinue'

# ---------------------------------------------------------------
# TaskbarStyle.ps1 - 任务栏外观：深色 / 浅色 / 自适应 / 自定义
#
# 作者：竺笋（GlacierCifer）
# 第三方插件功能。有 bug 请反馈给作者，与 TranslucentTB 原作者无关。
# ---------------------------------------------------------------

$Root       = Split-Path -Parent $MyInvocation.MyCommand.Path
$CfgFile    = Join-Path $Root 'config.json'
$WatcherVbs = Join-Path $Root 'TaskbarText.vbs'
$Persist    = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$Credit     = '第三方插件功能 · 有 Bug 请找 竺笋（GlacierCifer）· 与 TranslucentTB 原作者无关'

$pkgDir = Get-ChildItem "$env:LOCALAPPDATA\Packages" -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like '*TranslucentTB*' } | Select-Object -First 1
$Pfn   = $null
$TbCfg = $null
if ($pkgDir) {
    $Pfn   = $pkgDir.Name
    $TbCfg = Join-Path $pkgDir.FullName 'RoamingState\settings.json'
}

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class TbStyleNative {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, string l, uint f, uint t, out IntPtr r);
}
"@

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

# ---------------------------------------------------------------- TranslucentTB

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

# ---------------------------------------------------------------- watcher

function Stop-Watcher {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*TaskbarText.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Start-Watcher {
    Stop-Watcher
    Start-Sleep -Milliseconds 300
    Start-Process 'wscript.exe' -ArgumentList ('"' + $WatcherVbs + '"')
}

# ---------------------------------------------------------------- config

function Read-Config {
    $default = [pscustomobject]@{ mode = 'auto'; color = '#000000'; alpha = 60; text = 'white' }
    if (-not (Test-Path $CfgFile)) { return $default }
    try {
        $j = Get-Content $CfgFile -Raw | ConvertFrom-Json
        if (-not $j.mode) { return $default }
        return $j
    } catch { return $default }
}

function Save-Config([string]$m, [string]$c, [int]$a, [string]$t) {
    [pscustomobject]@{ mode = $m; color = $c; alpha = $a; text = $t } |
        ConvertTo-Json -Compress | Set-Content -Path $CfgFile -Encoding utf8
}

function Get-Hex8([string]$rgb, [int]$pct) {
    $rgb = $rgb.TrimStart('#')
    if ($rgb.Length -ne 6) { $rgb = '000000' }
    $al = [int][math]::Round([math]::Max(0, [math]::Min(100, $pct)) * 255 / 100)
    return ('#{0}{1:X2}' -f $rgb.ToUpper(), $al)
}

function Invoke-Apply([string]$m, [string]$c, [int]$a, [string]$t) {
    switch ($m) {
        'dark'   { Set-TbColor $null; Stop-Watcher; Set-TextMode 'white' }
        'light'  { Set-TbColor $null; Stop-Watcher; Set-TextMode 'black' }
        'auto'   { Set-TbColor $null; Start-Watcher }
        'custom' { Stop-Watcher; Set-TbColor (Get-Hex8 $c $a); Set-TextMode $t }
        default  { Set-TbColor $null; Start-Watcher; $m = 'auto' }
    }
    Save-Config $m $c $a $t
}

# ---------------------------------------------------------------- headless

if ($Apply) {
    $cfg = Read-Config
    if (-not $Mode) { $Mode = $cfg.mode }
    if (-not $PSBoundParameters.ContainsKey('Color')) { $Color = $cfg.color }
    if (-not $PSBoundParameters.ContainsKey('Alpha')) { $Alpha = [int]$cfg.alpha }
    if (-not $PSBoundParameters.ContainsKey('Text')) { $Text = $cfg.text }
    Invoke-Apply $Mode $Color $Alpha $Text
    exit
}

# ---------------------------------------------------------------- GUI

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$cfg = Read-Config
if (-not $Mode) { $Mode = [string]$cfg.mode }

$form = New-Object System.Windows.Forms.Form
$form.Text = '任务栏外观'
$form.Size = New-Object System.Drawing.Size(468, 566)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)

function New-Radio([string]$text, [int]$y) {
    $r = New-Object System.Windows.Forms.RadioButton
    $r.Text = $text
    $r.Location = New-Object System.Drawing.Point(24, $y)
    $r.Size = New-Object System.Drawing.Size(404, 26)
    $form.Controls.Add($r)
    return $r
}

$rbDark   = New-Radio '深色（白色文字）' 16
$rbLight  = New-Radio '浅色（黑色文字）' 42
$rbAuto   = New-Radio '自适应（跟随壁纸亮度自动切换）' 68
$rbCustom = New-Radio '自定义（底色 + 透明度 + 文字）' 94

$grp = New-Object System.Windows.Forms.GroupBox
$grp.Text = '自定义设置'
$grp.Location = New-Object System.Drawing.Point(20, 126)
$grp.Size = New-Object System.Drawing.Size(412, 220)
$form.Controls.Add($grp)

$lblColor = New-Object System.Windows.Forms.Label
$lblColor.Text = '底色'
$lblColor.Location = New-Object System.Drawing.Point(14, 30)
$lblColor.Size = New-Object System.Drawing.Size(40, 22)
$grp.Controls.Add($lblColor)

$swatch = New-Object System.Windows.Forms.Panel
$swatch.Location = New-Object System.Drawing.Point(60, 28)
$swatch.Size = New-Object System.Drawing.Size(52, 26)
$swatch.BorderStyle = 'FixedSingle'
$grp.Controls.Add($swatch)

$btnColor = New-Object System.Windows.Forms.Button
$btnColor.Text = '选择颜色…'
$btnColor.Location = New-Object System.Drawing.Point(122, 26)
$btnColor.Size = New-Object System.Drawing.Size(96, 30)
$grp.Controls.Add($btnColor)

$lblAlpha = New-Object System.Windows.Forms.Label
$lblAlpha.Text = '透明度'
$lblAlpha.Location = New-Object System.Drawing.Point(14, 76)
$lblAlpha.Size = New-Object System.Drawing.Size(52, 22)
$grp.Controls.Add($lblAlpha)

$tb = New-Object System.Windows.Forms.TrackBar
$tb.Minimum = 0
$tb.Maximum = 100
$tb.TickFrequency = 10
$tb.Location = New-Object System.Drawing.Point(60, 70)
$tb.Size = New-Object System.Drawing.Size(256, 45)
$grp.Controls.Add($tb)

$lblAlphaVal = New-Object System.Windows.Forms.Label
$lblAlphaVal.Location = New-Object System.Drawing.Point(322, 80)
$lblAlphaVal.Size = New-Object System.Drawing.Size(72, 22)
$grp.Controls.Add($lblAlphaVal)

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Text = '0 = 完全透明　100 = 不透明　（底色由 TranslucentTB 应用，改一次重启它一次）'
$lblHint.Location = New-Object System.Drawing.Point(60, 112)
$lblHint.Size = New-Object System.Drawing.Size(340, 20)
$lblHint.ForeColor = [System.Drawing.Color]::Gray
$grp.Controls.Add($lblHint)

$lblText = New-Object System.Windows.Forms.Label
$lblText.Text = '文字'
$lblText.Location = New-Object System.Drawing.Point(14, 146)
$lblText.Size = New-Object System.Drawing.Size(40, 22)
$grp.Controls.Add($lblText)

$rbWhiteText = New-Object System.Windows.Forms.RadioButton
$rbWhiteText.Text = '白字'
$rbWhiteText.Location = New-Object System.Drawing.Point(60, 142)
$rbWhiteText.Size = New-Object System.Drawing.Size(80, 24)
$grp.Controls.Add($rbWhiteText)

$rbBlackText = New-Object System.Windows.Forms.RadioButton
$rbBlackText.Text = '黑字'
$rbBlackText.Location = New-Object System.Drawing.Point(150, 142)
$rbBlackText.Size = New-Object System.Drawing.Size(80, 24)
$grp.Controls.Add($rbBlackText)

$lblWarn = New-Object System.Windows.Forms.Label
$lblWarn.Text = '文字颜色只能白/黑两档：Windows 没有对外接口，这不是本工具的偷懒。'
$lblWarn.Location = New-Object System.Drawing.Point(14, 176)
$lblWarn.Size = New-Object System.Drawing.Size(384, 36)
$lblWarn.ForeColor = [System.Drawing.Color]::Gray
$grp.Controls.Add($lblWarn)

$btnApply = New-Object System.Windows.Forms.Button
$btnApply.Text = '应用'
$btnApply.Location = New-Object System.Drawing.Point(20, 360)
$btnApply.Size = New-Object System.Drawing.Size(204, 40)
$form.Controls.Add($btnApply)

$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = '关闭'
$btnClose.Location = New-Object System.Drawing.Point(232, 360)
$btnClose.Size = New-Object System.Drawing.Size(200, 40)
$form.Controls.Add($btnClose)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Location = New-Object System.Drawing.Point(20, 408)
$lblStatus.Size = New-Object System.Drawing.Size(412, 52)
$form.Controls.Add($lblStatus)

$lblCredit = New-Object System.Windows.Forms.Label
$lblCredit.Text = $Credit
$lblCredit.Location = New-Object System.Drawing.Point(20, 470)
$lblCredit.Size = New-Object System.Drawing.Size(420, 40)
$lblCredit.ForeColor = [System.Drawing.Color]::DimGray
$form.Controls.Add($lblCredit)

if (-not $TbCfg) {
    $lblStatus.Text = '未检测到 TranslucentTB：深色/浅色/自适应仍可用，自定义底色不可用。'
}

$script:customRgb = [string]$cfg.color
if ($script:customRgb -notmatch '^#[0-9A-Fa-f]{6}$') { $script:customRgb = '#000000' }
$tb.Value = [int]$cfg.alpha
$lblAlphaVal.Text = ('{0}%' -f $tb.Value)
$swatch.BackColor = [System.Drawing.ColorTranslator]::FromHtml($script:customRgb)
if ([string]$cfg.text -eq 'black') { $rbBlackText.Checked = $true } else { $rbWhiteText.Checked = $true }

switch ([string]$cfg.mode) {
    'dark'   { $rbDark.Checked   = $true }
    'light'  { $rbLight.Checked  = $true }
    'custom' { $rbCustom.Checked = $true }
    default  { $rbAuto.Checked   = $true }
}

function Update-CustomState {
    $on = $rbCustom.Checked -and $TbCfg
    foreach ($c in @($swatch, $btnColor, $tb, $rbWhiteText, $rbBlackText, $lblAlpha, $lblAlphaVal, $lblHint, $lblText)) {
        $c.Enabled = $on
    }
}
Update-CustomState

$rbDark.Add_CheckedChanged({ Update-CustomState })
$rbLight.Add_CheckedChanged({ Update-CustomState })
$rbAuto.Add_CheckedChanged({ Update-CustomState })
$rbCustom.Add_CheckedChanged({ Update-CustomState })

$tb.Add_Scroll({ $lblAlphaVal.Text = ('{0}%' -f $tb.Value) })

$btnColor.Add_Click({
    $dlg = New-Object System.Windows.Forms.ColorDialog
    $dlg.FullOpen = $true
    $dlg.Color = [System.Drawing.ColorTranslator]::FromHtml($script:customRgb)
    if ($dlg.ShowDialog() -eq 'OK') {
        $script:customRgb = ('#{0:X2}{1:X2}{2:X2}' -f $dlg.Color.R, $dlg.Color.G, $dlg.Color.B)
        $swatch.BackColor = $dlg.Color
    }
})

$btnApply.Add_Click({
    $btnApply.Enabled = $false
    $m = 'auto'
    if ($rbDark.Checked)   { $m = 'dark' }
    if ($rbLight.Checked)  { $m = 'light' }
    if ($rbCustom.Checked) { $m = 'custom' }
    $t = 'white'
    if ($rbBlackText.Checked) { $t = 'black' }
    $lblStatus.Text = '正在应用…'
    $lblStatus.Refresh()
    [System.Windows.Forms.Application]::DoEvents()
    Invoke-Apply $m $script:customRgb ([int]$tb.Value) $t
    $desc = @{ dark = '深色（白字，完全透明）'; light = '浅色（黑字，完全透明）'; auto = '自适应（监听中）'; custom = '自定义' }[$m]
    $lblStatus.Text = ('已应用：' + $desc)
    $btnApply.Enabled = $true
})

$btnClose.Add_Click({ $form.Close() })

[void]$form.ShowDialog()
