// ---------------------------------------------------------------------------
// TaskbarTray.cs - 任务栏外观：常驻托盘程序（C# 版，替代 TaskbarTray.ps1）
//
// 职责：托盘菜单、配置读写、采样判断、写入颜色/底色文件、注入 DLL、重点色、看门狗。
// 面板仍由 PowerShell 的 TaskbarPanel.vbs 提供（按需启动）。
//
// 编译：csc /target:winexe /win32icon:app.ico /out:TaskbarTray.exe TaskbarTray.cs
// ---------------------------------------------------------------------------
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Microsoft.Win32;

static class P
{
    static string root;

    // 绿色版：exe 同目录有 DLL 就用同目录（配置也在旁边）；否则用 %LOCALAPPDATA%
    public static string Root
    {
        get
        {
            if (root != null) return root;
            string exeDir = Path.GetDirectoryName(System.Windows.Forms.Application.ExecutablePath);
            try
            {
                if (Directory.GetFiles(exeDir, "TaskbarColors*.dll").Length > 0)
                {
                    root = exeDir;
                    return root;
                }
            }
            catch { }
            root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TaskbarAdaptiveText");
            return root;
        }
    }

    // 运行文件（颜色/底色）必须放在 DLL 固定读取的位置
    public static readonly string RuntimeDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TaskbarAdaptiveText");

    public static readonly string ConfigFile = Path.Combine(Root, "config.json");
    public static readonly string BgFile = Path.Combine(RuntimeDir, "taskbar-bg.txt");
    public static readonly string ColorFile = Path.Combine(RuntimeDir, "tray-color.txt");

    public static string DllPath()
    {
        try
        {
            string[] files = Directory.GetFiles(Root, "TaskbarColors_*.dll");
            if (files.Length > 0)
            {
                Array.Sort(files);
                return files[files.Length - 1];
            }
            string legacy = Path.Combine(Root, "TaskbarColors.dll");
            return File.Exists(legacy) ? legacy : null;
        }
        catch { return null; }
    }

    public static void Log(string line)
    {
        try
        {
            File.AppendAllText(Path.Combine(Path.GetTempPath(), "textcolor-eval.log"),
                DateTime.Now.ToString("HH:mm:ss") + " " + line + "\r\n", Encoding.UTF8);
        }
        catch { }
    }
}

class Cfg
{
    public string Text = "auto";
    public string Bg = "clear";
    public string Color = "#1E3A5F";
    public int Alpha = 70;
    public bool Enforce = false;
    public string Accent = "off";

    public static Cfg Load()
    {
        var c = new Cfg();
        try
        {
            if (!File.Exists(P.ConfigFile)) return c;
            string s = File.ReadAllText(P.ConfigFile, Encoding.UTF8);
            string t = Get(s, "text"); if (t != null) c.Text = t;
            string b = Get(s, "bg"); if (b != null) c.Bg = b;
            string col = Get(s, "color"); if (col != null) c.Color = col;
            string a = Get(s, "alpha"); int ai; if (a != null && int.TryParse(a, out ai)) c.Alpha = ai;
            string en = Get(s, "enforce"); c.Enforce = en == "true";
            string ac = Get(s, "accent"); if (ac != null) c.Accent = ac;

            if (c.Text != "auto" && c.Text != "white" && c.Text != "black") c.Text = "auto";
            if (c.Bg != "normal" && c.Bg != "clear" && c.Bg != "solid" && c.Bg != "blur" && c.Bg != "acrylic") c.Bg = "clear";
            if (c.Accent != "follow") c.Accent = "off";
            if (c.Alpha < 0) c.Alpha = 0;
            if (c.Alpha > 100) c.Alpha = 100;
        }
        catch { }
        return c;
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(P.Root);
            string s = "{\"text\":\"" + Text + "\",\"bg\":\"" + Bg + "\",\"color\":\"" + Color +
                       "\",\"alpha\":" + Alpha + ",\"enforce\":" + (Enforce ? "true" : "false") +
                       ",\"accent\":\"" + Accent + "\"}";
            File.WriteAllText(P.ConfigFile, s, new UTF8Encoding(false));
        }
        catch { }
    }

    static string Get(string json, string key)
    {
        var m = Regex.Match(json, "\"" + key + "\"\\s*:\\s*\"?([^,\"}]*)", RegexOptions.IgnoreCase);
        return m.Success ? m.Groups[1].Value.Trim() : null;
    }
}

static class Win32
{
    public struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
    [DllImport("user32.dll")]
    public static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")]
    public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);

    public const uint GW_CHILD = 5;
    public const uint GW_HWNDNEXT = 2;

    public static int ShellPid()
    {
        IntPtr tray = FindWindow("Shell_TrayWnd", null);
        if (tray == IntPtr.Zero) return 0;
        uint pid;
        GetWindowThreadProcessId(tray, out pid);
        return (int)pid;
    }

    public static string ClassOf(IntPtr h)
    {
        var sb = new StringBuilder(64);
        GetClassName(h, sb, sb.Capacity);
        return sb.ToString();
    }

    public static bool DarkMajority(Bitmap bmp, int x0, int x1, int y0, int y1, int stepX, int stepY)
    {
        int dark = 0, light = 0;
        var rect = new Rectangle(0, 0, bmp.Width, bmp.Height);
        var data = bmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            int stride = data.Stride;
            byte[] buf = new byte[stride * bmp.Height];
            Marshal.Copy(data.Scan0, buf, 0, buf.Length);
            if (x1 > bmp.Width) x1 = bmp.Width;
            if (y1 > bmp.Height) y1 = bmp.Height;
            for (int y = Math.Max(0, y0); y < y1; y += stepY)
            {
                int row = y * stride;
                for (int x = Math.Max(0, x0); x < x1; x += stepX)
                {
                    int i = row + x * 4;
                    int lum = (30 * buf[i + 2] + 59 * buf[i + 1] + 11 * buf[i]) / 100;
                    if (lum < 128) dark++; else light++;
                }
            }
        }
        finally { bmp.UnlockBits(data); }
        return dark >= light;
    }

    public static ulong Signature(Bitmap bmp, int x0, int x1, int y0, int y1)
    {
        ulong hash = 1469598103934665603UL;
        const int n = 24;
        for (int k = 0; k < n; k++)
        {
            int x = x0 + (int)((long)(x1 - x0) * k / Math.Max(1, n - 1));
            int y = y0 + (int)((long)(y1 - y0) * k / Math.Max(1, n - 1));
            if (x >= bmp.Width) x = bmp.Width - 1;
            if (y >= bmp.Height) y = bmp.Height - 1;
            Color c = bmp.GetPixel(x, y);
            hash = (hash ^ (ulong)(c.R << 16 | c.G << 8 | c.B)) * 1099511628211UL;
        }
        return hash;
    }
}

static class Injector
{
    const uint PROCESS_ALL_ACCESS = 0x1F0FFF;
    const uint MEM_COMMIT = 0x1000, MEM_RESERVE = 0x2000, PAGE_RW = 0x04;

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr VirtualAllocEx(IntPtr proc, IntPtr addr, uint size, uint type, uint protect);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WriteProcessMemory(IntPtr proc, IntPtr addr, byte[] buf, uint size, out uint written);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr CreateRemoteThread(IntPtr proc, IntPtr attr, uint stack, IntPtr start, IntPtr param, uint flags, out uint tid);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern uint WaitForSingleObject(IntPtr handle, uint ms);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr GetModuleHandle(string name);
    // GetProcAddress 只有 ANSI 版；写成 CharSet.Unicode 会查不到导出（返回 NULL）
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi, EntryPoint = "GetProcAddress")]
    static extern IntPtr GetProcAddress(IntPtr module, string name);
    [DllImport("kernel32.dll")]
    static extern bool GetExitCodeThread(IntPtr thread, out uint exitCode);
    [DllImport("kernel32.dll")]
    static extern bool VirtualFreeEx(IntPtr proc, IntPtr addr, UIntPtr size, uint type);

    public static string Inject(int pid, string dllPath)
    {
        IntPtr proc = OpenProcess(PROCESS_ALL_ACCESS, false, pid);
        if (proc == IntPtr.Zero) return "open-failed";
        IntPtr mem = IntPtr.Zero;
        try
        {
            byte[] path = Encoding.Unicode.GetBytes(dllPath + "\0");
            mem = VirtualAllocEx(proc, IntPtr.Zero, (uint)path.Length, MEM_COMMIT | MEM_RESERVE, PAGE_RW);
            if (mem == IntPtr.Zero) return "alloc-failed";
            uint written;
            if (!WriteProcessMemory(proc, mem, path, (uint)path.Length, out written)) return "write-failed";

            IntPtr k32 = GetModuleHandle("kernel32.dll");
            if (k32 == IntPtr.Zero) return "no-kernel32";
            IntPtr loadLibrary = GetProcAddress(k32, "LoadLibraryW");
            // 拿不到 LoadLibraryW 就绝不能建远程线程：起始地址 0 会让目标进程 CFG 快速失败
            if (loadLibrary == IntPtr.Zero) return "no-loadlibrary";

            uint tid;
            IntPtr thread = CreateRemoteThread(proc, IntPtr.Zero, 0, loadLibrary, mem, 0, out tid);
            if (thread == IntPtr.Zero) return "thread-failed";
            try
            {
                if (WaitForSingleObject(thread, 10000) == 0x102) return "thread-timeout";
                uint exit;
                if (GetExitCodeThread(thread, out exit) && exit == 0) return "loadlibrary-failed";
            }
            finally { CloseHandle(thread); }
            return "ok";
        }
        finally
        {
            if (mem != IntPtr.Zero) VirtualFreeEx(proc, mem, UIntPtr.Zero, 0x8000);
            CloseHandle(proc);
        }
    }

    public static bool IsLoaded(int pid, string pattern)
    {
        try
        {
            using (var p = Process.GetProcessById(pid))
            {
                string rx = "^" + Regex.Escape(pattern).Replace("\\*", ".*") + "$";
                foreach (ProcessModule m in p.Modules)
                {
                    if (Regex.IsMatch(m.ModuleName, rx, RegexOptions.IgnoreCase)) return true;
                }
            }
        }
        catch { }
        return false;
    }
}

static class Sampler
{
    public static string TaskbarMode;      // white / black / null
    public static ulong TaskbarSig;

    public static Bitmap CaptureTaskbar()
    {
        IntPtr tray = Win32.FindWindow("Shell_TrayWnd", null);
        if (tray == IntPtr.Zero) return null;
        Win32.RECT r;
        if (!Win32.GetWindowRect(tray, out r)) return null;
        int w = r.Right - r.Left, h = r.Bottom - r.Top;
        if (w < 400 || h < 24) return null;
        var bmp = new Bitmap(w, h);
        using (var g = Graphics.FromImage(bmp))
        {
            g.CopyFromScreen(r.Left, r.Top, 0, 0, new Size(w, h));
        }
        return bmp;
    }

    public static void UpdateTaskbarState()
    {
        TaskbarMode = null;
        TaskbarSig = 0;
        using (var bmp = CaptureTaskbar())
        {
            if (bmp == null) return;
            int w = bmp.Width, h = bmp.Height;
            int y0 = Math.Max(3, (int)(h * 0.18));
            int y1 = Math.Max(y0, (int)(h * 0.42));
            TaskbarSig = Win32.Signature(bmp, Math.Max(120, w - 560), w - 12, y0, y1);
            bool dark = Win32.DarkMajority(bmp, Math.Max(120, w - 520), w - 12, y0, y1, 3, 2);
            TaskbarMode = dark ? "white" : "black";
        }
    }

    // 屏幕壁纸层（WorkerW）取主色；返回 0xRRGGBB，-1 表示近似全黑，0 表示失败
    public static int WallpaperLayerColor()
    {
        IntPtr progman = Win32.FindWindow("Progman", null);
        if (progman == IntPtr.Zero) return 0;
        IntPtr layer = IntPtr.Zero;
        for (IntPtr c = Win32.GetWindow(progman, Win32.GW_CHILD); c != IntPtr.Zero; c = Win32.GetWindow(c, Win32.GW_HWNDNEXT))
        {
            if (Win32.ClassOf(c) == "WorkerW") { layer = c; break; }
        }
        if (layer == IntPtr.Zero) layer = progman;

        Win32.RECT r;
        if (!Win32.GetWindowRect(layer, out r)) return 0;
        int w = r.Right - r.Left, h = r.Bottom - r.Top;
        if (w < 200 || h < 200) return 0;

        int bw = Math.Max(1, w / 4), bh = Math.Max(1, h / 4);
        using (var bmp = new Bitmap(bw, bh))
        {
            using (var g = Graphics.FromImage(bmp))
            {
                IntPtr hdc = g.GetHdc();
                bool ok;
                try { ok = Win32.PrintWindow(layer, hdc, 2); }
                finally { g.ReleaseHdc(hdc); }
                if (!ok) return 0;
            }
            return MainColor(bmp);
        }
    }

    public static int MainColor(Bitmap src)
    {
        int w = 96;
        int h = Math.Max(1, (int)((long)w * src.Height / Math.Max(1, src.Width)));
        if (h > 120) h = 120;
        using (var small = new Bitmap(src, w, h))
        {
            int n = 2048;
            double[] cnt = new double[n], sr = new double[n], sg = new double[n], sb = new double[n], ss = new double[n], sl = new double[n];
            var rect = new Rectangle(0, 0, w, h);
            var data = small.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int stride = data.Stride;
                byte[] buf = new byte[stride * h];
                Marshal.Copy(data.Scan0, buf, 0, buf.Length);
                for (int y = 0; y < h; y++)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x++)
                    {
                        int i = row + x * 4;
                        int b = buf[i], g = buf[i + 1], r = buf[i + 2];
                        int max = Math.Max(r, Math.Max(g, b));
                        int min = Math.Min(r, Math.Min(g, b));
                        double sat = max > 0 ? (max - min) / (double)max : 0.0;
                        double light = (r + g + b) / 765.0;
                        double weight = (light < 0.06 || light > 0.94) ? 0.15 : 1.0;
                        int idx = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5);
                        cnt[idx] += weight;
                        sr[idx] += r * weight; sg[idx] += g * weight; sb[idx] += b * weight;
                        ss[idx] += sat * weight; sl[idx] += light * weight;
                    }
                }
            }
            finally { small.UnlockBits(data); }

            int best = -1;
            double bestScore = -1;
            for (int i = 0; i < n; i++)
            {
                if (cnt[i] <= 0) continue;
                double sat = ss[i] / cnt[i], light = sl[i] / cnt[i];
                double score = cnt[i] * (0.25 + sat) * (1.0 - Math.Abs(light - 0.5) * 0.6);
                if (score > bestScore) { bestScore = score; best = i; }
            }
            if (best < 0) return 0;
            int rr = (int)Math.Round(sr[best] / cnt[best]);
            int gg = (int)Math.Round(sg[best] / cnt[best]);
            int bb = (int)Math.Round(sb[best] / cnt[best]);
            if (Math.Max(rr, Math.Max(gg, bb)) < 48) return -1;
            return (rr << 16) | (gg << 8) | bb;
        }
    }

    public static int ImageMainColor(string path)
    {
        try
        {
            using (var img = Image.FromFile(path))
            using (var bmp = new Bitmap(img))
            {
                return MainColor(bmp);
            }
        }
        catch { return 0; }
    }

    // 壁纸引擎壁纸自带的配色
    public static int SchemeColor(string path)
    {
        try
        {
            if (string.IsNullOrEmpty(path)) return 0;
            string dir = Path.GetDirectoryName(path);
            for (int i = 0; i < 3 && !string.IsNullOrEmpty(dir); i++)
            {
                string pj = Path.Combine(dir, "project.json");
                if (File.Exists(pj))
                {
                    string s = File.ReadAllText(pj, Encoding.UTF8);
                    var m = Regex.Match(s, "\"schemecolor\"[^}]*\"value\"\\s*:\\s*\"([^\"]+)\"");
                    if (m.Success)
                    {
                        string[] parts = m.Groups[1].Value.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
                        if (parts.Length >= 3)
                        {
                            double r, g, b;
                            if (double.TryParse(parts[0], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out r) &&
                                double.TryParse(parts[1], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out g) &&
                                double.TryParse(parts[2], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out b))
                            {
                                int ri = (int)Math.Round(r * 255), gi = (int)Math.Round(g * 255), bi = (int)Math.Round(b * 255);
                                if (ri + gi + bi > 12) return (ri << 16) | (gi << 8) | bi;
                            }
                        }
                    }
                }
                dir = Path.GetDirectoryName(dir);
            }
        }
        catch { }
        return 0;
    }

    // 当前壁纸来源：WE / Motion / 系统
    public static string TargetPath()
    {
        // WE
        if (Process.GetProcessesByName("wallpaper32").Length > 0 || Process.GetProcessesByName("wallpaper64").Length > 0)
        {
            string we = FindWeInstall();
            if (we != null)
            {
                string src = WeSource(Path.Combine(we, "config.json"));
                if (src != null) return src;
            }
        }
        // Motion
        string motion = FindMotionRuntime();
        if (motion != null)
        {
            string poster = MotionPoster(motion);
            if (poster != null) return poster;
        }
        try
        {
            using (var k = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop"))
            {
                if (k != null) return (string)k.GetValue("WallPaper");
            }
        }
        catch { }
        return null;
    }

    static string FindWeInstall()
    {
        try
        {
            using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Valve\Steam"))
            {
                if (k != null)
                {
                    string steam = (string)k.GetValue("SteamPath");
                    if (steam != null)
                    {
                        string p = Path.Combine(steam, @"steamapps\common\wallpaper_engine");
                        if (Directory.Exists(p)) return p;
                    }
                }
            }
        }
        catch { }
        string[] guess = new[] { @"D:\Steam\steamapps\common\wallpaper_engine", @"C:\Program Files (x86)\Steam\steamapps\common\wallpaper_engine", @"C:\Program Files\Steam\steamapps\common\wallpaper_engine" };
        foreach (var g in guess) if (Directory.Exists(g)) return g;
        return null;
    }

    static string WeSource(string cfg)
    {
        try
        {
            if (!File.Exists(cfg)) return null;
            string s = File.ReadAllText(cfg, Encoding.UTF8);
            var m = Regex.Match(s, "\"selectedwallpapers\"[^}]*\"file\"\\s*:\\s*\"([^\"]+)\"");
            if (!m.Success) return null;
            string file = m.Groups[1].Value.Replace("/", "\\");
            if (File.Exists(file)) return file;
            return null;
        }
        catch { return null; }
    }

    static string FindMotionRuntime()
    {
        try
        {
            // 新版进程名是 motionwallpaper-agent / motionwallpaper-renderer / MotionWallpaper
            foreach (var p in Process.GetProcesses())
            {
                string n = p.ProcessName.ToLowerInvariant();
                if (!n.StartsWith("motionwallpaper")) continue;
                try
                {
                    string dir = Path.GetDirectoryName(p.MainModule.FileName);
                    for (int i = 0; i < 4 && dir != null; i++)
                    {
                        string c1 = Path.Combine(dir, "Config", "runtime.json");
                        if (File.Exists(c1)) return c1;
                        string c2 = Path.Combine(dir, "runtime.json");
                        if (File.Exists(c2)) return c2;
                        dir = Path.GetDirectoryName(dir);
                    }
                }
                catch { }
            }
        }
        catch { }
        return null;
    }
    static string MotionPoster(string runtime)
    {
        try
        {
            string s = File.ReadAllText(runtime, Encoding.UTF8);
            var mm = Regex.Match(s, "\"activeMediaId\"\\s*:\\s*\"([^\"]+)\"");
            if (!mm.Success) return null;
            string media = mm.Groups[1].Value;
            var mg = Regex.Match(s, "\"activeGroupId\"\\s*:\\s*\"([^\"]+)\"");
            string group = mg.Success ? mg.Groups[1].Value : "";
            string appRoot = Path.GetDirectoryName(Path.GetDirectoryName(runtime));
            if (appRoot != null)
            {
                string p = Path.Combine(appRoot, "Wallpapers", "Groups", group, "Videos", media, "poster.png");
                if (File.Exists(p)) return p;
                string wp = Path.Combine(appRoot, "Wallpapers");
                if (Directory.Exists(wp))
                {
                    foreach (var f in Directory.GetFiles(wp, "poster.*", SearchOption.AllDirectories))
                        if (f.IndexOf(media, StringComparison.OrdinalIgnoreCase) >= 0) return f;
                }
            }
        }
        catch { }
        return null;
    }
}
static class Accent
{
    const string DwmKey = @"Software\Microsoft\Windows\DWM";
    const string AccKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\Accent";
    static int lastRgb = -1;
    public static int LastRgb { get { return lastRgb; } }

    public static int Update()
    {
        string src = Sampler.TargetPath();
        int rgb = 0;
        bool fromScheme = false;
        if (src != null)
        {
            rgb = Sampler.SchemeColor(src);
            fromScheme = rgb != 0;
        }
        if (rgb == 0)
        {
            rgb = Sampler.WallpaperLayerColor();
            if (rgb == 0 && src != null && File.Exists(src)) rgb = Sampler.ImageMainColor(src);
        }
        if (rgb == 0) return 0;
        if (rgb == -1) rgb = 0x1E3A5F;

        if (lastRgb >= 0)
        {
            int dr = Math.Abs(((rgb >> 16) & 0xFF) - ((lastRgb >> 16) & 0xFF));
            int dg = Math.Abs(((rgb >> 8) & 0xFF) - ((lastRgb >> 8) & 0xFF));
            int db = Math.Abs((rgb & 0xFF) - (lastRgb & 0xFF));
            if (dr + dg + db < 24) return lastRgb;
        }

        int r = (rgb >> 16) & 0xFF, g = (rgb >> 8) & 0xFF, b = rgb & 0xFF;
        int argb = (0xFF << 24) | (r << 16) | (g << 8) | b;
        int colorization = (0xC4 << 24) | (r << 16) | (g << 8) | b;

        using (var k = Registry.CurrentUser.CreateSubKey(DwmKey))
        {
            k.SetValue("AccentColor", argb, RegistryValueKind.DWord);
            k.SetValue("ColorizationColor", colorization, RegistryValueKind.DWord);
            k.SetValue("ColorizationAfterglow", colorization, RegistryValueKind.DWord);
        }
        using (var k = Registry.CurrentUser.CreateSubKey(AccKey))
        {
            k.SetValue("AccentColorMenu", argb, RegistryValueKind.DWord);
            k.SetValue("StartColorMenu", argb, RegistryValueKind.DWord);
            k.SetValue("AccentPalette", Palette(r, g, b), RegistryValueKind.Binary);
        }

        IntPtr res;
        Win32.SendMessageTimeout((IntPtr)0xffff, 0x001A, IntPtr.Zero, Marshal.StringToHGlobalUni("ImmersiveColorSet"), 2, 2000, out res);
        Win32.SendMessageTimeout((IntPtr)0xffff, 0x0320, (IntPtr)colorization, IntPtr.Zero, 2, 2000, out res);
        // 暂不广播 WM_THEMECHANGED：EXPLORER 启动期间收到它可能触发 shell 崩溃

        lastRgb = rgb;
        P.Log("accent rgb=" + rgb.ToString("X6") + (fromScheme ? " (schemecolor)" : ""));
        return rgb;
    }

    static byte[] Palette(int r, int g, int b)
    {
        double[] factors = { 1.0, 0.82, 0.70, 0.58, 0.46, 0.34, 0.22 };
        var list = new List<byte>(32);
        foreach (var f in factors)
        {
            list.Add((byte)Math.Min(255, Math.Round(r * f)));
            list.Add((byte)Math.Min(255, Math.Round(g * f)));
            list.Add((byte)Math.Min(255, Math.Round(b * f)));
            list.Add((byte)255);
        }
        list.Add((byte)Math.Min(255, Math.Round(r * 1.15)));
        list.Add((byte)Math.Min(255, Math.Round(g * 1.15)));
        list.Add((byte)Math.Min(255, Math.Round(b * 1.15)));
        list.Add((byte)0);
        return list.ToArray();
    }
}

static class Setup
{
    const string KeyPath = @"SOFTWARE\Microsoft\XAML\Debug";

    public static bool NeedSetup()
    {
        try
        {
            using (var k = Registry.LocalMachine.OpenSubKey(KeyPath))
            {
                if (k == null) return true;
                object v = k.GetValue("DisableCompositionDiag");
                return v == null || Convert.ToInt32(v) != 1;
            }
        }
        catch { return true; }
    }

    public static bool TryApply()
    {
        try
        {
            using (var k = Registry.LocalMachine.CreateSubKey(KeyPath))
            {
                k.SetValue("DisableCompositionDiag", 1, RegistryValueKind.DWord);
            }
            return true;
        }
        catch { return false; }
    }
}

static class AutoStart
{
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string Name = "TaskbarAdaptiveText";

    public static bool Enabled
    {
        get
        {
            try
            {
                using (var k = Registry.CurrentUser.OpenSubKey(RunKey))
                {
                    return k != null && k.GetValue(Name) != null;
                }
            }
            catch { return false; }
        }
    }

    public static void Set(bool on)
    {
        try
        {
            using (var k = Registry.CurrentUser.CreateSubKey(RunKey))
            {
                if (on) k.SetValue(Name, "\"" + System.Windows.Forms.Application.ExecutablePath + "\"");
                else k.DeleteValue(Name, false);
            }
        }
        catch { }
    }
}

class CustomColorForm : Form
{
    Color chosen;
    NumericUpDown alpha;
    Panel preview;

    public CustomColorForm(Color initial, int initialAlpha)
    {
        chosen = initial;
        Text = "自定义任务栏颜色";
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(320, 150);
        Font = new Font("Microsoft YaHei UI", 9f);

        preview = new Panel();
        preview.SetBounds(20, 20, 80, 80);
        preview.BorderStyle = BorderStyle.FixedSingle;
        preview.BackColor = initial;
        Controls.Add(preview);

        var btnColor = new Button();
        btnColor.Text = "选颜色…";
        btnColor.SetBounds(120, 24, 90, 28);
        btnColor.Click += (s, e) =>
        {
            using (var dlg = new ColorDialog())
            {
                dlg.Color = chosen;
                dlg.FullOpen = true;
                if (dlg.ShowDialog(this) == DialogResult.OK)
                {
                    chosen = dlg.Color;
                    preview.BackColor = chosen;
                    UpdatePreview();
                }
            }
        };
        Controls.Add(btnColor);

        var lbl = new Label();
        lbl.Text = "不透明度";
        lbl.SetBounds(120, 62, 70, 22);
        Controls.Add(lbl);

        alpha = new NumericUpDown();
        alpha.Minimum = 0;
        alpha.Maximum = 100;
        alpha.Value = Math.Max(0, Math.Min(100, initialAlpha));
        alpha.SetBounds(195, 60, 60, 24);
        alpha.ValueChanged += (s, e) => UpdatePreview();
        Controls.Add(alpha);

        var ok = new Button();
        ok.Text = "确定";
        ok.DialogResult = DialogResult.OK;
        ok.SetBounds(140, 105, 70, 28);
        Controls.Add(ok);

        var cancel = new Button();
        cancel.Text = "取消";
        cancel.DialogResult = DialogResult.Cancel;
        cancel.SetBounds(220, 105, 70, 28);
        Controls.Add(cancel);

        AcceptButton = ok;
        CancelButton = cancel;
        UpdatePreview();
    }

    void UpdatePreview()
    {
        preview.BackColor = chosen;
    }

    public Color ChosenColor { get { return chosen; } }
    public int ChosenAlpha { get { return (int)alpha.Value; } }
}
class TrayApp : ApplicationContext
{
    readonly NotifyIcon ni;
    readonly ContextMenuStrip menu;
    readonly ToolStripMenuItem miTextAuto, miTextWhite, miTextBlack;
    readonly ToolStripMenuItem miBgNormal, miBgClear, miBgBlur, miBgAcrylic, miBgCustom;
    readonly ToolStripMenuItem miAccentFollow, miAccentOff;
    ToolStripMenuItem miAutoStart;
    readonly System.Windows.Forms.Timer guardTimer, wdTimer;
    Cfg cfg;
    ulong lastSig;
    string lastWallKey = "";
    int shellId, injectFails;
    int shellRestarts;
    DateTime restartWindow = DateTime.MinValue;
    bool nativeFailed;
    DateTime shellStart = DateTime.MinValue;

    public TrayApp()
    {
        Directory.CreateDirectory(P.Root);
        cfg = Cfg.Load();

        menu = new ContextMenuStrip();

        var miText = new ToolStripMenuItem("文字颜色");
        miTextAuto = new ToolStripMenuItem("自适应（跟随壁纸明暗）");
        miTextWhite = new ToolStripMenuItem("白色");
        miTextBlack = new ToolStripMenuItem("黑色");
        miTextAuto.Click += (s, e) => SetText("auto");
        miTextWhite.Click += (s, e) => SetText("white");
        miTextBlack.Click += (s, e) => SetText("black");
        miText.DropDownItems.AddRange(new ToolStripItem[] { miTextAuto, miTextWhite, miTextBlack });
        menu.Items.Add(miText);

        var miBg = new ToolStripMenuItem("任务栏底色");
        miBgNormal = new ToolStripMenuItem("原版");
        miBgClear = new ToolStripMenuItem("完全透明");
        miBgBlur = new ToolStripMenuItem("磨砂玻璃");
        miBgAcrylic = new ToolStripMenuItem("亚克力");
        miBgCustom = new ToolStripMenuItem("自定义颜色…");
        miBgNormal.Click += (s, e) => SetBg("normal");
        miBgClear.Click += (s, e) => SetBg("clear");
        miBgBlur.Click += (s, e) => SetBg("blur");
        miBgAcrylic.Click += (s, e) => SetBg("acrylic");
        miBgCustom.Click += (s, e) => ShowCustomColor();
        miBg.DropDownItems.AddRange(new ToolStripItem[] { miBgNormal, miBgClear, miBgBlur, miBgAcrylic, miBgCustom });
        menu.Items.Add(miBg);

        var miAccent = new ToolStripMenuItem("重点色（强调色）");
        miAccentFollow = new ToolStripMenuItem("跟随壁纸主色");
        miAccentOff = new ToolStripMenuItem("不修改");
        miAccentFollow.Click += (s, e) => SetAccent("follow");
        miAccentOff.Click += (s, e) => SetAccent("off");
        miAccent.DropDownItems.AddRange(new ToolStripItem[] { miAccentFollow, miAccentOff });
        menu.Items.Add(miAccent);

        menu.Items.Add(new ToolStripSeparator());

        var miRefresh = new ToolStripMenuItem("重新取色（强制刷新）");
        miRefresh.Click += (s, e) =>
        {
            nativeFailed = false;
            shellRestarts = 0;
            try { File.Delete(Path.Combine(P.Root, "native-failed.flag")); } catch { }
            RefreshAll(true);
        };
        menu.Items.Add(miRefresh);

        var miUpdate = new ToolStripMenuItem("检查更新…");
        miUpdate.Click += (s, e) => CheckUpdate();
        menu.Items.Add(miUpdate);

        miAutoStart = new ToolStripMenuItem("开机自动启动");
        miAutoStart.Click += (s, e) => ToggleAutoStart();
        menu.Items.Add(miAutoStart);

        menu.Items.Add(new ToolStripSeparator());

        var miAbout = new ToolStripMenuItem("关于");
        miAbout.Click += (s, e) => About();
        menu.Items.Add(miAbout);

        var miUninstall = new ToolStripMenuItem("卸载（清理系统开关）");
        miUninstall.Click += (s, e) => Uninstall();
        menu.Items.Add(miUninstall);

        var miExit = new ToolStripMenuItem("退出");
        miExit.Click += (s, e) => ExitApp();
        menu.Items.Add(miExit);

        menu.Opening += (s, e) => UpdateChecks();

        ni = new NotifyIcon();
        string ico = Path.Combine(P.Root, "app.ico");
        try { ni.Icon = File.Exists(ico) ? new Icon(ico) : SystemIcons.Application; }
        catch { ni.Icon = SystemIcons.Application; }
        ni.Text = "任务栏外观";
        ni.ContextMenuStrip = menu;
        ni.Visible = true;
        ni.DoubleClick += (s, e) => { };

        try { Directory.CreateDirectory(P.RuntimeDir); } catch { }

        // 首次运行落一份默认配置
        if (!File.Exists(P.ConfigFile)) cfg.Save();

        // 启动：先同步一次并应用
        RefreshAll(true);

        // 兜底轮询：画面指纹没变就跳过
        guardTimer = new System.Windows.Forms.Timer();
        guardTimer.Interval = 10000;
        guardTimer.Tick += (s, e) => RefreshAll(false);
        guardTimer.Start();

        // 看门狗：explorer 换了就重新注入
        wdTimer = new System.Windows.Forms.Timer();
        wdTimer.Interval = 5000;
        wdTimer.Tick += (s, e) => Watchdog();
        wdTimer.Start();
    }

    void UpdateChecks()
    {
        miTextAuto.Checked = cfg.Text == "auto";
        miTextWhite.Checked = cfg.Text == "white";
        miTextBlack.Checked = cfg.Text == "black";
        miBgNormal.Checked = cfg.Bg == "normal";
        miBgClear.Checked = cfg.Bg == "clear";
        miBgBlur.Checked = cfg.Bg == "blur";
        miBgAcrylic.Checked = cfg.Bg == "acrylic";
        miAutoStart.Checked = AutoStart.Enabled;
        miAccentFollow.Checked = cfg.Accent == "follow";
        miAccentOff.Checked = cfg.Accent != "follow";
    }

    void SetText(string mode)
    {
        cfg.Text = mode;
        cfg.Save();
        lastSig = 0;      // 强制重算
        RefreshAll(true);
    }

    void SetBg(string mode)
    {
        cfg.Bg = mode;
        cfg.Save();
        lastSig = 0;
        RefreshAll(true);
    }

    void SetAccent(string mode)
    {
        cfg.Accent = mode;
        cfg.Save();
        RefreshAll(true);
    }

    void ShowCustomColor()
    {
        Color init;
        try { init = ColorTranslator.FromHtml(cfg.Color); }
        catch { init = Color.FromArgb(30, 58, 95); }
        using (var dlg = new CustomColorForm(init, cfg.Alpha))
        {
            if (dlg.ShowDialog() != DialogResult.OK) return;
            cfg.Bg = "solid";
            cfg.Color = string.Format("#{0:X2}{1:X2}{2:X2}", dlg.ChosenColor.R, dlg.ChosenColor.G, dlg.ChosenColor.B);
            cfg.Alpha = dlg.ChosenAlpha;
            cfg.Save();
            lastSig = 0;
            RefreshAll(true);
        }
    }

    void CheckUpdate()
    {
        try
        {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            using (var wc = new WebClient())
            {
                wc.Headers.Add("User-Agent", "TaskbarAdaptiveText/" + Updater.Current);
                wc.Encoding = Encoding.UTF8;
                wc.Proxy = WebRequest.DefaultWebProxy;
                string json = wc.DownloadString("https://api.github.com/repos/" + Updater.Repo + "/releases/latest");

                var mt = Regex.Match(json, "\"tag_name\"\\s*:\\s*\"([^\"]+)\"");
                if (!mt.Success) { MessageBox.Show("没有找到发布版本。", "检查更新"); return; }
                string tag = mt.Groups[1].Value;
                string latest = tag.TrimStart('v', 'V');
                Version vCur, vNew;
                if (!Version.TryParse(Updater.Current, out vCur) || !Version.TryParse(latest, out vNew))
                {
                    MessageBox.Show("版本号解析失败：" + tag, "检查更新");
                    return;
                }
                if (vNew <= vCur)
                {
                    MessageBox.Show("已是最新版（v" + Updater.Current + "）。", "检查更新");
                    return;
                }

                var mv = Regex.Match(json, "\"browser_download_url\"\\s*:\\s*\"([^\"]+\\.zip)\"");
                if (!mv.Success)
                {
                    MessageBox.Show("发现 " + tag + "，但这个版本没有 zip 附件。", "检查更新");
                    return;
                }
                string url = mv.Groups[1].Value.Replace("\\/", "/");
                var r = MessageBox.Show("发现新版本 " + tag + "（当前 v" + Updater.Current + "）。\r\n\r\n现在下载并安装？（会自动重启资源管理器，约 5 秒）",
                    "检查更新", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                if (r != DialogResult.Yes) return;

                string zip = Path.Combine(Path.GetTempPath(), "tba-update.zip");
                wc.DownloadFile(url, zip);

                string dir = Path.Combine(Path.GetTempPath(), "tba-update");
                try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch { }
                System.IO.Compression.ZipFile.ExtractToDirectory(zip, dir);

                string newExe = null, newDll = null, newIco = null;
                foreach (var f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
                {
                    string n = Path.GetFileName(f).ToLowerInvariant();
                    if (n == "taskbartray.exe") newExe = f;
                    else if (n.StartsWith("taskbarcolors") && n.EndsWith(".dll")) newDll = f;
                    else if (n == "app.ico") newIco = f;
                }
                if (newExe == null || newDll == null)
                {
                    MessageBox.Show("更新包内容不完整。", "检查更新");
                    return;
                }

                string exePath = Application.ExecutablePath;
                string dllName = "TaskbarColors_" + DateTime.Now.ToString("yyMMddHHmmss") + ".dll";
                string cmdPath = Path.Combine(Path.GetTempPath(), "tba-update.cmd");
                string lines = "@echo off\r\n" +
                    "ping 127.0.0.1 -n 3 >nul\r\n" +
                    "taskkill /f /im explorer.exe >nul 2>&1\r\n" +
                    "copy /y \"" + newExe + "\" \"" + exePath + "\" >nul\r\n" +
                    "copy /y \"" + newDll + "\" \"" + Path.Combine(P.Root, dllName) + "\" >nul\r\n" +
                    (newIco != null ? "copy /y \"" + newIco + "\" \"" + Path.Combine(P.Root, "app.ico") + "\" >nul\r\n" : "") +
                    "ping 127.0.0.1 -n 3 >nul\r\n" +
                    "start \"\" explorer.exe\r\n" +
                    "ping 127.0.0.1 -n 2 >nul\r\n" +
                    "start \"\" \"" + exePath + "\"\r\n";
                File.WriteAllText(cmdPath, lines, Encoding.Default);
                Process.Start(new ProcessStartInfo("cmd.exe", "/c \"" + cmdPath + "\"")
                {
                    WindowStyle = ProcessWindowStyle.Hidden,
                    CreateNoWindow = true
                });
                ExitApp();
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show("检查更新失败：" + ex.Message, "检查更新");
        }
    }

    void ToggleAutoStart()
    {
        AutoStart.Set(!AutoStart.Enabled);
    }

    void About()
    {
        string msg = "任务栏外观 v" + Updater.Current + "（绿色版）\r\n\r\n作者：竺笋（GlacierCifer）\r\n有 bug 请找作者反馈。\r\n\r\n" +
                     "卸载：右键菜单「卸载（清理系统开关）」后，删除整个程序文件夹即可。";
        MessageBox.Show(msg, "关于", MessageBoxButtons.OK, MessageBoxIcon.Information);
    }

    void Uninstall()
    {
        var r = MessageBox.Show("会关闭本程序、取消开机启动，并删除系统里的取色开关（需要一次管理员权限）。\r\n\r\n之后自行删除程序文件夹即可。继续？",
            "卸载", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
        if (r != DialogResult.Yes) return;
        AutoStart.Set(false);
        try
        {
            var psi = new ProcessStartInfo(System.Windows.Forms.Application.ExecutablePath, "-unsetup");
            psi.Verb = "runas";
            Process.Start(psi);
        }
        catch { }
        ExitApp();
    }

    public static bool RemoveSetup()
    {
        try
        {
            using (var k = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\XAML\Debug", true))
            {
                if (k == null) return true;
                k.DeleteValue("DisableCompositionDiag", false);
            }
            return true;
        }
        catch { return false; }
    }

    void ExitApp()
    {
        try { ni.Visible = false; ni.Dispose(); } catch { }
        Application.Exit();
    }

    // ------------------------------------------------------------ 应用
    void WriteIfChanged(string file, string content)
    {
        try
        {
            if (File.Exists(file) && File.ReadAllText(file).Trim() == content) return;
            File.WriteAllText(file, content, new ASCIIEncoding());
        }
        catch { }
    }

    static string BuildBlurRaw(int w, int h, Color? tint, double tintAlpha)
    {
        try
        {
            IntPtr progman = Win32.FindWindow("Progman", null);
            if (progman == IntPtr.Zero) return null;
            IntPtr layer = IntPtr.Zero;
            for (IntPtr c = Win32.GetWindow(progman, Win32.GW_CHILD); c != IntPtr.Zero; c = Win32.GetWindow(c, Win32.GW_HWNDNEXT))
            {
                if (Win32.ClassOf(c) == "WorkerW") { layer = c; break; }
            }
            if (layer == IntPtr.Zero) layer = progman;

            Win32.RECT lr;
            if (!Win32.GetWindowRect(layer, out lr)) return null;
            int lw = lr.Right - lr.Left, lh = lr.Bottom - lr.Top;
            if (lw < 200 || lh < 200) return null;

            IntPtr tray = Win32.FindWindow("Shell_TrayWnd", null);
            Win32.RECT tr;
            if (tray == IntPtr.Zero || !Win32.GetWindowRect(tray, out tr)) return null;
            int tw = tr.Right - tr.Left, th = tr.Bottom - tr.Top;
            if (tw < 100 || th < 10) return null;

            using (var full = new Bitmap(lw, lh))
            {
                using (var g = Graphics.FromImage(full))
                {
                    IntPtr hdc = g.GetHdc();
                    bool ok;
                    try { ok = Win32.PrintWindow(layer, hdc, 2); }
                    finally { g.ReleaseHdc(hdc); }
                    if (!ok) return null;
                }

                int sx = Math.Max(0, tr.Left - lr.Left), sy = Math.Max(0, tr.Top - lr.Top);
                int cw = Math.Min(tw, full.Width - sx), ch = Math.Min(th, full.Height - sy);
                if (cw < 10 || ch < 4) return null;
                using (var crop = new Bitmap(cw, ch))
                {
                    using (var g = Graphics.FromImage(crop))
                        g.DrawImage(full, new Rectangle(0, 0, cw, ch), new Rectangle(sx, sy, cw, ch), GraphicsUnit.Pixel);

                    int sw = Math.Max(4, cw / 8), sh = Math.Max(2, ch / 8);
                    using (var small = new Bitmap(sw, sh))
                    {
                        using (var g = Graphics.FromImage(small))
                        {
                            g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.Bilinear;
                            g.DrawImage(crop, new Rectangle(0, 0, sw, sh));
                        }
                        BoxBlur(small, 2);
                        using (var big = new Bitmap(cw, ch))
                        {
                            using (var g = Graphics.FromImage(big))
                            {
                                g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBilinear;
                                g.DrawImage(small, new Rectangle(0, 0, big.Width, big.Height));
                            }
                            string tag = (tint.HasValue ? string.Format("{0:X2}{1:X2}{2:X2}A{3}", tint.Value.R, tint.Value.G, tint.Value.B, (int)(tintAlpha * 100)) : "none");
                            string path = Path.Combine(Path.GetTempPath(), "tba-blur-" + tag + ".raw");
                            using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write))
                            using (var bw = new BinaryWriter(fs))
                            {
                                bw.Write(big.Width);
                                bw.Write(big.Height);
                                for (int y = 0; y < big.Height; y++)
                                    for (int x = 0; x < big.Width; x++)
                                    {
                                        Color c = big.GetPixel(x, y);
                                        if (tint.HasValue)
                                        {
                                            Color tcol = tint.Value;
                                            double a = Math.Max(0, Math.Min(1, tintAlpha));
                                            c = Color.FromArgb(
                                                (int)(c.R * (1 - a) + tcol.R * a),
                                                (int)(c.G * (1 - a) + tcol.G * a),
                                                (int)(c.B * (1 - a) + tcol.B * a));
                                        }
                                        bw.Write(c.B); bw.Write(c.G); bw.Write(c.R); bw.Write((byte)255);
                                    }
                            }
                            return path;
                        }
                    }
                }
            }
        }
        catch { return null; }
    }

    static void BoxBlur(Bitmap bmp, int radius)
    {
        int w = bmp.Width, h = bmp.Height;
        var src = new Color[w, h];
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) src[x, y] = bmp.GetPixel(x, y);
        for (int pass = 0; pass < 2; pass++)
        {
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                {
                    int r = 0, g = 0, b = 0, n = 0;
                    for (int dy = -radius; dy <= radius; dy++)
                    {
                        int yy = y + dy; if (yy < 0 || yy >= h) continue;
                        for (int dx = -radius; dx <= radius; dx++)
                        {
                            int xx = x + dx; if (xx < 0 || xx >= w) continue;
                            Color c = src[xx, yy]; r += c.R; g += c.G; b += c.B; n++;
                        }
                    }
                    bmp.SetPixel(x, y, Color.FromArgb(r / n, g / n, b / n));
                }
            for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) src[x, y] = bmp.GetPixel(x, y);
        }
    }
    string BgSpec()
    {
        switch (cfg.Bg)
        {
            case "normal": return "normal";
            case "clear": return "clear";
            case "blur":
                {
                    Win32.RECT tr;
                    IntPtr tray = Win32.FindWindow("Shell_TrayWnd", null);
                    if (tray != IntPtr.Zero && Win32.GetWindowRect(tray, out tr))
                    {
                        string img = BuildBlurRaw(tr.Right - tr.Left, tr.Bottom - tr.Top, null, 0);
                        if (img != null) return "image:" + img;
                    }
                    return "clear";
                }
            case "acrylic":
                {
                    Win32.RECT tr;
                    IntPtr tray = Win32.FindWindow("Shell_TrayWnd", null);
                    if (tray != IntPtr.Zero && Win32.GetWindowRect(tray, out tr))
                    {
                        Color tint;
                        int accentRgb = Accent.LastRgb;
                        if (accentRgb >= 0)
                            tint = Color.FromArgb((accentRgb >> 16) & 0xFF, (accentRgb >> 8) & 0xFF, accentRgb & 0xFF);
                        else
                        {
                            try { tint = ColorTranslator.FromHtml(cfg.Color); }
                            catch { tint = Color.FromArgb(30, 58, 95); }
                        }
                        string img = BuildBlurRaw(tr.Right - tr.Left, tr.Bottom - tr.Top, tint, cfg.Alpha / 100.0 * 0.36);   // 亚克力：淡一点，让模糊占主导（默认 ~25%）
                        if (img != null) return "image:" + img;
                    }
                    return "clear";
                }
            default: return cfg.Color.ToUpper() + AlphaHex();
        }
    }

    string AlphaHex()
    {
        int a = (int)Math.Round(cfg.Alpha / 100.0 * 255);
        if (a < 0) a = 0;
        if (a > 255) a = 255;
        return a.ToString("X2");
    }

    void ApplyBackground()
    {
        WriteIfChanged(P.BgFile, BgSpec());
    }

    void ApplyText()
    {
        string clock = cfg.Text == "black" ? "#000000" : "#FFFFFF";
        if (cfg.Text == "auto")
        {
            Sampler.UpdateTaskbarState();
            clock = Sampler.TaskbarMode == "black" ? "#000000" : "#FFFFFF";
        }
        WriteIfChanged(P.ColorFile, clock);
    }

    DateTime cfgStamp = DateTime.MinValue;
    DateTime expectDllBy = DateTime.MinValue;
    bool dllWarned = false;

    string WallpaperKey()
    {
        try
        {
            string p = Sampler.TargetPath();
            if (string.IsNullOrEmpty(p)) return "";
            long t = 0;
            try { if (File.Exists(p)) t = File.GetLastWriteTimeUtc(p).Ticks; } catch { }
            return p + "|" + t;
        }
        catch { return ""; }
    }
    void RefreshAll(bool force)
    {
        try
        {
            // 面板改过配置就强制一次（否则画面没变会被指纹跳过）
            DateTime stamp = File.Exists(P.ConfigFile) ? File.GetLastWriteTimeUtc(P.ConfigFile) : DateTime.MinValue;
            if (stamp != cfgStamp) { cfgStamp = stamp; force = true; }

            // 面板可能改过配置
            var fresh = Cfg.Load();
            cfg = fresh;

            // 壁纸源变了（换了壁纸）→ 强制重算，不靠任务栏像素指纹（模糊/亚克力时那条像素是我们自己的旧图，不会变）
            string wk = WallpaperKey();
            if (wk.Length > 0 && wk != lastWallKey)
            {
                if (lastWallKey.Length > 0) P.Log("wallpaper changed -> " + (wk.Length > 80 ? wk.Substring(wk.Length - 80) : wk));
                lastWallKey = wk;
                force = true;
            }

            if (!force)
            {
                Sampler.UpdateTaskbarState();
                if (Sampler.TaskbarSig != 0 && Sampler.TaskbarSig == lastSig) return;
                lastSig = Sampler.TaskbarSig;
            }

            if (cfg.Accent == "follow") Accent.Update();
            ApplyBackground();
            ApplyText();
            EnsureInjected();
            if (force) { expectDllBy = DateTime.Now.AddSeconds(6); dllWarned = false; }
            P.Log("text=" + cfg.Text + " bg=" + cfg.Bg);
        }
        catch (Exception ex)
        {
            P.Log("refresh error: " + ex.Message);
        }
    }

    // ------------------------------------------------------------ 注入/看门狗
    void EnsureInjected()
    {
        if (nativeFailed) return;
        string dll = P.DllPath();
        if (dll == null) return;
        int pid = Win32.ShellPid();
        if (pid <= 0) return;
        if (Injector.IsLoaded(pid, "TaskbarColors*.dll")) return;
        string r = Injector.Inject(pid, dll);
        P.Log("inject pid=" + pid + " -> " + r);
    }

    void Watchdog()
    {
        try
        {
            int pid = Win32.ShellPid();
            if (pid <= 0) return;
            DateTime start = DateTime.MinValue;
            try { using (var p = Process.GetProcessById(pid)) start = p.StartTime; } catch { }

            if (pid != shellId)
            {
                shellId = pid;
                shellStart = start;
                injectFails = 0;

                // 熔断：60 秒内 explorer 重启两次说明有问题，别再继续注入（避免崩溃循环）
                if (restartWindow == DateTime.MinValue || (DateTime.Now - restartWindow).TotalSeconds > 60)
                {
                    restartWindow = DateTime.Now;
                    shellRestarts = 1;
                }
                else shellRestarts++;
                if (shellRestarts >= 2 && !nativeFailed)
                {
                    nativeFailed = true;
                    try { File.WriteAllText(Path.Combine(P.Root, "native-failed.flag"), DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss")); } catch { }
                    try
                    {
                        ni.ShowBalloonTip(15000, "已停止自动注入",
                            "资源管理器在 60 秒内重启了两次，可能是注入出问题。点「重新取色（强制刷新）」可手动重试。",
                            ToolTipIcon.Error);
                    }
                    catch { }
                }
                if (!nativeFailed)
                {
                    EnsureInjected();
                    RefreshAll(true);
                }
                return;
            }

            if (!Injector.IsLoaded(pid, "TaskbarColors*.dll"))
            {
                injectFails++;
                EnsureInjected();
                if (injectFails == 6)
                {
                    try
                    {
                        P.Log("balloon: inject-failed pid=" + pid + " fails=" + injectFails);
                        ni.ShowBalloonTip(10000, "任务栏取色未生效",
                            "可能是 TranslucentTB 正占用任务栏的 XAML 诊断。请卸载 TB 或关掉它的开机启动，然后重启一次资源管理器。",
                            ToolTipIcon.Warning);
                    }
                    catch { }
                }
            }
            else injectFails = 0;

            // DLL 工作线程没反应（日志不更新）时提示一次
            if (!dllWarned && expectDllBy != DateTime.MinValue && DateTime.Now > expectDllBy)
            {
                dllWarned = true;
                try
                {
                    string log = Path.Combine(Path.GetTempPath(), "taskbar-tray-colors.log");
                    DateTime mtime = File.Exists(log) ? File.GetLastWriteTime(log) : DateTime.MinValue;
                    // DLL 每 30 秒写一次心跳；晚于一个心跳周期才说明真没响应（之前用 -6 秒，改底色不写日志会误报）
                    if (mtime < expectDllBy.AddSeconds(-35))
                    {
                        try { P.Log("balloon: dll-no-response mtime=" + mtime.ToString("HH:mm:ss") + " expect=" + expectDllBy.ToString("HH:mm:ss")); } catch { }
                        ni.ShowBalloonTip(10000, "取色模块没响应",
                            "文字/底色改了但任务栏没动。点「重新取色（强制刷新）」可以恢复。", ToolTipIcon.Warning);
                    }
                }
                catch { }
            }
        }
        catch { }
    }
}

static class Updater
{
    public const string Current = "1.5.5";
    public const string Repo = "GlacierCifer/taskbar-adaptive-text";
}

static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        // 绿色版首次运行：需要一次管理员权限写 XAML 调试开关
        if (args != null && args.Length > 0 && args[0] == "-unsetup")
        {
            bool ok = TrayApp.RemoveSetup();
            MessageBox.Show(ok ? "系统开关已清理。" : "清理失败（需要管理员权限）。", "任务栏外观");
            return;
        }

        if (Setup.NeedSetup())
        {
            if (!Setup.TryApply())
            {
                if (args != null && args.Length > 0 && args[0] == "-setup")
                {
                    MessageBox.Show("写入取色模块开关失败。请右键以管理员身份运行一次。", "任务栏外观");
                    return;
                }
                var r = MessageBox.Show(
                    "首次运行需要一次管理员权限，用于开启任务栏取色的系统开关（只写一个注册表项）。\r\n\r\n现在提权？",
                    "任务栏外观", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                if (r == DialogResult.Yes)
                {
                    try
                    {
                        var psi = new ProcessStartInfo(System.Windows.Forms.Application.ExecutablePath, "-setup");
                        psi.Verb = "runas";
                        Process.Start(psi);
                    }
                    catch { }
                }
                return;
            }
        }

        bool created;
        var mutex = new System.Threading.Mutex(true, "TaskbarAdaptiveText.Tray", out created);
        if (!created) return;   // 已经有实例在跑
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new TrayApp());
        GC.KeepAlive(mutex);
    }
}
