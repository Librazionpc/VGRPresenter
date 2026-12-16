#pragma once

#include "core/common/Common.hpp"

#include <string>
#include <vector>

namespace bps::platform {
struct EnvironmentInfo {
    std::string osName;      // "Ubuntu 24.04 LTS", "Windows 11", ...
    std::string osVersion;   // kernel / build release
    std::string arch;        // "x86_64", "aarch64"
    std::string buildNumber; // OS build id ("" when unknown)
    std::string cpuModel;    // e.g. "AMD Ryzen 7 7840U" (best effort)
    // The graphics adapter that draws the interface, by Qt's renderer (QRhiDriverInfo::deviceName) on every OS
    // once the main window is up (QtEnvironment::SetRendererGpuName); until then the OS's own answer. Best effort,
    // e.g. "NVIDIA GeForce RTX 4070".
    std::string gpuName;
    // Every graphics adapter in the machine (gpuName included), best effort: a laptop with an Intel and an NVIDIA
    // chip lists both. The video encoders are matched against these (an encoder lives on its own maker's chip,
    // whichever one draws the interface).
    std::vector<std::string> gpuNames;
    uint64_t totalRamBytes = 0;
    unsigned coreCount = 0;
    std::string username;
    std::string hostname;
    std::string locale;      // "en-US"
    std::string timezone;    // "UTC", "America/New_York"
};

class IEnvironment {
public:
    virtual ~IEnvironment() = default;
    virtual EnvironmentInfo Current() const = 0;
};
} // namespace bps::platform