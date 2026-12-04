param(
    [string]$Source,
    [string]$OutDll,
    [switch]$DynamicCppRuntime
)

# ---------------------------------------------------------------
# 编译自研取色 DLL（自包含，不依赖 Windhawk）
#
# 用法（普通权限即可）：
#   pwsh -File native\build.ps1
#
# 默认静态链接 C++ 运行时：DLL 不能依赖 Windhawk 私有的 libc++.whl。
# 需要动态版（约 300 KB）时才加 -DynamicCppRuntime，那种版本必须由 Windhawk 预加载运行时才能用。
# ---------------------------------------------------------------

$ErrorActionPreference = 'Stop'

$compiler = 'C:\Program Files\Windhawk\Compiler'
if (-not (Test-Path $compiler)) { throw '未找到 Windhawk 编译器：请先安装 Windhawk（它自带 clang）' }

if (-not $Source) { $Source = Join-Path $PSScriptRoot 'TaskbarColors.cpp' }
if (-not $OutDll) { $OutDll = Join-Path $PSScriptRoot 'TaskbarColors.dll' }

$args = @(
    '-std=c++23', '-O2', '-shared',
    '-DUNICODE', '-D_UNICODE',
    '-DWINVER=0x0A00', '-D_WIN32_WINNT=0x0A00', '-D_WIN32_IE=0x0A00', '-DNTDDI_VERSION=0x0A000008',
    '-target', 'x86_64-w64-mingw32',
    '-o', $OutDll, $Source,
    '-lruntimeobject', '-loleaut32', '-lole32', '-luuid'
)
if (-not $DynamicCppRuntime) { $args = @('-static') + $args }

$psi = [System.Diagnostics.ProcessStartInfo]::new()
$psi.FileName = Join-Path $compiler 'bin\clang++.exe'
$psi.WorkingDirectory = $compiler
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.UseShellExecute = $false
foreach ($a in $args) { [void]$psi.ArgumentList.Add($a) }

$p = [System.Diagnostics.Process]::new()
$p.StartInfo = $psi
[void]$p.Start()
$out = $p.StandardOutput.ReadToEnd()
$err = $p.StandardError.ReadToEnd()
$p.WaitForExit()

if ($err.Trim()) { ($err -split "`n" | Where-Object { $_ -match 'error|warning: unknown' }) -join "`n" }
if ($p.ExitCode -ne 0) { throw "编译失败（exit $($p.ExitCode)）" }
if (-not (Test-Path $OutDll)) { throw '编译退出码为 0，但没有生成 DLL' }

# 静态版不应该再引用 Windhawk 的私有运行时
$bytes = [IO.File]::ReadAllBytes($OutDll)
$ascii = [Text.Encoding]::ASCII.GetString($bytes)
if (-not $DynamicCppRuntime -and ($ascii.Contains('libc++.whl') -or $ascii.Contains('libunwind.whl'))) {
    throw 'DLL 仍引用 libc++.whl / libunwind.whl，注入 explorer 会加载失败'
}

'{0} ({1} bytes)' -f $OutDll, (Get-Item $OutDll).Length
