#pragma once

// THE LINUX FIREWALL CHECK — the only network code left on Linux. Everything else about the network is
// QtNetwork's (QtComposed.hpp); this is passed to it as its IFirewall. It can only TELL whether a firewall
// (ufw or firewalld) is running: adding a rule needs root and differs per tool, so the app does not try.

#include "platform/INetwork.hpp"

namespace bps::platform {

class LinuxFirewall final : public IFirewall {
public:
    // Allowed when no firewall is running; Unavailable when one is (the rule is the administrator's to add).
    INetwork::FirewallAccess ProbeInboundAccess(const std::string& appPath,
                                                const std::string& ruleName) const override;
    INetwork::FirewallRequestOutcome RequestInboundAccess(const std::string& appPath,
                                                          const std::string& ruleName,
                                                          const std::string& description,
                                                          std::string* diag) override;
};

} // namespace bps::platform
