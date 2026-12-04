# ---------------------------------------------------------------
# lib/Compat.ps1 - 兼容层：旧 mod / 系统深浅色兜底 / TB 启动项
# 由 TaskbarCore.ps1 dot-source 引入，不要单独运行。
# ---------------------------------------------------------------

$Persist  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$TrayModKey  = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-tray-colors'
$ClockKey    = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization'
$StyleKey    = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\windows-11-taskbar-styler'

if (-not ('TbStyleNative' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class TbStyleNative {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, string l, uint f, uint t, out IntPtr r);
}
"@
}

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

function Test-ClockMod {
    # Windhawk 的 Taskbar Clock Customization 是否已安装（装了就能独立控制时钟文字色）
    if (-not (Test-Path 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization\Settings')) { return $false }
    try {
        $d = (Get-ItemProperty 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization' -Name Disabled -ErrorAction Stop).Disabled
        return ([int]$d -eq 0)
    } catch { return $false }
}

function Set-ClockModColor([string]$Color = '', [switch]$ClockOnly, [switch]$DisableStyler) {
    $extra = @()
    if ($Color) { $extra += @('-Color', $Color) }
    if ($ClockOnly) { $extra += '-ClockOnly' }
    if ($DisableStyler) { $extra += '-DisableStyler' }
    return (Invoke-ElevatedHelper $extra)
}

function Test-TrayMod {
    # 自研 mod 是否已安装（没装就只控时钟，不影响其他功能）
    return (Test-Path $TrayModKey)
}

function Get-TrayModState {
    # 0 = 启用，1 = 禁用，$null = 未安装
    if (-not (Test-Path $TrayModKey)) { return $null }
    try { return [int](Get-ItemProperty $TrayModKey -Name Disabled -ErrorAction Stop).Disabled }
    catch { return 1 }
}

function Set-TrayModEnabled([bool]$Enabled) {
    $flag = '-DisableTrayMod'
    if ($Enabled) { $flag = '-EnableTrayMod' }
    return (Invoke-ElevatedHelper @($flag))
}

function Get-TbStartupKey {
    # TranslucentTB 的 MSIX 启动任务状态（0=禁用 1=用户禁用 2=启用 3=策略禁用）
    $root = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
    $pkg = Get-ChildItem $root -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -like '*TranslucentTB*' } | Select-Object -First 1
    if (-not $pkg) { return $null }
    foreach ($sub in (Get-ChildItem $pkg.PSPath -ErrorAction SilentlyContinue)) {
        if ((Get-Item $sub.PSPath -ErrorAction SilentlyContinue).Property -contains 'State') { return $sub.PSPath }
    }
    return $null
}

function Set-TbStartupState([int]$State) {
    $key = Get-TbStartupKey
    if (-not $key) { return $false }
    try {
        Set-ItemProperty -Path $key -Name 'State' -Value $State -Type DWord -ErrorAction Stop
        return $true
    } catch { return $false }
}

function Invoke-ElevatedHelper([string[]]$ExtraArgs) {
    # 以管理员身份拉起一次性助手（HKLM 需要提权），改完即退
    $helper = Join-Path $Root 'TaskbarTextColor.ps1'
    if (-not (Test-Path $helper)) { return $false }
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
              '-File', ('"' + $helper + '"')) + $ExtraArgs
    try {
        Start-Process 'powershell.exe' -Verb RunAs -WindowStyle Hidden -ArgumentList $args | Out-Null
        return $true
    } catch {
        return $false
    }
}

