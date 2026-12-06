#include "modules/adaptive/OutputCapacity.hpp"

#include <algorithm>

namespace bps::adaptive {
namespace {

constexpr uint64_t kMb = 1024ull * 1024ull;

// The costs, in processor cores at 1080p30. Rounded from what long runs of this app measured (a dual- or
// quad-core machine cannot keep several network outputs at rate) and from what the encoders need; they are
// deliberately simple, so the answer can be explained.
constexpr double kAppItself = 1.0;
constexpr double kScreen = 0.3;
constexpr double kNetworkVideo = 0.8;
constexpr double kEncodeOnProcessor = 1.2;
constexpr double kEncodeOnGraphicsCard = 0.3;
constexpr double kSoundOnly = 0.1;
// The share of the processor and memory the app may count on: the rest is the operating system and
// whatever else is open.
constexpr double kProcessorShare = 0.7;
constexpr double kMemoryShare = 0.6;
constexpr double kHeavyFrom = 0.75;

constexpr uint64_t kAppMemory = 1536 * kMb;
constexpr uint64_t kPictureOutputMemory = 150 * kMb;     // at 1080p
constexpr uint64_t kSoundOnlyMemory = 20 * kMb;

double PictureSize(const OutputDemand& d) {
    const double pixels = static_cast<double>(std::max(d.width, 1)) * std::max(d.height, 1);
    return std::clamp(pixels / (1920.0 * 1080.0), 0.25, 8.0);
}

double Rate(const OutputDemand& d) { return std::clamp((d.fps > 0 ? d.fps : 30.0) / 30.0, 0.5, 4.0); }

} // namespace

CapacityEstimate EstimateCapacity(const HardwareInfo& hw, const std::vector<OutputDemand>& outputs) {
    CapacityEstimate out;
    if (hw.coreCount == 0 || hw.totalRamBytes == 0) return out;
    out.known = true;
    out.videoOnGraphicsCard = hw.video.OnGraphicsCard() != nullptr;
    out.processorSpare = hw.coreCount * kProcessorShare;
    out.memorySpare = static_cast<uint64_t>(static_cast<double>(hw.totalRamBytes) * kMemoryShare);
    out.processorNeeded = kAppItself;
    out.memoryNeeded = kAppMemory;

    for (const auto& d : outputs) {
        const double size = PictureSize(d);
        const bool encodes = d.work == OutputWork::Recording || d.work == OutputWork::Stream;
        if (encodes && d.soundOnly) {
            out.processorNeeded += kSoundOnly;
            out.memoryNeeded += kSoundOnlyMemory;
            continue;
        }
        switch (d.work) {
            // A screen redraws when the picture changes, so its refresh rate is not its cost.
            case OutputWork::Screen:       out.processorNeeded += kScreen * size; break;
            case OutputWork::NetworkVideo: out.processorNeeded += kNetworkVideo * size * Rate(d); break;
            case OutputWork::Recording:
            case OutputWork::Stream:
                out.processorNeeded +=
                    (out.videoOnGraphicsCard ? kEncodeOnGraphicsCard : kEncodeOnProcessor) * size * Rate(d);
                break;
        }
        out.memoryNeeded += static_cast<uint64_t>(static_cast<double>(kPictureOutputMemory) * std::max(1.0, size));
    }

    const double load = out.Load();
    out.level = load > 1.0 ? CapacityLevel::Over : load > kHeavyFrom ? CapacityLevel::Heavy : CapacityLevel::Fine;
    return out;
}

} // namespace bps::adaptive
