#pragma once

#include "modules/adaptive/Hardware.hpp"

#include <cstdint>
#include <vector>

// Whether this computer can carry a set of outputs, from the hardware view. It is an ESTIMATE, used to
// warn the operator while an output is being added, never to switch anything off.
namespace bps::adaptive {

enum class OutputWork { Screen, NetworkVideo, Recording, Stream };

struct OutputDemand {
    OutputWork work = OutputWork::Screen;
    int width = 1920;
    int height = 1080;
    double fps = 30.0;
    bool soundOnly = false;          // a recording or stream with no picture
};

enum class CapacityLevel { Fine, Heavy, Over };

struct CapacityEstimate {
    CapacityLevel level = CapacityLevel::Fine;
    bool known = false;              // false = the computer could not be measured; nothing is claimed
    bool videoOnGraphicsCard = false;
    double processorNeeded = 0;      // in processor cores' worth of work
    double processorSpare = 0;       // what the app may use of this processor
    uint64_t memoryNeeded = 0;
    uint64_t memorySpare = 0;

    // The tighter of the two, 1.0 = all this computer can spare.
    double Load() const {
        if (!known || processorSpare <= 0 || memorySpare == 0) return 0;
        const double cpu = processorNeeded / processorSpare;
        const double mem = static_cast<double>(memoryNeeded) / static_cast<double>(memorySpare);
        return cpu > mem ? cpu : mem;
    }
    bool MemoryIsTheLimit() const {
        return known && processorSpare > 0 && memorySpare > 0 &&
               static_cast<double>(memoryNeeded) / static_cast<double>(memorySpare) >
                   processorNeeded / processorSpare;
    }
};

// Every output in `outputs` running at once: a full service, with the recordings and streams going.
CapacityEstimate EstimateCapacity(const HardwareInfo& hw, const std::vector<OutputDemand>& outputs);

} // namespace bps::adaptive
