#include <initguid.h>
#include <windows.h>
#include <ocidl.h>
#include <robuffer.h>
#include <unknwn.h>
#include <xamlom.h>

#undef GetCurrentTime

#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.UI.h>
#include <winrt/Windows.UI.Xaml.Controls.h>
#include <winrt/Windows.UI.Xaml.Media.h>
#include <winrt/Windows.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.UI.Xaml.Shapes.h>
#include <winrt/Windows.UI.Xaml.h>

#include <atomic>
#include <fstream>
#include <iterator>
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
static std::atomic<long long> g_logBytes{0};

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
    if (g_logFile == INVALID_HANDLE_VALUE) {
        return;
    }
    WCHAR buf[2048];
    SYSTEMTIME st;
    GetLocalTime(&st);
    int len = wsprintfW(buf, L"[%02d:%02d:%02d.%03d pid=%u] ", st.wHour, st.wMinute, st.wSecond,
                        st.wMilliseconds, GetCurrentProcessId());
    if (len <= 0 || len >= 2048) {
        return;
    }
    va_list args;
    va_start(args, fmt);
    int n = vswprintf(buf + len, (size_t)(2048 - len), fmt, args);
    va_end(args);
    if (n <= 0) {
        return;
    }
    len += n;

    AcquireSRWLockExclusive(&g_logLock);
    if (g_logFile != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        WriteFile(g_logFile, buf, (DWORD)len * sizeof(WCHAR), &written, nullptr);
        WriteFile(g_logFile, L"\r\n", 2 * sizeof(WCHAR), &written, nullptr);
        g_logBytes += (long long)(len + 2) * sizeof(WCHAR);

        // 按大小滚动：超过 4MB 就重开，避免"写满上限后永久沉默"
        if (g_logBytes > 4LL * 1024 * 1024) {
            CloseHandle(g_logFile);
            g_logFile = INVALID_HANDLE_VALUE;
            WCHAR tempPath[MAX_PATH];
            DWORD t = GetTempPathW(MAX_PATH, tempPath);
            if (t && t < MAX_PATH) {
                WCHAR filePath[MAX_PATH];
                wsprintfW(filePath, L"%staskbar-tray-colors.log", tempPath);
                DeleteFileW(filePath);
            }
            g_logBytes = 0;
            LogOpen();
        }
    }
    ReleaseSRWLockExclusive(&g_logLock);
}

// ---------------------------------------------------------------------------
// desired color (written by the PowerShell plugin)
// ---------------------------------------------------------------------------

static constexpr uint32_t kNothingToDo = 0xFFFFFFFF;


static std::atomic<uint32_t> g_clockRgb{kNothingToDo};
static std::atomic<uint32_t> g_trayRgb{kNothingToDo};
static std::atomic<bool> g_dirty{false};
static std::atomic<InstanceHandle> g_frameHandle{0};
static std::atomic<InstanceHandle> g_backgroundHandle{0};
static std::atomic<int> g_bgMode{0};
static SRWLOCK g_bgPathLock = SRWLOCK_INIT;
static std::wstring g_bgImagePath;
static std::wstring g_imageLoadedPath;   // 当前 Image 元素里装的是哪张图        // 0=none/原版, 1=solid, 2=acrylic, 3=blur
static std::atomic<uint32_t> g_bgArgb{0};
static bool g_bgPainted = false;
static wf::IInspectable g_origFill{nullptr};
static wf::IInspectable g_origStroke{nullptr};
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

static void ReadColorFile(uint32_t& clockRgb, uint32_t& trayRgb) {
    clockRgb = kNothingToDo;
    trayRgb = kNothingToDo;

    std::wstring path = ColorFilePath();
    if (path.empty()) {
        return;
    }
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
        return;
    }
    char buf[128]{};
    DWORD read = 0;
    ReadFile(h, buf, sizeof(buf) - 1, &read, nullptr);
    CloseHandle(h);

    // 格式： "#RRGGBB"  或  "#RRGGBB;#RRGGBB"（时钟;托盘）
    std::string text(buf, read);
    size_t semi = text.find(';');
    std::string first = semi == std::string::npos ? text : text.substr(0, semi);
    std::string second = semi == std::string::npos ? text : text.substr(semi + 1);

    auto parse = [](std::string const& s) -> uint32_t {
        size_t hash = s.find('#');
        if (hash == std::string::npos || hash + 7 > s.size()) {
            return kNothingToDo;
        }
        uint32_t rgb = 0;
        for (int i = 0; i < 6; i++) {
            int v = HexVal(s[hash + 1 + i]);
            if (v < 0) {
                return kNothingToDo;
            }
            rgb = (rgb << 4) | (uint32_t)v;
        }
        return rgb;
    };

    clockRgb = parse(first);
    trayRgb = parse(second);
    if (trayRgb == kNothingToDo) {
        trayRgb = clockRgb;   // 只给一个颜色时两边一致
    }
    if (clockRgb == kNothingToDo) {
        clockRgb = trayRgb;
    }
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
    Media::Brush brushClock{nullptr};
    Media::Brush brushTray{nullptr};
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
                        tb.Foreground(isClockText ? state.brushClock : state.brushTray);
                    }
                    state.painted++;
                }
            }
        } else if (EndsWithA(cls, L".FontIcon")) {
            auto fi = node.try_as<Controls::FontIcon>();
            if (fi && !state.clear) {
                fi.Foreground(state.brushTray);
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
                } else if (EqualsA(type, L"Taskbar.TaskbarBackground")) {
                    g_backgroundHandle.store(element.Handle);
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
    static const UINT msg = RegisterWindowMessage(L"TaskbarColors_RunFromWindowThread");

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

struct BgSpec {
    int mode = 0;   // 0=none/原版, 1=solid, 2=acrylic, 3=blur, 4=image
    uint32_t argb = 0;
    std::wstring imagePath;
};

static bool ParseHex8(std::string const& text, size_t hash, uint32_t& out) {
    if (hash == std::string::npos || hash + 9 > text.size()) {
        return false;
    }
    uint32_t v = 0;
    for (int i = 0; i < 8; i++) {
        int hv = HexVal(text[hash + 1 + i]);
        if (hv < 0) {
            return false;
        }
        v = (v << 4) | (uint32_t)hv;
    }
    uint32_t rr = (v >> 24) & 0xFF, gg = (v >> 16) & 0xFF, bb = (v >> 8) & 0xFF, aa = v & 0xFF;
    out = (aa << 24) | (rr << 16) | (gg << 8) | bb;
    return true;
}

static BgSpec ReadBackgroundSpec() {
    BgSpec spec;
    std::wstring path = ColorFilePath();
    if (path.empty()) {
        return spec;
    }
    size_t slash = path.find_last_of(L'\\');
    if (slash == std::wstring::npos) {
        return spec;
    }
    path = path.substr(0, slash + 1) + L"taskbar-bg.txt";

    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
        return spec;
    }
    char buf[128]{};
    DWORD read = 0;
    ReadFile(h, buf, sizeof(buf) - 1, &read, nullptr);
    CloseHandle(h);

    std::string text(buf, read);
    size_t end = text.find_first_of("\r\n\t ");
    if (end != std::string::npos) {
        text = text.substr(0, end);
    }
    if (text.empty() || text == "normal" || text == "off" || text == "none") {
        return spec;
    }
    if (text == "clear") {
        spec.mode = 1;
        spec.argb = 0x00000000;
        return spec;
    }
    if (text.rfind("image:", 0) == 0) {
        std::string p = text.substr(6);
        int len = MultiByteToWideChar(CP_UTF8, 0, p.c_str(), (int)p.size(), nullptr, 0);
        if (len > 0) {
            std::wstring w((size_t)len, L'\0');
            MultiByteToWideChar(CP_UTF8, 0, p.c_str(), (int)p.size(), &w[0], len);
            spec.mode = 4;
            spec.imagePath = w;
        }
        return spec;
    }
    if (text.rfind("acrylic:", 0) == 0 || text.rfind("blur:", 0) == 0) {
        bool acrylic = text.rfind("acrylic:", 0) == 0;
        size_t hash = text.find('#');
        uint32_t argb = 0;
        if (ParseHex8(text, hash, argb)) {
            spec.mode = acrylic ? 2 : 3;
            spec.argb = argb;
        }
        return spec;
    }
    size_t hash = text.find('#');
    uint32_t argb = 0;
    if (ParseHex8(text, hash, argb)) {
        spec.mode = 1;
        spec.argb = argb;
    }
    return spec;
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

static Media::Brush MakeBackgroundBrush() {
    uint32_t argb = g_bgArgb.load();
    wui::Color color;
    color.A = (uint8_t)((argb >> 24) & 0xFF);
    color.R = (uint8_t)((argb >> 16) & 0xFF);
    color.G = (uint8_t)((argb >> 8) & 0xFF);
    color.B = (uint8_t)(argb & 0xFF);

    int mode = g_bgMode.load();
    if (mode == 2 || mode == 3) {
        Media::AcrylicBrush acrylic;
        acrylic.TintColor(color);
        double opacity = color.A / 255.0;
        if (mode == 3) {
            opacity *= 0.35;  // blur: less tint, more see-through
        }
        acrylic.TintOpacity(opacity);
        acrylic.FallbackColor(color);
        return acrylic;
    }
    return Media::SolidColorBrush{color};
}

static std::string ReadRawBytes(std::wstring const& path) {
    int u8len = WideCharToMultiByte(CP_UTF8, 0, path.c_str(), (int)path.size(), nullptr, 0, nullptr, nullptr);
    std::string u8path((size_t)(u8len > 0 ? u8len : 0), '\0');
    if (u8len > 0) {
        WideCharToMultiByte(CP_UTF8, 0, path.c_str(), (int)path.size(), &u8path[0], u8len, nullptr, nullptr);
    }
    std::ifstream in(u8path, std::ios::binary);
    if (!in) {
        return {};
    }
    return std::string((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
}

// 往任务栏背景层插一张 Image：Rectangle.Fill 换图片刷会被任务栏合成覆盖，真正的元素可以渲染
static void EnsureBackgroundImage(Shapes::Rectangle const& rect, bool restore) {
    try {
        auto parent = Media::VisualTreeHelper::GetParent(rect);
        auto panel = parent.try_as<Controls::Panel>();
        if (!panel) {
            return;
        }
        const wchar_t* tag = L"TaskbarAdaptiveBlur";
        Controls::Image existing{nullptr};
        for (auto const& child : panel.Children()) {
            auto img = child.try_as<Controls::Image>();
            if (img && img.Name() == tag) {
                existing = img;
                break;
            }
        }

        if (restore) {
            if (existing) {
                uint32_t index = 0;
                if (panel.Children().IndexOf(existing, index)) {
                    panel.Children().RemoveAt(index);
                }
            }
            g_imageLoadedPath.clear();
            return;
        }

        std::wstring path;
        {
            AcquireSRWLockShared(&g_bgPathLock);
            path = g_bgImagePath;
            ReleaseSRWLockShared(&g_bgPathLock);
        }
        if (path.empty()) {
            return;
        }
        // 图没换就跳过；换了（磨砂 <-> 亚克力着色）就要重建 Source
        if (existing && path == g_imageLoadedPath) {
            return;
        }

        std::string raw = ReadRawBytes(path);
        if (raw.size() < 8) {
            Log(L"# blur raw missing");
            return;
        }
        int w = 0, h = 0;
        memcpy(&w, raw.data(), 4);
        memcpy(&h, raw.data() + 4, 4);
        if (w <= 0 || h <= 0 || w > 16384 || h > 2048) {
            Log(L"# blur raw bad size %dx%d", w, h);
            return;
        }
        size_t need = (size_t)w * (size_t)h * 4;
        if (raw.size() < 8 + need) {
            return;
        }

        Media::Imaging::WriteableBitmap wb(w, h);
        auto buffer = wb.PixelBuffer();
        auto access = buffer.as<::Windows::Storage::Streams::IBufferByteAccess>();
        uint8_t* dest = nullptr;
        if (FAILED(access->Buffer(&dest)) || dest == nullptr) {
            Log(L"# blur pixel buffer failed");
            return;
        }
        memcpy(dest, raw.data() + 8, need);

        if (existing) {
            existing.Source(wb);
            g_imageLoadedPath = path;
            Log(L"# blur image updated %dx%d", w, h);
            return;
        }
        Controls::Image image;
        image.Name(tag);
        image.Source(wb);
        image.Stretch(Media::Stretch::Fill);
        image.HorizontalAlignment(HorizontalAlignment::Stretch);
        image.VerticalAlignment(VerticalAlignment::Stretch);
        image.IsHitTestVisible(false);
        panel.Children().InsertAt(0, image);
        g_imageLoadedPath = path;
        Log(L"# blur image inserted %dx%d", w, h);
    } catch (...) {
        Log(L"# blur image insert failed");
    }
}
static void PaintBackground(DependencyObject const& node, bool restore, int& painted) {
    winrt::hstring cls;
    try {
        cls = winrt::get_class_name(node);
    } catch (...) {
        return;
    }

    if (EqualsA(cls, L"Windows.UI.Xaml.Shapes.Rectangle")) {
        try {
            auto rect = node.try_as<Shapes::Rectangle>();
            winrt::hstring name = rect.Name();
            bool isFill = EqualsA(name, L"BackgroundFill");
            bool isStroke = EqualsA(name, L"BackgroundStroke");
            if (isFill || isStroke) {
                wf::IInspectable& orig = isFill ? g_origFill : g_origStroke;
                if (restore) {
                    if (orig) {
                        rect.Fill(orig.try_as<Media::Brush>());
                    }
                    if (isFill) {
                        EnsureBackgroundImage(rect, true);
                    }
                } else {
                    if (!orig) {
                        orig = rect.Fill();
                    }
                    if (isFill && g_bgMode.load() == 4) {
                        wui::Color clear;
                        clear.A = 0;
                        clear.R = 0;
                        clear.G = 0;
                        clear.B = 0;
                        rect.Fill(Media::SolidColorBrush{clear});
                        EnsureBackgroundImage(rect, false);
                    } else {
                        rect.Fill(MakeBackgroundBrush());
                        if (isFill) {
                            EnsureBackgroundImage(rect, true);
                        }
                    }
                    painted++;
                }
            }
        } catch (...) {
        }
    }

    int childCount = 0;
    try {
        childCount = Media::VisualTreeHelper::GetChildrenCount(node);
    } catch (...) {
        return;
    }
    for (int i = 0; i < childCount; i++) {
        try {
            PaintBackground(Media::VisualTreeHelper::GetChild(node, i), restore, painted);
        } catch (...) {
        }
    }
}

static void ApplyBackground(com_ptr<Watcher> const& watcher, bool restore, int& painted) {
    // Walk up from the tray frame to the taskbar root and search down for the
    // background rectangles. The TaskbarBackground handle alone goes stale when
    // the shell rebuilds parts of the taskbar; the tray frame does not.
    InstanceHandle handle = g_frameHandle.load();
    if (handle == 0) {
        return;
    }
    wf::IInspectable obj{nullptr};
    try {
        obj = watcher->FromHandle(handle);
    } catch (...) {
        return;
    }
    auto fe = obj.try_as<FrameworkElement>();
    if (!fe) {
        return;
    }

    DependencyObject root = fe.as<DependencyObject>();
    for (int i = 0; i < 12; i++) {
        DependencyObject parent{nullptr};
        try {
            parent = Media::VisualTreeHelper::GetParent(root);
        } catch (...) {
            break;
        }
        if (!parent) {
            break;
        }
        root = parent;
    }
    PaintBackground(root, restore, painted);
}

static Media::Brush MakeColorBrush(uint32_t rgb) {
    wui::Color color;
    color.A = 255;
    color.R = (uint8_t)((rgb >> 16) & 0xFF);
    color.G = (uint8_t)((rgb >> 8) & 0xFF);
    color.B = (uint8_t)(rgb & 0xFF);
    return Media::SolidColorBrush{color};
}

static void ApplyPass(PVOID) {
    uint32_t clockRgb = g_clockRgb.load();
    uint32_t trayRgb = g_trayRgb.load();
    if (clockRgb == kNothingToDo && trayRgb == kNothingToDo) {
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
    state.brushClock = MakeColorBrush(clockRgb);
    state.brushTray = MakeColorBrush(trayRgb);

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
    bool bgDirty = false;
    if (g_bgMode.load() == 0) {
        if (g_bgPainted) {
            int bgPainted = 0;
            ApplyBackground(watcher, true, bgPainted);
            g_bgPainted = false;
            bgDirty = true;
        }
    } else {
        int bgPainted = 0;
        ApplyBackground(watcher, false, bgPainted);
        if (bgPainted > 0) {
            g_bgPainted = true;
            bgDirty = true;
        }
    }
    // 改底色也要写日志：托盘靠这行判断"取色模块有没有响应"
    if (g_lastApplied != clockRgb || bgDirty) {
        g_lastApplied = clockRgb;
        Log(L"# apply clock=%06X tray=%06X bg=%d painted=%d", clockRgb, trayRgb, g_bgMode.load(), state.painted);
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
    if (g_bgPainted) {
        int bgPainted = 0;
        ApplyBackground(watcher, true, bgPainted);
        g_bgPainted = false;
    }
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

    {
        uint32_t c = kNothingToDo, t2 = kNothingToDo;
        ReadColorFile(c, t2);
        g_clockRgb.store(c);
        g_trayRgb.store(t2);
    }
    {
        BgSpec spec = ReadBackgroundSpec();
        g_bgMode.store(spec.mode);
        g_bgArgb.store(spec.argb);
        AcquireSRWLockExclusive(&g_bgPathLock);
        g_bgImagePath = spec.imagePath;
        ReleaseSRWLockExclusive(&g_bgPathLock);
    }

    Log(L"# injecting, age=%llu", ProcessAgeSeconds());
    if (!RunFromWindowThread(tray, InjectTap, nullptr)) {
        Log(L"# RunFromWindowThread failed");
        return 0;
    }

    uint32_t lastColor = kNothingToDo;
    uint32_t lastTrayColor = kNothingToDo;
    DWORD lastBeat = GetTickCount();
    while (g_running) {
        Sleep(1000);

        // 心跳：让外部能区分"线程死了"和"只是没活干"
        if (GetTickCount() - lastBeat >= 30000) {
            lastBeat = GetTickCount();
            Log(L"# alive frame=%p dirty=%d", (void*)(uintptr_t)g_frameHandle.load(), (int)g_dirty.load());
        }

        // 任务栏窗口被重建（explorer 没重启）时重新找窗口并重挂 TAP，别直接退出
        if (!IsWindow(tray)) {
            HWND again = FindWindowW(L"Shell_TrayWnd", nullptr);
            if (!again) {
                continue;
            }
            Log(L"# tray window re-created old=%p new=%p", (void*)tray, (void*)again);
            tray = again;
            g_trayWnd = tray;
            if (!RunFromWindowThread(tray, InjectTap, nullptr)) {
                Log(L"# re-inject tap failed");
            }
            continue;
        }

        BgSpec spec = ReadBackgroundSpec();
        bool bgChanged = (spec.mode != g_bgMode.load() || spec.argb != g_bgArgb.load());
        AcquireSRWLockExclusive(&g_bgPathLock);
        if (g_bgImagePath != spec.imagePath) {
            g_bgImagePath = spec.imagePath;
            bgChanged = true;
        }
        ReleaseSRWLockExclusive(&g_bgPathLock);
        if (bgChanged) {
            g_bgMode.store(spec.mode);
            g_bgArgb.store(spec.argb);
            g_dirty.store(true);
        }

        uint32_t clockRgb = kNothingToDo, trayRgb = kNothingToDo;
        ReadColorFile(clockRgb, trayRgb);
        if (clockRgb != lastColor || trayRgb != lastTrayColor) {
            lastColor = clockRgb;
            lastTrayColor = trayRgb;
            g_clockRgb.store(clockRgb);
            g_trayRgb.store(trayRgb);
            g_lastApplied = kNothingToDo;
            g_dirty.store(true);
        }

        if (clockRgb == kNothingToDo && g_paintedAnything) {
            RunFromWindowThread(tray, RestorePass, nullptr);
            g_paintedAnything = false;
            lastColor = kNothingToDo;
        }

        if (g_dirty.exchange(false)) {
            RunFromWindowThread(tray, ApplyPass, nullptr);
        }
    }
    return 0;
}

// ---------------------------------------------------------------------------
// DLL entry
// ---------------------------------------------------------------------------

BOOL APIENTRY DllMain(HMODULE module, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(module);
        LogOpen();
        Log(L"# loaded pid=%u age=%llu", GetCurrentProcessId(), ProcessAgeSeconds());
        HANDLE thread = CreateThread(nullptr, 0, WorkerThread, nullptr, 0, nullptr);
        if (thread) {
            CloseHandle(thread);
        }
    }
    return TRUE;
}
