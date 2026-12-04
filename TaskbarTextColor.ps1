param([Parameter(Mandatory = $true)][string]$Color)

# 提权写两个 Windhawk mod 的设置：只改任务栏右端的文字/图标颜色，不碰系统深浅色。
# 由托盘在换壁纸时以管理员身份拉起，改完即退，不常驻。
#   - taskbar-clock-customization : 时钟 / 日期文字
#   - windows-11-taskbar-styler   : 箭头、输入法、电池/音量/网络 等线条图标

$log = Join-Path $env:TEMP 'textcolor-helper.log'
function Log([string]$m) {
    try { Add-Content -Path $log -Value ((Get-Date -Format 'HH:mm:ss') + ' ' + $m) } catch { }
}

$hex = $Color.TrimStart('#')
if ($hex.Length -ne 6) { Log "bad color $Color"; exit 1 }
$argb = '#FF' + $hex
$now = [int][double]::Parse((Get-Date -UFormat %s))
Log "start color=$Color argb=$argb"

$changed = $false

# 1) 时钟 mod
$clockKey = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization'
$clockSet = $clockKey + '\Settings'
if (Test-Path $clockSet) {
    try {
        Set-ItemProperty -Path $clockSet -Name 'TimeStyle.TextColor' -Value $Color -Type String -ErrorAction Stop
        Set-ItemProperty -Path $clockSet -Name 'DateStyle.TextColor' -Value $Color -Type String -ErrorAction Stop
        Set-ItemProperty -Path $clockKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction Stop
        $changed = $true
        Log 'clock written'
    } catch { Log ('clock err: ' + $_.Exception.Message) }
} else { Log 'clock key missing' }

# 2) 托盘图标 mod
$styleKey = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\windows-11-taskbar-styler'
$styleSet = $styleKey + '\Settings'
Log ('styleSet exists=' + (Test-Path $styleSet))
if (Test-Path $styleSet) {
    $targets = @(
        'SystemTray.ChevronIconView',
        'SystemTray.IconView',
        'SystemTray.AdaptiveTextBlock'
    )
    try {
        for ($i = 0; $i -lt $targets.Count; $i++) {
            Set-ItemProperty -Path $styleSet -Name ("controlStyles[$i].target") -Value $targets[$i] -Type String -ErrorAction Stop
            Set-ItemProperty -Path $styleSet -Name ("controlStyles[$i].styles[0]") -Value ("Foreground=" + $argb) -Type String -ErrorAction Stop
        }
        Set-ItemProperty -Path $styleKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction Stop
        $changed = $true
        Log 'styler written'
    } catch { Log ('styler err: ' + $_.Exception.Message) }
}

Log ('changed=' + $changed)
if (-not $changed) { exit 2 }
exit 0
