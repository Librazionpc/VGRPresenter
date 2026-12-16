#include "platform/linux/LinuxFirewall.hpp"

#include <QProcess>
#include <QStandardPaths>
#include <QString>
#include <QStringList>

namespace bps::platform {
namespace {
// Runs `tool args` when the tool is installed (a bounded wait: a probe must never hang its caller) and says
// whether its output holds `marker`.
bool ToolSays(const QString& tool, const QStringList& args, const char* marker) {
    const QString path = QStandardPaths::findExecutable(tool);
    if (path.isEmpty())
        return false;
    QProcess p;
    p.setProcessChannelMode(QProcess::MergedChannels);
    p.start(path, args);
    if (!p.waitForStarted(2000))
        return false;
    if (!p.waitForFinished(5000)) {
        p.kill();
        (void)p.waitForFinished(1000);
        return false;
    }
    return p.exitStatus() == QProcess::NormalExit && p.exitCode() == 0
           && QString::fromLocal8Bit(p.readAll()).contains(QLatin1String(marker));
}

bool FirewallActive() {
    return ToolSays(QStringLiteral("ufw"), {QStringLiteral("status")}, "Status: active")
           || ToolSays(QStringLiteral("firewall-cmd"), {QStringLiteral("--state")}, "running");
}
} // namespace

INetwork::FirewallAccess LinuxFirewall::ProbeInboundAccess(const std::string&, const std::string&) const {
    return FirewallActive() ? INetwork::FirewallAccess::Unavailable : INetwork::FirewallAccess::Allowed;
}

INetwork::FirewallRequestOutcome LinuxFirewall::RequestInboundAccess(const std::string& appPath,
                                                                     const std::string& ruleName,
                                                                     const std::string&, std::string* diag) {
    if (ProbeInboundAccess(appPath, ruleName) == INetwork::FirewallAccess::Allowed)
        return INetwork::FirewallRequestOutcome::Added;
    if (diag) *diag = "a firewall (ufw or firewalld) is running: its administrator must allow the app's ports";
    return INetwork::FirewallRequestOutcome::Unavailable;
}

} // namespace bps::platform
