$ErrorActionPreference = 'SilentlyContinue'

# ---------------------------------------------------------------
# TaskbarTray.ps1 - 托盘入口 + 自适应定时器（单进程）
#
# 一个进程同时负责：
#   - 托盘菜单（深色 / 浅色 / 自适应 / 自定义… / 打开面板 / 退出）
#   - 菜单项前打勾，标明当前生效的模式
#   - 自适应模式下的壁纸亮度检测（WinForms 定时器，每 3 秒一次）
#
# 作者：竺笋（GlacierCifer）
# 第三方插件。有 bug 请反馈给作者，与 TranslucentTB 原作者无关。
# ---------------------------------------------------------------

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Root 'TaskbarCore.ps1')

# 单实例
$other = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*TaskbarTray.ps1*' -and $_.ProcessId -ne $PID }
if ($other) { exit }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# 文件监听桥：把 FileSystemWatcher（线程池）的事件转投到 UI 线程的消息窗口，
# 否则 PowerShell 在 Application.Run() 阻塞期间无法执行回调脚本块。
if (-not ('FsBridge' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms @"
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;
public class FsBridge : NativeWindow {
    private FileSystemWatcher _w;
    public event Action Changed;
    private const int WM_APP = 0x8000;
    public FsBridge(string dir, string filter) {
        CreateHandle(new CreateParams());
        _w = new FileSystemWatcher(dir, filter);
        _w.NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.Size;
        _w.Changed += (s, e) => Post();
        _w.Created += (s, e) => Post();
        _w.Renamed += (s, e) => Post();
        _w.EnableRaisingEvents = true;
    }
    private void Post() { try { PostMessage(Handle, WM_APP + 1, IntPtr.Zero, IntPtr.Zero); } catch { } }
    protected override void WndProc(ref Message m) {
        if (m.Msg == WM_APP + 1) { var h = Changed; if (h != null) h(); return; }
        base.WndProc(ref m);
    }
    public void Stop() { if (_w != null) { _w.EnableRaisingEvents = false; _w.Dispose(); } DestroyHandle(); }
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr h, int m, IntPtr w, IntPtr l);
}
"@
}

$cfg = Read-Config
$script:mode     = [string]$cfg.mode
$script:color    = [string]$cfg.color
$script:alpha    = [int]$cfg.alpha
$script:text     = [string]$cfg.text
$script:lastKind = $null
$script:cfgStamp = (Get-Item $CfgFile -ErrorAction SilentlyContinue).LastWriteTimeUtc
$script:enforce  = [bool]$cfg.enforce
$script:desiredText = $null
$script:lastHex = $null
$script:clockMod = $false

function Get-ModeLabel([string]$m) {
    $labels = @{ dark = '深色'; light = '浅色'; auto = '自适应'; custom = '自定义' }
    if ($labels.ContainsKey($m)) { return $labels[$m] }
    return '自适应'
}

function Update-MenuState {
    $m = $script:mode
    if ($menu) {
        $menu.Items[0].Checked = ($m -eq 'dark')
        $menu.Items[1].Checked = ($m -eq 'light')
        $menu.Items[2].Checked = ($m -eq 'auto')
        $menu.Items[3].Checked = ($m -eq 'custom')
    }
    if ($ni) {
        $ni.Text = ('任务栏外观：{0} · 第三方插件（有 bug 找 竺笋 / GlacierCifer）' -f (Get-ModeLabel $m))
    }
}

function Set-AndApply([string]$m) {
    $script:mode = $m
    $null = Apply-Mode $m $script:color $script:alpha $script:text $script:enforce
    $script:lastKind = $null
    $script:cfgStamp = (Get-Item $CfgFile -ErrorAction SilentlyContinue).LastWriteTimeUtc
$script:enforce  = [bool]$cfg.enforce
    Update-MenuState
}

function Open-Panel {
    # 用 wscript 拉起，避免控制台闪窗（面板内部会自己把窗口显式 Show 出来）
    Start-Process 'wscript.exe' -ArgumentList ('"' + (Join-Path $Root 'TaskbarPanel.vbs') + '"')
}

# ---------------------------------------------------------------- 托盘

$ni = New-Object System.Windows.Forms.NotifyIcon
$icoPath = Join-Path $Root 'app.ico'
if (Test-Path $icoPath) {
    try { $ni.Icon = New-Object System.Drawing.Icon($icoPath) }
    catch { $ni.Icon = [System.Drawing.SystemIcons]::Application }
} else {
    $ni.Icon = [System.Drawing.SystemIcons]::Application
}
$ni.Text = '任务栏外观 · 第三方插件（有 bug 找 竺笋 / GlacierCifer）'
$ni.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$null = $menu.Items.Add('深色（白字）')
$null = $menu.Items.Add('浅色（黑字）')
$null = $menu.Items.Add('自适应（跟随壁纸）')
$null = $menu.Items.Add('自定义…')
$null = $menu.Items.Add('-')
$null = $menu.Items.Add('打开面板')
$null = $menu.Items.Add('-')
$null = $menu.Items.Add('关于 / 卸载')
$null = $menu.Items.Add('退出')

$menu.Items[0].Add_Click({ Set-AndApply 'dark' })
$menu.Items[1].Add_Click({ Set-AndApply 'light' })
$menu.Items[2].Add_Click({ Set-AndApply 'auto' })
$menu.Items[3].Add_Click({ Open-Panel })
$menu.Items[5].Add_Click({ Open-Panel })
$menu.Items[7].Add_Click({
    $msg = @(
        '任务栏文字自适应（第三方插件）',
        '',
        '作者：竺笋（GlacierCifer）',
        '有 bug 请找作者反馈，与 TranslucentTB 原作者无关。',
        '',
        '卸载：运行安装目录里的 uninstall.cmd'
    ) -join "`r`n"
    $null = [System.Windows.Forms.MessageBox]::Show($msg, '关于')
})
$menu.Items[8].Add_Click({
    $ans = [System.Windows.Forms.MessageBox]::Show(
        "退出后自适应会停止（当前文字颜色会保留）。`r`n`r`n想再打开：开始菜单搜索「任务栏外观」。`r`n`r`n确定退出？",
        '任务栏外观', [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $ni.Visible = $false
    $ni.Dispose()
    [System.Windows.Forms.Application]::Exit()
})

# 每次弹出菜单前刷新勾选状态与提示文字
$menu.Add_Opening({ Update-MenuState })

$ni.ContextMenuStrip = $menu
$ni.add_DoubleClick({ Open-Panel })

# 启动时恢复上次模式
$null = Apply-Mode $script:mode $script:color $script:alpha $script:text $script:enforce
$script:cfgStamp = (Get-Item $CfgFile -ErrorAction SilentlyContinue).LastWriteTimeUtc
$script:enforce  = [bool]$cfg.enforce
Update-MenuState

# ---------------------------------------------------------------- 事件驱动

$script:motionBridge = $null
$script:weBridge = $null

function Sync-Config {
    # 面板改过设置就同步状态（面板已自行应用，这里只更新内部状态）
    if (-not (Test-Path $CfgFile)) { return }
    $stamp = (Get-Item $CfgFile -ErrorAction SilentlyContinue).LastWriteTimeUtc
    if ($stamp -eq $script:cfgStamp) { return }
    $script:cfgStamp = $stamp
    $c = Read-Config
    $script:enforce = [bool]$c.enforce
    if ([string]$c.mode -ne $script:mode) {
        $script:mode     = [string]$c.mode
        $script:color    = [string]$c.color
        $script:alpha    = [int]$c.alpha
        $script:text     = [string]$c.text
        $script:lastKind = $null
        Update-MenuState
    }
}

function Invoke-Evaluate {
    Sync-Config

    # 目标文字色：自适应跟随壁纸，其余模式固定
    if ($script:mode -eq 'auto') {
        Ensure-MotionBridge
        Ensure-WeBridge
        # 首选：直接量"时钟/托盘背后"那片真实画面
        $lum = Get-TaskbarBandLuminance
        if ($null -eq $lum) { $lum = Get-ClockBandLuminance }
        if ($null -ne $lum) {
            $script:desiredText = 'black'
            if ($lum -lt $Threshold) { $script:desiredText = 'white' }
        } else {
            # 抓不到画面（远程桌面/任务栏隐藏等）时回退到文件源
            $src = Get-TargetSource
            if ($src -and $src.Kind -ne $script:lastKind) {
                $script:lastKind = $src.Kind
                $flum = Get-BandLuminance $src.Path
                if ($null -ne $flum) {
                    $script:desiredText = 'black'
                    if ($flum -lt $Threshold) { $script:desiredText = 'white' }
                }
            }
        }
    } elseif ($script:mode -eq 'light') {
        $script:desiredText = 'black'
    } elseif ($script:mode -eq 'custom') {
        $script:desiredText = $script:text
    } else {
        $script:desiredText = 'white'
    }

    if (-not $script:desiredText) { return }

    # 统一出口：托盘图标写文件、时钟写 mod 设置；都没有才退回系统深浅色
    Apply-TextColor $script:desiredText
}

function Ensure-MotionBridge {
    # MotionWallpaper 不碰系统壁纸，只能监听它自己的 runtime.json；
    # 程序目录在运行后才知道，所以每次评估时补挂一次
    if ($script:motionBridge) { return }
    $app = Get-MotionAppPath
    if (-not $app) { return }
    $cfgDir = Join-Path $app 'Config'
    if (-not (Test-Path $cfgDir)) { return }
    try {
        $script:motionBridge = New-Object FsBridge -ArgumentList @($cfgDir, 'runtime.json')
        $script:motionBridge.add_Changed({ Invoke-Evaluate })
    } catch { $script:motionBridge = $null }
}

function Ensure-WeBridge {
    # 壁纸引擎应用壁纸时会重写自己的 config.json，没有系统事件，只能监听文件
    if ($script:weBridge) { return }
    $we = Get-WallpaperEngineInstall
    if (-not $we) { return }
    if (-not (Test-Path (Join-Path $we 'config.json'))) { return }
    try {
        $script:weBridge = New-Object FsBridge -ArgumentList @($we, 'config.json')
        $script:weBridge.add_Changed({ Invoke-Evaluate })
    } catch { $script:weBridge = $null }
}

# 1) 系统设置变化：壁纸（Desktop）与深浅色（General）都走这个事件
$upHandler = [Microsoft.Win32.UserPreferenceChangedEventHandler]{
    param($sender, $e)
    $cat = [string]$e.Category
    if ($cat -eq 'Desktop') {
        Invoke-Evaluate
    } elseif (($cat -eq 'General' -or $cat -eq 'Color') -and $script:enforce) {
        # 只有开了「纠回」才和别的工具抢系统深浅色
        Invoke-Evaluate
    }
}
[Microsoft.Win32.SystemEvents]::add_UserPreferenceChanged($upHandler)

# 2) 面板改了 config.json
$cfgBridge = New-Object FsBridge -ArgumentList @($Root, 'config.json')
$cfgBridge.add_Changed({ Invoke-Evaluate })

# 3) 启动先算一次
Invoke-Evaluate

# 旧的 Taskbar Styler 已废弃：升级过来的机器上如果它还被启用，启动时关掉一次
try {
    $st = Get-ItemProperty 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\windows-11-taskbar-styler' -Name Disabled -ErrorAction Stop
    if ([int]$st.Disabled -eq 0) { Set-ClockModColor -DisableStyler | Out-Null }
} catch { }

# 自研托盘取色 mod 装了就该常开：颜色由文件驱动，不用按会话反复启停
if ((Test-TrayMod) -and ((Get-TrayModState) -ne 0)) {
    Set-TrayModEnabled $true | Out-Null
}

# 自研 DLL 现在也管时钟/日期文字颜色；第三方时钟 mod 会抢同一个属性，只要它还启用着就停用一次
if (Test-Path 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization') {
    try {
        $cm = Get-ItemProperty 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization' -Name Disabled -ErrorAction Stop
        if ([int]$cm.Disabled -eq 0) { Invoke-ElevatedHelper @('-DisableClockMod') | Out-Null }
    } catch { }
}

# TranslucentTB 和自研 DLL 抢同一个 XAML 诊断（同一时间只能有一个消费者），
# 我们接管透明后必须让它退场；开机自启请在「设置 > 应用 > 启动」里关掉。
$tbProc = Get-Process TranslucentTB -ErrorAction SilentlyContinue
if ($tbProc) {
    $tbProc | Stop-Process -Force -ErrorAction SilentlyContinue
    Write-WdLog 'stopped TranslucentTB (our DLL owns XAML diagnostics)'
}
# 它开机自启会先抢走 XAML 诊断，导致我们注入失败；关掉启动项（等价于任务管理器里禁用，卸载时恢复）
$tbKey = Get-TbStartupKey
if ($tbKey) {
    try {
        if ([int](Get-ItemProperty $tbKey -Name State -ErrorAction Stop).State -eq 2) {
            [void](Set-TbStartupState 1)
            Write-WdLog 'disabled TranslucentTB startup task'
        }
    } catch { }
}

# 自研 DLL：不依赖任何 mod 平台，装了就注进当前 explorer
Install-NativeColors | Out-Null
# 崩溃看门狗：取色模块万一让任务栏反复重启，先停掉它，别把 explorer 拖进循环
$global:TaShellId = 0
$global:TaShellStart = $null
$global:TaInjectFails = 0

$wdLog = Join-Path $env:TEMP 'textcolor-watchdog.log'
function Write-WdLog([string]$m) {
    try { Add-Content -Path $wdLog -Value ((Get-Date -Format 'HH:mm:ss') + ' ' + $m) } catch { }
}

$p0 = Get-ShellExplorerProcess
if ($p0) {
    $global:TaShellId = [int]$p0.Id
    $global:TaShellStart = $p0.StartTime
    $p0.Dispose()
}
Write-WdLog ("watchdog start shellId={0} start={1}" -f $global:TaShellId, $global:TaShellStart)

$script:shellTimer = New-Object System.Windows.Forms.Timer
$script:shellTimer.Interval = 5000
$script:shellTimer.Add_Tick({
    $p = Get-ShellExplorerProcess
    if (-not $p) { return }
    $shellProcId = [int]$p.Id
    $shellStart = $p.StartTime
    $p.Dispose()

    # 同一个 shell：每 5 秒确认 DLL 还在（被 TB 抢了 TAP 或注入失败时重试）
    if ($shellProcId -eq $global:TaShellId) {
        if (-not (Test-NativeColors)) { return }
        if ([TaInjector]::IsLoaded($shellProcId, 'TaskbarColors.dll')) {
            $global:TaInjectFails = 0
            return
        }
        $global:TaInjectFails++
        Install-NativeColors | Out-Null
        if ($global:TaInjectFails -eq 6) {
            try {
                $ni.ShowBalloonTip(10000, '任务栏取色未生效',
                    '可能是 TranslucentTB 正占用任务栏的 XAML 诊断（同一时间只能有一个）。请卸载 TB 或关掉它的开机启动，然后重启一次资源管理器。',
                    [System.Windows.Forms.ToolTipIcon]::Warning)
            } catch { }
        }
        return
    }

    $prevStart = $global:TaShellStart
    $global:TaShellId = $shellProcId
    $global:TaShellStart = $shellStart
    $global:TaInjectFails = 0
    Write-WdLog ("shell changed id={0} start={1} prevStart={2}" -f $shellProcId, $shellStart, $prevStart)

    if (-not $prevStart) {
        Install-NativeColors | Out-Null
        Invoke-Evaluate
        return
    }

    $quick = (($shellStart - $prevStart).TotalSeconds -lt 60)
    if (-not $quick) {
        Write-WdLog "shell restarted normally, re-injecting"
        Install-NativeColors | Out-Null
        Start-Sleep -Milliseconds 800
        Invoke-Evaluate
        return
    }

    # 快速重启：只有事件日志里确实有 Explorer 的崩溃记录才当成崩溃，人为重启照常注入
    $crashed = $false
    try {
        $ev = Get-WinEvent -FilterHashtable @{LogName = 'Application'; ProviderName = 'Application Error';
                                             StartTime = (Get-Date).AddSeconds(-120)} -ErrorAction Stop
        foreach ($evItem in $ev) {
            if ($evItem.Message -like '*Explorer.EXE*') { $crashed = $true; break }
        }
    } catch { }

    if (-not $crashed) {
        Write-WdLog "fast restart without a crash record, re-injecting"
        Install-NativeColors | Out-Null
        Start-Sleep -Milliseconds 800
        Invoke-Evaluate
        return
    }

    Write-WdLog "explorer crashed, disabling colors to break the loop"
    try { Set-Content -Path $NativeFailFile -Value (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') -Encoding utf8 } catch { }
    if (Test-TrayMod) { Set-TrayModEnabled $false | Out-Null }
    $script:shellTimer.Stop()
    try {
        $ni.ShowBalloonTip(8000, '任务栏取色已暂停',
            '检测到任务栏连续崩溃，已停用取色以免循环。删除安装目录里的 native-failed.flag 后重启插件可恢复。',
            [System.Windows.Forms.ToolTipIcon]::Warning)
    } catch { }
})
$script:shellTimer.Start()
[System.Windows.Forms.Application]::Run()
