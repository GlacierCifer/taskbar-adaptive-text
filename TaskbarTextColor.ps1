param(
    [string]$Color = '',
    [switch]$ClockOnly,
    [switch]$DisableStyler
)

# 提权写 Windhawk mod 设置：只改任务栏右端的文字/图标颜色，不碰系统深浅色。
# 由托盘以管理员身份拉起，改完即退，不常驻。
#
# 模式：
#   -Color #RRGGBB            写时钟/日期颜色；默认连托盘图标样式一起写
#   -Color #RRGGBB -ClockOnly 只写时钟 mod（Styler 尚未热启用时用）
#   -DisableStyler            确保 Styler 处于禁用态（开机安全 + 退出时清理）

$log = Join-Path $env:TEMP 'textcolor-helper.log'
function Log([string]$m) {
    try { Add-Content -Path $log -Value ((Get-Date -Format 'HH:mm:ss') + ' ' + $m) } catch { }
}

$clockKey = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization'
$clockSet = $clockKey + '\Settings'
$styleKey = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\windows-11-taskbar-styler'
$styleSet = $styleKey + '\Settings'
$now = [int][double]::Parse((Get-Date -UFormat %s))

if ($DisableStyler) {
    if (Test-Path $styleKey) {
        try {
            Set-ItemProperty -Path $styleKey -Name Disabled -Value 1 -Type DWord -ErrorAction Stop
            Log 'styler disabled'
        } catch { Log ('disable err: ' + $_.Exception.Message) }
    }
    exit 0
}

if (-not $Color) { Log 'no color'; exit 1 }
$hex = $Color.TrimStart('#')
if ($hex.Length -ne 6) { Log "bad color $Color"; exit 1 }
$argb = '#FF' + $hex

# 1) 时钟 / 日期
if (Test-Path $clockSet) {
    try {
        Set-ItemProperty -Path $clockSet -Name 'TimeStyle.TextColor' -Value $Color -Type String -ErrorAction Stop
        Set-ItemProperty -Path $clockSet -Name 'DateStyle.TextColor' -Value $Color -Type String -ErrorAction Stop
        Set-ItemProperty -Path $clockKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction Stop
        Log "clock=$Color"
    } catch { Log ('clock err: ' + $_.Exception.Message) }
}

# 2) 托盘图标（箭头 / 输入法 / 电池 / 音量 / 网络）
if (-not $ClockOnly -and (Test-Path $styleSet)) {
    $targets = @(
        'SystemTray.ChevronIconView',
        'SystemTray.IconView'
    )
    try {
        for ($i = 0; $i -lt $targets.Count; $i++) {
            Set-ItemProperty -Path $styleSet -Name ("controlStyles[$i].target") -Value $targets[$i] -Type String -ErrorAction Stop
            Set-ItemProperty -Path $styleSet -Name ("controlStyles[$i].styles[0]") -Value ("Foreground=" + $argb) -Type String -ErrorAction Stop
        }
        # 热启用：冷启动会和 TranslucentTB 抢任务栏，只有 explorer 已在跑时启用才安全
        Set-ItemProperty -Path $styleKey -Name Disabled -Value 0 -Type DWord -ErrorAction Stop
        Set-ItemProperty -Path $styleKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction Stop
        Log "styler=$argb"
    } catch { Log ('styler err: ' + $_.Exception.Message) }
}

exit 0
