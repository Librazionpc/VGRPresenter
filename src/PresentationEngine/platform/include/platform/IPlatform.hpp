#pragma once

#include "core/common/Common.hpp"

#include "IFilesystem.hpp"
#include "IPaths.hpp"
#include "ITimer.hpp"
#include "IThreading.hpp"
#include "IProcess.hpp"
#include "ILibrary.hpp"
#include "IMonitor.hpp"
#include "IAudio.hpp"
#include "IVideo.hpp"
#include "INetwork.hpp"
#include "IPower.hpp"
#include "IClipboard.hpp"
#include "IEnvironment.hpp"
#include "ILocale.hpp"
#include "ISocket.hpp"
#include "IInput.hpp"
#include "IDialogs.hpp"
#include "INotifications.hpp"
#include "platform/ISecretStore.hpp"
#include "platform/IWebClient.hpp"

#include <memory>
#include <string>
#include <vector>

namespace bps::platform {
// ---------------------------------------------------------------------------
// Telemetry snapshot — absolute machine counters sampled by the backend.
// Consumers (e.g. ResourceManager) compute deltas for rates (CPU %, bps).
// ---------------------------------------------------------------------------
struct Snapshot {
    uint64_t totalRamBytes = 0;
    uint64_t availableRamBytes = 0;
    uint64_t cpuTotalJiffies = 0;   // cumulative across all cores
    uint64_t cpuIdleJiffies = 0;
    uint64_t diskFreeBytes = 0;
    uint64_t diskTotalBytes = 0;
    uint64_t networkRxBytes = 0;    // cumulative
    uint64_t networkTxBytes = 0;    // cumulative
    uint64_t threadCount = 0;       // live threads in this process
    int batteryPercent = -1;        // -1 = no battery
    bool onBattery = false;
    bool batteryCharging = false;
    unsigned coreCount = 0;
    uint64_t gpuVramTotalBytes = 0; // best effort; 0 = no GPU backend reported
    uint64_t gpuVramUsedBytes = 0;

    // ---- Live health (best effort; -1 = this backend cannot measure it) ----
    double gpuPct = -1.0;       // GPU engine utilization (percent, 0..100)
    double cpuPerfPct = -1.0;   // % Processor Performance: 100 = nominal clock;
                                // below 100 means the CPU is being held under
                                // its nominal speed (power / thermal throttling)
    double cpuTempC = -1.0;     // package / thermal-zone temperature, celsius
};

// This process's own footprint (what Task Manager's Details tab shows), for the field health record. Cheap: a handful of
// counters, no enumeration. 0 = this backend cannot measure it.
struct ProcessUsage {
    uint64_t privateBytes = 0;      // committed private memory ("Commit size")
    uint64_t workingSetBytes = 0;   // physical memory in use ("Memory")
    uint64_t peakPrivateBytes = 0;
    uint32_t handleCount = 0;
    double cpuSeconds = 0.0;        // user + kernel time since the process started
};

// ---------------------------------------------------------------------------
// Rich system info (§Core Platform Class)
// ---------------------------------------------------------------------------
struct SystemInfo {
    std::string osName;      // "Linux", "Windows", "macOS"
    std::string osVersion;   // kernel / build version
    std::string arch;        // "x86_64", "aarch64", ...
    std::string buildNumber; // OS build number ("" when unknown)
    std::string hostname;
    std::string username;
    std::string language;    // e.g. "en-US"
    std::string timezone;    // e.g. "UTC", "America/New_York"
    unsigned coreCount = 0;
    uint64_t totalRamBytes = 0;
};

// ---------------------------------------------------------------------------
// OS events detected by PollChanges() — the Kernel drains these into the Event
// Bus (topics: platform.monitor_connected, platform.power_changed, ...).
// ---------------------------------------------------------------------------
enum class OsEventType : int {
    MonitorConnected,
    MonitorDisconnected,
    ResolutionChanged,
    PowerChanged,
    BatteryLow,
    Sleep,
    Wake,
    NetworkChanged,
    DeviceConnected,
    DeviceRemoved,
    LocaleChanged,
    ClipboardChanged,
};

inline const char* ToString(OsEventType t) {
    switch (t) {
        case OsEventType::MonitorConnected:    return "MonitorConnected";
        case OsEventType::MonitorDisconnected: return "MonitorDisconnected";
        case OsEventType::ResolutionChanged:   return "ResolutionChanged";
        case OsEventType::PowerChanged:        return "PowerChanged";
        case OsEventType::BatteryLow:          return "BatteryLow";
        case OsEventType::Sleep:               return "Sleep";
        case OsEventType::Wake:                return "Wake";
        case OsEventType::NetworkChanged:      return "NetworkChanged";
        case OsEventType::DeviceConnected:     return "DeviceConnected";
        case OsEventType::DeviceRemoved:       return "DeviceRemoved";
        case OsEventType::LocaleChanged:       return "LocaleChanged";
        case OsEventType::ClipboardChanged:    return "ClipboardChanged";
    }
    return "Unknown";
}

struct OsEvent {
    OsEventType type = OsEventType::MonitorConnected;
    std::string detail; // e.g. monitor id, "on battery", device name
};

// Runtime feature report. A platform may enumerate hardware without providing
// a production capture/playback path for it; callers use these flags to avoid
// presenting unsupported operations as available.
struct PlatformCapabilities {
    bool audioDeviceDiscovery = false;
    bool audioInputCapture = false;
    bool audioOutputPlayback = false;
    bool audioLoopbackCapture = false;
    bool audioStreamTaps = false;
    bool videoDeviceDiscovery = false;
    bool videoCapture = false;
    bool screenCapture = false;
    // Audio-only WAV and picture/audio recording are reported separately
    // because a platform may provide one without the other.
    bool audioRecording = false;
    bool videoRecording = false;
    bool displayEnumeration = false;
    bool advancedDisplayManagement = false;
    bool globalInputMonitoring = false;
    bool batteryTelemetry = false;
    bool desktopNotifications = false;
    bool nativeDialogs = false;
    bool clipboardImages = false;
};

// ---------------------------------------------------------------------------
// The PAL facade
// ---------------------------------------------------------------------------
class IPlatform {
public:
    virtual ~IPlatform() = default;
    virtual const char* Name() const noexcept = 0;

    // Core platform class (§Core Platform Class)
    virtual SystemInfo Info() = 0;
    virtual std::string OsName() const = 0;
    virtual std::string OsVersion() const = 0;
    virtual std::string Arch() const = 0;

    virtual PlatformCapabilities Capabilities() const { return {}; }

    // Subsystem accessors — never null on a supported OS.
    virtual IFilesystem& Filesystem() = 0;
    virtual IPaths& Paths() = 0;
    virtual ITimer& Timer() = 0;
    virtual IThreading& Threading() = 0;
    virtual IProcess& Process() = 0;
    virtual ILibrary& Library() = 0;
    virtual IMonitor& Monitor() = 0;
    virtual IAudio& Audio() = 0;
    virtual IVideo& Video() = 0;
    virtual INetwork& Network() = 0;
    virtual IPower& Power() = 0;
    virtual IClipboard& Clipboard() = 0;
    virtual IEnvironment& Environment() = 0;
    virtual ILocale& Locale() = 0;

    // TCP socket transport used by the IPC layer (core/ipc) and future
    // transports. Never null on a supported OS.
    virtual ISocketFactory& Sockets() = 0;

    virtual IInput& Input() = 0;
    virtual IDialogs& Dialogs() = 0;
    virtual INotifications& Notifications() = 0;
    // Web requests (YouTube) and the operating system's own password store for sign-ins.
    virtual IWebClient& Web() = 0;
    virtual ISecretStore& Secrets() = 0;

    // Telemetry for the ResourceManager (never throws; fills what it can).
    virtual Snapshot Sample() = 0;

    virtual std::vector<OsEvent> PollChanges() { return {}; }

    // Whether the operating system's privacy settings currently refuse this app the camera or the microphone. The
    // OS is the only permission there is: where it can ask, it does so by itself when the device is opened; this is
    // for a device it has already refused, which otherwise looks like a broken one. False where it cannot tell.
    enum class CaptureKind { Camera, Microphone };
    virtual bool IsCaptureBlocked(CaptureKind) { return false; }

    // This process's memory, handles and CPU time (see ProcessUsage); light enough to call every few seconds.
    virtual ProcessUsage SampleProcess() { return {}; }

    // Whether other windows lie over most of a window of ours (its native handle), going by the desktop's own
    // stacking order — or the desktop is not drawing it at all. False where the platform cannot tell.
    virtual bool IsWindowCovered(std::uintptr_t /*window*/) { return false; }
};

// Platform factory — the only platform-specific symbol the core links.
std::unique_ptr<IPlatform> CreatePlatform();
} // namespace bps::platform
