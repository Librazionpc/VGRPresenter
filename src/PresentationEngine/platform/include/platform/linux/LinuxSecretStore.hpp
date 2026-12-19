#pragma once

// Secrets in the desktop's Secret Service (GNOME Keyring, KWallet) through libsecret.
//
// libsecret is optional: build with BPS_HAVE_LIBSECRET and its include / link flags
// (pkg-config libsecret-1). Without it Available() is false and Store() answers Err::Unsupported —
// never a plain file instead. With it, a desktop whose keyring is not running or stays locked makes
// Store() / Load() answer Err::IoError.

#include "platform/ISecretStore.hpp"

namespace bps::platform {

class LinuxSecretStore final : public ISecretStore {
public:
    bool Available() const noexcept override;
    Result<void> Store(const std::string& key, const std::string& value) override;
    Result<std::string> Load(const std::string& key) const override;
    Result<void> Remove(const std::string& key) override;
};

} // namespace bps::platform
