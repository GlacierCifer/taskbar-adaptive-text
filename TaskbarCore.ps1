# ---------------------------------------------------------------
# TaskbarCore.ps1 - 共享核心加载器
#
# 约定：调用方先定义 $Root（脚本所在目录），再 dot-source 本文件。
# 实现按功能拆在 lib\ 下：
#   Config   配置读写与旧版本迁移
#   Sampling 壁纸来源、亮度采样、文字颜色判定
#   Native   自研 DLL 注入、颜色文件、底色样式
#   Compat   旧 mod / 系统深浅色兜底 / TB 启动项
# ---------------------------------------------------------------

$Credit = '竺笋（GlacierCifer）· 有 Bug 请找作者'

. (Join-Path $Root 'lib\Config.ps1')
. (Join-Path $Root 'lib\Sampling.ps1')
. (Join-Path $Root 'lib\Native.ps1')
. (Join-Path $Root 'lib\Compat.ps1')
. (Join-Path $Root 'lib\Accent.ps1')

function Apply-TextColor([string]$Desired) {
    # 颜色唯一出口：自研 DLL（优先）或 Windhawk mod 都读同一个颜色文件。
    # 两个都没有时才退：时钟 mod -> 系统深浅色。
    if (-not $Desired) { return }
    $hex = '#FFFFFF'
    if ($Desired -eq 'black') { $hex = '#000000' }
    Set-TrayColorFile $hex | Out-Null
    $loaded = $false
    if (Test-NativeColors) {
        try { $loaded = [TaInjector]::IsLoaded([TaInjector]::ShellPid(), 'TaskbarColors.dll') } catch { }
    }
    if ($loaded -or (Test-TrayMod)) { return }
    if (Test-ClockMod) {
        Set-ClockModColor $hex | Out-Null
        return
    }
    Set-TextMode $Desired
}

function Apply-Settings {
    # 从 config.json 读一遍并全部应用（面板和托盘共用）
    $cfg = Read-Config
    Apply-Background $cfg.bg $cfg.color ([int]$cfg.alpha)
    if ($cfg.accent -eq 'follow') { $null = Update-WallpaperAccent }
    if ($cfg.text -eq 'auto') {
        # 底色刚改时屏幕上还是旧底色，等 DLL 画完再量，否则文字颜色会错一档
        Start-Sleep -Milliseconds 1600
    }
    $desired = Get-DesiredTextColor $cfg.text
    if ($desired) { Apply-TextColor $desired }
    return $cfg
}
