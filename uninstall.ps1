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

# 3. 还原 TranslucentTB 为完全透明
$pkgDir = Get-ChildItem "$env:LOCALAPPDATA\Packages" -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like '*TranslucentTB*' } | Select-Object -First 1
if ($pkgDir) {
    $tbCfg = Join-Path $pkgDir.FullName 'RoamingState\settings.json'
    $pfn   = $pkgDir.Name
    if (Test-Path $tbCfg) {
        $cur = [regex]::Match((Get-Content $tbCfg -Raw), '(?s)"desktop_appearance"\s*:\s*\{.*?"color"\s*:\s*"([^"]*)"').Groups[1].Value
        if ($cur -ine '#00000000') {
            Get-Process TranslucentTB -ErrorAction SilentlyContinue | Stop-Process -Force
            Start-Sleep -Milliseconds 500
            $raw = Get-Content $tbCfg -Raw
            $pattern = '(?s)("desktop_appearance"\s*:\s*\{.*?"accent"\s*:\s*")[^"]*(",\s*"color"\s*:\s*")[^"]*(")'
            $new = [regex]::Replace($raw, $pattern, {
                param($m)
                $m.Groups[1].Value + 'clear' + $m.Groups[2].Value + '#00000000' + $m.Groups[3].Value
            })
            Set-Content -Path $tbCfg -Value $new -Encoding utf8 -NoNewline
            Start-Process 'explorer.exe' -ArgumentList ("shell:AppsFolder\{0}!TranslucentTB" -f $pfn)
            Write-Host 'TranslucentTB 已还原为完全透明'
        }
    }
}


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

# 4. 删安装目录
if (Test-Path $dst) {
    Remove-Item $dst -Recurse -Force
    Write-Host "已删除安装目录 $dst"
}

Write-Host ''
Write-Host '卸载完成。Windows 深/浅色模式保持卸载时的状态，可在 设置 > 个性化 > 颜色 改回。' -ForegroundColor Green
