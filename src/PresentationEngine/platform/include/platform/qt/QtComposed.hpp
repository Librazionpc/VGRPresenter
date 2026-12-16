#pragma once

#include "platform/IEnvironment.hpp"
#include "platform/IInput.hpp"
#include "platform/INetwork.hpp"
#include "platform/INotifications.hpp"

class QRhi;

namespace bps::platform {

// QT FIRST, NATIVE FOR THE REMAINDER.
//
// These four services used to exist once per OS (Windows IP Helper / Linux /proc + sysfs / macOS
// getifaddrs + AF_LINK; three notification mechanisms; three input enumerators; three environment
// readers). Qt answers each question identically on every OS, so the answer now comes from ONE Qt
// implementation; a per-OS piece is left only where Qt has no API:
//
//   QtNetwork         adapters, MACs, addresses, hostname, reachability, proxy         <- QNetworkInterface
//                     the firewall rule NDI needs                                      <- IFirewall (Windows, Linux)
//                     (gateway and DNS servers are not read: nothing in the app needs them)
//   QtEnvironment     OS name/version/arch, hostname, user, locale, time zone, cores    <- QSysInfo, QLocale
//                     GPU name (the adapter that draws)                                 <- QRhiDriverInfo
//                     CPU model, every GPU, VRAM, total RAM, OS build id               <- native (`native`)
//   QtInput           keyboards, mice, touch, pen (with Qt's own names)                 <- QInputDevice alone
//   QtNotifications   the desktop notification (toast / Notification Center /           <- the platform theme's
//                     freedesktop)                                                          tray icon alone

class QtNetwork final : public INetwork {
public:
    // `firewall`: the OS firewall adapter (Windows, Linux); none on macOS, where the rules belong to the OS.
    explicit QtNetwork(IFirewall* firewall = nullptr) : firewall_(firewall) {}
    std::string Hostname() const override;
    std::vector<NetworkAdapterInfo> Adapters() const override;
    Result<std::string> IpAddress() const override;
    Result<bool> InternetAvailable() const override;
    // Qt has no default-route or resolver API, and nothing in the app needs either: not read on any OS.
    Result<std::string> Gateway() const override;
    std::vector<std::string> DnsServers() const override { return {}; }
    std::string Proxy() const override;   // https_proxy / http_proxy / all_proxy, read by Qt on every OS
    FirewallAccess ProbeInboundAccess(const std::string& appPath, const std::string& ruleName) const override;
    FirewallRequestOutcome RequestInboundAccess(const std::string& appPath, const std::string& ruleName,
                                                const std::string& description, std::string* diag) override;

private:
    IFirewall* firewall_;
};

class QtEnvironment final : public IEnvironment {
public:
    explicit QtEnvironment(IEnvironment& native) : native_(native) {}
    EnvironmentInfo Current() const override;

    // The GPU name on every OS: Qt's renderer (QRhiDriverInfo::deviceName of the main window, published once its
    // scene graph is up) names the adapter that actually draws. Until then — and with Qt Quick's software
    // backend, which has no QRhi — the OS reader's name stands. Process-wide; any thread.
    static void SetRendererGpuName(const std::string& name);
    static std::string RendererGpuName();
    // QRhiDriverInfo::deviceName of `rhi`, trimmed ("" for none). Here, not in the caller, because QRhi's header
    // is Qt's semi-private GUI API, which only the engine links. Call on the thread that owns `rhi`.
    static std::string GpuNameOf(QRhi* rhi);

private:
    IEnvironment& native_;
};

// Qt's input-device list is the whole answer on every OS (no native lister is left).
class QtInput final : public IInput {
public:
    std::vector<InputDeviceInfo> Enumerate() const override;
    bool HasKeyboard() const override;
    bool HasPointer() const override;
};

// The platform theme's tray message on every OS (no native fallback is left: notify-send went with Linux's).
class QtNotifications final : public INotifications {
public:
    bool Supported() const override;
    Result<void> Show(std::string_view title, std::string_view body) override;
};

} // namespace bps::platform
