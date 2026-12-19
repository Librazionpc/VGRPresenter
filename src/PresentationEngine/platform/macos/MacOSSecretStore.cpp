#include "platform/macos/MacOSSecretStore.hpp"

#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>

namespace bps::platform {
namespace {

constexpr const char* kModule = "platform.secrets";

Error SecretError(ErrorCode code, const char* message, OSStatus native = 0) {
    Error e = Error::Make(code, kModule, message);
    e.nativeError = static_cast<int>(native);
    return e;
}

// Owns one CoreFoundation object.
template <typename T>
class Cf {
public:
    explicit Cf(T ref = nullptr) : ref_(ref) {}
    ~Cf() {
        if (ref_) CFRelease(ref_);
    }
    Cf(const Cf&) = delete;
    Cf& operator=(const Cf&) = delete;
    T get() const { return ref_; }
    explicit operator bool() const { return ref_ != nullptr; }

private:
    T ref_;
};

CFStringRef MakeString(const std::string& s) {
    return CFStringCreateWithBytes(kCFAllocatorDefault, reinterpret_cast<const UInt8*>(s.data()),
                                   static_cast<CFIndex>(s.size()), kCFStringEncodingUTF8, false);
}

bool ValidKey(const std::string& key) {
    return !key.empty() && key.size() <= 512 && key.find('\0') == std::string::npos;
}

// {generic password, service VGRPresenter, account <key>} — what every call searches by.
CFMutableDictionaryRef MakeQuery(CFStringRef account) {
    CFMutableDictionaryRef query = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (!query) return nullptr;
    CFDictionarySetValue(query, kSecClass, kSecClassGenericPassword);
    CFDictionarySetValue(query, kSecAttrService, CFSTR("VGRPresenter"));
    CFDictionarySetValue(query, kSecAttrAccount, account);
    return query;
}

} // namespace

Result<void> MacOSSecretStore::Store(const std::string& key, const std::string& value) {
    if (!ValidKey(key))
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
    Cf<CFStringRef> account(MakeString(key));
    if (!account)
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
    Cf<CFMutableDictionaryRef> query(MakeQuery(account.get()));
    Cf<CFDataRef> data(CFDataCreate(kCFAllocatorDefault, reinterpret_cast<const UInt8*>(value.data()),
                                    static_cast<CFIndex>(value.size())));
    if (!query || !data)
        return SecretError(Err::OutOfMemory, "could not prepare the secret");

    Cf<CFMutableDictionaryRef> change(CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
    if (!change)
        return SecretError(Err::OutOfMemory, "could not prepare the secret");
    CFDictionarySetValue(change.get(), kSecValueData, data.get());

    OSStatus status = SecItemUpdate(query.get(), change.get());
    if (status == errSecItemNotFound) {
        CFDictionarySetValue(query.get(), kSecValueData, data.get());
        status = SecItemAdd(query.get(), nullptr);
    }
    if (status != errSecSuccess)
        return SecretError(Err::IoError, "the Keychain could not save the secret", status);
    return Ok();
}

Result<std::string> MacOSSecretStore::Load(const std::string& key) const {
    if (!ValidKey(key))
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
    Cf<CFStringRef> account(MakeString(key));
    if (!account)
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
    Cf<CFMutableDictionaryRef> query(MakeQuery(account.get()));
    if (!query)
        return SecretError(Err::OutOfMemory, "could not prepare the search");
    CFDictionarySetValue(query.get(), kSecReturnData, kCFBooleanTrue);
    CFDictionarySetValue(query.get(), kSecMatchLimit, kSecMatchLimitOne);

    CFTypeRef result = nullptr;
    const OSStatus status = SecItemCopyMatching(query.get(), &result);
    Cf<CFTypeRef> owned(result);
    if (status == errSecItemNotFound)
        return SecretError(Err::NotFound, "no such secret", status);
    if (status != errSecSuccess || !result || CFGetTypeID(result) != CFDataGetTypeID())
        return SecretError(Err::IoError, "the Keychain could not read the secret", status);
    const CFDataRef data = static_cast<CFDataRef>(result);
    return std::string(reinterpret_cast<const char*>(CFDataGetBytePtr(data)),
                       static_cast<size_t>(CFDataGetLength(data)));
}

Result<void> MacOSSecretStore::Remove(const std::string& key) {
    if (!ValidKey(key))
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
    Cf<CFStringRef> account(MakeString(key));
    if (!account)
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
    Cf<CFMutableDictionaryRef> query(MakeQuery(account.get()));
    if (!query)
        return SecretError(Err::OutOfMemory, "could not prepare the search");
    const OSStatus status = SecItemDelete(query.get());
    if (status != errSecSuccess && status != errSecItemNotFound)
        return SecretError(Err::IoError, "the Keychain could not remove the secret", status);
    return Ok();
}

} // namespace bps::platform
