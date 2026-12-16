#include "platform/linux/LinuxEnvironment.hpp"
#include "platform/OsTag.hpp"

#include <pwd.h>
#include <sys/utsname.h>
#include <unistd.h>

#include <filesystem>
#include <fstream>

namespace bps::platform {

namespace {
std::string FirstLine(std::string_view path) {
    std::ifstream in{std::string(path)};
    std::string line;
    if (!std::getline(in, line)) return {};
    return line;
}

std::string CpuModel() {
    std::ifstream cpuinfo("/proc/cpuinfo");
    std::string line;
    while (std::getline(cpuinfo, line)) {
        if (line.rfind("model name", 0) != 0) continue;
        size_t colon = line.find(':');
        if (colon == std::string::npos) continue;
        std::string v = line.substr(colon + 1);
        // strip leading whitespace
        size_t start = v.find_first_not_of(" \t");
        if (start == std::string::npos) return {};
        return v.substr(start);
    }
    return {};
}

std::string GpuName() {
    // NVIDIA exposes a "Model:" line per GPU.
    std::error_code ec;
    for (const auto& entry : std::filesystem::directory_iterator("/proc/driver/nvidia/gpus", ec)) {
        std::ifstream info(entry.path() / "information");
        std::string line;
        while (std::getline(info, line)) {
            if (line.rfind("Model", 0) != 0) continue;
            size_t colon = line.find(':');
            if (colon == std::string::npos) break;
            std::string v = line.substr(colon + 1);
            size_t start = v.find_first_not_of(" \t");
            return start == std::string::npos ? v : v.substr(start);
        }
    }
    // AMD/Intel: map the DRM device vendor id to a family name (best effort).
    for (int card = 0; card < 8; ++card) {
        const std::string base = "/sys/class/drm/card" + std::to_string(card) + "/device";
        std::string vendor = FirstLine(base + "/vendor");
        if (vendor == "0x1002") return "AMD Radeon (amdgpu)";
        if (vendor == "0x10de") return "NVIDIA GPU";
        if (vendor == "0x8086") return "Intel Graphics";
    }
    return {};
}

uint64_t TotalRamBytes() {
    std::ifstream meminfo("/proc/meminfo");
    std::string line;
    while (std::getline(meminfo, line))
        if (line.rfind("MemTotal:", 0) == 0)
            return std::stoull(line.substr(9)) * 1024ull;
    return 0;
}
} // namespace

// Only what Qt cannot say: the CPU model, the GPU, total RAM and the kernel build. QtEnvironment fills the OS
// name and version, architecture, host, user, locale, time zone and core count on every OS.
EnvironmentInfo LinuxEnvironment::Current() const {
    EnvironmentInfo info;
    struct utsname u {};
    if (uname(&u) == 0)
        info.buildNumber = u.version;
    info.arch = CompileArch();
    info.cpuModel = CpuModel();
    info.gpuName = GpuName();   // until Qt's renderer names the one that draws (QtEnvironment::SetRendererGpuName)
    if (!info.gpuName.empty()) info.gpuNames.push_back(info.gpuName);
    info.totalRamBytes = TotalRamBytes();
    if (struct passwd* pw = getpwuid(getuid()); pw && pw->pw_name)
        info.username = pw->pw_name;   // QtEnvironment prefers $USER; this answers when it is unset
    return info;
}

} // namespace bps::platform
