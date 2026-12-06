// The video encoder inventory, for every OS: Qt Multimedia encodes through the FFmpeg libraries it
// ships (or the system's, on Linux), so that library is asked which H.264 encoders it was built with.
// Nothing is opened and no device is touched; the answer is "present", matched against the graphics
// card the platform reports.

#include "modules/adaptive/VideoEncoders.hpp"

#include <QLibrary>
#include <QString>

#include <algorithm>
#include <cctype>
#include <initializer_list>

namespace bps::adaptive {
namespace {

struct Candidate {
    const char* id;
    const char* label;
    bool onGraphicsCard;
    const char* maker;          // lower-case word the adapter name must carry; nullptr = any
    const char* otherMaker;     // a second spelling of the same maker, or nullptr
};

// Only encoders Qt Multimedia can actually pick up are listed.
constexpr Candidate kCandidates[] = {
    { "h264_videotoolbox", "Apple VideoToolbox", true, nullptr, nullptr },
    { "h264_nvenc", "NVIDIA NVENC", true, "nvidia", nullptr },
    { "h264_amf", "AMD AMF", true, "amd", "radeon" },
    { "h264_qsv", "Intel Quick Sync", true, "intel", nullptr },
    { "h264_vaapi", "VA-API", true, nullptr, nullptr },
    { "h264_mediacodec", "Android MediaCodec", true, nullptr, nullptr },
    { "libx264", "x264", false, nullptr, nullptr },
    { "libopenh264", "OpenH264", false, nullptr, nullptr },
    { "h264_mf", "Windows Media Foundation", false, nullptr, nullptr },
};

using FindEncoder = const void* (*)(const char*);

// avcodec_find_encoder_by_name from the media library, or nullptr when it cannot be loaded.
FindEncoder LoadFinder() {
    for (const int major : { 61, 62, 63, 60 }) {
        // Windows names the version in the file name; elsewhere it is the library's version suffix.
        QLibrary byName(QStringLiteral("avcodec-%1").arg(major));
        if (auto* found = byName.resolve("avcodec_find_encoder_by_name"))
            return reinterpret_cast<FindEncoder>(found);
        QLibrary byVersion(QStringLiteral("avcodec"), major);
        if (auto* found = byVersion.resolve("avcodec_find_encoder_by_name"))
            return reinterpret_cast<FindEncoder>(found);
    }
    return nullptr;
}

} // namespace

VideoEncoders QueryVideoEncoders(const std::string& gpuName) {
    static const FindEncoder find = LoadFinder();     // the library stays loaded
    VideoEncoders out;
    if (!find) return out;
    out.known = true;

    std::string gpu = gpuName;
    std::transform(gpu.begin(), gpu.end(), gpu.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    const auto names = [&gpu](const char* word) { return word && gpu.find(word) != std::string::npos; };

    for (const auto& c : kCandidates) {
        if (!find(c.id)) continue;
        VideoEncoder e;
        e.id = c.id;
        e.label = c.label;
        e.onGraphicsCard = c.onGraphicsCard;
        e.usable = !c.onGraphicsCard || (!gpu.empty() && (!c.maker || names(c.maker) || names(c.otherMaker)));
        out.h264.push_back(std::move(e));
    }
    return out;
}

} // namespace bps::adaptive
