#pragma once

// A LINK SOURCE: a video or a sound that lives at a web address — a file, a live stream, internet radio, a network
// camera — opened by the app's own media player. It is tied to no site, and a web PAGE is not a link source.
// The engine decides what a typed link is; the screens only say it.

#include "modules/media/FrameSource.hpp"

#include <string>
#include <string_view>

namespace bps::media {

enum class LinkType {
    Invalid,      // not a web address at all
    Unreadable,   // nothing the player can play: unreachable, a web page, or an unsupported format
    Audio,        // sound only
    Video         // pictures (with or without sound)
};

struct LinkCheck {
    LinkType type = LinkType::Invalid;
    std::string url;     // as it will be saved and played
    std::string title;   // a readable name for the source
};

// What was typed, as a link the player can open; "" when it is not one. "host/path" gets https:// in front.
std::string NormalizeLink(std::string_view typed);

// A name for a link: its file name without the extension, or the site's name when that says nothing.
std::string LinkTitle(std::string_view url);

// Opens the link and says what it holds. BLOCKS for up to `timeoutMs`: never on the interface thread.
LinkCheck CheckLink(std::string_view typed, IFrameSource& player, int timeoutMs = 10000);

} // namespace bps::media
