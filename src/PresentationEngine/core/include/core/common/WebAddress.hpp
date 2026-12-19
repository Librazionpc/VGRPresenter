#pragma once

// IS THIS SOURCE A WEB ADDRESS (a LINK source), or the path of a file? A media source names one or the other: a link
// is handed to the media player as it is, a path is opened as a file. Header-only so the platform players and the
// engine modules ask the same question.

#include <string_view>

namespace bps {

inline bool IsWebAddress(std::string_view source) {
    constexpr std::string_view kSchemes[] = {"http", "https", "rtsp", "rtsps", "rtmp", "rtmps", "srt", "udp"};
    const auto at = source.find("://");
    if (at == std::string_view::npos || source.size() <= at + 3)
        return false;
    const std::string_view scheme = source.substr(0, at);
    for (const std::string_view known : kSchemes) {
        if (scheme.size() != known.size())
            continue;
        bool same = true;
        for (size_t i = 0; i < known.size() && same; ++i) {
            const char c = scheme[i];
            same = (c >= 'A' && c <= 'Z' ? static_cast<char>(c + 32) : c) == known[i];
        }
        if (same)
            return true;
    }
    return false;
}

} // namespace bps
