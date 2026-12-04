param(
    [string]$Color = '',
    [switch]$ClockOnly,
    [switch]$DisableStyler,
    [switch]$EnableStyler
)

# 提权写 Windhawk mod 设置：只改任务栏右端的文字/图标颜色，不碰系统深浅色。
# 由托盘以管理员身份拉起，改完即退，不常驻。
#
# 重要：写颜色时【绝不】改变 Styler 的启用状态。
# 冷启动时它和 TranslucentTB 抢任务栏会把 explorer 搞崩，只有热启用是安全的，
# 启用/禁用一律由托盘的显式流程控制。
#
# 模式：
#   -Color #RRGGBB   写文字颜色（Styler 已启用时顺带写图标样式）
#   -DisableStyler   禁用 Styler
#   -EnableStyler    启用 Styler（只由托盘的“热启用”流程调用）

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

if ($EnableStyler) {
    if (Test-Path $styleSet) {
        try {
            Set-ItemProperty -Path $styleKey -Name Disabled -Value 0 -Type DWord -ErrorAction Stop
            Set-ItemProperty -Path $styleKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction Stop
            Log 'styler enabled'
        } catch { Log ('enable err: ' + $_.Exception.Message) }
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

# 2) 托盘图标：只在 Styler 已启用时写样式；绝不在这里启用它
if (-not $ClockOnly -and (Test-Path $styleSet)) {
    $enabled = $false
    try { $enabled = ((Get-ItemProperty -Path $styleKey -Name Disabled -ErrorAction Stop).Disabled -eq 0) } catch { }
    if ($enabled) {
        $targets = @(
            'SystemTray.ChevronIconView',
            'SystemTray.IconView'
        )
        try {
            for ($i = 0; $i -lt $targets.Count; $i++) {
                Set-ItemProperty -Path $styleSet -Name ("controlStyles[$i].target") -Value $targets[$i] -Type String -ErrorAction Stop
                Set-ItemProperty -Path $styleSet -Name ("controlStyles[$i].styles[0]") -Value ("Foreground=" + $argb) -Type String -ErrorAction Stop
            }
            Set-ItemProperty -Path $styleKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction Stop
            Log "styler=$argb"
        } catch { Log ('styler err: ' + $_.Exception.Message) }
    }
}

exit 0
