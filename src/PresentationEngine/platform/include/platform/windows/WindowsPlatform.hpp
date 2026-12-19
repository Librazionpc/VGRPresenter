#pragma once

#include "platform/PlatformAccessors.hpp"
#include "platform/PlatformServices.hpp"
#include "platform/common/Timer.hpp"
#include "platform/windows/WindowsThreading.hpp"
#include "platform/qt/QtProcess.hpp"
#include "platform/qt/QtMonitor.hpp"
#include "platform/qt/QtMediaDevices.hpp"   // audio AND video are Qt Multimedia's on every OS
#include "platform/windows/WindowsFirewall.hpp"
#include "platform/windows/WindowsPower.hpp"
#include "platform/qt/QtClipboard.hpp"
#include "platform/qt/QtComposed.hpp"
#include "platform/windows/WindowsEnvironment.hpp"
#include "platform/common/Socket.hpp"
#include "platform/qt/QtWebClient.hpp"
#include "platform/windows/WindowsSecretStore.hpp"
#include "platform/qt/QtDialogs.hpp"

#include <chrono>
#include <cstdint>
#include <mutex>
#include <optional>
#include <string>

namespace bps::platform {
class WindowsPlatform final : public PlatformAccessors<WindowsPlatform> {
    friend class PlatformAccessors<WindowsPlatform>;

public:
    const char* Name() const noexcept override { return "WindowsPlatform"; }

    SystemInfo Info() override;
    std::string OsName() const override { return "Windows"; }
    bool IsCaptureBlocked(CaptureKind kind) override;
    std::string OsVersion() const override;
    std::string Arch() const override;
    PlatformCapabilities Capabilities() const override;

    Snapshot Sample() override;
    ProcessUsage SampleProcess() override;
    bool IsWindowCovered(std::uintptr_t window) override;
    std::vector<OsEvent> PollChanges() override;

    uint64_t ThreadCount();
    static constexpr int kThreadCountRefreshMs = 5000;

    void DeviceFingerprints(std::string& audioFp, std::string& videoFp);
    static constexpr int kDeviceFingerprintRefreshMs = 5000;

private:
    // THE PLATFORM SERVICES (docs/platform/qt_first_platform.md): Qt serves
    // all five — ONE implementation on every OS. The native threading adapter
    // remains only for what Qt has no API for (naming the calling thread,
    // affinity, priority); no per-OS paths/locale/library class exists any more.
    PlatformPaths paths_;
    WindowsThreading nativeThreading_;
    PlatformThreading threading_{nativeThreading_};
    PlatformFilesystem filesystem_;
    PlatformLibrary library_;
    PlatformLocale locale_;
    TimerImpl timer_;
    QtProcess process_;   // child processes through QProcess (the same class on every OS)
    // DISPLAYS ARE QT'S (QScreen), keyed exactly like the HDMI output windows. No Win32 display list.
    QtMonitor monitor_;
    // AUDIO IS QT'S, as on macOS and Linux: one adapter (capture, file decoding, stream taps, playback, output
    // metering) for every OS. The native WASAPI / Media Foundation adapter was removed.
    QtAudioDevices audio_;
    // VIDEO IS QT'S TOO (docs/platform/qt612_migration.md, wave 1): cameras (QCamera), displays (QScreenCapture)
    // and single windows (QWindowCapture), the same class as Linux and macOS. The Media Foundation / GDI
    // adapter (WindowsVideo) was removed.
    QtVideoDevices video_;
    WindowsFirewall firewall_;   // the NDI firewall rule: the only network question Qt cannot answer
    QtNetwork network_{&firewall_};
    WindowsPower power_;
    QtClipboard clipboard_;   // QClipboard (same class on every OS)
    WindowsEnvironment nativeEnvironment_;
    QtEnvironment environment_{nativeEnvironment_};
    QtInput input_;   // keyboards, mice, touch and pens from QInputDevice (no Windows lister)
    // File pickers and message boxes from Qt's platform theme: on Windows that IS the system's own dialog
    // (IFileDialog), the same one the COM adapter used to open by hand.
    QtDialogs dialogs_;
    // Desktop notifications are Qt's alone (the tray icon's message, the same class on every OS).
    QtNotifications notifications_;
    SocketFactory sockets_;   // the same BSD-socket class on every OS (common/Socket.hpp)
    QtWebClient web_;
    WindowsSecretStore secrets_;

    std::string lastMonitorIds_;
    std::optional<PowerInfo> lastPower_;
    // The cached thread count (Sample() runs on more than one sampler thread).
    std::mutex threadCountMutex_;
    uint64_t threadCount_ = 0;
    bool threadCountRead_ = false;
    std::chrono::steady_clock::time_point threadCountAt_{};
    // The cached device fingerprints (PollChanges is drained by the Kernel's
    // scheduler thread; the lock is for a second caller, as with the thread count).
    std::mutex deviceFpMutex_;
    std::string audioFpCache_;
    std::string videoFpCache_;
    bool deviceFpRead_ = false;
    std::chrono::steady_clock::time_point deviceFpAt_{};
    std::string lastResolutions_;
    // The last fingerprints REPORTED to the caller (only a walked change moves
    // these), which is what makes a cached walk report nothing between refreshes.
    std::string lastAudioFp_;
    std::string lastVideoFp_;
};
} // namespace bps::platform
