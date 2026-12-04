// ==WindhawkMod==
// @id              taskbar-xaml-probe
// @name            Taskbar XAML Probe (dev)
// @description     Dumps taskbar XAML element types to a file. Does not modify anything.
// @version         0.1
// @author          ZhuSun
// @include         explorer.exe
// @architecture    x86-64
// @compilerOptions -lole32 -luuid
// ==/WindhawkMod==

// ==WindhawkModReadme==
/*
Development probe: injects XAML diagnostics into the taskbar UI thread, then
writes every reported element type/name to %TEMP%\taskbar-xaml-probe.txt.

It never changes a property, so it is safe to enable/disable while explorer is
running. Purpose: find the real class names of tray icons on this Windows build.
*/
// ==/WindhawkModReadme==

#include <initguid.h>
#include <windows.h>
#include <ocidl.h>
#include <unknwn.h>
#include <xamlom.h>

#include <atomic>
#include <string>
#include <unordered_map>
#include <unordered_set>

// ---------------------------------------------------------------------------
// logging helpers
// ---------------------------------------------------------------------------

static HANDLE g_logFile = INVALID_HANDLE_VALUE;
static CRITICAL_SECTION g_logLock;
static std::unordered_set<std::wstring> g_seenKeys;
static std::unordered_map<InstanceHandle, std::wstring> g_handleTypes;
static volatile LONG g_lines = 0;
static volatile LONG g_adds = 0;
static volatile LONG g_removes = 0;

static void LogOpen() {
    WCHAR tempPath[MAX_PATH];
    DWORD n = GetTempPathW(MAX_PATH, tempPath);
    if (!n || n >= MAX_PATH) {
        return;
    }
    WCHAR filePath[MAX_PATH];
    wsprintfW(filePath, L"%staskbar-xaml-probe.txt", tempPath);
    DeleteFileW(filePath);
    g_logFile = CreateFileW(filePath, FILE_APPEND_DATA,
                            FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                            OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    InitializeCriticalSection(&g_logLock);
}

static void LogLine(PCWSTR fmt, ...) {
    if (g_logFile == INVALID_HANDLE_VALUE) {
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
    EnterCriticalSection(&g_logLock);
    DWORD written = 0;
    WriteFile(g_logFile, buf, (DWORD)len * sizeof(WCHAR), &written, nullptr);
    WriteFile(g_logFile, L"\r\n", 2 * sizeof(WCHAR), &written, nullptr);
    LeaveCriticalSection(&g_logLock);
}

// ---------------------------------------------------------------------------
// visual tree watcher
// ---------------------------------------------------------------------------

class Watcher : public IVisualTreeServiceCallback2 {
   public:
    explicit Watcher(IVisualTreeService3* service) : service_(service) {
        if (service_) {
            service_->AddRef();
        }
    }

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
        if (!ppv) {
            return E_POINTER;
        }
        if (riid == IID_IUnknown || riid == __uuidof(IVisualTreeServiceCallback2)) {
            *ppv = static_cast<IVisualTreeServiceCallback2*>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }

    ULONG STDMETHODCALLTYPE AddRef() override { return (ULONG)InterlockedIncrement(&ref_); }

    ULONG STDMETHODCALLTYPE Release() override {
        LONG r = InterlockedDecrement(&ref_);
        if (r == 0) {
            delete this;
        }
        return (ULONG)r;
    }

    HRESULT STDMETHODCALLTYPE OnVisualTreeChange(ParentChildRelation relation,
                                                 VisualElement element,
                                                 VisualMutationType mutationType) override {
        Handle(relation, element, mutationType);
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE OnElementStateChanged(InstanceHandle,
                                                    VisualElementState,
                                                    LPCWSTR) noexcept override {
        return S_OK;
    }

    void Unadvise() {
        if (service_) {
            service_->UnadviseVisualTreeChange(this);
        }
    }

    IVisualTreeService3* service() const { return service_; }

   private:
    void Handle(ParentChildRelation relation, VisualElement element, VisualMutationType mutationType) {
        std::wstring type = element.Type ? element.Type : L"<null>";
        std::wstring name = element.Name ? element.Name : L"";

        if (mutationType == Remove) {
            InterlockedIncrement(&g_removes);
            return;
        }

        InterlockedIncrement(&g_adds);

        // Remember handle -> type so parents can be labelled.
        std::wstring parentType;
        {
            EnterCriticalSection(&g_logLock);
            g_handleTypes[element.Handle] = type;
            auto it = g_handleTypes.find(relation.Parent);
            if (it != g_handleTypes.end()) {
                parentType = it->second;
            }
            LeaveCriticalSection(&g_logLock);
        }

        std::wstring key = type;
        key += L'|';
        key += name;

        bool firstSeen = false;
        {
            EnterCriticalSection(&g_logLock);
            firstSeen = g_seenKeys.insert(key).second;
            LeaveCriticalSection(&g_logLock);
        }

        if (firstSeen && g_lines < 4000) {
            InterlockedIncrement(&g_lines);
            if (parentType.empty()) {
                LogLine(L"%s | name=%s | parent=?", type.c_str(), name.c_str());
            } else {
                LogLine(L"%s | name=%s | parent=%s", type.c_str(), name.c_str(), parentType.c_str());
            }
        }
    }

    LONG ref_ = 1;
    IVisualTreeService3* service_ = nullptr;
};

static Watcher* g_watcher = nullptr;
static SRWLOCK g_watcherLock = SRWLOCK_INIT;

static void ExchangeWatcher(Watcher* newWatcher) {
    AcquireSRWLockExclusive(&g_watcherLock);
    Watcher* old = g_watcher;
    g_watcher = newWatcher;
    ReleaseSRWLockExclusive(&g_watcherLock);
    if (old) {
        old->Unadvise();
        old->Release();
    }
}

// ---------------------------------------------------------------------------
// TAP (XAML diagnostics) plumbing
// ---------------------------------------------------------------------------

// {7E4B6F2B-0A1D-4A55-9C3D-1B2E9F0A7C11}
static const CLSID CLSID_TaskbarProbeTAP = {0x7e4b6f2b, 0x0a1d, 0x4a55,
                                            {0x9c, 0x3d, 0x1b, 0x2e, 0x9f, 0x0a, 0x7c, 0x11}};

static std::atomic<bool> g_injecting{false};

class Tap : public IObjectWithSite {
   public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
        if (!ppv) {
            return E_POINTER;
        }
        if (riid == IID_IUnknown || riid == IID_IObjectWithSite) {
            *ppv = static_cast<IObjectWithSite*>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }

    ULONG STDMETHODCALLTYPE AddRef() override { return (ULONG)InterlockedIncrement(&ref_); }

    ULONG STDMETHODCALLTYPE Release() override {
        LONG r = InterlockedDecrement(&ref_);
        if (r == 0) {
            delete this;
        }
        return (ULONG)r;
    }

    HRESULT STDMETHODCALLTYPE SetSite(IUnknown* site) override {
        LogLine(L"# SetSite(%p)", site);

        ExchangeWatcher(nullptr);

        if (!site) {
            return S_OK;
        }

        IVisualTreeService3* service = nullptr;
        HRESULT hr = site->QueryInterface(__uuidof(IVisualTreeService3), (void**)&service);
        if (FAILED(hr) || !service) {
            LogLine(L"# QI IVisualTreeService3 failed %08X", hr);
            return S_OK;
        }

        auto* watcher = new Watcher(service);
        service->Release();
        watcher->AddRef();  // reference held by the advise thread
        g_watcher = watcher;

        HANDLE thread = CreateThread(
            nullptr, 0,
            [](LPVOID param) -> DWORD {
                auto* w = static_cast<Watcher*>(param);
                HRESULT hr = w->service()->AdviseVisualTreeChange(w);
                LogLine(L"# AdviseVisualTreeChange -> %08X", hr);
                w->Release();
                return 0;
            },
            watcher, 0, nullptr);
        if (thread) {
            CloseHandle(thread);
        } else {
            watcher->Release();
            LogLine(L"# CreateThread failed");
        }

        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE GetSite(REFIID, void** ppvSite) noexcept override {
        if (ppvSite) {
            *ppvSite = nullptr;
        }
        return E_NOTIMPL;
    }

   private:
    LONG ref_ = 1;
};

class TapFactory : public IClassFactory {
   public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
        if (!ppv) {
            return E_POINTER;
        }
        if (riid == IID_IUnknown || riid == IID_IClassFactory) {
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
        auto* tap = new Tap();
        HRESULT hr = tap->QueryInterface(riid, ppv);
        tap->Release();
        return hr;
    }

    HRESULT STDMETHODCALLTYPE LockServer(BOOL) noexcept override { return S_OK; }
};

extern "C" __declspec(dllexport) HRESULT __stdcall DllGetClassObject(REFCLSID rclsid, REFIID riid, LPVOID* ppv) {
    if (!ppv) {
        return E_POINTER;
    }
    if (rclsid != CLSID_TaskbarProbeTAP) {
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
    if (!GetModuleHandleEx(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                               GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           reinterpret_cast<LPCWSTR>(&GetCurrentModuleHandle), &module)) {
        return nullptr;
    }
    return module;
}

using RunFromWindowThreadProc_t = void(WINAPI*)(PVOID parameter);

static bool RunFromWindowThread(HWND hWnd, RunFromWindowThreadProc_t proc, PVOID procParam) {
    static const UINT runFromWindowThreadRegisteredMsg =
        RegisterWindowMessage(L"Windhawk_RunFromWindowThread_" WH_MOD_ID);

    struct RUN_FROM_WINDOW_THREAD_PARAM {
        RunFromWindowThreadProc_t proc;
        PVOID procParam;
    };

    DWORD dwThreadId = GetWindowThreadProcessId(hWnd, nullptr);
    if (dwThreadId == 0) {
        return false;
    }

    if (dwThreadId == GetCurrentThreadId()) {
        proc(procParam);
        return true;
    }

    HHOOK hook = SetWindowsHookEx(
        WH_CALLWNDPROC,
        [](int nCode, WPARAM wParam, LPARAM lParam) -> LRESULT {
            if (nCode == HC_ACTION) {
                const CWPSTRUCT* cwp = (const CWPSTRUCT*)lParam;
                if (cwp->message == runFromWindowThreadRegisteredMsg) {
                    RUN_FROM_WINDOW_THREAD_PARAM* param = (RUN_FROM_WINDOW_THREAD_PARAM*)cwp->lParam;
                    param->proc(param->procParam);
                }
            }
            return CallNextHookEx(nullptr, nCode, wParam, lParam);
        },
        nullptr, dwThreadId);
    if (!hook) {
        return false;
    }

    RUN_FROM_WINDOW_THREAD_PARAM param;
    param.proc = proc;
    param.procParam = procParam;
    SendMessage(hWnd, runFromWindowThreadRegisteredMsg, 0, (LPARAM)&param);

    UnhookWindowsHookEx(hook);
    return true;
}

using PFN_INITIALIZE_XAML_DIAGNOSTICS_EX = decltype(&InitializeXamlDiagnosticsEx);

static void InjectTap(PVOID) {
    HMODULE module = GetCurrentModuleHandle();
    if (!module) {
        LogLine(L"# no module");
        return;
    }

    WCHAR location[MAX_PATH];
    if (!GetModuleFileNameW(module, location, ARRAYSIZE(location))) {
        LogLine(L"# no module path");
        return;
    }

    HMODULE wux = LoadLibraryExW(L"Windows.UI.Xaml.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!wux) {
        LogLine(L"# Windows.UI.Xaml.dll not found");
        return;
    }

    auto ixde = reinterpret_cast<PFN_INITIALIZE_XAML_DIAGNOSTICS_EX>(
        GetProcAddress(wux, "InitializeXamlDiagnosticsEx"));
    if (!ixde) {
        LogLine(L"# InitializeXamlDiagnosticsEx not found");
        return;
    }

    g_injecting = true;
    HRESULT hr = E_FAIL;
    int attempts = 0;
    for (int i = 0; i < 10000; i++) {
        WCHAR connectionName[128];
        wsprintfW(connectionName, L"VisualDiagConnection%d", i + 1);
        hr = ixde(connectionName, GetCurrentProcessId(), L"", location, CLSID_TaskbarProbeTAP, nullptr);
        attempts++;
        if (hr != HRESULT_FROM_WIN32(ERROR_NOT_FOUND)) {
            break;
        }
    }
    g_injecting = false;

    LogLine(L"# Inject -> %08X (attempts=%d)", hr, attempts);
}

// ---------------------------------------------------------------------------
// process age helper + worker thread
// ---------------------------------------------------------------------------

static ULONGLONG FileTimeToU64(const FILETIME& ft) {
    ULARGE_INTEGER v;
    v.LowPart = ft.dwLowDateTime;
    v.HighPart = ft.dwHighDateTime;
    return v.QuadPart;
}

static ULONGLONG ProcessAgeSeconds() {
    FILETIME creation, exitTime, kernel, user;
    if (!GetProcessTimes(GetCurrentProcess(), &creation, &exitTime, &kernel, &user)) {
        return 0;
    }
    FILETIME nowFt;
    GetSystemTimeAsFileTime(&nowFt);
    ULONGLONG created = FileTimeToU64(creation);
    ULONGLONG now = FileTimeToU64(nowFt);
    if (now <= created) {
        return 0;
    }
    return (now - created) / 10000000ULL;
}

// Crash-loop breaker: the marker is written just before touching XAML and is
// removed on a clean unload. If explorer dies while the marker is fresh, the
// next explorer start refuses to inject, so a bad build cannot crash-loop.
static void CooldownPath(WCHAR* path, int cch) {
    WCHAR tempPath[MAX_PATH];
    DWORD n = GetTempPathW(MAX_PATH, tempPath);
    if (!n || n >= MAX_PATH) {
        path[0] = 0;
        return;
    }
    wcsncpy(path, tempPath, cch - 1);
    path[cch - 1] = 0;
    wcsncat(path, L"taskbar-xaml-probe.cooldown", cch - wcslen(path) - 1);
}

static bool InCooldown() {
    WCHAR path[MAX_PATH];
    CooldownPath(path, MAX_PATH);
    if (!path[0]) {
        return false;
    }
    WIN32_FILE_ATTRIBUTE_DATA fad;
    if (!GetFileAttributesExW(path, GetFileExInfoStandard, &fad)) {
        return false;
    }
    FILETIME nowFt;
    GetSystemTimeAsFileTime(&nowFt);
    ULONGLONG age = (FileTimeToU64(nowFt) - FileTimeToU64(fad.ftLastWriteTime)) / 10000000ULL;
    return age < 600;
}

static void WriteCooldown() {
    WCHAR path[MAX_PATH];
    CooldownPath(path, MAX_PATH);
    if (!path[0]) {
        return;
    }
    HANDLE h = CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, CREATE_ALWAYS,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        DWORD stamp = (DWORD)g_lines;
        WriteFile(h, &stamp, sizeof(stamp), &written, nullptr);
        CloseHandle(h);
    }
}

static void ClearCooldown() {
    WCHAR path[MAX_PATH];
    CooldownPath(path, MAX_PATH);
    if (path[0]) {
        DeleteFileW(path);
    }
}

static DWORD WINAPI WorkerThread(LPVOID) {
    LogLine(L"# worker start pid=%u age=%llu", GetCurrentProcessId(), ProcessAgeSeconds());

    if (InCooldown()) {
        LogLine(L"# cooldown marker is fresh, not injecting");
        return 0;
    }

    // Never touch XAML while explorer is still building the taskbar.
    for (int i = 0; i < 120; i++) {
        if (ProcessAgeSeconds() >= 15) {
            break;
        }
        Sleep(1000);
    }

    HWND tray = nullptr;
    for (int i = 0; i < 120 && !tray; i++) {
        tray = FindWindowW(L"Shell_TrayWnd", nullptr);
        if (!tray) {
            Sleep(1000);
        }
    }
    if (!tray) {
        LogLine(L"# no Shell_TrayWnd");
        return 0;
    }

    LogLine(L"# injecting on tray=%p age=%llu", tray, ProcessAgeSeconds());
    WriteCooldown();
    Sleep(2000);
    if (!RunFromWindowThread(tray, InjectTap, nullptr)) {
        LogLine(L"# RunFromWindowThread failed");
    }

    Sleep(5000);
    LogLine(L"# done adds=%d removes=%d uniq=%d", g_adds, g_removes, (int)g_seenKeys.size());
    return 0;
}

// ---------------------------------------------------------------------------
// composition diagnostics guard (heap corruption insurance)
// ---------------------------------------------------------------------------

static thread_local bool g_reportCompositionDiagAsDisabled;

using RegOpenKeyExW_t = decltype(&RegOpenKeyExW);
static RegOpenKeyExW_t RegOpenKeyExW_Original;

static LSTATUS WINAPI RegOpenKeyExW_Hook(HKEY hKey, LPCWSTR lpSubKey, DWORD ulOptions, REGSAM samDesired,
                                         PHKEY phkResult) {
    LSTATUS result = RegOpenKeyExW_Original(hKey, lpSubKey, ulOptions, samDesired, phkResult);
    if (result == ERROR_SUCCESS || !g_reportCompositionDiagAsDisabled || hKey != HKEY_LOCAL_MACHINE ||
        !lpSubKey || _wcsicmp(lpSubKey, L"Software\\Microsoft\\XAML\\Debug") != 0) {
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
// mod entry points
// ---------------------------------------------------------------------------

BOOL Wh_ModInit() {
    LogOpen();
    LogLine(L"# init pid=%u age=%llu", GetCurrentProcessId(), ProcessAgeSeconds());

    HMODULE kernelBase = GetModuleHandleW(L"kernelbase.dll");
    if (kernelBase) {
        auto pRegOpenKeyExW = (RegOpenKeyExW_t)GetProcAddress(kernelBase, "RegOpenKeyExW");
        auto pRegQueryValueExW = (RegQueryValueExW_t)GetProcAddress(kernelBase, "RegQueryValueExW");
        if (pRegOpenKeyExW) {
            Wh_SetFunctionHook((void*)pRegOpenKeyExW, (void*)RegOpenKeyExW_Hook, (void**)&RegOpenKeyExW_Original);
        }
        if (pRegQueryValueExW) {
            Wh_SetFunctionHook((void*)pRegQueryValueExW, (void*)RegQueryValueExW_Hook,
                               (void**)&RegQueryValueExW_Original);
        }
    }

    return TRUE;
}

void Wh_ModAfterInit() {
    LogLine(L"# after-init");
    HANDLE thread = CreateThread(nullptr, 0, WorkerThread, nullptr, 0, nullptr);
    if (thread) {
        CloseHandle(thread);
    }
}

void Wh_ModBeforeUninit() {
    LogLine(L"# before-uninit");
}

void Wh_ModUninit() {
    ExchangeWatcher(nullptr);
    LogLine(L"# uninit adds=%d removes=%d uniq=%d", g_adds, g_removes, (int)g_seenKeys.size());
    ClearCooldown();
    if (g_logFile != INVALID_HANDLE_VALUE) {
        CloseHandle(g_logFile);
        g_logFile = INVALID_HANDLE_VALUE;
    }
}
