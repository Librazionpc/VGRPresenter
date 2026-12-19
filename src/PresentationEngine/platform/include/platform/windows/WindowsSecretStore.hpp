#pragma once

// Secrets in Windows Credential Manager, as generic credentials named "VGRPresenter/<key>". A value
// may be at most 2560 bytes (the limit Windows sets for one credential). Links advapi32.

#include "platform/ISecretStore.hpp"

namespace bps::platform {

class WindowsSecretStore final : public ISecretStore {
public:
    bool Available() const noexcept override { return true; }
    Result<void> Store(const std::string& key, const std::string& value) override;
    Result<std::string> Load(const std::string& key) const override;
    Result<void> Remove(const std::string& key) override;
};

} // namespace bps::platform
