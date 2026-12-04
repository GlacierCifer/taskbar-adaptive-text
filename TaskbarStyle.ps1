param(
    [switch]$Apply,
    [string]$Mode = '',
    [string]$Color = '#000000',
    [int]$Alpha = 60,
    [string]$Text = 'white'
)

$ErrorActionPreference = 'SilentlyContinue'

# ---------------------------------------------------------------
# TaskbarStyle.ps1 - 面板：深色 / 浅色 / 自适应 / 自定义
# 也可以用 -Apply 让它无界面地应用模式（供托盘与开机恢复调用）
#
# 作者：竺笋（GlacierCifer）
# 第三方插件。有 bug 请反馈给作者，与 TranslucentTB 原作者无关。
# ---------------------------------------------------------------

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Root 'TaskbarCore.ps1')

if ($Apply) {
    $cfg = Read-Config
    if (-not $Mode) { $Mode = $cfg.mode }
    if (-not $PSBoundParameters.ContainsKey('Color')) { $Color = $cfg.color }
    if (-not $PSBoundParameters.ContainsKey('Alpha')) { $Alpha = [int]$cfg.alpha }
    if (-not $PSBoundParameters.ContainsKey('Text')) { $Text = $cfg.text }
    $null = Apply-Mode $Mode $Color $Alpha $Text ([bool]$cfg.enforce)
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$cfg = Read-Config

$form = New-Object System.Windows.Forms.Form
$form.Text = '任务栏外观'
$form.Size = New-Object System.Drawing.Size(468, 610)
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

$chkEnforce = New-Object System.Windows.Forms.CheckBox
$chkEnforce.Text = '系统深浅色被其他工具改动时纠回（会影响开始菜单/通知中心）'
$chkEnforce.Location = New-Object System.Drawing.Point(22, 516)
$chkEnforce.Size = New-Object System.Drawing.Size(420, 40)
$chkEnforce.Checked = [bool]$cfg.enforce
$form.Controls.Add($chkEnforce)

if (-not $TbCfg) {
    $lblStatus.Text = '未检测到 TranslucentTB：深色/浅色/自适应仍可用，自定义底色不可用。'

# 「在任务栏显示强调色」会让 Windows 把任务栏文字锁成浅色，本工具的切换会失效
$cp = (Get-ItemProperty -Path $Persist -Name ColorPrevalence -ErrorAction SilentlyContinue).ColorPrevalence
if ($cp -eq 1) {
    $lblStatus.Text = '⚠ 系统开启了「在任务栏显示强调色」，任务栏文字会被固定为浅色，切换不会生效。请到 设置 → 个性化 → 颜色 → 关闭「在开始菜单和任务栏上显示强调色」。'
}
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
    $null = Apply-Mode $m $script:customRgb ([int]$tb.Value) $t ([bool]$chkEnforce.Checked)
    $desc = @{ dark = '深色（白字，完全透明）'; light = '浅色（黑字，完全透明）'; auto = '自适应（托盘里持续跟随壁纸）'; custom = '自定义' }[$m]
    $lblStatus.Text = ('已应用：' + $desc)
    $btnApply.Enabled = $true
})

$btnClose.Add_Click({ $form.Close() })

# 被 wscript / -WindowStyle Hidden 拉起时，首个 ShowWindow 会被 STARTUPINFO 覆盖成隐藏；
# 窗体 Shown 之后再显式 SW_SHOW 一次，保证能看见。
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class PanelShow {
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
}
"@ -ErrorAction SilentlyContinue
$form.Add_Shown({
    [PanelShow]::ShowWindow($form.Handle, 5) | Out-Null
    [PanelShow]::ShowWindow($form.Handle, 9) | Out-Null
    [PanelShow]::SetForegroundWindow($form.Handle) | Out-Null
    $form.Activate()
})

[void]$form.ShowDialog()
