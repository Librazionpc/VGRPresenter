#pragma once

// Secrets in the macOS Keychain, as generic passwords of the service "VGRPresenter" with the key as
// the account. Links the Security and CoreFoundation frameworks.

#include "platform/ISecretStore.hpp"

namespace bps::platform {

class MacOSSecretStore final : public ISecretStore {
public:
    bool Available() const noexcept override { return true; }
    Result<void> Store(const std::string& key, const std::string& value) override;
    Result<std::string> Load(const std::string& key) const override;
    Result<void> Remove(const std::string& key) override;
};

} // namespace bps::platform
