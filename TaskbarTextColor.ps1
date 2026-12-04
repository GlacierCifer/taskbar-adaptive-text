param(
    [string]$Color = '',
    [switch]$ClockOnly,
    [switch]$DisableStyler,
    [switch]$DisableClockMod,
    [switch]$EnableTrayMod,
    [switch]$DisableTrayMod,
    [string]$InstallTrayMod = '',
    [string]$TrayModVersion = '',
    [switch]$UninstallTrayMod,
    [switch]$SetupNativeColors,
    [switch]$TeardownNativeColors
)

# 提权助手：写 Windhawk mod 设置 / 安装自研取色 mod。改完即退，不常驻。
#
# 模式：
#   -Color #RRGGBB          写时钟 mod 的文字颜色
#   -DisableStyler          禁用旧的 Taskbar Styler（迁移用）
#   -EnableTrayMod          启用自研托盘取色 mod
#   -DisableTrayMod         禁用自研托盘取色 mod
#   -InstallTrayMod <dll>   安装/升级自研托盘取色 mod（复制 DLL + 写注册表）
#   -UninstallTrayMod       卸载自研托盘取色 mod
#
# 托盘图标颜色本身不走这里：托盘程序直接写 %LOCALAPPDATA%\TaskbarAdaptiveText\tray-color.txt，
# 不需要管理员权限。

$log = Join-Path $env:TEMP 'textcolor-helper.log'
function Log([string]$m) {
    try { Add-Content -Path $log -Value ((Get-Date -Format 'HH:mm:ss') + ' ' + $m) } catch { }
}

$clockKey  = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization'
$clockSet  = $clockKey + '\Settings'
$styleKey  = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\windows-11-taskbar-styler'
$trayKey   = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-tray-colors'
$engineDir = 'C:\ProgramData\Windhawk\Engine'
$modsDir   = Join-Path $engineDir 'Mods\64'
$now       = [int][double]::Parse((Get-Date -UFormat %s))
$cooldown  = Join-Path $env:TEMP 'taskbar-tray-colors.cooldown'

function Clear-Cooldown {
    # 用户显式安装/启用/禁用时清掉崩溃冷却标记，让新版本立刻生效
    try { Remove-Item $cooldown -Force -ErrorAction SilentlyContinue } catch { }
}

# ---------------------------------------------------------------- 自研取色 mod

function Install-TrayMod([string]$srcDll) {
    if (-not (Test-Path $srcDll)) { Log "install err: dll missing $srcDll"; return }
    if (-not (Test-Path $modsDir)) { Log 'install err: windhawk engine missing'; return }

    $dllName  = Split-Path $srcDll -Leaf
    $version  = $TrayModVersion
    if (-not $version -and $dllName -match '^taskbar-tray-colors_([0-9.]+)_') { $version = $Matches[1] }
    if (-not $version) { $version = '0.0.0' }

    # 先让引擎卸下旧版本，再换文件
    Clear-Cooldown
    if (Test-Path $trayKey) {
        try { Set-ItemProperty -Path $trayKey -Name Disabled -Value 1 -Type DWord -ErrorAction Stop } catch { }
        Start-Sleep -Milliseconds 800
    }

    Copy-Item -LiteralPath $srcDll -Destination (Join-Path $modsDir $dllName) -Force
    if (-not (Test-Path $trayKey)) { New-Item -Path $trayKey -Force | Out-Null }

    Set-ItemProperty -Path $trayKey -Name 'LibraryFileName' -Value $dllName -Type String -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $trayKey -Name 'Include'         -Value 'explorer.exe' -Type String -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $trayKey -Name 'Exclude'         -Value '' -Type String -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $trayKey -Name 'Architecture'    -Value 'x86-64' -Type String -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $trayKey -Name 'Version'         -Value $version -Type String -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $trayKey -Name 'Disabled'        -Value 0 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $trayKey -Name 'SettingsChangeTime' -Value $now -Type DWord -ErrorAction SilentlyContinue
    Log "tray mod installed $dllName ($version)"

    # 清掉旧版本 DLL，只留这次的
    Get-ChildItem $modsDir -Filter 'taskbar-tray-colors_*.dll' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne $dllName } |
        ForEach-Object { Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue }
}

function Uninstall-TrayMod {
    if (Test-Path $trayKey) {
        try { Set-ItemProperty -Path $trayKey -Name Disabled -Value 1 -Type DWord -ErrorAction Stop } catch { }
        Start-Sleep -Milliseconds 800
        Remove-Item -Path $trayKey -Recurse -Force -ErrorAction SilentlyContinue
    }
    Get-ChildItem $modsDir -Filter 'taskbar-tray-colors_*.dll' -ErrorAction SilentlyContinue |
        ForEach-Object { Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue }
    Log 'tray mod uninstalled'
}

if ($InstallTrayMod)  { Install-TrayMod $InstallTrayMod; exit 0 }
if ($UninstallTrayMod) { Uninstall-TrayMod; exit 0 }

# ---------------------------------------------------------------- 自研 DLL 的环境准备

$xamlDebug = 'HKLM:\SOFTWARE\Microsoft\XAML\Debug'

if ($SetupNativeColors) {
    # 自研 DLL 不再靠 hook 伪造 DisableCompositionDiag，改为写一次全局值：
    # 否则 XAML 的 composition diagnostics 会在多 UI 线程时损坏堆。
    try {
        New-Item -Path $xamlDebug -Force | Out-Null
        Set-ItemProperty -Path $xamlDebug -Name 'DisableCompositionDiag' -Value 1 -Type DWord -ErrorAction Stop
        Log 'xaml debug key set'
    } catch { Log ('xaml debug key err: ' + $_.Exception.Message) }

    # 旧的 Windhawk mod 和自研 DLL 抢同一个 TAP，装新版本时清掉
    Uninstall-TrayMod
    exit 0
}

if ($TeardownNativeColors) {
    try {
        Remove-ItemProperty -Path $xamlDebug -Name 'DisableCompositionDiag' -ErrorAction SilentlyContinue
        Log 'xaml debug key cleared'
    } catch { }
    Uninstall-TrayMod
    exit 0
}

if ($EnableTrayMod -or $DisableTrayMod) {
    Clear-Cooldown
    if (Test-Path $trayKey) {
        try {
            $v = 1
            if ($EnableTrayMod) { $v = 0 }
            Set-ItemProperty -Path $trayKey -Name Disabled -Value $v -Type DWord -ErrorAction Stop
            Set-ItemProperty -Path $trayKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction SilentlyContinue
            Log ("tray mod enabled={0}" -f ($v -eq 0))
        } catch { Log ('tray mod state err: ' + $_.Exception.Message) }
    }
    exit 0
}

# ---------------------------------------------------------------- 旧 Styler

if ($DisableStyler) {
    if (Test-Path $styleKey) {
        try {
            Set-ItemProperty -Path $styleKey -Name Disabled -Value 1 -Type DWord -ErrorAction Stop
            Log 'styler disabled'
        } catch { Log ('disable err: ' + $_.Exception.Message) }
    }
    exit 0
}

# ------------------------------------------------- 第三方时钟 mod（颜色已收进自研 mod）

if ($DisableClockMod) {
    if (Test-Path $clockKey) {
        try {
            Set-ItemProperty -Path $clockKey -Name Disabled -Value 1 -Type DWord -ErrorAction Stop
            Set-ItemProperty -Path $clockKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction SilentlyContinue
            Log 'clock mod disabled'
        } catch { Log ('clock disable err: ' + $_.Exception.Message) }
    }
    exit 0
}

# ---------------------------------------------------------------- 时钟文字色

if (-not $Color) { Log 'no color'; exit 1 }
$hex = $Color.TrimStart('#')
if ($hex.Length -ne 6) { Log "bad color $Color"; exit 1 }

if (Test-Path $clockSet) {
    try {
        Set-ItemProperty -Path $clockSet -Name 'TimeStyle.TextColor' -Value $Color -Type String -ErrorAction Stop
        Set-ItemProperty -Path $clockSet -Name 'DateStyle.TextColor' -Value $Color -Type String -ErrorAction Stop
        Set-ItemProperty -Path $clockKey -Name SettingsChangeTime -Value $now -Type DWord -ErrorAction Stop
        Log "clock=$Color"
    } catch { Log ('clock err: ' + $_.Exception.Message) }
}

exit 0
