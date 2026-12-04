$ErrorActionPreference = 'SilentlyContinue'

# ---------------------------------------------------------------
# 卸载：停托盘与监听、删启动项、还原 TranslucentTB 为完全透明、删安装目录
# 作者：竺笋（GlacierCifer）
# ---------------------------------------------------------------

$dst = Join-Path $env:LOCALAPPDATA 'TaskbarAdaptiveText'

Write-Host ''
Write-Host '任务栏文字自适应 —— 卸载'
Write-Host ''

# 1. 停托盘与监听
Get-Process TaskbarTray -ErrorAction SilentlyContinue | Stop-Process -Force
foreach ($name in @('TaskbarText.ps1', 'TaskbarTray.ps1')) {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like "*$name*" } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

# 2. 删启动项与快捷方式
$targets = @(
    (Join-Path ([Environment]::GetFolderPath('Startup')) 'TaskbarStyleTray.lnk'),
    (Join-Path ([Environment]::GetFolderPath('Startup')) 'TaskbarStyleRestore.lnk'),
    (Join-Path ([Environment]::GetFolderPath('Programs')) '任务栏外观.lnk'),
    (Join-Path ([Environment]::GetFolderPath('Desktop')) '任务栏外观.lnk')
)
foreach ($t in $targets) {
    if (Test-Path $t) { Remove-Item $t -Force; Write-Host "已删除 $t" }
}

if (Test-Path (Join-Path $dst 'TaskbarCore.ps1')) { $Root = $dst; . (Join-Path $dst 'TaskbarCore.ps1') }

# 3. 把 TranslucentTB 的开机启动还回去（插件接管时把它关了，卸载后她应该能继续用 TB）
$tbKey = Get-TbStartupKey
if ($tbKey) { [void](Set-TbStartupState 2); Write-Host 'TranslucentTB 开机启动已恢复' }


# 3b. 拆掉自研取色模块（删 XAML 调试键 + 清理旧的 Windhawk mod 注册）
$helperPath = Join-Path $dst 'TaskbarTextColor.ps1'
if (Test-Path $helperPath) {
    try {
        Start-Process 'powershell.exe' -Verb RunAs -WindowStyle Hidden -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $helperPath + '"'),
            '-TeardownNativeColors') | Out-Null
        Start-Sleep -Seconds 3
        Write-Host '取色模块已卸载'
    } catch {
        Write-Host '取色模块卸载失败（需要管理员），可手动删 HKLM\SOFTWARE\Microsoft\XAML\Debug\DisableCompositionDiag'
    }
}

# 卸载前先让 DLL 把颜色/底色还原成系统默认，再删目录
$bgFile = Join-Path $dst 'taskbar-bg.txt'
$colorFile = Join-Path $dst 'tray-color.txt'
if (Test-Path $bgFile) { Set-Content $bgFile -Value 'normal' -NoNewline -Encoding ascii }
if (Test-Path $colorFile) { Remove-Item $colorFile -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 2

# 4. 删安装目录
if (Test-Path $dst) {
    Remove-Item $dst -Recurse -Force
    Write-Host "已删除安装目录 $dst"
}

Write-Host ''
Write-Host '卸载完成。Windows 深/浅色模式保持卸载时的状态，可在 设置 > 个性化 > 颜色 改回。' -ForegroundColor Green
