#include "platform/windows/WindowsFirewall.hpp"
#include "platform/windows/WinUtil.hpp"

#include <QProcess>
#include <QString>
#include <QStringList>

#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <format>
#include <string>

// The Windows Firewall rule NDI needs (see WindowsFirewall.hpp): a bounded netsh run, and then the UAC
// consent prompt when the silent attempt is refused. QtNetwork forwards Probe/RequestInboundAccess here.

namespace bps::platform {
namespace {
struct NetshResult {
    std::string output;
    int exitCode = -1;
};

// One hidden netsh run (QProcess: no console window from a GUI app, output and errors in one stream),
// bounded so a probe can never hang its caller. Runs on the EngineWorker's Qt thread.
NetshResult RunNetsh(const QStringList& args) {
    NetshResult result;
    QProcess netsh;
    netsh.setProcessChannelMode(QProcess::MergedChannels);
    netsh.start(QStringLiteral("netsh.exe"), args);
    if (!netsh.waitForStarted(5000))
        return result;
    if (!netsh.waitForFinished(8000)) {
        netsh.kill();
        (void)netsh.waitForFinished(1000);
        return result;
    }
    result.output = QString::fromLocal8Bit(netsh.readAll()).toStdString();
    result.exitCode = netsh.exitStatus() == QProcess::NormalExit ? netsh.exitCode() : -1;
    return result;
}

// netsh's errors arrive as a blank line, the message, then a full usage dump: the log needs the message.
std::string FirstLine(const std::string& text) {
    const auto start = text.find_first_not_of(" \t\r\n");
    if (start == std::string::npos) return {};
    auto end = text.find_first_of("\r\n", start);
    if (end == std::string::npos) end = text.size();
    std::string line = text.substr(start, end - start);
    if (line.size() > 200) line.resize(200);
    return line;
}

QStringList AddRuleArgs(const std::string& ruleName, const std::string& program, const std::string& description) {
    // QProcess quotes each argument, so a value with spaces stays one netsh token ("name=VGR Presenter NDI").
    return {QStringLiteral("advfirewall"), QStringLiteral("firewall"), QStringLiteral("add"), QStringLiteral("rule"),
            QString::fromStdString("name=" + ruleName), QStringLiteral("dir=in"), QStringLiteral("action=allow"),
            QString::fromStdString("program=" + program), QStringLiteral("enable=yes"), QStringLiteral("profile=any"),
            QString::fromStdString("description=" + description)};
}
} // namespace

INetwork::FirewallAccess WindowsFirewall::ProbeInboundAccess(const std::string& appPath,
                                                             const std::string& ruleName) const {
    (void)appPath;   // netsh looks the rule up by name, not by program path
    const NetshResult r = RunNetsh({QStringLiteral("advfirewall"), QStringLiteral("firewall"),
                                    QStringLiteral("show"), QStringLiteral("rule"),
                                    QString::fromStdString("name=" + ruleName)});
    if (r.output.find("No rules match") != std::string::npos)   // whatever exit code netsh gives it
        return INetwork::FirewallAccess::NotAllowed;
    if (r.exitCode != 0)
        return INetwork::FirewallAccess::Unavailable;   // netsh itself unusable
    if (const auto pos = r.output.find("Enabled:"); pos != std::string::npos) {
        const auto valuePos = r.output.find_first_not_of(" \t", pos + 8);
        if (valuePos != std::string::npos && r.output.compare(valuePos, 2, "No") == 0)
            return INetwork::FirewallAccess::NotAllowed;
    }
    return INetwork::FirewallAccess::Allowed;
}

INetwork::FirewallRequestOutcome WindowsFirewall::RequestInboundAccess(
    const std::string& appPath, const std::string& ruleName, const std::string& description,
    std::string* diag) {
    const auto note = [diag](const std::string& line) {
        if (!diag) return;
        if (!diag->empty()) diag->push_back('\n');
        *diag += line;
    };
    if (ProbeInboundAccess(appPath, ruleName) == INetwork::FirewallAccess::Allowed)
        return INetwork::FirewallRequestOutcome::Added;

    std::string program = appPath;
    std::replace(program.begin(), program.end(), '/', '\\');

    // Step 1 — silent, non-elevated attempt.
    if (const NetshResult r = RunNetsh(AddRuleArgs(ruleName, program, description)); r.exitCode == 0) {
        note(std::format("silent add: netsh accepted it — {}", FirstLine(r.output)));
        if (ProbeInboundAccess(appPath, ruleName) == INetwork::FirewallAccess::Allowed)
            return INetwork::FirewallRequestOutcome::Added;
    } else {
        note(std::format("silent add refused (netsh exit {}): {}", r.exitCode, FirstLine(r.output)));
    }

    // Step 2 — the same rule through the UAC consent prompt ("runas": Windows only, no Qt equivalent).
    const std::wstring params = win::Wide(std::format(
        "advfirewall firewall add rule name=\"{}\" dir=in action=allow "
        "program=\"{}\" enable=yes profile=any description=\"{}\"",
        ruleName, program, description));
    SHELLEXECUTEINFOW sei{};
    sei.cbSize = sizeof(sei);
    sei.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_FLAG_NO_UI;
    sei.lpVerb = L"runas";
    sei.lpFile = L"netsh.exe";
    sei.lpParameters = params.c_str();
    sei.nShow = SW_HIDE;
    if (!ShellExecuteExW(&sei)) {
        const DWORD err = GetLastError();
        note(std::format("elevated add: ShellExecuteEx failed (Win32 error {})", err));
        if (err == ERROR_CANCELLED)
            return INetwork::FirewallRequestOutcome::Denied;
        return INetwork::FirewallRequestOutcome::Failed;
    }
    note("elevated add: UAC consent raised — verdict lands on the next probe");
    if (sei.hProcess) CloseHandle(sei.hProcess);   // fire-and-forget; poll via ProbeInboundAccess
    return INetwork::FirewallRequestOutcome::Prompted;
}

} // namespace bps::platform
