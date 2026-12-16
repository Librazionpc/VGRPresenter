#pragma once

#include "core/common/Common.hpp"

#include <string>
#include <vector>

namespace bps::platform {
struct NetworkAdapterInfo {
    std::string name;              // e.g. "eth0", "wlan0", "lo"
    std::string mac;               // "aa:bb:cc:dd:ee:ff" ("" if none)
    std::vector<std::string> ipv4; // addresses
    std::vector<std::string> ipv6;
    bool isUp = false;
    bool isLoopback = false;
};

class INetwork {
public:
    virtual ~INetwork() = default;

    virtual std::string Hostname() const = 0;
    virtual std::vector<NetworkAdapterInfo> Adapters() const = 0;

    // First non-loopback IPv4 address, or an Error.
    virtual Result<std::string> IpAddress() const = 0;

    // Best-effort internet availability (default-route present / DNS reachable).
    virtual Result<bool> InternetAvailable() const = 0;

    // First default-route gateway IPv4 address, or an Error when none is set.
    virtual Result<std::string> Gateway() const = 0;

    // DNS resolver addresses (system resolv.conf), best effort; empty when none.
    virtual std::vector<std::string> DnsServers() const = 0;

    // HTTP(S) proxy from the environment (http_proxy / https_proxy / all_proxy),
    // or an empty string when unset.
    virtual std::string Proxy() const = 0;

    enum class FirewallAccess { Allowed, NotAllowed, Unavailable };

    // Read-only: does an inbound-allow rule for `appPath` already exist?
    // Never prompts/elevates — safe to call on every launch.
    virtual FirewallAccess ProbeInboundAccess(const std::string& appPath,
                                              const std::string& ruleName) const = 0;

    enum class FirewallRequestOutcome { Added, Prompted, Denied, Failed, Unavailable };

    virtual FirewallRequestOutcome RequestInboundAccess(const std::string& appPath,
                                                        const std::string& ruleName,
                                                        const std::string& description,
                                                        std::string* diag = nullptr) = 0;
};
} // namespace bps::platform
namespace bps::platform {
// THE OS FIREWALL'S RULE FOR THIS APP — the one network question Qt cannot answer (NDI needs inbound
// connections). Windows (netsh + UAC) and Linux (ufw / firewalld) have an implementation; the Qt network
// service (QtComposed.hpp) forwards its two firewall calls here and answers Unavailable without one.
class IFirewall {
public:
    virtual ~IFirewall() = default;
    virtual INetwork::FirewallAccess ProbeInboundAccess(const std::string& appPath,
                                                        const std::string& ruleName) const = 0;
    virtual INetwork::FirewallRequestOutcome RequestInboundAccess(const std::string& appPath,
                                                                  const std::string& ruleName,
                                                                  const std::string& description,
                                                                  std::string* diag) = 0;
};
} // namespace bps::platform
