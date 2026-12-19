#include "TestHarness.hpp"

#if defined(_WIN32)
#include "platform/windows/WindowsSecretStore.hpp"
#elif defined(__APPLE__)
#include "platform/macos/MacOSSecretStore.hpp"
#else
#include "platform/linux/LinuxSecretStore.hpp"
#endif

#include <chrono>
#include <cstdio>
#include <string>

namespace {
#if defined(_WIN32)
using NativeSecretStore = bps::platform::WindowsSecretStore;
#elif defined(__APPLE__)
using NativeSecretStore = bps::platform::MacOSSecretStore;
#else
using NativeSecretStore = bps::platform::LinuxSecretStore;
#endif
} // namespace

// Writes to the real password store of whoever runs the tests, under a "test." name of its own, and
// removes it again.
void TestSecretStore() {
    using namespace bps;
    NativeSecretStore store;
    const std::string key =
        "test." + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count());

    if (!store.Available()) {
        const auto refused = store.Store(key, "x");
        CHECK(!refused.ok());
        CHECK(!refused.ok() && refused.error().code == Err::Unsupported);
        return;
    }

    const std::string first = "first value \xC3\xA9 \"quoted\"";
    const auto stored = store.Store(key, first);
#if !defined(_WIN32) && !defined(__APPLE__)
    if (!stored.ok()) {
        std::printf("secret store: no keyring running here, skipped\n");
        return;
    }
#endif
    CHECK(stored.ok());

    const auto read = store.Load(key);
    CHECK(read.ok() && read.value() == first);

    CHECK(store.Store(key, "second").ok());   // replaces
    const auto again = store.Load(key);
    CHECK(again.ok() && again.value() == "second");

    CHECK(store.Remove(key).ok());
    const auto gone = store.Load(key);
    CHECK(!gone.ok() && gone.error().code == Err::NotFound);
    CHECK(store.Remove(key).ok());            // absent key = success

    CHECK(!store.Store("", "x").ok());
}
