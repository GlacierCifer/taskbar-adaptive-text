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

$cfg = Read-Config
$script:mode     = [string]$cfg.mode
$script:color    = [string]$cfg.color
$script:alpha    = [int]$cfg.alpha
$script:text     = [string]$cfg.text
$script:lastKind = $null
$script:cfgStamp = (Get-Item $CfgFile -ErrorAction SilentlyContinue).LastWriteTimeUtc
$script:desiredText = $null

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
    $null = Apply-Mode $m $script:color $script:alpha $script:text
    $script:lastKind = $null
    $script:cfgStamp = (Get-Item $CfgFile -ErrorAction SilentlyContinue).LastWriteTimeUtc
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
$null = Apply-Mode $script:mode $script:color $script:alpha $script:text
$script:cfgStamp = (Get-Item $CfgFile -ErrorAction SilentlyContinue).LastWriteTimeUtc
Update-MenuState

# ---------------------------------------------------------------- 定时器

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 3000
$timer.Add_Tick({
    # 1) 面板改过设置？同步进来（面板已自行应用，这里只同步状态）
    if (Test-Path $CfgFile) {
        $stamp = (Get-Item $CfgFile).LastWriteTimeUtc
        if ($stamp -ne $script:cfgStamp) {
            $script:cfgStamp = $stamp
            $c = Read-Config
            if ([string]$c.mode -ne $script:mode) {
                $script:mode     = [string]$c.mode
                $script:color    = [string]$c.color
                $script:alpha    = [int]$c.alpha
                $script:text     = [string]$c.text
                $script:lastKind = $null
                Update-MenuState
            }
        }
    }

    # 2) 目标文字色：自适应跟随壁纸，其余模式固定
    if ($script:mode -eq 'auto') {
        $src = Get-TargetSource
        if ($src -and $src.Kind -ne $script:lastKind) {
            $script:lastKind = $src.Kind
            $lum = Get-BandLuminance $src.Path
            if ($null -ne $lum) {
                $script:desiredText = 'black'
                if ($lum -lt $Threshold) { $script:desiredText = 'white' }
            }
        }
    } elseif ($script:mode -eq 'light') {
        $script:desiredText = 'black'
    } elseif ($script:mode -eq 'custom') {
        $script:desiredText = $script:text
    } else {
        $script:desiredText = 'white'
    }

    # 3) 外部改过系统深浅色（系统设置、PowerToys Light Switch 等）就纠回来
    #    Set-TextMode 内部会比对当前值，已经一致时是空操作，不会反复写
    if ($script:desiredText) { Set-TextMode $script:desiredText }
})
$timer.Start()

[System.Windows.Forms.Application]::Run()
