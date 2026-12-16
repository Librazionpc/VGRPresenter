#pragma once

// THE WINDOWS FIREWALL RULE NDI NEEDS — the only network code left on Windows. Everything else about the
// network (host name, adapters, addresses, reachability, proxy) is QtNetwork's (QtComposed.hpp); this is
// passed to it as its IFirewall. A bounded `netsh` run (through QProcess) reads and adds the rule, and when
// the silent add is refused the same rule goes through the UAC consent prompt (ShellExecuteEx "runas":
// Windows only, Qt has no equivalent).

#include "platform/INetwork.hpp"

namespace bps::platform {

class WindowsFirewall final : public IFirewall {
public:
    INetwork::FirewallAccess ProbeInboundAccess(const std::string& appPath,
                                                const std::string& ruleName) const override;
    INetwork::FirewallRequestOutcome RequestInboundAccess(const std::string& appPath,
                                                          const std::string& ruleName,
                                                          const std::string& description,
                                                          std::string* diag) override;
};

} // namespace bps::platform
