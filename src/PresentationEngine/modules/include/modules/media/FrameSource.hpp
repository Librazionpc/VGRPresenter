#pragma once

#include "core/common/Common.hpp"

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace bps::media {
enum class MediaKind : int { Image = 0, Video = 1, Audio = 2 };

// A decoded picture: tightly packed RGBA8, row 0 at the top.
struct Picture {
    int width = 0;
    int height = 0;
    std::vector<uint8_t> rgba;

    bool empty() const { return width <= 0 || height <= 0 || rgba.empty(); }
};

// What a media address holds, as the player sees it.
struct StreamProbe {
    bool hasVideo = false;
    bool hasAudio = false;
};

class IFrameSource {
public:
    virtual ~IFrameSource() = default;

    // Opens a web address and says what is in it; an error when the player cannot play it. Blocks: never on the
    // interface thread.
    virtual Result<StreamProbe> Probe(const std::string& url, int timeoutMs) {
        (void)url; (void)timeoutMs;
        return Error::Make(Err::Unsupported, "FrameSource", "this platform cannot open links");
    }

    virtual Result<Picture> Grab(const std::string& path, MediaKind kind, double fraction,
                               int targetWidth) = 0;
};

// The platform's frame source (never null).
std::shared_ptr<IFrameSource> MakePlatformFrameSource();
} // namespace bps::media