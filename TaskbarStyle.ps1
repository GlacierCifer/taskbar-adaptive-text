param(
    [switch]$Apply
)

$ErrorActionPreference = 'SilentlyContinue'

# ---------------------------------------------------------------
# TaskbarStyle.ps1 - 面板：文字颜色 + 任务栏底色样式（两个独立维度）
# 也可以用 -Apply 让它无界面地应用当前配置
#
# 作者：竺笋（GlacierCifer）
# 有 bug 请反馈给作者。
# ---------------------------------------------------------------

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Root 'TaskbarCore.ps1')

if ($Apply) {
    $null = Apply-Settings
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$cfg = Read-Config

$form = New-Object System.Windows.Forms.Form
$form.Text = '任务栏外观'
$form.Size = New-Object System.Drawing.Size(468, 700)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)

function New-Radio([System.Windows.Forms.Control]$parent, [string]$text, [int]$y) {
    $r = New-Object System.Windows.Forms.RadioButton
    $r.Text = $text
    $r.Location = New-Object System.Drawing.Point(14, $y)
    $r.Size = New-Object System.Drawing.Size(380, 26)
    $parent.Controls.Add($r)
    return $r
}

# ---------------------------------------------------------------- 文字颜色

$grpText = New-Object System.Windows.Forms.GroupBox
$grpText.Text = '文字颜色（时钟、日期、托盘图标）'
$grpText.Location = New-Object System.Drawing.Point(20, 14)
$grpText.Size = New-Object System.Drawing.Size(412, 128)
$form.Controls.Add($grpText)

$rbAuto  = New-Radio $grpText '自适应（跟随壁纸亮度）' 22
$rbWhite = New-Radio $grpText '白色' 50
$rbBlack = New-Radio $grpText '黑色' 78

# ---------------------------------------------------------------- 任务栏底色

$grpBg = New-Object System.Windows.Forms.GroupBox
$grpBg.Text = '任务栏底色'
$grpBg.Location = New-Object System.Drawing.Point(20, 150)
$grpBg.Size = New-Object System.Drawing.Size(412, 286)
$form.Controls.Add($grpBg)

$rbBgNormal  = New-Radio $grpBg '原版（Windows 默认底色）' 22
$rbBgClear   = New-Radio $grpBg '完全透明（壁纸直接透出来）' 50
$rbBgBlur    = New-Radio $grpBg '磨砂玻璃（模糊 + 轻微染色）' 78
$rbBgAcrylic = New-Radio $grpBg '亚克力（模糊 + 染色）' 106
$rbBgCustom  = New-Radio $grpBg '自定义颜色 + 不透明度' 134

$lblColor = New-Object System.Windows.Forms.Label
$lblColor.Text = '染色'
$lblColor.Location = New-Object System.Drawing.Point(34, 172)
$lblColor.Size = New-Object System.Drawing.Size(40, 22)
$grpBg.Controls.Add($lblColor)

$swatch = New-Object System.Windows.Forms.Panel
$swatch.Location = New-Object System.Drawing.Point(80, 170)
$swatch.Size = New-Object System.Drawing.Size(52, 26)
$swatch.BorderStyle = 'FixedSingle'
$grpBg.Controls.Add($swatch)

$btnColor = New-Object System.Windows.Forms.Button
$btnColor.Text = '选择颜色…'
$btnColor.Location = New-Object System.Drawing.Point(142, 168)
$btnColor.Size = New-Object System.Drawing.Size(96, 30)
$grpBg.Controls.Add($btnColor)

$lblAlpha = New-Object System.Windows.Forms.Label
$lblAlpha.Text = '不透明度'
$lblAlpha.Location = New-Object System.Drawing.Point(34, 210)
$lblAlpha.Size = New-Object System.Drawing.Size(60, 22)
$grpBg.Controls.Add($lblAlpha)

$tb = New-Object System.Windows.Forms.TrackBar
$tb.Minimum = 0
$tb.Maximum = 100
$tb.TickFrequency = 10
$tb.Location = New-Object System.Drawing.Point(96, 204)
$tb.Size = New-Object System.Drawing.Size(230, 45)
$grpBg.Controls.Add($tb)

$lblAlphaVal = New-Object System.Windows.Forms.Label
$lblAlphaVal.Location = New-Object System.Drawing.Point(330, 212)
$lblAlphaVal.Size = New-Object System.Drawing.Size(72, 22)
$grpBg.Controls.Add($lblAlphaVal)

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Text = '都即时生效，不用重启任何程序'
$lblHint.Location = New-Object System.Drawing.Point(34, 250)
$lblHint.Size = New-Object System.Drawing.Size(370, 20)
$lblHint.ForeColor = [System.Drawing.Color]::Gray
$grpBg.Controls.Add($lblHint)

# ---------------------------------------------------------------- 其它

$btnApply = New-Object System.Windows.Forms.Button
$btnApply.Text = '应用'
$btnApply.Location = New-Object System.Drawing.Point(20, 448)
$btnApply.Size = New-Object System.Drawing.Size(204, 40)
$form.Controls.Add($btnApply)

$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = '关闭'
$btnClose.Location = New-Object System.Drawing.Point(232, 448)
$btnClose.Size = New-Object System.Drawing.Size(200, 40)
$form.Controls.Add($btnClose)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Location = New-Object System.Drawing.Point(20, 496)
$lblStatus.Size = New-Object System.Drawing.Size(412, 52)
$form.Controls.Add($lblStatus)

$chkEnforce = New-Object System.Windows.Forms.CheckBox
$chkEnforce.Text = '别处改了系统深浅色时纠回（会影响开始菜单/通知中心）'
$chkEnforce.Location = New-Object System.Drawing.Point(22, 552)
$chkEnforce.Size = New-Object System.Drawing.Size(420, 40)
$chkEnforce.Checked = [bool]$cfg.enforce

$chkAccent = New-Object System.Windows.Forms.CheckBox
$chkAccent.Text = '重点色（强调色）跟随壁纸主色'
$chkAccent.Location = New-Object System.Drawing.Point(22, 526)
$chkAccent.Size = New-Object System.Drawing.Size(420, 30)
$chkAccent.Checked = ([string]$cfg.accent -eq 'follow')
$form.Controls.Add($chkAccent)
$form.Controls.Add($chkEnforce)

$lblCredit = New-Object System.Windows.Forms.Label
$lblCredit.Text = $Credit
$lblCredit.Location = New-Object System.Drawing.Point(20, 596)
$lblCredit.Size = New-Object System.Drawing.Size(420, 40)
$lblCredit.ForeColor = [System.Drawing.Color]::DimGray
$form.Controls.Add($lblCredit)

$script:customRgb = [string]$cfg.color
if ($script:customRgb -notmatch '^#[0-9A-Fa-f]{6}$') { $script:customRgb = '#1E3A5F' }
$tb.Value = [int]$cfg.alpha
$lblAlphaVal.Text = ('{0}%' -f $tb.Value)
$swatch.BackColor = [System.Drawing.ColorTranslator]::FromHtml($script:customRgb)

switch ([string]$cfg.text) {
    'white' { $rbWhite.Checked = $true }
    'black' { $rbBlack.Checked = $true }
    default { $rbAuto.Checked = $true }
}
switch ([string]$cfg.bg) {
    'normal'  { $rbBgNormal.Checked = $true }
    'blur'    { $rbBgBlur.Checked = $true }
    'acrylic' { $rbBgAcrylic.Checked = $true }
    'solid'   { $rbBgCustom.Checked = $true }
    default   { $rbBgClear.Checked = $true }
}

function Update-CustomState {
    # 磨砂/亚克力/自定义都会用到「染色 + 不透明度」，原版和完全透明不需要
    $on = $rbBgCustom.Checked -or $rbBgBlur.Checked -or $rbBgAcrylic.Checked
    foreach ($c in @($swatch, $btnColor, $tb, $lblAlpha, $lblAlphaVal, $lblHint, $lblColor)) {
        $c.Enabled = $on
    }
}
Update-CustomState

foreach ($rb in @($rbBgNormal, $rbBgClear, $rbBgBlur, $rbBgAcrylic, $rbBgCustom)) {
    $rb.Add_CheckedChanged({ Update-CustomState })
}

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
    $text = 'auto'
    if ($rbWhite.Checked) { $text = 'white' }
    if ($rbBlack.Checked) { $text = 'black' }

    $bg = 'clear'
    if ($rbBgNormal.Checked) { $bg = 'normal' }
    elseif ($rbBgBlur.Checked) { $bg = 'blur' }
    elseif ($rbBgAcrylic.Checked) { $bg = 'acrylic' }
    elseif ($rbBgCustom.Checked) { $bg = 'solid' }

    $lblStatus.Text = '正在应用…'
    $lblStatus.Refresh()
    [System.Windows.Forms.Application]::DoEvents()

    $accent = 'off'
    if ($chkAccent.Checked) { $accent = 'follow' }
    Save-Config $text $bg $script:customRgb ([int]$tb.Value) ([bool]$chkEnforce.Checked) $accent
    $null = Apply-Settings

    $textLabel = @{ auto = '自适应'; white = '白色'; black = '黑色' }[$text]
    $bgLabel = @{ normal = '原版'; clear = '完全透明'; blur = '磨砂玻璃'; acrylic = '亚克力' }[$bg]
    if ($bg -eq 'solid') { $bgLabel = ('自定义 {0} · {1}%' -f $script:customRgb, $tb.Value) }
    $lblStatus.Text = ('已应用：文字 {0} / 底色 {1}' -f $textLabel, $bgLabel)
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
