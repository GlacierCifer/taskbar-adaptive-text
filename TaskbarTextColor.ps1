param([Parameter(Mandatory = $true)][string]$Color)

# 提权写 Windhawk 的 Taskbar Clock Customization 设置：只改时钟/日期的文字颜色。
# 由托盘在换壁纸时以管理员身份拉起，改完即退，不常驻。

$modKey = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization'
$setKey = $modKey + '\Settings'

if (-not (Test-Path $setKey)) { exit 1 }

try {
    Set-ItemProperty -Path $setKey -Name 'TimeStyle.TextColor' -Value $Color -Type String -ErrorAction Stop
    Set-ItemProperty -Path $setKey -Name 'DateStyle.TextColor' -Value $Color -Type String -ErrorAction Stop
    # 引擎靠这个时间戳判断要不要重载 mod
    $now = [int][double]::Parse((Get-Date -UFormat %s))
    Set-ItemProperty -Path $modKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction Stop
} catch {
    exit 2
}
exit 0
