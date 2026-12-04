param(
    [string]$Source,
    [string]$ModId = 'taskbar-tray-colors',
    [string]$ModVersion = '1.0.0',
    [string]$OutDir,
    [string]$BuildNumber = '100001',
    [string]$ExtraArgs = '-luuid -loleaut32 -lruntimeobject -lole32'
)

# ---------------------------------------------------------------
# 用 Windhawk 自带的 clang 编译 .wh.cpp（等价于在 Windhawk 里点“编译”）
#
# 用法（普通权限即可）：
#   pwsh -File windhawk\build.ps1 -Source windhawk\taskbar-tray-colors.wh.cpp `
#        -OutDir windhawk -BuildNumber 100007
#
# 编译产物名规则：<ModId>_<版本>_<随机数字>.dll，与官方一致。
# 装进 Windhawk 用 install.ps1（它会把 dll 交给提权助手注册）。
# ---------------------------------------------------------------

$ErrorActionPreference = 'Stop'

$compiler = 'C:\Program Files\Windhawk\Compiler'
$engine   = 'C:\Program Files\Windhawk\Engine\1.7.3\64\windhawk.lib'
if (-not (Test-Path $compiler)) { throw '未找到 Windhawk 编译器：请先安装 Windhawk' }
if (-not (Test-Path $engine))   { throw '未找到 windhawk.lib：Windhawk 版本可能不同，请检查路径' }

if (-not $Source)  { $Source = Join-Path $PSScriptRoot 'taskbar-tray-colors.wh.cpp' }
if (-not $OutDir)  { $OutDir = $PSScriptRoot }
$OutDll = Join-Path $OutDir ('{0}_{1}_{2}.dll' -f $ModId, $ModVersion, $BuildNumber)

$psi = [System.Diagnostics.ProcessStartInfo]::new()
$psi.FileName = Join-Path $compiler 'bin\clang++.exe'
$psi.WorkingDirectory = $compiler
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.UseShellExecute = $false

$args = @(
    '-std=c++23', '-O2', '-shared', '-DUNICODE', '-D_UNICODE',
    '-DWINVER=0x0A00', '-D_WIN32_WINNT=0x0A00', '-D_WIN32_IE=0x0A00', '-DNTDDI_VERSION=0x0A000008',
    '-D__USE_MINGW_ANSI_STDIO=0', '-DWH_MOD',
    "-DWH_MOD_ID=L`"$ModId`"",
    "-DWH_MOD_VERSION=L`"$ModVersion`"",
    $engine,
    '-x', 'c++', '-', '-include', 'windhawk_api.h',
    '-target', 'x86_64-w64-mingw32', '-Wl,--export-all-symbols'
)
if ($ExtraArgs.Trim()) { $args += $ExtraArgs.Trim() -split '\s+' }
$args += @('-o', $OutDll)
foreach ($a in $args) { [void]$psi.ArgumentList.Add($a) }

$p = [System.Diagnostics.Process]::new()
$p.StartInfo = $psi
[void]$p.Start()
$p.StandardInput.Write((Get-Content $Source -Raw))
$p.StandardInput.Close()
$out = $p.StandardOutput.ReadToEnd()
$err = $p.StandardError.ReadToEnd()
$p.WaitForExit()

if ($out.Trim()) { $out }
if ($err.Trim()) { $err }
if ($p.ExitCode -ne 0) { throw "编译失败（exit $($p.ExitCode)）" }
if (-not (Test-Path $OutDll)) { throw '编译退出码为 0，但没有生成 DLL' }

'{0} ({1} bytes)' -f $OutDll, (Get-Item $OutDll).Length
