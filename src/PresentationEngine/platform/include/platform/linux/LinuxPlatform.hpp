#pragma once

#include "../PlatformAccessors.hpp"
#include "../PlatformServices.hpp"
#include "../common/Timer.hpp"
#include "LinuxThreading.hpp"
#include "LinuxFirewall.hpp"
#include "LinuxPower.hpp"
#include "LinuxEnvironment.hpp"
#include "platform/qt/QtProcess.hpp"
#include "platform/qt/QtMonitor.hpp"
#include "platform/qt/QtMediaDevices.hpp"
#include "platform/qt/QtClipboard.hpp"
#include "platform/qt/QtComposed.hpp"
#include "platform/qt/QtDialogs.hpp"
#include "platform/sensors/HwinfoProbe.hpp"
#include "platform/common/Socket.hpp"
#include "platform/qt/QtWebClient.hpp"
#include "platform/linux/LinuxSecretStore.hpp"

#include <optional>
#include <string>

namespace bps::platform {

// Linux backend of the PAL (docs/architecture/PAL.md): the only place on this
// platform that reads /proc, /sys, and calls libc/pthread directly.
class LinuxPlatform final : public PlatformAccessors<LinuxPlatform> {
    friend class PlatformAccessors<LinuxPlatform>;

public:
    const char* Name() const noexcept override { return "LinuxPlatform"; }

    SystemInfo Info() override;
    std::string OsName() const override;
    std::string OsVersion() const override;
    std::string Arch() const override;
    PlatformCapabilities Capabilities() const override;

    Snapshot Sample() override;
    std::vector<OsEvent> PollChanges() override;

private:
    // THE PLATFORM SERVICES (docs/platform/qt_first_platform.md): the SAME Qt classes as Windows and macOS
    // for every service Qt can answer. What is left native is what Qt has no API for: thread naming /
    // affinity / priority, the battery (/sys), the CPU model / GPU / RAM, and whether a firewall is running.
    PlatformPaths paths_;
    LinuxThreading nativeThreading_;
    PlatformThreading threading_{nativeThreading_};
    PlatformFilesystem filesystem_;
    PlatformLibrary library_;
    PlatformLocale locale_;
    TimerImpl timer_;
    QtProcess process_;       // child processes through QProcess
    QtMonitor monitor_;       // QScreen, keyed by the connector ("eDP-1")
    QtAudioDevices audio_;
    QtVideoDevices video_;    // cameras and screen capture through Qt Multimedia
    LinuxFirewall firewall_;  // is ufw / firewalld running? (the one network question Qt cannot answer)
    QtNetwork network_{&firewall_};
    LinuxPower power_;
    HwinfoProbe sensors_;     // GPU load (and any battery the /sys read missed); a stub without hwinfo
    QtClipboard clipboard_;   // QClipboard on the GUI thread
    LinuxEnvironment nativeEnvironment_;
    QtEnvironment environment_{nativeEnvironment_};
    QtInput input_;           // keyboards, mice, touch and pens from QInputDevice
    QtDialogs dialogs_;       // the desktop's own pickers through Qt's platform theme (portal / GTK / KDE)
    QtNotifications notifications_;   // the tray icon's message (freedesktop notifications)
    SocketFactory sockets_;   // the same BSD-socket class on every OS (common/Socket.hpp)
    QtWebClient web_;
    LinuxSecretStore secrets_;

    std::string lastMonitorIds_;              // for hot-plug change detection
    std::optional<PowerInfo> lastPower_;      // for power-change events
    std::string lastResolutions_;             // for resolution-change events
    std::string lastAudioFp_;                 // for audio hot-plug events
    std::string lastVideoFp_;                 // for video hot-plug events
};

} // namespace bps::platform
