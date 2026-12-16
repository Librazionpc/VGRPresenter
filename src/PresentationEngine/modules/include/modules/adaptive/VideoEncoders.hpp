#pragma once

#include <string>
#include <vector>

// What this install can encode video with, and on which processor. Part of the hardware view
// (HardwareInfo::video), so everything that asks about the machine asks one place.
namespace bps::adaptive {

// One H.264 encoder this install's media library carries.
struct VideoEncoder {
    std::string id;                  // the media library's name: "h264_videotoolbox", "h264_mf"
    std::string label;               // for the operator: "Apple VideoToolbox"
    bool onGraphicsCard = false;
    bool usable = false;             // false = made for another maker's graphics card than the one here
};

struct VideoEncoders {
    bool known = false;              // false = the media library could not be asked; claim nothing then
    std::vector<VideoEncoder> h264;

    // The graphics-card encoder this computer can try, or nullptr (the processor does the work).
    // "Can try": the library still falls back to the processor if the driver refuses.
    const VideoEncoder* OnGraphicsCard() const {
        for (const auto& e : h264)
            if (e.onGraphicsCard && e.usable) return &e;
        return nullptr;
    }

    // One plain line for the log.
    std::string Summary() const {
        if (!known) return "unknown";
        std::string card, processor;
        for (const auto& e : h264) {
            if (!e.usable) continue;
            std::string& list = e.onGraphicsCard ? card : processor;
            if (!list.empty()) list += ", ";
            list += e.label;
        }
        return "graphics card: " + (card.empty() ? std::string("none") : card) +
               "; processor: " + (processor.empty() ? std::string("none") : processor);
    }
};

// Asks the media library the app records and streams with (platform/qt/QtVideoEncoders.cpp, the same
// code on every OS). `gpuName` holds the names of the graphics adapters in the machine (one, or several
// joined, as HardwareProfiler passes them), used to rule out encoders made
// for another maker's card. Cheap after the first call.
VideoEncoders QueryVideoEncoders(const std::string& gpuName);

} // namespace bps::adaptive
