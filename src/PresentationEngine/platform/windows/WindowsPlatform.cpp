#include "platform/windows/WindowsPlatform.hpp"
#include "platform/windows/WinUtil.hpp"

#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <pdh.h>
// PDH_MORE_DATA (the "buffer too small" result PdhGetFormattedCounterArrayW's
// size probe returns) lives in pdhmsg.h — pdh.h alone does not define it.
#include <pdhmsg.h>
#include <tlhelp32.h>
#include <psapi.h>
#include <dwmapi.h>

#include <map>
#include <mutex>
#include <set>
#include <string>
#include <sstream>
#include <vector>

namespace bps::platform {
namespace {
// ---------------------------------------------------------------------------
// Live health counters (PDH)
// ---------------------------------------------------------------------------
class HealthCounters {
public:
    struct Values {
        double gpuPct = -1.0;
        double cpuPerfPct = -1.0;
        double cpuTempC = -1.0;
    };

    Values Read()
    {
        Values v;
        std::lock_guard<std::mutex> lock(mutex_);
        if (!Ensure())
            return v;
        if (PdhCollectQueryData(query_) != ERROR_SUCCESS)
            return v;
        if (gpu_) {
            const double gpuValue = OwnGpu(gpu_);
            if (gpuValue >= 0.0)
                v.gpuPct = Clamp(gpuValue, 0.0, 100.0);
        }
        if (perf_)
            v.cpuPerfPct = Single(perf_);
        if (temp_) {
            const double kelvin = Max(temp_);
            // ACPI reports Kelvin; anything outside a plausible range is noise.
            if (kelvin > 200.0 && kelvin < 400.0)
                v.cpuTempC = kelvin - 273.15;
        }
        return v;
    }

private:
    bool Ensure()
    {
        if (ready_)
            return true;
        if (failed_)
            return false;
        if (PdhOpenQueryW(nullptr, 0, &query_) != ERROR_SUCCESS) {
            failed_ = true;
            return false;
        }
        // English counter names, regardless of the UI language.
        gpu_ = Add(L"\\GPU Engine(*)\\Utilization Percentage");
        perf_ = Add(L"\\Processor Information(_Total)\\% Processor Performance");
        temp_ = Add(L"\\Thermal Zone Information(*)\\Temperature");
        if (!gpu_ && !perf_ && !temp_) {
            PdhCloseQuery(query_);
            query_ = nullptr;
            failed_ = true;
            return false;
        }
        PdhCollectQueryData(query_);   // baseline for the rate counters
        ready_ = true;
        return true;
    }

    PDH_HCOUNTER Add(const wchar_t *path)
    {
        PDH_HCOUNTER h = nullptr;
        return PdhAddEnglishCounterW(query_, path, 0, &h) == ERROR_SUCCESS ? h : nullptr;
    }

    static double Clamp(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }

    // A wildcard counter's instances (GPU Engine: one per active engine;
    // thermal zones: one per zone).
    template <typename Fn>
    void ForEach(PDH_HCOUNTER counter, Fn fn)   // fn(value, instanceName)
    {
        DWORD size = 0;
        DWORD type = 0;
        if (PdhGetFormattedCounterArrayW(counter, PDH_FMT_DOUBLE, &size, &type, nullptr)
                != static_cast<PDH_STATUS>(PDH_MORE_DATA) || size == 0)
            return;
        std::vector<BYTE> buf(size);
        auto *items = reinterpret_cast<PDH_FMT_COUNTERVALUE_ITEM_W *>(buf.data());
        if (PdhGetFormattedCounterArrayW(counter, PDH_FMT_DOUBLE, &size, &type, items) != ERROR_SUCCESS)
            return;
        const size_t count = size / sizeof(PDH_FMT_COUNTERVALUE_ITEM_W);
        for (size_t i = 0; i < count; ++i)
            if (items[i].FmtValue.CStatus == ERROR_SUCCESS)
                fn(items[i].FmtValue.doubleValue, items[i].szName);
    }

    double Sum(PDH_HCOUNTER counter)
    {
        double total = 0.0;
        bool any = false;
        ForEach(counter, [&](double x, const wchar_t *) { total += x; any = true; });
        return any ? total : -1.0;
    }

    double OwnGpu(PDH_HCOUNTER counter)
    {
        const std::wstring tag = L"pid_" + std::to_wstring(GetCurrentProcessId()) + L"_";
        std::map<std::wstring, double> byType;
        bool any = false;
        ForEach(counter, [&](double x, const wchar_t *name) {
            any = true;
            if (!name || std::wstring(name).find(tag) == std::wstring::npos)
                return;
            const wchar_t *t = wcsstr(name, L"engtype_");
            byType[t ? t : L""] += x;
        });
        if (!any)
            return -1.0;
        double best = 0.0;
        for (const auto &kv : byType)
            if (kv.second > best)
                best = kv.second;
        return best;
    }

    double Max(PDH_HCOUNTER counter)
    {
        double best = -1.0;
        bool any = false;
        ForEach(counter, [&](double x, const wchar_t *) { if (!any || x > best) best = x; any = true; });
        return any ? best : -1.0;
    }

    // A counter with no instances (e.g. the _Total processor one).
    double Single(PDH_HCOUNTER counter)
    {
        PDH_FMT_COUNTERVALUE v{};
        if (PdhGetFormattedCounterValue(counter, PDH_FMT_DOUBLE, nullptr, &v) != ERROR_SUCCESS)
            return -1.0;
        return v.CStatus == ERROR_SUCCESS ? v.doubleValue : -1.0;
    }

    std::mutex mutex_;
    PDH_HQUERY query_ = nullptr;
    PDH_HCOUNTER gpu_ = nullptr;
    PDH_HCOUNTER perf_ = nullptr;
    PDH_HCOUNTER temp_ = nullptr;
    bool ready_ = false;
    bool failed_ = false;
};

HealthCounters &Health()
{
    static HealthCounters counters;
    return counters;
}
} // namespace

std::string WindowsPlatform::OsVersion() const { return environment_.Current().osVersion; }

std::string WindowsPlatform::Arch() const { return environment_.Current().arch; }

PlatformCapabilities WindowsPlatform::Capabilities() const {
    PlatformCapabilities c;
    c.audioDeviceDiscovery = true;
    c.audioInputCapture = true;
    c.audioOutputPlayback = true;
    c.audioLoopbackCapture = true;
    c.audioStreamTaps = true;
    c.videoDeviceDiscovery = true;
    c.videoCapture = true;
    c.screenCapture = true;
    c.audioRecording = true;
    c.videoRecording = true;
    c.displayEnumeration = true;
    c.batteryTelemetry = true;
    c.desktopNotifications = true;
    c.nativeDialogs = dialogs_.Supported();   // Qt's platform theme: the system's own file dialog
    c.clipboardImages = true;
    return c;
}

SystemInfo WindowsPlatform::Info() {
    const EnvironmentInfo e = environment_.Current();
    SystemInfo info;
    info.osName = e.osName;
    info.osVersion = e.osVersion;
    info.arch = e.arch;
    info.buildNumber = e.buildNumber;
    info.hostname = e.hostname;
    info.username = e.username;
    info.language = e.locale;
    info.timezone = e.timezone;
    info.coreCount = e.coreCount;
    info.totalRamBytes = e.totalRamBytes;
    return info;
}

uint64_t WindowsPlatform::ThreadCount() {
    const auto now = std::chrono::steady_clock::now();
    {
        std::lock_guard<std::mutex> lock(threadCountMutex_);
        if (threadCountRead_ &&
            std::chrono::duration_cast<std::chrono::milliseconds>(now - threadCountAt_).count() <
                kThreadCountRefreshMs)
            return threadCount_;
    }

    uint64_t count = 0;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snap != INVALID_HANDLE_VALUE) {
        THREADENTRY32 te{};
        te.dwSize = sizeof(te);
        const DWORD pid = GetCurrentProcessId();
        if (Thread32First(snap, &te)) {
            do {
                if (te.th32OwnerProcessID == pid) ++count;
            } while (Thread32Next(snap, &te));
        }
        CloseHandle(snap);
    }

    std::lock_guard<std::mutex> lock(threadCountMutex_);
    if (count > 0) {   // a failed snapshot must not replace a known count with 0
        threadCount_ = count;
        threadCountAt_ = std::chrono::steady_clock::now();
        threadCountRead_ = true;
    }
    return threadCount_;
}

void WindowsPlatform::DeviceFingerprints(std::string& audioFp, std::string& videoFp) {
    const auto now = std::chrono::steady_clock::now();
    {
        std::lock_guard<std::mutex> lock(deviceFpMutex_);
        if (deviceFpRead_ &&
            std::chrono::duration_cast<std::chrono::milliseconds>(now - deviceFpAt_).count() <
                kDeviceFingerprintRefreshMs) {
            audioFp = audioFpCache_;
            videoFp = videoFpCache_;
            return;
        }
    }

    const std::string freshAudio = audio_.Fingerprint();
    const std::string freshVideo = video_.Fingerprint();

    std::lock_guard<std::mutex> lock(deviceFpMutex_);
    audioFpCache_ = freshAudio;
    videoFpCache_ = freshVideo;
    deviceFpAt_ = std::chrono::steady_clock::now();
    deviceFpRead_ = true;
    audioFp = audioFpCache_;
    videoFp = videoFpCache_;
}

ProcessUsage WindowsPlatform::SampleProcess() {
    ProcessUsage u;
    HANDLE self = GetCurrentProcess();
    PROCESS_MEMORY_COUNTERS_EX pmc{};
    pmc.cb = sizeof(pmc);
    if (K32GetProcessMemoryInfo(self, reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc), sizeof(pmc))) {
        u.privateBytes = pmc.PrivateUsage;
        u.workingSetBytes = pmc.WorkingSetSize;
        u.peakPrivateBytes = pmc.PeakPagefileUsage;
    }
    DWORD handles = 0;
    if (GetProcessHandleCount(self, &handles))
        u.handleCount = handles;
    FILETIME created{}, exited{}, kernel{}, user{};
    if (GetProcessTimes(self, &created, &exited, &kernel, &user)) {
        auto asU64 = [](const FILETIME& f) {
            return (static_cast<uint64_t>(f.dwHighDateTime) << 32) | f.dwLowDateTime;
        };
        u.cpuSeconds = static_cast<double>(asU64(kernel) + asU64(user)) / 1e7;   // 100 ns ticks
    }
    return u;
}

namespace {
bool cloakedWindow(HWND window) {
    DWORD cloaked = 0;
    return SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked != 0;
}
// A window that hides nothing under it: click-through (screen overlays), or faded right out. NOT every "layered"
// window — this app's own main window is one.
bool seeThroughWindow(HWND window) {
    const LONG_PTR style = GetWindowLongPtrW(window, GWL_EXSTYLE);
    if (style & WS_EX_TRANSPARENT)
        return true;
    BYTE alpha = 255;
    DWORD flags = 0;
    return (style & WS_EX_LAYERED) && GetLayeredWindowAttributes(window, nullptr, &alpha, &flags)
           && (flags & LWA_ALPHA) && alpha == 0;
}
}  // namespace

// Five points across the window, against every window stacked above it. The stacking order is read (not a hit
// test): an output drawn with transparency must not read as covered by whatever shows through it. Three points
// of five are needed, so a tooltip or a taskbar at one edge says nothing.
bool WindowsPlatform::IsWindowCovered(std::uintptr_t handle) {
    const HWND window = reinterpret_cast<HWND>(handle);
    RECT rect{};
    if (!window || !IsWindow(window) || !IsWindowVisible(window) || !GetWindowRect(window, &rect))
        return false;
    if (cloakedWindow(window))
        return true;   // e.g. left behind on another virtual desktop
    const LONG w = rect.right - rect.left;
    const LONG h = rect.bottom - rect.top;
    if (w <= 0 || h <= 0)
        return false;
    const POINT points[5] = {
        {rect.left + w / 2, rect.top + h / 2},
        {rect.left + w / 4, rect.top + h / 4},      {rect.left + 3 * w / 4, rect.top + h / 4},
        {rect.left + w / 4, rect.top + 3 * h / 4},  {rect.left + 3 * w / 4, rect.top + 3 * h / 4},
    };
    bool hidden[5] = {};
    int count = 0;
    HWND above = GetWindow(window, GW_HWNDPREV);
    // (Bounded: the order can change while it is walked.)
    for (int walked = 0; above && walked < 2000 && count < 3; ++walked, above = GetWindow(above, GW_HWNDPREV)) {
        if (!IsWindowVisible(above) || IsIconic(above) || cloakedWindow(above) || seeThroughWindow(above))
            continue;
        RECT over{};
        if (!GetWindowRect(above, &over))
            continue;
        for (int i = 0; i < 5; ++i) {
            if (!hidden[i] && PtInRect(&over, points[i])) {
                hidden[i] = true;
                ++count;
            }
        }
    }
    return count >= 3;
}

// Settings > Privacy & security > Camera / Microphone, as Windows stores it: one switch for the PC, one for this
// account, one for desktop apps, and on newer builds one for this program. Any of them saying "Deny" is a refusal.
bool WindowsPlatform::IsCaptureBlocked(CaptureKind kind)
{
    const std::wstring base = std::wstring(L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager"
                                           L"\\ConsentStore\\")
                              + (kind == CaptureKind::Camera ? L"webcam" : L"microphone");
    const auto denied = [](HKEY root, const std::wstring& key) {
        wchar_t value[16] = {};
        DWORD size = sizeof(value);
        return RegGetValueW(root, key.c_str(), L"Value", RRF_RT_REG_SZ, nullptr, value, &size) == ERROR_SUCCESS
               && std::wcscmp(value, L"Deny") == 0;
    };
    if (denied(HKEY_LOCAL_MACHINE, base) || denied(HKEY_CURRENT_USER, base)
        || denied(HKEY_CURRENT_USER, base + L"\\NonPackaged"))
        return true;
    wchar_t exe[MAX_PATH] = {};
    const DWORD length = GetModuleFileNameW(nullptr, exe, MAX_PATH);
    if (length == 0 || length >= MAX_PATH)
        return false;
    std::wstring name(exe, length);   // Windows names a desktop app's own key by its path, '#' for '\'
    for (wchar_t& c : name)
        if (c == L'\\') c = L'#';
    return denied(HKEY_CURRENT_USER, base + L"\\NonPackaged\\" + name);
}

Snapshot WindowsPlatform::Sample() {
    Snapshot s;

    // CPU: GetSystemTimes returns idle/kernel/user as FILETIME (kernel includes
    // idle). Total = idle + (kernel - idle) + user.
    FILETIME idle{}, kernel{}, user{};
    if (GetSystemTimes(&idle, &kernel, &user)) {
        auto asU64 = [](const FILETIME& f) {
            return (static_cast<uint64_t>(f.dwHighDateTime) << 32) | f.dwLowDateTime;
        };
        uint64_t i = asU64(idle), k = asU64(kernel), u = asU64(user);
        s.cpuTotalJiffies = i + (k - i) + u;
        s.cpuIdleJiffies = i;
    }

    // RAM.
    MEMORYSTATUSEX ms{};
    ms.dwLength = sizeof(ms);
    if (GlobalMemoryStatusEx(&ms)) {
        s.totalRamBytes = ms.ullTotalPhys;
        s.availableRamBytes = ms.ullAvailPhys;
    }

    // Disk (C: drive as the primary volume).
    ULARGE_INTEGER freeBytes{}, totalBytes{};
    if (GetDiskFreeSpaceExA("C:\\", &freeBytes, &totalBytes, nullptr)) {
        s.diskFreeBytes = freeBytes.QuadPart;
        s.diskTotalBytes = totalBytes.QuadPart;
    }

    // Network: cumulative octets from GetIfTable2 (Vista+).
    MIB_IF_TABLE2* table = nullptr;
    if (GetIfTable2(&table) == NO_ERROR) {
        for (ULONG i = 0; i < table->NumEntries; ++i) {
            s.networkRxBytes += table->Table[i].InOctets;
            s.networkTxBytes += table->Table[i].OutOctets;
        }
        FreeMibTable(table);
    }

    // Battery — only with the operator's grant: off means the call is not made, so the fields stay -1/false.
    SYSTEM_POWER_STATUS sp{};
    if (GetSystemPowerStatus(&sp)) {
        if (sp.BatteryFlag != 128 && sp.BatteryFlag != 255) {
            s.batteryPercent = sp.BatteryLifePercent <= 100 ? sp.BatteryLifePercent : -1;
            s.onBattery = (sp.ACLineStatus == 0);
            s.batteryCharging = (sp.BatteryFlag == 8);        // 8 = charging
        }
    }

    SYSTEM_INFO si{};
    GetNativeSystemInfo(&si);
    s.coreCount = si.dwNumberOfProcessors > 0 ? si.dwNumberOfProcessors : 1;

    s.threadCount = ThreadCount();

    // The main graphics adapter's own video memory, from DXGI (asked once; see WindowsGpu.cpp).
    s.gpuVramTotalBytes = win::PrimaryGpu().vramBytes;

    // Live health (GPU %, CPU speed vs nominal, package temperature) from PDH. The GPU % is asked for only
    // with its grant; without it HealthCounters produces no GPU value at all.
    const HealthCounters::Values health = Health().Read();
    s.gpuPct = health.gpuPct;
    s.cpuPerfPct = health.cpuPerfPct;
    s.cpuTempC = health.cpuTempC;
    return s;
}

std::vector<OsEvent> WindowsPlatform::PollChanges() {
    std::vector<OsEvent> events;

    // Monitor hot-plug + resolution changes.
    std::string ids, res;
    for (const auto& m : monitor_.Enumerate()) {
        ids += m.id + ";";
        res += m.id + "=" + std::to_string(m.widthPx) + "x" + std::to_string(m.heightPx) + ";";
    }
    if (!lastMonitorIds_.empty() && ids != lastMonitorIds_) {
        std::set<std::string> prev, cur;
        auto split = [](const std::string& s, std::set<std::string>& out) {
            std::stringstream ss(s);
            std::string id;
            while (std::getline(ss, id, ';'))
                if (!id.empty()) out.insert(id);
        };
        split(lastMonitorIds_, prev);
        split(ids, cur);
        for (const auto& id : cur)
            if (!prev.count(id)) events.push_back({OsEventType::MonitorConnected, id});
        for (const auto& id : prev)
            if (!cur.count(id)) events.push_back({OsEventType::MonitorDisconnected, id});
    }
    lastMonitorIds_ = ids;
    if (!lastResolutions_.empty() && res != lastResolutions_)
        events.push_back({OsEventType::ResolutionChanged, "display configuration changed"});
    lastResolutions_ = res;

    // Power changes + battery-low crossing.
    PowerInfo p = power_.Current();
    if (lastPower_.has_value()) {
        const auto& prev = *lastPower_;
        if (prev.onBattery != p.onBattery || prev.charging != p.charging ||
            prev.batteryPercent != p.batteryPercent)
            events.push_back({OsEventType::PowerChanged,
                              std::string(p.onBattery ? "on battery" : "on AC") + " (" +
                                  std::to_string(p.batteryPercent) + "%)"});
        if (p.onBattery && p.batteryPercent >= 0 && p.batteryPercent <= 20 &&
            !(prev.onBattery && prev.batteryPercent <= 20))
            events.push_back({OsEventType::BatteryLow, std::to_string(p.batteryPercent) + "%"});
    }
    lastPower_ = p;

    std::string audioFp, videoFp;
    DeviceFingerprints(audioFp, videoFp);

    if (!lastAudioFp_.empty() && audioFp != lastAudioFp_) {
        events.push_back({OsEventType::DeviceConnected,
                          "audio device configuration changed"});
    }
    lastAudioFp_ = audioFp;

    // Video-capture hot-plug: same fingerprint convention as audio — the
    // MF device roster's ids change when a camera/capture card plugs in.
    if (!lastVideoFp_.empty() && videoFp != lastVideoFp_) {
        events.push_back({OsEventType::DeviceConnected,
                          "video device configuration changed"});
    }
    lastVideoFp_ = videoFp;

    return events;
}
} // namespace bps::platform
