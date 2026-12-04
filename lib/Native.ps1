# ---------------------------------------------------------------
# lib/Native.ps1 - 自研 DLL：注入、颜色文件、底色样式
# 由 TaskbarCore.ps1 dot-source 引入，不要单独运行。
# ---------------------------------------------------------------

$TrayColorFile  = Join-Path $Root 'tray-color.txt'
$TaskbarBgFile  = Join-Path $Root 'taskbar-bg.txt'
# 按文件名里的时间戳挑最新（zip 解压会保留旧 mtime，不能按 LastWriteTime 排）
$NativeDll      = (Get-ChildItem $Root -Filter 'TaskbarColors_*.dll' -ErrorAction SilentlyContinue |
                   Sort-Object Name -Descending | Select-Object -First 1).FullName
if (-not $NativeDll) {
    $legacy = Join-Path $Root 'TaskbarColors.dll'
    if (Test-Path $legacy) { $NativeDll = $legacy }
}
$NativeFailFile = Join-Path $Root 'native-failed.flag'

if (-not ('TaInjector' -as [type])) {
    Add-Type @"
using System;
using System.Text;
using System.Diagnostics;
using System.Runtime.InteropServices;
public class TaInjector {
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr VirtualAllocEx(IntPtr h, IntPtr addr, int size, uint type, uint protect);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool WriteProcessMemory(IntPtr h, IntPtr addr, byte[] buf, int size, out IntPtr written);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateRemoteThread(IntPtr h, IntPtr attr, int stack, IntPtr start, IntPtr param, uint flags, out IntPtr tid);
    [DllImport("kernel32.dll")] static extern IntPtr GetProcAddress(IntPtr module, string name);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
    [DllImport("kernel32.dll")] static extern IntPtr WaitForSingleObject(IntPtr h, int ms);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, ref int pid);

    public static int ShellPid() {
        IntPtr h = FindWindow("Shell_TrayWnd", null);
        if (h == IntPtr.Zero) return 0;
        int pid = 0;
        GetWindowThreadProcessId(h, ref pid);
        return pid;
    }

    public static bool IsLoaded(int pid, string moduleName) {
        try {
            using (Process p = Process.GetProcessById(pid)) {
                foreach (ProcessModule m in p.Modules) {
                    if (System.Text.RegularExpressions.Regex.IsMatch(m.ModuleName, '^' + moduleName.Replace("*", ".*") + '$', System.Text.RegularExpressions.RegexOptions.IgnoreCase)) return true;
                }
            }
        } catch { }
        return false;
    }

    public static string Inject(int pid, string dllPath) {
        IntPtr hp = OpenProcess(0x0002 | 0x0008 | 0x0010 | 0x0020 | 0x0400, false, pid);
        if (hp == IntPtr.Zero) return "OpenProcess failed " + Marshal.GetLastWin32Error();
        try {
            byte[] path = Encoding.Unicode.GetBytes(dllPath + "\0");
            IntPtr mem = VirtualAllocEx(hp, IntPtr.Zero, path.Length, 0x1000, 0x04);
            if (mem == IntPtr.Zero) return "VirtualAllocEx failed " + Marshal.GetLastWin32Error();
            IntPtr written;
            if (!WriteProcessMemory(hp, mem, path, path.Length, out written)) return "WriteProcessMemory failed " + Marshal.GetLastWin32Error();
            IntPtr load = GetProcAddress(GetModuleHandle("kernel32.dll"), "LoadLibraryW");
            IntPtr tid;
            IntPtr th = CreateRemoteThread(hp, IntPtr.Zero, 0, load, mem, 0, out tid);
            if (th == IntPtr.Zero) return "CreateRemoteThread failed " + Marshal.GetLastWin32Error();
            WaitForSingleObject(th, 5000);
            CloseHandle(th);
            return "ok";
        } finally {
            CloseHandle(hp);
        }
    }
}
"@ -ErrorAction SilentlyContinue
}

function Set-TrayColorFile([string]$Hex) {
    # 托盘图标颜色走文件：换颜色不需要管理员，也就不用每次换壁纸都弹提权
    if ($Hex -notmatch '^#[0-9A-Fa-f]{6}(;[0-9A-Fa-f]{6}|;#?[0-9A-Fa-f]{6})?$') { return $false }
    $Hex = ($Hex -replace ';#', ';').ToUpper()
    try {
        $cur = ''
        if (Test-Path $TrayColorFile) { $cur = (Get-Content $TrayColorFile -Raw -ErrorAction SilentlyContinue) }
        if ($cur) { $cur = $cur.Trim() }
        if ($cur -ieq $Hex) { return $true }
        Set-Content -Path $TrayColorFile -Value $Hex -NoNewline -Encoding ascii
        return $true
    } catch { return $false }
}

function Test-NativeColors {
    return ([bool]$NativeDll -and -not (Test-Path $NativeFailFile))
}

function Test-NativeLoaded {
    # 自研 DLL 是否已经在 shell explorer 里（文件名带时间戳，用通配符）
    if (-not (Test-NativeColors)) { return $false }
    try {
        $spid = [TaInjector]::ShellPid()
        if ($spid -le 0) { return $false }
        return [TaInjector]::IsLoaded($spid, 'TaskbarColors*.dll')
    } catch { return $false }
}

function Install-NativeColors {
    # 把自研 DLL 注进当前的 shell explorer；已经注入过就跳过
    if (-not (Test-NativeColors)) { return $false }
    $spid = [TaInjector]::ShellPid()
    if ($spid -le 0) { return $false }
    if (Test-NativeLoaded) { return $true }
    $r = [TaInjector]::Inject($spid, $NativeDll)
    try { Add-Content (Join-Path $env:TEMP 'textcolor-helper.log') -Value ((Get-Date -Format 'HH:mm:ss') + " native inject pid=$spid -> $r") } catch { }
    return ($r -eq 'ok')
}

function Set-TaskbarBgFile([string]$Spec) {
    # 内容：normal / clear / #RRGGBBAA / acrylic:#RRGGBBAA / blur:#RRGGBBAA
    if ($Spec -match '^(normal|clear)$') {
        $Spec = $Spec.ToLower()
    } elseif ($Spec -match '^(acrylic|blur):(#[0-9A-Fa-f]{8})$') {
        $Spec = $Matches[1].ToLower() + ':' + $Matches[2].ToUpper()
    } elseif ($Spec -match '^#[0-9A-Fa-f]{8}$') {
        $Spec = $Spec.ToUpper()
    } else {
        return $false
    }
    try {
        $cur = ''
        if (Test-Path $TaskbarBgFile) { $cur = (Get-Content $TaskbarBgFile -Raw -ErrorAction SilentlyContinue) }
        if ($cur) { $cur = $cur.Trim() }
        if ($cur -ceq $Spec) { return $true }   # 大小写不同也要重写成规范形式
        Set-Content -Path $TaskbarBgFile -Value $Spec -NoNewline -Encoding ascii
        return $true
    } catch { return $false }
}

function Get-BgSpec([string]$Bg, [string]$Color, [int]$Alpha) {
    # normal / clear / solid（自定义色）/ blur / acrylic
    switch ($Bg) {
        'normal'  { return 'normal' }
        'clear'   { return 'clear' }
        'blur'    { return ('blur:' + (Get-Hex8 $Color $Alpha)) }
        'acrylic' { return ('acrylic:' + (Get-Hex8 $Color $Alpha)) }
        default   { return (Get-Hex8 $Color $Alpha) }
    }
}

function Apply-Background([string]$Bg, [string]$Color, [int]$Alpha) {
    Set-TaskbarBgFile (Get-BgSpec $Bg $Color $Alpha) | Out-Null
}
