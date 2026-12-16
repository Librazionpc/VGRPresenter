#include "platform/qt/QtScreens.hpp"

#include <QCoreApplication>
#include <QGuiApplication>
#include <QList>
#include <QRect>
#include <QRegularExpression>
#include <QScreen>

#ifdef Q_OS_WIN
#include <windows.h>
#include <QtGui/qscreen_platform.h>   // QNativeInterface::QWindowsScreen (the HMONITOR)
#endif

namespace bps::platform::qtscreens {
namespace {
// SELF-TEST ONLY: every display reports one name and no serial — two identical projectors.
bool TwinScreens()
{
    static const bool twins = qEnvironmentVariableIsSet("VGR_SELFTEST")
                              && qEnvironmentVariableIsSet("VGR_TWIN_SCREENS");
    return twins;
}
} // namespace

QString ConnectorName(const QString& name)
{
    QString out = name.trimmed();
    // One canonical form for every source of a connector name (see the header). A name that is not a
    // connector is left exactly as it came in.
    static const QRegularExpression card(QStringLiteral("^card\\d+-(.+)$"));
    if (const QRegularExpressionMatch m = card.match(out); m.hasMatch())
        out = m.captured(1);
    static const QRegularExpression channel(QStringLiteral("^HDMI-[A-Z]-(\\d+)$"));
    if (const QRegularExpressionMatch m = channel.match(out); m.hasMatch())
        out = QStringLiteral("HDMI-") + m.captured(1);
    return out;
}

QString ModelName(const QScreen* screen)
{
    if (TwinScreens()) return QStringLiteral("Twin");
    const QString name = screen->name().trimmed();
    if (!name.isEmpty()) return name;
    // Some Wayland compositors report no output name at all. The model is the best stable name left; an
    // empty one would give every such screen the same key.
    const QString model = screen->model().trimmed();
    return model.isEmpty() ? QStringLiteral("display") : model;
}

QString Serial(const QScreen* screen)
{
    return TwinScreens() ? QString() : screen->serialNumber().trimmed();
}

QString Place(const QScreen* screen)
{
    return QStringLiteral("%1,%2").arg(screen->geometry().x()).arg(screen->geometry().y());
}

QString Key(const QScreen* screen)
{
    // The canonical connector: a key saved as "HDMI-A-1" still means this display, and the key does not
    // depend on which desktop reported the name (docs/platform/qt_first_platform.md, Linux).
    const QString name = ConnectorName(ModelName(screen));
    const QString serial = Serial(screen);
    bool sameName = false;
    bool sameSerial = false;
    for (const QScreen* other : QGuiApplication::screens()) {
        if (other == screen || ConnectorName(ModelName(other)) != name)
            continue;
        sameName = true;
        sameSerial = sameSerial || Serial(other) == serial;
    }
    if (!serial.isEmpty() && !sameSerial)
        return name + QStringLiteral("|sn:") + serial;
    if (sameName)
        return name + QStringLiteral("|at:") + Place(screen);
    return name;
}

namespace {
// DisplayLabel() writes "HDMI-1 (1920,0)" for one of two displays of the same name. That label is what a
// saved roster keeps, so it must resolve too: it is the "|at:" key in another spelling.
QString LabelToKey(const QString& label)
{
    static const QRegularExpression tail(QStringLiteral("^(.*) \\((\\d+),(\\d+)\\)$"));
    const QRegularExpressionMatch m = tail.match(label.trimmed());
    if (!m.hasMatch()) return label.trimmed();
    return m.captured(1) + QStringLiteral("|at:") + m.captured(2) + QLatin1Char(',') + m.captured(3);
}
} // namespace

QScreen* Find(const QString& key)
{
    if (key.isEmpty() || !qobject_cast<QGuiApplication*>(QCoreApplication::instance()))
        return nullptr;
    const QList<QScreen*> screens = QGuiApplication::screens();
    for (QScreen* s : screens)
        if (Key(s) == key)
            return s;
    // A roster saved the label ("HDMI-1 (0,0)") or a name from before the Qt display list: the connector
    // the way /sys wrote it ("card0-HDMI-A-1") or the way the kernel names it ("HDMI-A-1"). The canonical
    // connector compares all of them to the one the desktop reports now.
    const QString wanted = LabelToKey(key);
    const int bar = wanted.lastIndexOf(QLatin1Char('|'));
    const QString name = bar < 0 ? wanted : wanted.left(bar);
    const QString suffix = bar < 0 ? QString() : wanted.mid(bar + 1);
    for (QScreen* s : screens) {
        if (ConnectorName(ModelName(s)) != ConnectorName(name))
            continue;
        if (suffix.isEmpty()                                     // a roster saved by name alone
            || suffix == QStringLiteral("sn:") + Serial(s)
            || suffix == QStringLiteral("at:") + Place(s))
            return s;
    }
    return nullptr;
}

QString DisplayLabel(const QScreen* screen)
{
    const QString name = ModelName(screen);
    for (const QScreen* other : QGuiApplication::screens())
        if (other != screen && ModelName(other) == name)
            return name + QStringLiteral(" (") + Place(screen) + QLatin1Char(')');
    return name;
}

QScreen* FindByWindowsDeviceName(const QString& deviceName)
{
#ifdef Q_OS_WIN
    if (!deviceName.startsWith(QStringLiteral("\\\\.\\DISPLAY"), Qt::CaseInsensitive)
        || !qobject_cast<QGuiApplication*>(QCoreApplication::instance()))
        return nullptr;
    // Qt hands out each screen's HMONITOR; its device name is the one thing only the OS can say.
    for (QScreen* s : QGuiApplication::screens()) {
        auto* native = s->nativeInterface<QNativeInterface::QWindowsScreen>();
        if (!native)
            continue;
        MONITORINFOEXW info{};
        info.cbSize = sizeof(info);
        if (GetMonitorInfoW(native->handle(), &info)
            && QString::fromWCharArray(info.szDevice).compare(deviceName, Qt::CaseInsensitive) == 0)
            return s;
    }
#else
    (void)deviceName;
#endif
    return nullptr;
}

} // namespace bps::platform::qtscreens
