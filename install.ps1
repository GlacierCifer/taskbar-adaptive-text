$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------
# 安装：检查 / 自动获取 TranslucentTB，安装脚本，注册托盘入口
# 作者：竺笋（GlacierCifer）
# ---------------------------------------------------------------

$src   = $PSScriptRoot
$dst   = Join-Path $env:LOCALAPPDATA 'TaskbarAdaptiveText'
$ws    = New-Object -ComObject WScript.Shell
$repoKey = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages'
$AppxId  = 'CharlesMilette.TranslucentTB'
$msixUrl = 'https://ghfast.top/https://github.com/TranslucentTB/TranslucentTB/releases/latest/download/bundle.msixbundle'

function Get-TbPackageFullName {
    $k = Get-ChildItem $repoKey -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -like "*$AppxId*" } | Select-Object -First 1
    if ($k) { return $k.PSChildName }
    return $null
}

function Test-TbInstalled { return [bool](Get-TbPackageFullName) }

function Get-TbPfn {
    $full = Get-TbPackageFullName
    if (-not $full) { return $null }
    $parts = $full -split '_'
    return ('{0}_{1}' -f $parts[0], $parts[$parts.Count - 1])
}

function Start-Tb {
    $pfn = Get-TbPfn
    if ($pfn -and -not (Get-Process TranslucentTB -ErrorAction SilentlyContinue)) {
        Start-Process 'explorer.exe' -ArgumentList ("shell:AppsFolder\{0}!TranslucentTB" -f $pfn)
        Start-Sleep -Seconds 3
    }
}

function Install-Tb {
    if (Test-TbInstalled) { return $true }
    Write-Host ''
    Write-Host '未检测到 TranslucentTB，开始自动获取（你也可以稍后自己从商店安装）…' -ForegroundColor Yellow

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host '  [1/3] 通过 winget 安装…'
        & winget install --id $AppxId --source winget --accept-package-agreements `
            --accept-source-agreements --disable-interactivity 2>&1 | Out-Null
        Start-Sleep -Seconds 3
        if (Test-TbInstalled) { Write-Host '  winget 安装成功。' -ForegroundColor Green; return $true }
    } else {
        Write-Host '  [1/3] 没有 winget，跳过。'
    }

    Write-Host '  [2/3] 从官方 GitHub 发布页下载 MSIX 并安装…'
    $tmp = Join-Path $env:TEMP ('TranslucentTB-{0}.msixbundle' -f (Get-Random))
    try {
        Invoke-WebRequest -Uri $msixUrl -OutFile $tmp -TimeoutSec 180
        Add-AppxPackage -Path $tmp -ErrorAction Stop
        Start-Sleep -Seconds 3
        if (Test-TbInstalled) { Write-Host '  MSIX 安装成功。' -ForegroundColor Green; return $true }
    } catch {
        Write-Host ('  ! 失败：' + $_.Exception.Message) -ForegroundColor Red
    } finally {
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    }

    Write-Host '  [3/3] 打开 Microsoft Store，请你手动点“安装”' -ForegroundColor Yellow
    Start-Process 'ms-windows-store://search/?query=TranslucentTB'
    return $false
}

Write-Host ''
Write-Host '任务栏文字自适应 —— 安装'
Write-Host "安装目录：$dst"
Write-Host ''

# 1. 停掉旧的托盘 / 旧版监听
foreach ($name in @('TaskbarTray.ps1', 'TaskbarText.ps1')) {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like "*$name*" } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
Get-Process TaskbarTray -ErrorAction SilentlyContinue | Stop-Process -Force

# 2. 复制脚本
New-Item -ItemType Directory -Path $dst -Force | Out-Null
foreach ($f in @('TaskbarCore.ps1', 'TaskbarStyle.ps1', 'TaskbarTray.ps1',
                 'TaskbarTray.vbs', 'TaskbarPanel.vbs', 'TaskbarTextColor.ps1')) {
    $s = Join-Path $src $f
    if (Test-Path $s) { Copy-Item $s (Join-Path $dst $f) -Force }
}
# 功能模块
$libDst = Join-Path $dst 'lib'
New-Item -ItemType Directory -Path $libDst -Force | Out-Null
Get-ChildItem (Join-Path $src 'lib') -Filter '*.ps1' -ErrorAction SilentlyContinue |
    ForEach-Object { Copy-Item $_.FullName (Join-Path $libDst $_.Name) -Force }

# 托盘主程序（C# 编译版；缺失时退回 PowerShell 版 TaskbarTray.ps1）
$trayExe = Join-Path $src 'native\TaskbarTray.exe'
if (Test-Path $trayExe) {
    Copy-Item $trayExe (Join-Path $dst 'TaskbarTray.exe') -Force
} else {
    Write-Host '  ! 包内缺少 native\TaskbarTray.exe，将退回 PowerShell 托盘。' -ForegroundColor Yellow
}
if (Test-Path (Join-Path $src 'app.ico')) { Copy-Item (Join-Path $src 'app.ico') (Join-Path $dst 'app.ico') -Force }


# 2b. 自研取色 DLL（不依赖 Windhawk）：装 DLL + 一次管理员准备
$nativeSrc = Join-Path $src 'native\TaskbarColors.dll'
if (Test-Path $nativeSrc) {
    # 带时间戳：旧的 DLL 可能正被 explorer 占用，同名文件复制不进去
    $dllName = ('TaskbarColors_{0}.dll' -f (Get-Date).ToString('yyMMddHHmmss'))
    Copy-Item $nativeSrc (Join-Path $dst $dllName) -Force
    (Get-Item (Join-Path $dst $dllName)).LastWriteTime = Get-Date
    # 清掉没被占用的旧版本（还被占用的留给下次重启自动释放）
    Get-ChildItem $dst -Filter 'TaskbarColors*.dll' |
        Where-Object { $_.Name -ne $dllName } |
        ForEach-Object { Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue }
    $helperPath = Join-Path $dst 'TaskbarTextColor.ps1'
    try {
        Start-Process 'powershell.exe' -Verb RunAs -WindowStyle Hidden -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $helperPath + '"'),
            '-SetupNativeColors') | Out-Null
        Start-Sleep -Seconds 3
        Write-Host '  任务栏取色模块已安装（自研 DLL，不依赖 Windhawk）'
    } catch {
        Write-Host '  ! 安装任务栏取色模块失败（需要管理员），文字颜色会退回系统主题。' -ForegroundColor Yellow
    }
} else {
    Write-Host '  ! 包内缺少 native\TaskbarColors.dll，跳过取色模块。' -ForegroundColor Yellow
}

# 保留已有设置；首次安装时可带一份 config.json 过来
$cfgDst = Join-Path $dst 'config.json'
$cfgSrc = Join-Path $src 'config.json'
if (-not (Test-Path $cfgDst) -and (Test-Path $cfgSrc)) { Copy-Item $cfgSrc $cfgDst -Force }

# 清理旧版本残留
foreach ($old in @('Restore.vbs', 'TaskbarStyle.vbs', 'TaskbarText.ps1', 'TaskbarText.vbs',
                   'TaskbarText.log', 'TaskbarText.pid')) {
    $p = Join-Path $dst $old
    if (Test-Path $p) { Remove-Item $p -Force }
}

# 自定义图标（可选）：包内放了 app.ico 就一起复制并用到快捷方式
$icoDst = Join-Path $dst 'app.ico'
$icoSrc = Join-Path $src 'app.ico'
if (Test-Path $icoSrc) { Copy-Item $icoSrc $icoDst -Force }
$iconLoc = ''
if (Test-Path $icoDst) { $iconLoc = $icoDst + ',0' }

# 3. 不再需要 TranslucentTB：透明和颜色都由自研 DLL 负责
$tbOk = $true

# 4. 快捷方式：只留托盘开机入口，桌面不建快捷方式
$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) '任务栏外观.lnk'
if (Test-Path $desktopLnk) { Remove-Item $desktopLnk -Force }

$startup = [Environment]::GetFolderPath('Startup')
foreach ($old in @('TaskbarStyleRestore.lnk', 'TaskbarStyleTray.lnk')) {
    $p = Join-Path $startup $old
    if (Test-Path $p) { Remove-Item $p -Force }
}

$lnkBoot = Join-Path $startup 'TaskbarStyleTray.lnk'
$sc = $ws.CreateShortcut($lnkBoot)
$sc.TargetPath = (Join-Path $dst 'TaskbarTray.exe')
$sc.Arguments = ''
$sc.WorkingDirectory = $dst
$sc.Description = '任务栏外观——托盘入口'
if ($iconLoc) { $sc.IconLocation = $iconLoc }
$sc.Save()

# 开始菜单快捷方式：退出后从这里重新打开（不占桌面）
$programs = [Environment]::GetFolderPath('Programs')
$lnkStart = Join-Path $programs '任务栏外观.lnk'
$sc3 = $ws.CreateShortcut($lnkStart)
$sc3.TargetPath = (Join-Path $dst 'TaskbarTray.exe')
$sc3.Arguments = ''
$sc3.WorkingDirectory = $dst
$sc3.Description = '任务栏外观'
if ($iconLoc) { $sc3.IconLocation = $iconLoc }
$sc3.Save()

# 5. 启动托盘（单进程，自带自适应定时器）
Start-Process (Join-Path $dst 'TaskbarTray.exe')
Start-Sleep -Seconds 4

Write-Host ''
Write-Host "开机启动项：$lnkBoot"
Write-Host "开始菜单：  $lnkStart"
Write-Host '桌面不建快捷方式；托盘里会出现「任务栏外观」图标，右键切换模式。'
Write-Host ''
Write-Host '安装完成。' -ForegroundColor Green
