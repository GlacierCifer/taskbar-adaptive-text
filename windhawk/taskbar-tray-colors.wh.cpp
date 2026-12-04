// ==WindhawkMod==
// @id              taskbar-tray-colors
// @name            Taskbar Adaptive Text - Tray Colors
// @description     Colors the taskbar system tray glyphs to a color read from a file
// @version         1.0.0
// @author          ZhuSun
// @include         explorer.exe
// @architecture    x86-64
// @compilerOptions -lole32 -loleaut32 -lruntimeobject -luuid
// ==/WindhawkMod==

// ==WindhawkModReadme==
/*
Turns the system tray glyphs of the taskbar (battery, volume, network, input
indicator, hidden-icons chevron, battery percentage) into a color read from
`%LOCALAPPDATA%\TaskbarAdaptiveText\tray-color.txt`.

The file must contain `#RRGGBB`. An empty file, `off`, or a missing file means
"leave the system colors alone".

How it works:
- XAML diagnostics are injected into the taskbar UI thread only after explorer
  has been running for a while; injecting while the taskbar is still being built
  is what used to crash explorer.
- The tree-changed callback only records that something changed. All XAML work
  happens later, on the taskbar UI thread, from the message loop, so nothing is
  mutated from inside a XAML walk.
- A cooldown marker is written before XAML is touched and removed on a clean
  unload. A build that crashes explorer therefore cannot crash-loop: the next
  explorer refuses to inject until the marker expires.
*/
// ==/WindhawkModReadme==

#include <initguid.h>
#include <windows.h>
#include <ocidl.h>
#include <unknwn.h>
#include <xamlom.h>

#undef GetCurrentTime

#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.UI.h>
#include <winrt/Windows.UI.Xaml.Controls.h>
#include <winrt/Windows.UI.Xaml.Media.h>
#include <winrt/Windows.UI.Xaml.Shapes.h>
#include <winrt/Windows.UI.Xaml.h>

#include <atomic>
#include <string>

using namespace winrt;
using namespace winrt::Windows::UI::Xaml;
namespace wf = winrt::Windows::Foundation;
namespace wui = winrt::Windows::UI;

// ---------------------------------------------------------------------------
// logging (file, so it can be read without DebugView)
// ---------------------------------------------------------------------------

static HANDLE g_logFile = INVALID_HANDLE_VALUE;
static SRWLOCK g_logLock = SRWLOCK_INIT;
static volatile LONG g_logLines = 0;

static void LogOpen() {
    WCHAR tempPath[MAX_PATH];
    DWORD n = GetTempPathW(MAX_PATH, tempPath);
    if (!n || n >= MAX_PATH) {
        return;
    }
    WCHAR filePath[MAX_PATH];
    wsprintfW(filePath, L"%staskbar-tray-colors.log", tempPath);
    g_logFile = CreateFileW(filePath, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS,
                            FILE_ATTRIBUTE_NORMAL, nullptr);
}

static void Log(PCWSTR fmt, ...) {
    if (g_logFile == INVALID_HANDLE_VALUE || g_logLines >= 2000) {
        return;
    }
    WCHAR buf[2048];
    va_list args;
    va_start(args, fmt);
    int len = vswprintf(buf, 2048, fmt, args);
    va_end(args);
    if (len <= 0) {
        return;
    }
    AcquireSRWLockExclusive(&g_logLock);
    if (g_logFile != INVALID_HANDLE_VALUE && g_logLines < 2000) {
        InterlockedIncrement(&g_logLines);
        DWORD written = 0;
        WriteFile(g_logFile, buf, (DWORD)len * sizeof(WCHAR), &written, nullptr);
        WriteFile(g_logFile, L"\r\n", 2 * sizeof(WCHAR), &written, nullptr);
    }
    ReleaseSRWLockExclusive(&g_logLock);
}

// ---------------------------------------------------------------------------
// desired color (written by the PowerShell plugin)
// ---------------------------------------------------------------------------

static constexpr uint32_t kNothingToDo = 0xFFFFFFFF;


static std::atomic<uint32_t> g_colorRgb{kNothingToDo};
static std::atomic<bool> g_dirty{false};
static std::atomic<InstanceHandle> g_frameHandle{0};
static std::atomic<bool> g_running{true};

static std::wstring ColorFilePath() {
    WCHAR path[MAX_PATH]{};
    DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", path, MAX_PATH);
    if (!n || n >= MAX_PATH) {
        return L"";
    }
    std::wstring s(path);
    s += L"\\TaskbarAdaptiveText\\tray-color.txt";
    return s;
}

static int HexVal(char c) {
    if (c >= '0' && c <= '9') {
        return c - '0';
    }
    if (c >= 'a' && c <= 'f') {
        return c - 'a' + 10;
    }
    if (c >= 'A' && c <= 'F') {
        return c - 'A' + 10;
    }
    return -1;
}

static uint32_t ReadColorFile() {
    std::wstring path = ColorFilePath();
    if (path.empty()) {
        return kNothingToDo;
    }
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
        return kNothingToDo;
    }
    char buf[128]{};
    DWORD read = 0;
    ReadFile(h, buf, sizeof(buf) - 1, &read, nullptr);
    CloseHandle(h);

    std::string text(buf, read);
    size_t hash = text.find('#');
    if (hash == std::string::npos || hash + 7 > text.size()) {
        return kNothingToDo;
    }
    uint32_t rgb = 0;
    for (int i = 0; i < 6; i++) {
        int v = HexVal(text[hash + 1 + i]);
        if (v < 0) {
            return kNothingToDo;
        }
        rgb = (rgb << 4) | (uint32_t)v;
    }
    return rgb;
}

// ---------------------------------------------------------------------------
// tree walk
// ---------------------------------------------------------------------------

static std::wstring_view SV(winrt::hstring const& s) {
    return {s.c_str(), s.size()};
}

static bool StartsWithA(winrt::hstring const& s, std::wstring_view prefix) {
    std::wstring_view v = SV(s);
    return v.size() >= prefix.size() && v.compare(0, prefix.size(), prefix) == 0;
}

static bool EndsWithA(winrt::hstring const& s, std::wstring_view suffix) {
    std::wstring_view v = SV(s);
    return v.size() >= suffix.size() && v.compare(v.size() - suffix.size(), suffix.size(), suffix) == 0;
}

static bool EqualsA(winrt::hstring const& s, std::wstring_view other) {
    return SV(s) == other;
}

struct WalkState {
    Media::SolidColorBrush brush{nullptr};
    bool clear = false;
    int visited = 0;
    int painted = 0;
};

static std::wstring BrushText(Media::Brush const& brush) {
    if (!brush) {
        return L"-";
    }
    try {
        if (auto solid = brush.try_as<Media::SolidColorBrush>()) {
            auto c = solid.Color();
            wchar_t buf[48];
            wsprintfW(buf, L"#%02X%02X%02X/a%02X", c.R, c.G, c.B, c.A);
            return buf;
        }
    } catch (...) {
    }
    return L"<brush>";
}

static void DumpTree(DependencyObject const& node, int depth) {
    if (depth > 30) {
        return;
    }
    winrt::hstring cls;
    try {
        cls = winrt::get_class_name(node);
    } catch (...) {
        return;
    }
    std::wstring line((size_t)depth * 2, L' ');
    line += SV(cls);
    try {
        if (auto fe = node.try_as<FrameworkElement>(); fe && !fe.Name().empty()) {
            line += L" #";
            line += SV(fe.Name());
        }
    } catch (...) {
    }
    try {
        if (auto shape = node.try_as<Shapes::Shape>()) {
            line += L" fill=";
            line += BrushText(shape.Fill());
            line += L" stroke=";
            line += BrushText(shape.Stroke());
        }
    } catch (...) {
    }
    try {
        if (auto border = node.try_as<Controls::Border>()) {
            line += L" bg=";
            line += BrushText(border.Background());
            line += L" border=";
            line += BrushText(border.BorderBrush());
        }
    } catch (...) {
    }
    try {
        if (auto tb = node.try_as<Controls::TextBlock>()) {
            line += L" fg=";
            line += BrushText(tb.Foreground());
            line += L" text=";
            line += SV(tb.Text());
        }
    } catch (...) {
    }
    Log(L"%s", line.c_str());

    int childCount = 0;
    try {
        childCount = Media::VisualTreeHelper::GetChildrenCount(node);
    } catch (...) {
        return;
    }
    for (int i = 0; i < childCount; i++) {
        try {
            DumpTree(Media::VisualTreeHelper::GetChild(node, i), depth + 1);
        } catch (...) {
        }
    }
}

static void WalkElement(DependencyObject const& node, WalkState& state, int depth) {
    if (depth > 40 || state.visited > 6000) {
        return;
    }
    state.visited++;

    winrt::hstring cls;
    try {
        cls = winrt::get_class_name(node);
    } catch (...) {
        return;
    }


    try {
        if (EqualsA(cls, L"Windows.UI.Xaml.Controls.TextBlock")) {
            auto tb = node.try_as<Controls::TextBlock>();
            if (tb) {
                wchar_t const* name = tb.Name().c_str();
                bool isInner = _wcsicmp(name, L"InnerTextBlock") == 0;
                bool isBatteryText = _wcsicmp(name, L"BatteryTextBlock") == 0;
                bool isClockText = _wcsicmp(name, L"TimeInnerTextBlock") == 0 ||
                                   _wcsicmp(name, L"DateInnerTextBlock") == 0;
                bool paint = false;

                // The battery glyph is two anonymous TextBlocks stacked in
                // BatteryGlyphGrid: one white outline, one battery-level glyph
                // that the shell paints green while charging. Color the outline
                // only, otherwise the charge color would be flattened.
                if (!isInner && !isBatteryText && !isClockText) {
                    try {
                        auto parent = Media::VisualTreeHelper::GetParent(tb.as<DependencyObject>());
                        auto parentFe = parent ? parent.try_as<FrameworkElement>() : nullptr;
                        if (parentFe && _wcsicmp(parentFe.Name().c_str(), L"BatteryGlyphGrid") == 0) {
                            bool grayscale = true;
                            auto fg = tb.Foreground();
                            if (auto solid = fg ? fg.try_as<Media::SolidColorBrush>() : nullptr) {
                                auto c = solid.Color();
                                grayscale = (c.R > c.G ? c.R - c.G : c.G - c.R) < 8 &&
                                            (c.G > c.B ? c.G - c.B : c.B - c.G) < 8 &&
                                            (c.R > c.B ? c.R - c.B : c.B - c.R) < 8;
                            }
                            paint = grayscale;
                        }
                    } catch (...) {
                    }
                }
                if (isInner) {
                    // Only the "Base" layer of SystemTray.AdaptiveTextBlock is
                    // the visible glyph; Underlay/AccentOverlay are contrast
                    // layers and must keep their own colors.
                    paint = true;
                    try {
                        auto parent = Media::VisualTreeHelper::GetParent(tb.as<DependencyObject>());
                        if (parent) {
                            auto parentClass = winrt::get_class_name(parent);
                            if (EndsWithA(parentClass, L".AdaptiveTextBlock")) {
                                auto parentFe = parent.try_as<FrameworkElement>();
                                if (parentFe && _wcsicmp(parentFe.Name().c_str(), L"Base") != 0) {
                                    paint = false;
                                }
                            }
                        }
                    } catch (...) {
                    }
                } else if (isBatteryText || isClockText) {
                    paint = true;
                }

                if (paint) {
                    if (state.clear) {
                        tb.ClearValue(Controls::TextBlock::ForegroundProperty());
                    } else {
                        tb.Foreground(state.brush);
                    }
                    state.painted++;
                }
            }
        } else if (EndsWithA(cls, L".FontIcon")) {
            auto fi = node.try_as<Controls::FontIcon>();
            if (fi && !state.clear) {
                fi.Foreground(state.brush);
                state.painted++;
            }
        }
    } catch (...) {
    }

    int childCount = 0;
    try {
        childCount = Media::VisualTreeHelper::GetChildrenCount(node);
    } catch (...) {
        return;
    }
    for (int i = 0; i < childCount; i++) {
        try {
            WalkElement(Media::VisualTreeHelper::GetChild(node, i), state, depth + 1);
        } catch (...) {
        }
    }
}

// ---------------------------------------------------------------------------
// diagnostics access
// ---------------------------------------------------------------------------

class Watcher : public winrt::implements<Watcher, IVisualTreeServiceCallback2, winrt::non_agile> {
   public:
    explicit Watcher(com_ptr<IXamlDiagnostics> diag) : diag_(std::move(diag)) {}

    HRESULT STDMETHODCALLTYPE OnVisualTreeChange(ParentChildRelation, VisualElement element,
                                                 VisualMutationType mutationType) override {
        try {
            if (mutationType == Add && element.Type) {
                winrt::hstring type{element.Type};
                if (EqualsA(type, L"SystemTray.SystemTrayFrame")) {
                    g_frameHandle.store(element.Handle);
                    g_dirty.store(true);
                } else if (StartsWithA(type, L"SystemTray.")) {
                    // New tray icon (volume, network, a plugged-in device...):
                    // repaint the whole tray soon.
                    g_dirty.store(true);
                }
            }
        } catch (...) {
        }
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE OnElementStateChanged(InstanceHandle, VisualElementState, LPCWSTR) noexcept override {
        return S_OK;
    }

    wf::IInspectable FromHandle(InstanceHandle handle) {
        wf::IInspectable obj{nullptr};
        check_hresult(diag_->GetIInspectableFromHandle(handle, reinterpret_cast<::IInspectable**>(put_abi(obj))));
        return obj;
    }

    com_ptr<IVisualTreeService3> Service() { return diag_.as<IVisualTreeService3>(); }

    void Unadvise() {
        try {
            diag_.as<IVisualTreeService3>()->UnadviseVisualTreeChange(this);
        } catch (...) {
        }
    }

   private:
    com_ptr<IXamlDiagnostics> diag_;
};

static com_ptr<Watcher> g_watcher;
static SRWLOCK g_watcherLock = SRWLOCK_INIT;

// ---------------------------------------------------------------------------
// TAP (XAML diagnostics) plumbing
// ---------------------------------------------------------------------------

// {B7A1D3C4-2E6F-4F0B-9A55-6C7D8E9F0A12}
static const CLSID CLSID_TaskbarTrayTAP = {0xb7a1d3c4, 0x2e6f, 0x4f0b, {0x9a, 0x55, 0x6c, 0x7d, 0x8e, 0x9f, 0x0a, 0x12}};

class Tap : public winrt::implements<Tap, IObjectWithSite, winrt::non_agile> {
   public:
    HRESULT STDMETHODCALLTYPE GetSite(REFIID, void** ppvSite) noexcept override {
        if (ppvSite) {
            *ppvSite = nullptr;
        }
        return E_NOTIMPL;
    }

    HRESULT STDMETHODCALLTYPE SetSite(IUnknown* site) override try {
        {
            AcquireSRWLockExclusive(&g_watcherLock);
            auto previous = g_watcher;
            g_watcher = nullptr;
            ReleaseSRWLockExclusive(&g_watcherLock);
            if (previous) {
                previous->Unadvise();
            }
        }

        if (!site) {
            return S_OK;
        }

        com_ptr<IUnknown> unk;
        unk.copy_from(site);
        auto watcher = make_self<Watcher>(unk.as<IXamlDiagnostics>());

        {
            AcquireSRWLockExclusive(&g_watcherLock);
            g_watcher = watcher;
            ReleaseSRWLockExclusive(&g_watcherLock);
        }

        Watcher* raw = winrt::get_abi(watcher);
        raw->AddRef();
        HANDLE thread = CreateThread(
            nullptr, 0,
            [](LPVOID param) -> DWORD {
                auto* w = static_cast<Watcher*>(param);
                HRESULT hr = w->Service()->AdviseVisualTreeChange(w);
                Log(L"# Advise -> %08X", hr);
                w->Release();
                return 0;
            },
            raw, 0, nullptr);
        if (thread) {
            CloseHandle(thread);
        } else {
            raw->Release();
        }

        return S_OK;
    }
    catch (...) {
        Log(L"# SetSite failed");
        return S_OK;
    }
};

class TapFactory : public IClassFactory {
   public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
        if (!ppv) {
            return E_POINTER;
        }
        if (riid == IID_IUnknown || riid == __uuidof(IClassFactory)) {
            *ppv = static_cast<IClassFactory*>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return 2; }
    ULONG STDMETHODCALLTYPE Release() override { return 1; }
    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* outer, REFIID riid, void** ppv) override {
        if (outer) {
            return CLASS_E_NOAGGREGATION;
        }
        if (!ppv) {
            return E_POINTER;
        }
        auto tap = winrt::make_self<Tap>();
        return tap->QueryInterface(riid, ppv);
    }
    HRESULT STDMETHODCALLTYPE LockServer(BOOL) noexcept override { return S_OK; }
};

extern "C" __declspec(dllexport) HRESULT __stdcall DllGetClassObject(REFCLSID rclsid, REFIID riid, LPVOID* ppv) {
    if (!ppv) {
        return E_POINTER;
    }
    if (rclsid != CLSID_TaskbarTrayTAP) {
        return CLASS_E_CLASSNOTAVAILABLE;
    }
    static TapFactory factory;
    return factory.QueryInterface(riid, ppv);
}

extern "C" __declspec(dllexport) HRESULT __stdcall DllCanUnloadNow() {
    return S_FALSE;
}

// ---------------------------------------------------------------------------
// run code on the taskbar UI thread
// ---------------------------------------------------------------------------

static HMODULE GetCurrentModuleHandle() {
    HMODULE module;
    if (!GetModuleHandleEx(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           reinterpret_cast<LPCWSTR>(&GetCurrentModuleHandle), &module)) {
        return nullptr;
    }
    return module;
}

using RunFromWindowThreadProc_t = void(WINAPI*)(PVOID parameter);

static bool RunFromWindowThread(HWND hWnd, RunFromWindowThreadProc_t proc, PVOID procParam) {
    static const UINT msg = RegisterWindowMessage(L"Windhawk_RunFromWindowThread_" WH_MOD_ID);

    struct PARAM {
        RunFromWindowThreadProc_t proc;
        PVOID procParam;
    };

    DWORD threadId = GetWindowThreadProcessId(hWnd, nullptr);
    if (!threadId) {
        return false;
    }
    if (threadId == GetCurrentThreadId()) {
        proc(procParam);
        return true;
    }

    HHOOK hook = SetWindowsHookEx(
        WH_CALLWNDPROC,
        [](int nCode, WPARAM wParam, LPARAM lParam) -> LRESULT {
            if (nCode == HC_ACTION) {
                const CWPSTRUCT* cwp = (const CWPSTRUCT*)lParam;
                if (cwp->message == msg) {
                    auto* param = (PARAM*)cwp->lParam;
                    param->proc(param->procParam);
                }
            }
            return CallNextHookEx(nullptr, nCode, wParam, lParam);
        },
        nullptr, threadId);
    if (!hook) {
        return false;
    }

    PARAM param{proc, procParam};
    SendMessage(hWnd, msg, 0, (LPARAM)&param);
    UnhookWindowsHookEx(hook);
    return true;
}

using PFN_INITIALIZE_XAML_DIAGNOSTICS_EX = decltype(&InitializeXamlDiagnosticsEx);

static void InjectTap(PVOID) {
    HMODULE module = GetCurrentModuleHandle();
    if (!module) {
        return;
    }
    WCHAR location[MAX_PATH];
    if (!GetModuleFileNameW(module, location, ARRAYSIZE(location))) {
        return;
    }
    HMODULE wux = LoadLibraryExW(L"Windows.UI.Xaml.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!wux) {
        Log(L"# no Windows.UI.Xaml.dll");
        return;
    }
    auto ixde = reinterpret_cast<PFN_INITIALIZE_XAML_DIAGNOSTICS_EX>(GetProcAddress(wux, "InitializeXamlDiagnosticsEx"));
    if (!ixde) {
        Log(L"# no InitializeXamlDiagnosticsEx");
        return;
    }

    HRESULT hr = E_FAIL;
    for (int i = 0; i < 10000; i++) {
        WCHAR connectionName[128];
        wsprintfW(connectionName, L"VisualDiagConnection%d", i + 1);
        hr = ixde(connectionName, GetCurrentProcessId(), L"", location, CLSID_TaskbarTrayTAP, nullptr);
        if (hr != HRESULT_FROM_WIN32(ERROR_NOT_FOUND)) {
            break;
        }
    }
    Log(L"# Inject -> %08X", hr);
}

// ---------------------------------------------------------------------------
// apply / restore passes (run on the taskbar UI thread)
// ---------------------------------------------------------------------------

static HWND g_trayWnd = nullptr;
static uint32_t g_lastApplied = kNothingToDo;
static bool g_paintedAnything = false;

static bool WalkTray(com_ptr<Watcher> const& watcher, WalkState& state) {
    InstanceHandle frame = g_frameHandle.load();
    if (frame == 0) {
        return false;
    }
    wf::IInspectable frameObj{nullptr};
    try {
        frameObj = watcher->FromHandle(frame);
    } catch (...) {
        return false;
    }
    auto frameFe = frameObj.try_as<FrameworkElement>();
    if (!frameFe) {
        return false;
    }
    try {
        WalkElement(frameFe.as<DependencyObject>(), state, 0);
    } catch (...) {
    }
    return true;
}

static void ApplyPass(PVOID) {
    uint32_t rgb = g_colorRgb.load();
    if (rgb == kNothingToDo) {
        return;
    }

    com_ptr<Watcher> watcher;
    {
        AcquireSRWLockShared(&g_watcherLock);
        watcher = g_watcher;
        ReleaseSRWLockShared(&g_watcherLock);
    }
    if (!watcher) {
        return;
    }

    WalkState state;
    wui::Color color;
    color.A = 255;
    color.R = (uint8_t)((rgb >> 16) & 0xFF);
    color.G = (uint8_t)((rgb >> 8) & 0xFF);
    color.B = (uint8_t)(rgb & 0xFF);
    state.brush = Media::SolidColorBrush{color};

    if (!WalkTray(watcher, state)) {
        return;
    }
    {
        // One-shot structural dump, handy when the taskbar layout changes.
        WCHAR dumpPath[MAX_PATH];
        DWORD n = GetTempPathW(MAX_PATH, dumpPath);
        if (n) {
            lstrcatW(dumpPath, L"taskbar-tray-dump.txt");
            if (GetFileAttributesW(dumpPath) == INVALID_FILE_ATTRIBUTES) {
                Log(L"# dumping tree");
                InstanceHandle fh = g_frameHandle.load();
                try {
                    auto fo = watcher->FromHandle(fh);
                    if (auto fe = fo.try_as<FrameworkElement>()) {
                        DumpTree(fe.as<DependencyObject>(), 0);
                    }
                } catch (...) {
                }
                HANDLE h = CreateFileW(dumpPath, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                       CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
                if (h != INVALID_HANDLE_VALUE) {
                    CloseHandle(h);
                }
            }
        }
    }
    if (state.painted > 0) {
        g_paintedAnything = true;
    }
    if (g_lastApplied != rgb) {
        g_lastApplied = rgb;
        Log(L"# apply rgb=%06X painted=%d visited=%d", rgb, state.painted, state.visited);
    }
}

static void RestorePass(PVOID) {
    com_ptr<Watcher> watcher;
    {
        AcquireSRWLockShared(&g_watcherLock);
        watcher = g_watcher;
        ReleaseSRWLockShared(&g_watcherLock);
    }
    if (!watcher) {
        return;
    }
    WalkState state;
    state.clear = true;
    WalkTray(watcher, state);
    Log(L"# restore cleared=%d", state.painted);
}

// ---------------------------------------------------------------------------
// worker
// ---------------------------------------------------------------------------

static ULONGLONG ProcessAgeSeconds() {
    FILETIME creation, exitTime, kernel, user;
    if (!GetProcessTimes(GetCurrentProcess(), &creation, &exitTime, &kernel, &user)) {
        return 0;
    }
    FILETIME now;
    GetSystemTimeAsFileTime(&now);
    ULARGE_INTEGER c, n;
    c.LowPart = creation.dwLowDateTime;
    c.HighPart = creation.dwHighDateTime;
    n.LowPart = now.dwLowDateTime;
    n.HighPart = now.dwHighDateTime;
    if (n.QuadPart <= c.QuadPart) {
        return 0;
    }
    return (n.QuadPart - c.QuadPart) / 10000000ULL;
}

static DWORD WINAPI WorkerThread(LPVOID) {
    Log(L"# worker pid=%u age=%llu", GetCurrentProcessId(), ProcessAgeSeconds());

    // Never touch XAML while the taskbar is still being constructed.
    for (int i = 0; i < 180 && ProcessAgeSeconds() < 12 && g_running; i++) {
        Sleep(1000);
    }

    HWND tray = nullptr;
    for (int i = 0; i < 120 && !tray && g_running; i++) {
        tray = FindWindowW(L"Shell_TrayWnd", nullptr);
        if (!tray) {
            Sleep(1000);
        }
    }
    if (!tray) {
        Log(L"# no Shell_TrayWnd");
        return 0;
    }
    // The mod is injected into every explorer.exe, including short-lived helper
    // processes and folder windows. Only the process that actually owns the
    // taskbar can host the XAML tap.
    {
        DWORD trayPid = 0;
        GetWindowThreadProcessId(tray, &trayPid);
        if (trayPid != GetCurrentProcessId()) {
            Log(L"# not the shell process (tray belongs to %u), standing by", trayPid);
            return 0;
        }
    }

    g_trayWnd = tray;

    g_colorRgb.store(ReadColorFile());

    Log(L"# injecting, age=%llu", ProcessAgeSeconds());
    if (!RunFromWindowThread(tray, InjectTap, nullptr)) {
        Log(L"# RunFromWindowThread failed");
        return 0;
    }

    uint32_t lastColor = kNothingToDo;
    while (g_running) {
        Sleep(1000);
        if (!IsWindow(tray)) {
            break;
        }

        uint32_t rgb = ReadColorFile();
        if (rgb != lastColor) {
            lastColor = rgb;
            g_colorRgb.store(rgb);
            g_lastApplied = kNothingToDo;
            g_dirty.store(true);
        }

        if (g_dirty.exchange(false)) {
            RunFromWindowThread(tray, ApplyPass, nullptr);
        }
    }
    return 0;
}

// ---------------------------------------------------------------------------
// composition diagnostics guard
// ---------------------------------------------------------------------------

static thread_local bool g_reportCompositionDiagAsDisabled;

using RegOpenKeyExW_t = decltype(&RegOpenKeyExW);
static RegOpenKeyExW_t RegOpenKeyExW_Original;

static LSTATUS WINAPI RegOpenKeyExW_Hook(HKEY hKey, LPCWSTR lpSubKey, DWORD ulOptions, REGSAM samDesired,
                                         PHKEY phkResult) {
    LSTATUS result = RegOpenKeyExW_Original(hKey, lpSubKey, ulOptions, samDesired, phkResult);
    if (result == ERROR_SUCCESS || !g_reportCompositionDiagAsDisabled || hKey != HKEY_LOCAL_MACHINE || !lpSubKey ||
        _wcsicmp(lpSubKey, L"Software\\Microsoft\\XAML\\Debug") != 0) {
        return result;
    }
    return RegOpenKeyExW_Original(HKEY_LOCAL_MACHINE, L"Software\\Microsoft", ulOptions, samDesired, phkResult);
}

using RegQueryValueExW_t = decltype(&RegQueryValueExW);
static RegQueryValueExW_t RegQueryValueExW_Original;

static LSTATUS WINAPI RegQueryValueExW_Hook(HKEY hKey, LPCWSTR lpValueName, LPDWORD lpReserved, LPDWORD lpType,
                                            LPBYTE lpData, LPDWORD lpcbData) {
    if (!g_reportCompositionDiagAsDisabled || !lpValueName ||
        _wcsicmp(lpValueName, L"DisableCompositionDiag") != 0) {
        return RegQueryValueExW_Original(hKey, lpValueName, lpReserved, lpType, lpData, lpcbData);
    }
    if (lpType) {
        *lpType = REG_DWORD;
    }
    if (lpData && (!lpcbData || *lpcbData < sizeof(DWORD))) {
        if (lpcbData) {
            *lpcbData = sizeof(DWORD);
        }
        return ERROR_MORE_DATA;
    }
    if (lpData) {
        *reinterpret_cast<DWORD*>(lpData) = 1;
    }
    if (lpcbData) {
        *lpcbData = sizeof(DWORD);
    }
    return ERROR_SUCCESS;
}

// ---------------------------------------------------------------------------
// entry points
// ---------------------------------------------------------------------------

BOOL Wh_ModInit() {
    // The DLL can stay mapped after an unload (DllCanUnloadNow reports S_FALSE),
    // so all per-load state must be reset here, not just initialized statically.
    g_running.store(true);
    g_dirty.store(false);
    g_frameHandle.store(0);
    g_colorRgb.store(kNothingToDo);
    g_lastApplied = kNothingToDo;
    g_paintedAnything = false;
    g_trayWnd = nullptr;
    {
        AcquireSRWLockExclusive(&g_watcherLock);
        g_watcher = nullptr;
        ReleaseSRWLockExclusive(&g_watcherLock);
    }

    LogOpen();
    Log(L"# init pid=%u age=%llu", GetCurrentProcessId(), ProcessAgeSeconds());

    HMODULE kernelBase = GetModuleHandleW(L"kernelbase.dll");
    if (kernelBase) {
        auto pOpen = (RegOpenKeyExW_t)GetProcAddress(kernelBase, "RegOpenKeyExW");
        auto pQuery = (RegQueryValueExW_t)GetProcAddress(kernelBase, "RegQueryValueExW");
        if (pOpen) {
            Wh_SetFunctionHook((void*)pOpen, (void*)RegOpenKeyExW_Hook, (void**)&RegOpenKeyExW_Original);
        }
        if (pQuery) {
            Wh_SetFunctionHook((void*)pQuery, (void*)RegQueryValueExW_Hook, (void**)&RegQueryValueExW_Original);
        }
    }

    return TRUE;
}

void Wh_ModAfterInit() {
    HANDLE thread = CreateThread(nullptr, 0, WorkerThread, nullptr, 0, nullptr);
    if (thread) {
        CloseHandle(thread);
    }
}

void Wh_ModUninit() {
    g_running = false;

    if (g_paintedAnything && g_trayWnd && IsWindow(g_trayWnd)) {
        RunFromWindowThread(g_trayWnd, RestorePass, nullptr);
    }

    {
        AcquireSRWLockExclusive(&g_watcherLock);
        auto watcher = g_watcher;
        g_watcher = nullptr;
        ReleaseSRWLockExclusive(&g_watcherLock);
        if (watcher) {
            watcher->Unadvise();
        }
    }

    Log(L"# uninit");
}
