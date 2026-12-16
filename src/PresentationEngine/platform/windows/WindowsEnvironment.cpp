#include "platform/windows/WindowsEnvironment.hpp"
#include "platform/windows/WinUtil.hpp"

#include <windows.h>

namespace bps::platform {
namespace {
std::string RegistryString(HKEY root, const char* subKey, const char* value) {
    char buf[1024] = {0};
    DWORD size = sizeof(buf);
    DWORD type = 0;
    if (RegGetValueA(root, subKey, value, RRF_RT_REG_SZ, &type, buf, &size) != ERROR_SUCCESS)
        return {};
    return buf;
}

struct RawOsVersion {
    DWORD major = 0;
    DWORD minor = 0;
    DWORD build = 0;
    bool ok = false;
};

RawOsVersion QueryOsVersion() {
    using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
    static auto fn = win::ProcAddress<RtlGetVersionFn>(
        GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion");
    RawOsVersion out;
    if (!fn) return out;
    OSVERSIONINFOW ovi{};
    ovi.dwOSVersionInfoSize = sizeof(ovi);
    if (fn(&ovi) != 0) return out;
    out.major = ovi.dwMajorVersion;
    out.minor = ovi.dwMinorVersion;
    out.build = ovi.dwBuildNumber;
    out.ok = true;
    return out;
}

std::string OsVersionString(const RawOsVersion& v) {
    if (!v.ok) return {};
    return std::to_string(v.major) + "." + std::to_string(v.minor) + "." + std::to_string(v.build);
}

std::string FriendlyOsName(const RawOsVersion& v) {
    if (!v.ok) return "Windows";
    if (v.major == 10 && v.minor == 0)
        return v.build >= 22000 ? "Windows 11" : "Windows 10";
    return "Windows";   // pre-Win10 or a future major bump — don't fabricate a name
}

} // namespace

// ONLY WHAT Qt CANNOT SAY. QtEnvironment (QtComposed.cpp) wraps this and answers the OS name/version,
// architecture, host name, user, locale, time zone and core count itself from QSysInfo / QLocale /
// QTimeZone (Qt Core: no window needed). The Win32 reads of those were removed in the Qt 6.12 migration;
// what is left is the OS build id, the CPU model, the GPU that renders and the installed RAM.
EnvironmentInfo WindowsEnvironment::Current() const {
    EnvironmentInfo info;
    const RawOsVersion raw = QueryOsVersion();
    info.osName = FriendlyOsName(raw);
    info.osVersion = OsVersionString(raw);
    info.buildNumber = info.osVersion;

    info.cpuModel = RegistryString(
        HKEY_LOCAL_MACHINE,
        "HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", "ProcessorNameString");
    // The GPU until Qt's renderer names the one that draws (QtEnvironment::SetRendererGpuName): DXGI's strongest
    // adapter. DXGI also lists every hardware adapter, so the encoder check sees the Intel AND the NVIDIA chip of
    // a hybrid laptop. (The VRAM figure stays DXGI's: Qt does not report memory.)
    if (const auto& gpu = win::PrimaryGpu(); !gpu.name.empty()) info.gpuName = gpu.name;
    for (const auto& adapter : win::HardwareAdapters())
        if (!adapter.name.empty()) info.gpuNames.push_back(adapter.name);

    MEMORYSTATUSEX ms{};
    ms.dwLength = sizeof(ms);
    if (GlobalMemoryStatusEx(&ms)) info.totalRamBytes = ms.ullTotalPhys;
    return info;
}
} // namespace bps::platform
