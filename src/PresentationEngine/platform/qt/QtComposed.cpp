// QtComposed — Qt-first network, environment, input and notifications (see QtComposed.hpp).

#include "platform/qt/QtComposed.hpp"

#include "platform/qt/QtGuiThread.hpp"

#include <QCoreApplication>
#include <QGuiApplication>
#include <QHostAddress>
#include <QHostInfo>
#include <QIcon>
#include <QInputDevice>
#include <QLocale>
#include <QNetworkInformation>
#include <QNetworkInterface>
#include <QSysInfo>
#include <QThread>
#include <QTimeZone>
#include <QTimer>
#include <private/qguiapplication_p.h>
#include <rhi/qrhi.h>   // QRhiDriverInfo (QtEnvironment::GpuNameOf)
#include <qpa/qplatformsystemtrayicon.h>
#include <qpa/qplatformtheme.h>

#include <algorithm>
#include <memory>
#include <mutex>

namespace bps::platform {
namespace {

std::string Lower(QString s) { return s.toLower().toStdString(); }

} // namespace

// ===========================================================================================
// Network
// ===========================================================================================
std::string QtNetwork::Hostname() const {
    QString name = QHostInfo::localHostName();
    if (name.isEmpty()) name = QSysInfo::machineHostName();
    return name.toStdString();
}

std::vector<NetworkAdapterInfo> QtNetwork::Adapters() const {
    std::vector<NetworkAdapterInfo> out;
    for (const QNetworkInterface& nic : QNetworkInterface::allInterfaces()) {
        NetworkAdapterInfo info;
        info.name = nic.humanReadableName().isEmpty() ? nic.name().toStdString() : nic.humanReadableName().toStdString();
        info.mac = Lower(nic.hardwareAddress());   // the contract spells it "aa:bb:cc:dd:ee:ff"
        info.isUp = nic.flags().testFlag(QNetworkInterface::IsUp);
        info.isLoopback = nic.flags().testFlag(QNetworkInterface::IsLoopBack);
        for (const QNetworkAddressEntry& entry : nic.addressEntries()) {
            QHostAddress ip = entry.ip();
            ip.setScopeId(QString());   // "fe80::1%eth0" -> "fe80::1"
            if (ip.protocol() == QAbstractSocket::IPv4Protocol) info.ipv4.push_back(ip.toString().toStdString());
            else if (ip.protocol() == QAbstractSocket::IPv6Protocol) info.ipv6.push_back(ip.toString().toStdString());
        }
        out.push_back(std::move(info));
    }
    return out;
}

Result<std::string> QtNetwork::IpAddress() const {
    for (const NetworkAdapterInfo& a : Adapters())
        if (a.isUp && !a.isLoopback && !a.ipv4.empty()) return a.ipv4.front();
    return Error::Make(Err::NotFound, "Network", "no non-loopback IPv4 address found");
}

Result<bool> QtNetwork::InternetAvailable() const {
    // Qt's reachability backend where the platform ships one (NetworkListManager, SCNetworkReachability,
    // NetworkManager). "Unknown" or no backend: a network interface that is up and holds an address a router
    // gave it (not loopback, not IPv4 link-local 169.254.x.x, not IPv6 link-local) — best effort, as before.
    static const bool loaded = QNetworkInformation::loadDefaultBackend();
    if (loaded) {
        if (QNetworkInformation* info = QNetworkInformation::instance()) {
            switch (info->reachability()) {
            case QNetworkInformation::Reachability::Online: return true;
            case QNetworkInformation::Reachability::Disconnected: return false;
            default: break;   // Local / Site / Unknown: look at the interfaces
            }
        }
    }
    for (const QNetworkInterface& nic : QNetworkInterface::allInterfaces()) {
        const auto flags = nic.flags();
        if (!flags.testFlag(QNetworkInterface::IsUp) || !flags.testFlag(QNetworkInterface::IsRunning)
            || flags.testFlag(QNetworkInterface::IsLoopBack))
            continue;
        for (const QNetworkAddressEntry& entry : nic.addressEntries()) {
            const QHostAddress ip = entry.ip();
            if (!ip.isLoopback() && !ip.isLinkLocal()) return true;
        }
    }
    return false;
}

Result<std::string> QtNetwork::Gateway() const {
    return Error::Make(Err::NotFound, "Network", "the default gateway is not read (Qt has no API for it)");
}

std::string QtNetwork::Proxy() const {
    for (const char* var : {"https_proxy", "HTTPS_PROXY", "http_proxy", "HTTP_PROXY", "all_proxy", "ALL_PROXY"}) {
        const QString value = qEnvironmentVariable(var);
        if (!value.isEmpty()) return value.toStdString();
    }
    return {};
}

INetwork::FirewallAccess QtNetwork::ProbeInboundAccess(const std::string& appPath, const std::string& ruleName) const {
    return firewall_ ? firewall_->ProbeInboundAccess(appPath, ruleName) : FirewallAccess::Unavailable;
}

INetwork::FirewallRequestOutcome QtNetwork::RequestInboundAccess(const std::string& appPath, const std::string& ruleName,
                                                                 const std::string& description, std::string* diag) {
    if (firewall_)
        return firewall_->RequestInboundAccess(appPath, ruleName, description, diag);
    if (diag) *diag = "inbound firewall rules are managed by the operating system";
    return FirewallRequestOutcome::Unavailable;
}

// ===========================================================================================
// Environment
// ===========================================================================================
namespace {
std::mutex g_rendererGpuMutex;
std::string g_rendererGpuName;
} // namespace

void QtEnvironment::SetRendererGpuName(const std::string& name) {
    std::lock_guard<std::mutex> lock(g_rendererGpuMutex);
    g_rendererGpuName = name;
}

std::string QtEnvironment::RendererGpuName() {
    std::lock_guard<std::mutex> lock(g_rendererGpuMutex);
    return g_rendererGpuName;
}

std::string QtEnvironment::GpuNameOf(QRhi* rhi) {
    return rhi ? rhi->driverInfo().deviceName.trimmed().toStdString() : std::string();
}

EnvironmentInfo QtEnvironment::Current() const {
    EnvironmentInfo info = native_.Current();   // CPU model, the OS's GPU names, RAM, build id live here
    if (std::string drawn = RendererGpuName(); !drawn.empty()) {
        // Qt's name for the adapter that draws wins on every OS; it joins the adapter list if the OS reader did
        // not list it (macOS lists none; Linux's reader only knows the maker of a non-NVIDIA chip).
        const bool listed = std::find(info.gpuNames.begin(), info.gpuNames.end(), drawn) != info.gpuNames.end();
        if (!listed) info.gpuNames.push_back(drawn);
        info.gpuName = std::move(drawn);
    }
    auto take = [](std::string& field, const QString& qt) { if (!qt.isEmpty()) field = qt.toStdString(); };
    take(info.osName, QSysInfo::prettyProductName());
    take(info.osVersion, QSysInfo::kernelVersion());
    take(info.arch, QSysInfo::currentCpuArchitecture());
    take(info.hostname, QSysInfo::machineHostName());
    take(info.locale, QLocale::system().name().replace(QLatin1Char('_'), QLatin1Char('-')));
    take(info.timezone, QString::fromLatin1(QTimeZone::systemTimeZoneId()));
    QString user = qEnvironmentVariable("USERNAME");
    if (user.isEmpty()) user = qEnvironmentVariable("USER");
    if (user.isEmpty()) user = qEnvironmentVariable("LOGNAME");
    take(info.username, user);
    if (info.buildNumber.empty()) info.buildNumber = QSysInfo::productVersion().toStdString();
    if (const int cores = QThread::idealThreadCount(); cores > 0) info.coreCount = static_cast<unsigned>(cores);
    return info;
}

// ===========================================================================================
// Input
// ===========================================================================================
namespace {
InputDeviceKind KindOf(const QInputDevice* d) {
    switch (d->type()) {
    case QInputDevice::DeviceType::Keyboard: return InputDeviceKind::Keyboard;
    case QInputDevice::DeviceType::Mouse: return InputDeviceKind::Mouse;
    case QInputDevice::DeviceType::TouchScreen:
    case QInputDevice::DeviceType::TouchPad: return InputDeviceKind::Touch;
    case QInputDevice::DeviceType::Stylus:
    case QInputDevice::DeviceType::Airbrush:
    case QInputDevice::DeviceType::Puck: return InputDeviceKind::Pen;
    default: return InputDeviceKind::Other;
    }
}
} // namespace

std::vector<InputDeviceInfo> QtInput::Enumerate() const {
    if (!qobject_cast<QGuiApplication*>(QCoreApplication::instance())) return {};
    // Qt's list, read on the GUI thread where its device registry lives.
    return OnGuiThreadOr([]() {
        std::vector<InputDeviceInfo> list;
        for (const QInputDevice* d : QInputDevice::devices()) {
            if (d->type() == QInputDevice::DeviceType::Unknown || d->type() == QInputDevice::DeviceType::AllDevices)
                continue;
            InputDeviceInfo info;
            info.name = d->name().toStdString();
            info.kind = KindOf(d);
            info.id = d->systemId() != 0 ? "qt" + std::to_string(d->systemId()) : info.name;
            list.push_back(std::move(info));
        }
        return list;
    }, std::vector<InputDeviceInfo>{});
}

bool QtInput::HasKeyboard() const {
    for (const auto& d : Enumerate()) if (d.kind == InputDeviceKind::Keyboard) return true;
    return false;
}

bool QtInput::HasPointer() const {
    for (const auto& d : Enumerate())
        if (d.kind == InputDeviceKind::Mouse || d.kind == InputDeviceKind::Touch || d.kind == InputDeviceKind::Pen) return true;
    return false;
}

// ===========================================================================================
// Notifications: the platform theme's tray icon is the one cross-OS notification Qt has without Widgets
// (Windows toast balloon, macOS Notification Center, freedesktop.org Notifications over D-Bus).
// ===========================================================================================
namespace {
std::unique_ptr<QPlatformSystemTrayIcon> NewTray() {
    if (!qobject_cast<QGuiApplication*>(QCoreApplication::instance())) return nullptr;
    QPlatformTheme* theme = QGuiApplicationPrivate::platformTheme();
    if (!theme) return nullptr;
    std::unique_ptr<QPlatformSystemTrayIcon> tray(theme->createPlatformSystemTrayIcon());
    if (!tray || !tray->isSystemTrayAvailable() || !tray->supportsMessages()) return nullptr;
    return tray;
}
} // namespace

bool QtNotifications::Supported() const {
    const bool qt = OnGuiThreadOr([] { return NewTray() != nullptr; }, false);
    return qt;
}

Result<void> QtNotifications::Show(std::string_view title, std::string_view body) {
    const QString t = QString::fromUtf8(title.data(), static_cast<qsizetype>(title.size()));
    const QString b = QString::fromUtf8(body.data(), static_cast<qsizetype>(body.size()));
    const bool shown = OnGuiThreadOr([&] {
        std::unique_ptr<QPlatformSystemTrayIcon> tray = NewTray();
        if (!tray) return false;
        QIcon icon = QGuiApplication::windowIcon();
        if (icon.isNull()) icon = QIcon(QStringLiteral(":/app/app-icon.ico"));
        tray->init();
        tray->updateIcon(icon);
        tray->showMessage(t, b, icon, QPlatformSystemTrayIcon::Information, 5000);
        // The tray entry has to outlive the balloon; it is removed once the message has had its time.
        QPlatformSystemTrayIcon* raw = tray.release();
        QTimer::singleShot(8000, QCoreApplication::instance(), [raw] { raw->cleanup(); delete raw; });
        return true;
    }, false);
    if (shown) return Ok();
    return Error::Make(Err::Unsupported, "Notifications",
                       "desktop notifications are shown by Qt once the application window exists");
}

} // namespace bps::platform
