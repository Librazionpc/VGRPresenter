#pragma once

#include "core/common/Common.hpp"

#include <string>

namespace bps::platform {

// Small secrets (a sign-in token) kept by the operating system's own password store, encrypted for
// this user. There is deliberately no file fallback: where the system has no store, Available() is
// false and nothing is kept. A value is never logged and never appears in an Error.
class ISecretStore {
public:
    virtual ~ISecretStore() = default;

    virtual bool Available() const noexcept = 0;
    virtual Result<void> Store(const std::string& key, const std::string& value) = 0;   // replaces
    virtual Result<std::string> Load(const std::string& key) const = 0;                 // Err::NotFound when absent
    virtual Result<void> Remove(const std::string& key) = 0;                            // absent key = success
};

} // namespace bps::platform
