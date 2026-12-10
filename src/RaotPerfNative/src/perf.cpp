// Window message filter and raw mouse input merging for the game window.
#include <windows.h>
#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <share.h>
#include <string>

static std::mutex g_logMx;
static FILE* g_log = nullptr;

// Writes to RaotPerf_native.log next to raot.exe.
void Log(const char* fmt, ...)
{
    std::lock_guard<std::mutex> lk(g_logMx);
    if (!g_log)
    {
        wchar_t exe[MAX_PATH]{};
        GetModuleFileNameW(nullptr, exe, MAX_PATH);
        std::wstring p(exe);
        p = p.substr(0, p.find_last_of(L"\\/") + 1) + L"RaotPerf_native.log";
        g_log = _wfsopen(p.c_str(), L"w", _SH_DENYNO);
        if (!g_log) return;
    }
    SYSTEMTIME t;
    GetLocalTime(&t);
    fprintf(g_log, "[%02d:%02d:%02d.%03d] ", t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
    va_list a;
    va_start(a, fmt);
    vfprintf(g_log, fmt, a);
    va_end(a);
    fputc('\n', g_log);
    fflush(g_log);
}

namespace {

LARGE_INTEGER g_qpf{};

LONGLONG Now()
{
    if (g_qpf.QuadPart == 0) QueryPerformanceFrequency(&g_qpf);
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return t.QuadPart;
}

WNDPROC g_origWndProc = nullptr;
HWND g_hookedWnd = nullptr;

// Filter state, set from the mod every frame.
std::atomic<bool> g_filterSetCursor{false}, g_filterMouseMove{false};
std::atomic<bool> g_cursorHidden{false}, g_cursorLocked{false};
std::atomic<LONGLONG> g_lastMouseMove{0};

// Raw input merging. While the cursor is hidden and locked, a pure movement message is held back if more raw
// input is already queued and the previous one was delivered less than 1/rate seconds ago. Its movement is
// added to the next delivered message (via our GetRawInputData import hook), so nothing is lost or delayed.
typedef UINT(WINAPI* GetRawInputData_t)(HRAWINPUT, UINT, LPVOID, PUINT, UINT);
GetRawInputData_t o_GetRawInputData = nullptr;
std::atomic<int> g_mergeRate{0};
std::atomic<bool> g_mergeBroken{false};
std::atomic<unsigned> g_addApplied{0};
HRAWINPUT g_addHandle = nullptr;
LONG g_addX = 0, g_addY = 0, g_accX = 0, g_accY = 0;
LONGLONG g_lastDeliver = 0;

UINT WINAPI HookGetRawInputData(HRAWINPUT h, UINT cmd, LPVOID data, PUINT size, UINT headerSize)
{
    UINT r = o_GetRawInputData(h, cmd, data, size, headerSize);
    if (data && cmd == RID_INPUT && h && h == g_addHandle && r != (UINT)-1 && r >= sizeof(RAWINPUTHEADER) + sizeof(RAWMOUSE))
    {
        RAWINPUT* ri = (RAWINPUT*)data;
        if (ri->header.dwType == RIM_TYPEMOUSE && !(ri->data.mouse.usFlags & MOUSE_MOVE_ABSOLUTE))
        {
            ri->data.mouse.lLastX += g_addX;
            ri->data.mouse.lLastY += g_addY;
            g_addApplied++;
        }
    }
    return r;
}

LRESULT CALLBACK HookWndProc(HWND h, UINT m, WPARAM w, LPARAM l)
{
    bool playing = g_cursorHidden.load() && g_cursorLocked.load();
    bool addSet = false;
    unsigned appliedBefore = 0;

    if (m == WM_INPUT && playing && o_GetRawInputData && g_mergeRate.load() > 0 && !g_mergeBroken.load())
    {
        alignas(8) BYTE buf[256];
        UINT sz = sizeof(buf);
        UINT got = o_GetRawInputData((HRAWINPUT)l, RID_INPUT, buf, &sz, sizeof(RAWINPUTHEADER));
        RAWINPUT* ri = (RAWINPUT*)buf;
        if (got != (UINT)-1 && got >= sizeof(RAWINPUTHEADER) + sizeof(RAWMOUSE) && ri->header.dwType == RIM_TYPEMOUSE)
        {
            RAWMOUSE& rm = ri->data.mouse;
            bool relative = (rm.usFlags & MOUSE_MOVE_ABSOLUTE) == 0;
            LONGLONG now = Now();
            LONGLONG minGap = g_qpf.QuadPart / g_mergeRate.load();
            if (relative && rm.usButtonFlags == 0 && now - g_lastDeliver < minGap && (HIWORD(GetQueueStatus(QS_RAWINPUT)) & QS_RAWINPUT))
            {
                g_accX += rm.lLastX;
                g_accY += rm.lLastY;
                return DefWindowProcW(h, m, w, l); // DefWindowProc must still clean up RIM_INPUT
            }
            if (relative && (g_accX || g_accY))
            {
                g_addHandle = (HRAWINPUT)l;
                g_addX = g_accX;
                g_addY = g_accY;
                g_accX = g_accY = 0;
                addSet = true;
                appliedBefore = g_addApplied.load();
            }
            g_lastDeliver = now;
        }
    }

    // The cursor is hidden: Unity's SetCursor call on every WM_SETCURSOR is wasted work.
    if (m == WM_SETCURSOR && g_filterSetCursor.load() && g_cursorHidden.load() && LOWORD(l) == HTCLIENT)
        return TRUE;

    // The cursor is locked and the camera reads raw input: pass at most 10 WM_MOUSEMOVE per second.
    if (m == WM_MOUSEMOVE && playing && g_filterMouseMove.load())
    {
        LONGLONG now = Now();
        if (now - g_lastMouseMove.load() < g_qpf.QuadPart / 10) return 0;
        g_lastMouseMove = now;
    }

    LRESULT r = CallWindowProcW(g_origWndProc, h, m, w, l);

    if (addSet)
    {
        g_addHandle = nullptr;
        // If Unity did not read the message through our hook, merging would lose movement: turn it off for good.
        if (g_addApplied.load() == appliedBefore && !g_mergeBroken.exchange(true))
            Log("Raw input merging turned OFF: Unity did not read the data through the hook (to avoid losing movement).");
    }
    return r;
}

void** FindIatSlot(HMODULE mod, const char* dll, const char* func)
{
    BYTE* base = (BYTE*)mod;
    auto dos = (IMAGE_DOS_HEADER*)base;
    auto nt = (IMAGE_NT_HEADERS*)(base + dos->e_lfanew);
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (!dir.VirtualAddress) return nullptr;
    for (auto imp = (IMAGE_IMPORT_DESCRIPTOR*)(base + dir.VirtualAddress); imp->Name; imp++)
    {
        if (_stricmp((const char*)(base + imp->Name), dll) != 0 || !imp->OriginalFirstThunk) continue;
        auto names = (IMAGE_THUNK_DATA*)(base + imp->OriginalFirstThunk);
        auto slots = (IMAGE_THUNK_DATA*)(base + imp->FirstThunk);
        for (; names->u1.AddressOfData; names++, slots++)
        {
            if (IMAGE_SNAP_BY_ORDINAL(names->u1.Ordinal)) continue;
            auto ibn = (IMAGE_IMPORT_BY_NAME*)(base + names->u1.AddressOfData);
            if (strcmp((const char*)ibn->Name, func) == 0) return (void**)&slots->u1.Function;
        }
    }
    return nullptr;
}

BOOL CALLBACK FindUnityWnd(HWND h, LPARAM out)
{
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    if (pid != GetCurrentProcessId() || !IsWindowVisible(h) || GetWindow(h, GW_OWNER)) return TRUE;
    wchar_t cls[64];
    GetClassNameW(h, cls, 64);
    if (wcscmp(cls, L"UnityWndClass") != 0) return TRUE;
    *(HWND*)out = h;
    return FALSE;
}

} // namespace

extern "C" __declspec(dllexport) void* RaotPerf_GetGameHwnd()
{
    HWND h = nullptr;
    EnumWindows(FindUnityWnd, (LPARAM)&h);
    return (void*)h;
}

// Must be called from the main thread. Returns 1 when the hook is in place.
extern "C" __declspec(dllexport) int RaotPerf_HookWndProc(void* hwnd)
{
    HWND h = (HWND)hwnd;
    if (!h || !IsWindow(h)) return -1;
    if (g_hookedWnd == h) return 1;
    WNDPROC old = (WNDPROC)SetWindowLongPtrW(h, GWLP_WNDPROC, (LONG_PTR)HookWndProc);
    if (!old)
    {
        Log("Could not hook the window (%lu).", GetLastError());
        return -2;
    }
    g_origWndProc = old;
    g_hookedWnd = h;
    Log("Window message hook installed: hwnd %p, previous handler %p.", (void*)h, (void*)old);
    return 1;
}

// filter: bit0 WM_SETCURSOR, bit1 WM_MOUSEMOVE. cursor: bit0 hidden, bit1 locked.
extern "C" __declspec(dllexport) void RaotPerf_SetMsgFilter(int filter, int cursor)
{
    g_filterSetCursor = (filter & 1) != 0;
    g_filterMouseMove = (filter & 2) != 0;
    g_cursorHidden = (cursor & 1) != 0;
    g_cursorLocked = (cursor & 2) != 0;
    if (!g_cursorHidden || !g_cursorLocked) g_accX = g_accY = 0;
}

// rate: raw mouse messages per second passed to the game while playing (0 = off).
// Returns 1 when active, 0 when off, < 0 on error.
extern "C" __declspec(dllexport) int RaotPerf_SetInputMerge(int rate)
{
    if (rate <= 0)
    {
        g_mergeRate = 0;
        g_accX = g_accY = 0;
        return 0;
    }
    if (!o_GetRawInputData)
    {
        HMODULE up = GetModuleHandleW(L"UnityPlayer.dll");
        if (!up) return -1;
        void** slot = FindIatSlot(up, "USER32.dll", "GetRawInputData");
        if (!slot)
        {
            Log("Raw input merging: GetRawInputData import not found in UnityPlayer.dll.");
            return -2;
        }
        DWORD old;
        if (!VirtualProtect(slot, sizeof(void*), PAGE_READWRITE, &old)) return -3;
        o_GetRawInputData = (GetRawInputData_t)*slot;
        *slot = (void*)&HookGetRawInputData;
        VirtualProtect(slot, sizeof(void*), old, &old);
        Log("Raw input merging: GetRawInputData hook installed.");
    }
    if (g_mergeBroken.load()) return -4;
    g_mergeRate = rate;
    return 1;
}

BOOL APIENTRY DllMain(HMODULE h, DWORD reason, LPVOID)
{
    if (reason == DLL_PROCESS_ATTACH) DisableThreadLibraryCalls(h);
    return TRUE;
}
