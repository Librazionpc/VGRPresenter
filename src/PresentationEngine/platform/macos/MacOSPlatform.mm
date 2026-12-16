#include "platform/macos/MacOSPlatform.hpp"
#include "platform/OsTag.hpp"
#include "platform/qt/QtRecording.hpp"
#include "platform/sensors/SensorsPolicy.hpp"

// Displays, input devices and the network are Qt's on macOS too (QtMonitor, QtInput, QtNetwork): what is
// left here is threading, the battery (IOKit), the CPU / RAM / kernel facts and the live counters.
#import <IOKit/IOKitLib.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <QGuiApplication>
#include <QStorageInfo>
#include <QSysInfo>
#include <QThread>

#include <libproc.h>
#include <mach/mach.h>
#include <mach/processor_info.h>
#include <mach/vm_statistics.h>
#include <pthread.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstring>
#include <format>
#include <map>
#include <optional>
#include <pwd.h>
#include <set>
#include <sstream>
#include <utility>

namespace bps::platform {

unsigned MacOSThreading::HardwareConcurrency() const
{
    const int count = QThread::idealThreadCount();
    return count > 0 ? static_cast<unsigned>(count) : 1u;
}

Result<void> MacOSThreading::SetCurrentThreadName(std::string_view name)
{
    const std::string value(name);
    const int rc = pthread_setname_np(value.c_str());
    return rc == 0 ? Ok() : Result<void>(Error::Make(Err::IoError, "Threading",
        "pthread_setname_np failed: " + std::string(std::strerror(rc))));
}

std::string MacOSThreading::CurrentThreadName() const
{
    std::array<char, 64> name{};
    return pthread_getname_np(pthread_self(), name.data(), name.size()) == 0
        ? std::string(name.data()) : std::string{};
}

uint64_t MacOSThreading::CurrentThreadId() const
{
    uint64_t id = 0;
    (void)pthread_threadid_np(nullptr, &id);
    return id;
}

Result<void> MacOSThreading::SetThreadAffinity(std::thread&, unsigned)
{
    return Error::Make(Err::Unsupported, "Threading", "macOS does not expose portable CPU affinity");
}

Result<void> MacOSThreading::SetCurrentThreadPriority(int priority)
{
    qos_class_t qos = QOS_CLASS_DEFAULT;
    if (priority >= 4) qos = QOS_CLASS_USER_INTERACTIVE;
    else if (priority == 3) qos = QOS_CLASS_USER_INITIATED;
    else if (priority == 2) qos = QOS_CLASS_UTILITY;
    else if (priority == 1) qos = QOS_CLASS_BACKGROUND;
    const int rc = pthread_set_qos_class_self_np(qos, 0);
    return rc == 0 ? Ok() : Result<void>(Error::Make(Err::IoError, "Threading",
        "pthread_set_qos_class_self_np failed: " + std::string(std::strerror(rc))));
}

PowerInfo MacOSPower::Current() const
{
    PowerInfo result;
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) return result;
    CFArrayRef sources = IOPSCopyPowerSourcesList(info);
    if (!sources) { CFRelease(info); return result; }
    for (CFIndex i = 0; i < CFArrayGetCount(sources); ++i) {
        CFTypeRef source = CFArrayGetValueAtIndex(sources, i);
        CFDictionaryRef description = IOPSGetPowerSourceDescription(info, source);
        if (!description) continue;
        auto type = static_cast<CFStringRef>(CFDictionaryGetValue(description, CFSTR(kIOPSTypeKey)));
        if (!type || CFStringCompare(type, CFSTR(kIOPSInternalBatteryType), 0) != kCFCompareEqualTo) continue;
        result.hasBattery = true;
        auto current = static_cast<CFNumberRef>(CFDictionaryGetValue(description, CFSTR(kIOPSCurrentCapacityKey)));
        auto maximum = static_cast<CFNumberRef>(CFDictionaryGetValue(description, CFSTR(kIOPSMaxCapacityKey)));
        int cur = 0, max = 0;
        if (current && maximum && CFNumberGetValue(current, kCFNumberIntType, &cur) &&
            CFNumberGetValue(maximum, kCFNumberIntType, &max) && max > 0)
            result.batteryPercent = std::clamp(cur * 100 / max, 0, 100);
        auto state = static_cast<CFStringRef>(CFDictionaryGetValue(description, CFSTR(kIOPSPowerSourceStateKey)));
        result.onBattery = state && CFStringCompare(state, CFSTR(kIOPSBatteryPowerValue), 0) == kCFCompareEqualTo;
        auto charging = static_cast<CFBooleanRef>(CFDictionaryGetValue(description, CFSTR(kIOPSIsChargingKey)));
        result.charging = charging && CFBooleanGetValue(charging);
        break;
    }
    CFRelease(sources);
    CFRelease(info);
    return result;
}

EnvironmentInfo MacOSEnvironment::Current() const
{
    // Only what Qt cannot say: total RAM, the CPU model and the kernel build. QtEnvironment fills the OS name
    // and version, architecture, user, host, locale, time zone and core count on every OS.
    EnvironmentInfo info;
    info.arch = CompileArch();
    if (const passwd* user = getpwuid(getuid()); user && user->pw_name)
        info.username = user->pw_name;   // QtEnvironment prefers $USER; this answers when it is unset
    size_t size = sizeof(info.totalRamBytes);
    (void)sysctlbyname("hw.memsize", &info.totalRamBytes, &size, nullptr, 0);
    std::array<char, 128> cpu{};
    size = cpu.size();
    if (sysctlbyname("machdep.cpu.brand_string", cpu.data(), &size, nullptr, 0) == 0)
        info.cpuModel = cpu.data();
    utsname system{};
    if (uname(&system) == 0) info.buildNumber = system.version;
    return info;
}

std::string MacOSPlatform::OsVersion() const { return QSysInfo::productVersion().toStdString(); }
std::string MacOSPlatform::Arch() const { return CompileArch(); }

PlatformCapabilities MacOSPlatform::Capabilities() const
{
    PlatformCapabilities c;
    c.audioDeviceDiscovery = true;
    c.audioInputCapture = true;  // Qt Multimedia capture tap feeds meters and the mixer
    c.audioOutputPlayback = true; // Qt Multimedia render callbacks feed the program and outputs
    c.audioStreamTaps = true;    // decoded media buffers + pushed NDI audio share the mixer tap ring
    c.audioLoopbackCapture = true; // output metering: measured in the app's own render stream (QtAudioDevices::OutputLevels)
    c.videoDeviceDiscovery = true;
    c.videoCapture = true; // asynchronous Qt Multimedia camera preview
    c.audioRecording = true; // WAV (portable writer) plus M4A/MP3/FLAC where the Qt backend encodes them
    c.videoRecording = QtVideoRecordingSupported(); // QMediaRecorder (Qt Multimedia, FFmpeg backend): MP4/MKV/MOV/WebM
    const QString mediaBackend = qEnvironmentVariable("QT_MEDIA_BACKEND").toLower();
    c.screenCapture = QGuiApplication::instance()
        && QGuiApplication::platformName() == QStringLiteral("cocoa")
        && (mediaBackend.isEmpty() || mediaBackend == QStringLiteral("ffmpeg"));
    c.displayEnumeration = true;
    c.batteryTelemetry = true;
    c.desktopNotifications = notifications_.Supported();
    c.nativeDialogs = dialogs_.Supported();
    c.clipboardImages = true;
    // Qt Multimedia supplies audio I/O and camera preview. Application stream
    // taps and screen capture remain separate platform capabilities.
    return c;
}

SystemInfo MacOSPlatform::Info()
{
    const EnvironmentInfo env = environment_.Current();
    SystemInfo info;
    info.osName = "macOS";
    info.osVersion = env.osVersion;
    info.buildNumber = env.buildNumber;
    info.arch = env.arch;
    info.hostname = env.hostname;
    info.username = env.username;
    info.language = locale_.Language();
    info.timezone = env.timezone;
    info.coreCount = env.coreCount;
    info.totalRamBytes = env.totalRamBytes;
    return info;
}

Snapshot MacOSPlatform::Sample()
{
    Snapshot sample;
    const EnvironmentInfo env = environment_.Current();
    // Battery only with the operator's grant (Settings > Privacy & Sensors): off means IOKit is not asked.
    const PowerInfo power = platform::SensorsPolicy::Instance().Battery() ? power_.Current() : PowerInfo{};
    sample.totalRamBytes = env.totalRamBytes;
    sample.coreCount = env.coreCount;
    const QStorageInfo root = QStorageInfo::root();
    if (root.isValid() && root.isReady()) {
        sample.diskTotalBytes = static_cast<uint64_t>(std::max<qint64>(0, root.bytesTotal()));
        sample.diskFreeBytes = static_cast<uint64_t>(std::max<qint64>(0, root.bytesAvailable()));
    }
    vm_statistics64_data_t vm{};
    mach_msg_type_number_t vmCount = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64,
                          reinterpret_cast<host_info64_t>(&vm), &vmCount) == KERN_SUCCESS) {
        const uint64_t availablePages = static_cast<uint64_t>(vm.free_count)
            + static_cast<uint64_t>(vm.inactive_count)
            + static_cast<uint64_t>(vm.speculative_count);
        sample.availableRamBytes = availablePages * static_cast<uint64_t>(vm_page_size);
    }
    natural_t processorCount = 0;
    processor_info_array_t cpuInfo = nullptr;
    mach_msg_type_number_t cpuCount = 0;
    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                            &processorCount, &cpuInfo, &cpuCount) == KERN_SUCCESS) {
        uint64_t total = 0;
        uint64_t idle = 0;
        for (natural_t processor = 0; processor < processorCount; ++processor) {
            const auto* ticks = reinterpret_cast<const processor_cpu_load_info_t>(
                cpuInfo + processor * CPU_STATE_MAX);
            for (int state = 0; state < CPU_STATE_MAX; ++state)
                total += ticks->cpu_ticks[state];
            idle += ticks->cpu_ticks[CPU_STATE_IDLE];
        }
        sample.cpuTotalJiffies = total;
        sample.cpuIdleJiffies = idle;
        (void)vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(cpuInfo),
                            static_cast<vm_size_t>(cpuCount) * sizeof(integer_t));
    }
    proc_taskinfo task{};
    if (proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &task, sizeof(task)) == sizeof(task))
        sample.threadCount = task.pti_threadnum;
    sample.batteryPercent = power.hasBattery ? power.batteryPercent : -1;
    sample.onBattery = power.onBattery;
    sample.batteryCharging = power.charging;
    // GPU engine load from hwinfo (IOKit performance statistics / IOReport / SMC), and a battery the IOKit
    // read missed. Only gaps are filled; without the vendor tree the probe is a no-op.
    // VRAM through Metal, like DXGI on Windows and sysfs on Linux. The total is the device's
    // recommendedMaxWorkingSetSize: what the GPU may use without paging, the right figure on both Apple
    // Silicon (unified memory, no dedicated VRAM) and Intel Macs. The used figure is this process's
    // allocations on that device only — macOS gives no system-wide GPU memory use without private APIs.
    // The device is made once; currentAllocatedSize is cheap to read each sample.
    static id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
    if (gpu) {
        @autoreleasepool {
            sample.gpuVramTotalBytes = static_cast<uint64_t>(gpu.recommendedMaxWorkingSetSize);
            sample.gpuVramUsedBytes = static_cast<uint64_t>(gpu.currentAllocatedSize);
        }
    }
    sensors_.Fill(sample);
    return sample;
}

std::vector<OsEvent> MacOSPlatform::PollChanges()
{
    std::vector<OsEvent> events;
    const auto monitors = monitor_.Enumerate();
    std::ostringstream monitorIds;
    std::ostringstream resolutions;
    for (const auto& monitor : monitors) {
        monitorIds << monitor.id << ';';
        resolutions << monitor.id << '=' << monitor.widthPx << 'x' << monitor.heightPx << ';';
    }

    std::ostringstream network;
    for (const auto& adapter : network_.Adapters()) {
        network << adapter.name << ':' << adapter.isUp << ':' << adapter.mac << ':';
        for (const auto& address : adapter.ipv4) network << address << ',';
        network << ':';
        for (const auto& address : adapter.ipv6) network << address << ',';
        network << ';';
    }

    const std::string monitorIdsNow = monitorIds.str();
    const std::string resolutionsNow = resolutions.str();
    const std::string networkNow = network.str();
    const std::string audioNow = audio_.Fingerprint();
    const std::string videoNow = video_.Fingerprint();
    const PowerInfo powerNow = power_.Current();

    if (havePollBaseline_) {
        if (monitorIdsNow != lastMonitorIds_) {
            for (const auto& monitor : monitors) {
                if (lastMonitorIds_.find(monitor.id + ';') == std::string::npos)
                    events.push_back({OsEventType::MonitorConnected, monitor.id});
            }
            std::istringstream previous(lastMonitorIds_);
            std::string id;
            while (std::getline(previous, id, ';')) {
                if (!id.empty() && monitorIdsNow.find(id + ';') == std::string::npos)
                    events.push_back({OsEventType::MonitorDisconnected, id});
            }
        }

        if (resolutionsNow != lastResolutions_) {
            for (const auto& monitor : monitors) {
                if (lastMonitorIds_.find(monitor.id + ';') == std::string::npos) continue;
                const std::string current = monitor.id + '=' + std::to_string(monitor.widthPx)
                    + 'x' + std::to_string(monitor.heightPx) + ';';
                if (lastResolutions_.find(current) == std::string::npos)
                    events.push_back({OsEventType::ResolutionChanged,
                        monitor.id + ' ' + std::to_string(monitor.widthPx) + 'x'
                            + std::to_string(monitor.heightPx)});
            }
        }

        if (networkNow != lastNetworkFingerprint_)
            events.push_back({OsEventType::NetworkChanged, "network adapter configuration changed"});
        auto appendDeviceChanges = [&](const std::string& previous, const std::string& current,
                                       std::string_view type) {
            if (previous == current) return;
            auto tokens = [](const std::string& value) {
                std::set<std::string> result;
                std::istringstream input(value);
                std::string token;
                while (std::getline(input, token, '|'))
                    if (!token.empty()) result.insert(std::move(token));
                return result;
            };
            const auto oldDevices = tokens(previous);
            const auto newDevices = tokens(current);
            for (const auto& id : newDevices)
                if (!oldDevices.contains(id))
                    events.push_back({OsEventType::DeviceConnected,
                        std::string(type) + ':' + id});
            for (const auto& id : oldDevices)
                if (!newDevices.contains(id))
                    events.push_back({OsEventType::DeviceRemoved,
                        std::string(type) + ':' + id});
        };
        appendDeviceChanges(lastAudioFingerprint_, audioNow, "audio");
        appendDeviceChanges(lastVideoFingerprint_, videoNow, "video");

        if (lastPower_ && (lastPower_->onBattery != powerNow.onBattery
            || lastPower_->charging != powerNow.charging
            || lastPower_->batteryPercent != powerNow.batteryPercent)) {
            events.push_back({OsEventType::PowerChanged,
                std::string(powerNow.onBattery ? "on battery" : "on AC") + " ("
                    + std::to_string(powerNow.batteryPercent) + "%)"});
        }
        if (lastPower_ && powerNow.onBattery && powerNow.batteryPercent >= 0
            && powerNow.batteryPercent <= 20
            && !(lastPower_->onBattery && lastPower_->batteryPercent <= 20)) {
            events.push_back({OsEventType::BatteryLow, std::to_string(powerNow.batteryPercent) + "%"});
        }
    }

    havePollBaseline_ = true;
    lastMonitorIds_ = monitorIdsNow;
    lastResolutions_ = resolutionsNow;
    lastNetworkFingerprint_ = networkNow;
    lastAudioFingerprint_ = audioNow;
    lastVideoFingerprint_ = videoNow;
    lastPower_ = powerNow;
    return events;
}

} // namespace bps::platform
