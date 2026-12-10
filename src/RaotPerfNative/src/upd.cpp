// Runs selected engine-called methods (such as CanvasScaler's canvas callback) only every Nth frame.
//
// Unity calls these through il2cpp_runtime_invoke, which jumps to MethodInfo::methodPointer. We point that field
// at a thunk that looks the MethodInfo up and calls the original at the requested rate. Direct calls from game
// code are not affected.
#include <windows.h>
#include <psapi.h>
#include <atomic>
#include <cstring>

void Log(const char* fmt, ...);

namespace {

typedef void* (*domain_get_t)();
typedef void** (*domain_get_assemblies_t)(void* domain, size_t* size);
typedef void* (*assembly_get_image_t)(void* assembly);
typedef void* (*class_from_name_t)(void* image, const char* ns, const char* name);
typedef const void* (*class_get_method_from_name_t)(void* klass, const char* name, int argsCount);
typedef void (*Method_t)(void* self, const void* mi);

struct Slot
{
    const void* mi = nullptr;
    void* orig = nullptr;
    std::atomic<int> every{0};
};

const int kMaxSlots = 16;
Slot g_slots[kMaxSlots];
std::atomic<int> g_slotCount{0};
std::atomic<unsigned> g_frame{0};

void Thunk(void* self, const void* mi)
{
    int n = g_slotCount.load();
    for (int i = 0; i < n; i++)
    {
        Slot& s = g_slots[i];
        if (s.mi != mi) continue;
        int every = s.every.load();
        if (every > 1 && g_frame.load() % (unsigned)every != 0) return;
        ((Method_t)s.orig)(self, mi);
        return;
    }
}

} // namespace

// Hooks the parameterless method ns.cls::method. Returns its slot (>= 0) or an error (< 0).
extern "C" __declspec(dllexport) int RaotPerf_ThrottleUpdate(const char* ns, const char* cls, const char* method)
{
    HMODULE ga = GetModuleHandleW(L"GameAssembly.dll");
    if (!ga) return -1;
    auto domain_get = (domain_get_t)GetProcAddress(ga, "il2cpp_domain_get");
    auto get_assemblies = (domain_get_assemblies_t)GetProcAddress(ga, "il2cpp_domain_get_assemblies");
    auto get_image = (assembly_get_image_t)GetProcAddress(ga, "il2cpp_assembly_get_image");
    auto from_name = (class_from_name_t)GetProcAddress(ga, "il2cpp_class_from_name");
    auto get_method = (class_get_method_from_name_t)GetProcAddress(ga, "il2cpp_class_get_method_from_name");
    if (!domain_get || !get_assemblies || !get_image || !from_name || !get_method) return -2;

    const void* mi = nullptr;
    size_t count = 0;
    void** assemblies = get_assemblies(domain_get(), &count);
    for (size_t i = 0; i < count && !mi; i++)
    {
        void* klass = from_name(get_image(assemblies[i]), ns, cls);
        if (klass) mi = get_method(klass, method, 0);
    }
    if (!mi)
    {
        Log("Update throttle: %s.%s::%s not found.", ns, cls, method);
        return -3;
    }
    for (int i = 0; i < g_slotCount.load(); i++)
        if (g_slots[i].mi == mi) return i;

    // Sanity check of the MethodInfo layout: [0] methodPointer (inside GameAssembly), [2] name.
    void** fields = (void**)mi;
    MODULEINFO info{};
    GetModuleInformation(GetCurrentProcess(), ga, &info, sizeof(info));
    uintptr_t lo = (uintptr_t)info.lpBaseOfDll, hi = lo + info.SizeOfImage;
    const char* name = (const char*)fields[2];
    if ((uintptr_t)fields[0] < lo || (uintptr_t)fields[0] >= hi || !name || IsBadReadPtr(name, strlen(method) + 1) || strcmp(name, method) != 0)
    {
        Log("Update throttle: %s.%s::%s has an unexpected MethodInfo layout, not hooked.", ns, cls, method);
        return -4;
    }
    int slot = g_slotCount.load();
    if (slot >= kMaxSlots) return -5;
    g_slots[slot].mi = mi;
    g_slots[slot].orig = fields[0];
    g_slotCount = slot + 1; // publish the slot before redirecting the call
    fields[0] = (void*)&Thunk;
    Log("Update throttle: %s.%s::%s hooked (slot %d).", ns, cls, method, slot);
    return slot;
}

// every: 0 or 1 = every frame, N = every Nth frame.
extern "C" __declspec(dllexport) void RaotPerf_SetThrottle(int slot, int every)
{
    if (slot >= 0 && slot < g_slotCount.load()) g_slots[slot].every = every;
}

// Called by the mod once per frame.
extern "C" __declspec(dllexport) void RaotPerf_FrameTick()
{
    g_frame++;
}
