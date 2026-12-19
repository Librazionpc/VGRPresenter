#include "platform/linux/LinuxSecretStore.hpp"

#if defined(BPS_HAVE_LIBSECRET) && __has_include(<libsecret/secret.h>)
#define BPS_SECRET_SERVICE 1
#include <libsecret/secret.h>
#else
#define BPS_SECRET_SERVICE 0
#endif

namespace bps::platform {
namespace {

constexpr const char* kModule = "platform.secrets";

Error SecretError(ErrorCode code, const char* message, int native = 0) {
    Error e = Error::Make(code, kModule, message);
    e.nativeError = native;
    return e;
}

bool ValidKey(const std::string& key) {
    return !key.empty() && key.size() <= 512 && key.find('\0') == std::string::npos;
}

#if BPS_SECRET_SERVICE
// One attribute, "key", under our own schema name.
const SecretSchema* Schema() {
    static const SecretSchema schema = [] {
        SecretSchema s{};
        s.name = "org.vgrpresenter.Secret";
        s.flags = SECRET_SCHEMA_NONE;
        s.attributes[0].name = "key";
        s.attributes[0].type = SECRET_SCHEMA_ATTRIBUTE_STRING;
        return s;
    }();
    return &schema;
}

Error ServiceError(const char* message, GError* error) {
    const int native = error ? error->code : 0;
    if (error) g_error_free(error);
    return SecretError(Err::IoError, message, native);
}
#endif

} // namespace

bool LinuxSecretStore::Available() const noexcept { return BPS_SECRET_SERVICE != 0; }

Result<void> LinuxSecretStore::Store(const std::string& key, const std::string& value) {
    if (!ValidKey(key))
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
#if BPS_SECRET_SERVICE
    // The Secret Service takes a password as a C string.
    if (value.find('\0') != std::string::npos)
        return SecretError(Err::InvalidArgument, "the secret is not text");
    GError* error = nullptr;
    const gboolean stored = secret_password_store_sync(
        Schema(), SECRET_COLLECTION_DEFAULT, "VGRPresenter sign-in", value.c_str(), nullptr, &error,
        "key", key.c_str(), nullptr);
    if (!stored || error)
        return ServiceError("the keyring could not save the secret", error);
    return Ok();
#else
    (void)value;
    return SecretError(Err::Unsupported, "this build has no password store on Linux");
#endif
}

Result<std::string> LinuxSecretStore::Load(const std::string& key) const {
    if (!ValidKey(key))
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
#if BPS_SECRET_SERVICE
    GError* error = nullptr;
    gchar* found = secret_password_lookup_sync(Schema(), nullptr, &error, "key", key.c_str(), nullptr);
    if (error)
        return ServiceError("the keyring could not read the secret", error);
    if (!found)
        return SecretError(Err::NotFound, "no such secret");
    std::string value = found;
    secret_password_free(found);
    return value;
#else
    return SecretError(Err::NotFound, "no such secret");
#endif
}

Result<void> LinuxSecretStore::Remove(const std::string& key) {
    if (!ValidKey(key))
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
#if BPS_SECRET_SERVICE
    GError* error = nullptr;
    (void)secret_password_clear_sync(Schema(), nullptr, &error, "key", key.c_str(), nullptr);
    if (error)
        return ServiceError("the keyring could not remove the secret", error);
#endif
    return Ok();
}

} // namespace bps::platform
