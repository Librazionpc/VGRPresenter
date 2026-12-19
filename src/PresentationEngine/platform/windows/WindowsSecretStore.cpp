#include "platform/windows/WindowsSecretStore.hpp"

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <wincred.h>

namespace bps::platform {
namespace {

constexpr const char* kModule = "platform.secrets";

Error SecretError(ErrorCode code, const char* message, DWORD native = 0) {
    Error e = Error::Make(code, kModule, message);
    e.nativeError = static_cast<int>(native);
    return e;
}

// "VGRPresenter/<key>" in UTF-16; empty when the key is empty or not valid UTF-8.
std::wstring TargetName(const std::string& key) {
    if (key.empty() || key.size() > 512 || key.find('\0') != std::string::npos)
        return {};
    const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, key.data(),
                                           static_cast<int>(key.size()), nullptr, 0);
    if (length <= 0)
        return {};
    std::wstring wide(static_cast<size_t>(length), L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, key.data(), static_cast<int>(key.size()),
                        wide.data(), length);
    return L"VGRPresenter/" + wide;
}

} // namespace

Result<void> WindowsSecretStore::Store(const std::string& key, const std::string& value) {
    std::wstring target = TargetName(key);
    if (target.empty())
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
    if (value.size() > CRED_MAX_CREDENTIAL_BLOB_SIZE)
        return SecretError(Err::LimitExceeded, "the secret is too long for Windows to keep");

    wchar_t user[] = L"VGRPresenter";
    CREDENTIALW credential{};
    credential.Type = CRED_TYPE_GENERIC;
    credential.TargetName = target.data();
    credential.UserName = user;
    credential.CredentialBlobSize = static_cast<DWORD>(value.size());
    credential.CredentialBlob = reinterpret_cast<LPBYTE>(const_cast<char*>(value.data()));
    credential.Persist = CRED_PERSIST_LOCAL_MACHINE;   // this user on this PC; does not roam
    if (!CredWriteW(&credential, 0))
        return SecretError(Err::IoError, "Windows could not save the secret", GetLastError());
    return Ok();
}

Result<std::string> WindowsSecretStore::Load(const std::string& key) const {
    const std::wstring target = TargetName(key);
    if (target.empty())
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");

    PCREDENTIALW found = nullptr;
    if (!CredReadW(target.c_str(), CRED_TYPE_GENERIC, 0, &found)) {
        const DWORD error = GetLastError();
        if (error == ERROR_NOT_FOUND)
            return SecretError(Err::NotFound, "no such secret", error);
        return SecretError(Err::IoError, "Windows could not read the secret", error);
    }
    std::string value;
    if (found->CredentialBlob && found->CredentialBlobSize)
        value.assign(reinterpret_cast<const char*>(found->CredentialBlob), found->CredentialBlobSize);
    CredFree(found);
    return value;
}

Result<void> WindowsSecretStore::Remove(const std::string& key) {
    const std::wstring target = TargetName(key);
    if (target.empty())
        return SecretError(Err::InvalidArgument, "the secret's name is not valid");
    if (!CredDeleteW(target.c_str(), CRED_TYPE_GENERIC, 0)) {
        const DWORD error = GetLastError();
        if (error != ERROR_NOT_FOUND)
            return SecretError(Err::IoError, "Windows could not remove the secret", error);
    }
    return Ok();
}

} // namespace bps::platform
