$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------
# 安装到 %LOCALAPPDATA%\TaskbarAdaptiveText，并建立桌面/开机快捷方式
# 作者：竺笋（GlacierCifer）  第三方插件，有 bug 请找作者
# ---------------------------------------------------------------

$src = $PSScriptRoot
$dst = Join-Path $env:LOCALAPPDATA 'TaskbarAdaptiveText'
$ws  = New-Object -ComObject WScript.Shell

Write-Host ''
Write-Host '任务栏文字自适应 —— 安装'
Write-Host "安装目录：$dst"
Write-Host ''

# 1. 停掉已在运行的监听
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*TaskbarText.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

# 2. 复制文件
New-Item -ItemType Directory -Path $dst -Force | Out-Null
foreach ($f in @('TaskbarText.ps1','TaskbarStyle.ps1','TaskbarText.vbs','TaskbarStyle.vbs','Restore.vbs')) {
    $s = Join-Path $src $f
    if (Test-Path $s) { Copy-Item $s (Join-Path $dst $f) -Force }
}
# 保留已有设置；首次安装时可带一份 config.json 过来
$cfgDst = Join-Path $dst 'config.json'
$cfgSrc = Join-Path $src 'config.json'
if (-not (Test-Path $cfgDst) -and (Test-Path $cfgSrc)) {
    Copy-Item $cfgSrc $cfgDst -Force
}

# 3. 快捷方式
$desktop = [Environment]::GetFolderPath('Desktop')
$lnkPanel = Join-Path $desktop '任务栏外观.lnk'
$sc = $ws.CreateShortcut($lnkPanel)
$sc.TargetPath = "$env:SystemRoot\System32\wscript.exe"
$sc.Arguments = '"' + (Join-Path $dst 'TaskbarStyle.vbs') + '"'
$sc.WorkingDirectory = $dst
$sc.Description = '任务栏外观：深色/浅色/自适应/自定义'
$sc.Save()

$startup = [Environment]::GetFolderPath('Startup')
$lnkBoot = Join-Path $startup 'TaskbarStyleRestore.lnk'
$sc2 = $ws.CreateShortcut($lnkBoot)
$sc2.TargetPath = "$env:SystemRoot\System32\wscript.exe"
$sc2.Arguments = '"' + (Join-Path $dst 'Restore.vbs') + '"'
$sc2.WorkingDirectory = $dst
$sc2.Description = '恢复上次的任务栏外观模式'
$sc2.Save()

# 4. 立刻应用当前模式
Start-Process 'wscript.exe' -ArgumentList ('"' + (Join-Path $dst 'Restore.vbs') + '"')
Start-Sleep -Seconds 3

Write-Host "桌面快捷方式：$lnkPanel"
Write-Host "开机启动项：  $lnkBoot"

$pkgDir = Get-ChildItem "$env:LOCALAPPDATA\Packages" -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like '*TranslucentTB*' } | Select-Object -First 1
if (-not $pkgDir) {
    Write-Host ''
    Write-Host '提示：未检测到 TranslucentTB。' -ForegroundColor Yellow
    Write-Host '深色/浅色/自适应照常可用；只有“自定义底色”需要它。'
    Write-Host '请到 Microsoft Store 搜索 TranslucentTB 安装后再打开本工具。'
}

Write-Host ''
Write-Host '安装完成。双击桌面「任务栏外观」即可切换模式。' -ForegroundColor Green
