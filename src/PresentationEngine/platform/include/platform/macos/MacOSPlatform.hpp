#pragma once

#include "platform/PlatformAccessors.hpp"
#include "platform/PlatformServices.hpp"
#include "platform/qt/QtProcess.hpp"
#include "platform/common/Socket.hpp"
#include "platform/qt/QtWebClient.hpp"
#include "platform/macos/MacOSSecretStore.hpp"
#include "platform/common/Timer.hpp"
#include "platform/qt/QtClipboard.hpp"
#include "platform/qt/QtComposed.hpp"
#include "platform/qt/QtDialogs.hpp"
#include "platform/qt/QtMediaDevices.hpp"
#include "platform/qt/QtMonitor.hpp"
#include "platform/sensors/HwinfoProbe.hpp"

#include <optional>

namespace bps::platform {

class MacOSThreading final : public IThreading {
public:
    unsigned HardwareConcurrency() const override;
    Result<void> SetCurrentThreadName(std::string_view name) override;
    std::string CurrentThreadName() const override;
    uint64_t CurrentThreadId() const override;
    Result<void> SetThreadAffinity(std::thread& thread, unsigned cpu) override;
    Result<void> SetCurrentThreadPriority(int priority) override;
};

class MacOSPower final : public IPower {
public:
    PowerInfo Current() const override;
};

class MacOSEnvironment final : public IEnvironment {
public:
    EnvironmentInfo Current() const override;
};


class MacOSPlatform final : public PlatformAccessors<MacOSPlatform> {
    friend class PlatformAccessors<MacOSPlatform>;
public:
    const char* Name() const noexcept override { return "MacOSPlatform"; }
    SystemInfo Info() override;
    std::string OsName() const override { return "macOS"; }
    std::string OsVersion() const override;
    std::string Arch() const override;
    PlatformCapabilities Capabilities() const override;
    Snapshot Sample() override;
    std::vector<OsEvent> PollChanges() override;

private:
    PlatformPaths paths_;
    MacOSThreading nativeThreading_;
    PlatformThreading threading_{nativeThreading_};
    PlatformFilesystem filesystem_;
    PlatformLibrary library_;
    PlatformLocale locale_;
    TimerImpl timer_;
    QtProcess process_;   // child processes through QProcess (the same class on every OS)
    QtMonitor monitor_;       // QScreen, keyed like the other OSes (QtScreens.hpp)
    QtAudioDevices audio_;
    QtVideoDevices video_;
    QtNetwork network_;       // no firewall adapter: macOS manages inbound rules itself
    MacOSPower power_;
    HwinfoProbe sensors_;     // GPU load, and battery only where the IOKit read found none; a stub without hwinfo
    QtClipboard clipboard_;   // QClipboard (same class on every OS)
    MacOSEnvironment nativeEnvironment_;
    QtEnvironment environment_{nativeEnvironment_};
    SocketFactory sockets_;   // the same BSD-socket class on every OS (common/Socket.hpp)
    QtWebClient web_;
    MacOSSecretStore secrets_;
    QtInput input_;           // keyboards, mice, touch and pens from QInputDevice
    // File pickers and alerts are Qt's platform theme (NSOpenPanel / NSAlert), as on Windows and Linux.
    QtDialogs dialogs_;
    // Desktop notifications are the platform theme's tray icon, as on the other two OSes.
    QtNotifications notifications_;

    std::string lastMonitorIds_;
    std::string lastResolutions_;
    std::string lastNetworkFingerprint_;
    std::string lastAudioFingerprint_;
    std::string lastVideoFingerprint_;
    std::optional<PowerInfo> lastPower_;
    bool havePollBaseline_ = false;
};

} // namespace bps::platform
