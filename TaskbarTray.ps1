$ErrorActionPreference = 'SilentlyContinue'

# ---------------------------------------------------------------
# TaskbarTray.ps1 - 托盘入口（替代桌面快捷方式）
# 托盘右键：深色 / 浅色 / 自适应 / 自定义… / 打开面板 / 退出
#
# 作者：竺笋（GlacierCifer）
# 第三方插件。有 bug 请反馈给作者，与 TranslucentTB 原作者无关。
# ---------------------------------------------------------------

$Root    = Split-Path -Parent $MyInvocation.MyCommand.Path
$StylePs = Join-Path $Root 'TaskbarStyle.ps1'

# 单实例
$other = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*TaskbarTray.ps1*' -and $_.ProcessId -ne $PID }
if ($other) { exit }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Invoke-Style([string]$mode) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
           '-File', $StylePs, '-Apply')
    if ($mode) { $a += @('-Mode', $mode) }
    Start-Process 'powershell.exe' -WindowStyle Hidden -ArgumentList $a
}

function Open-Panel {
    Start-Process 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $StylePs
    )
}

$ni = New-Object System.Windows.Forms.NotifyIcon
$ni.Icon = [System.Drawing.SystemIcons]::Application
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

$menu.Items[0].Add_Click({ Invoke-Style 'dark' })
$menu.Items[1].Add_Click({ Invoke-Style 'light' })
$menu.Items[2].Add_Click({ Invoke-Style 'auto' })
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
    $ni.Visible = $false
    $ni.Dispose()
    [System.Windows.Forms.Application]::Exit()
})

$ni.ContextMenuStrip = $menu
$ni.add_DoubleClick({ Open-Panel })

# 启动时恢复上次的模式（auto 会顺带拉起监听）
Invoke-Style ''

[System.Windows.Forms.Application]::Run()
