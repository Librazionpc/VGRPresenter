#include "modules/media/LinkSource.hpp"

#include "core/common/WebAddress.hpp"

#include <cctype>

namespace bps::media {
namespace {

std::string_view Trimmed(std::string_view s) {
    while (!s.empty() && static_cast<unsigned char>(s.front()) <= ' ') s.remove_prefix(1);
    while (!s.empty() && static_cast<unsigned char>(s.back()) <= ' ') s.remove_suffix(1);
    return s;
}

int HexValue(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

std::string PercentDecoded(std::string_view s) {
    std::string out;
    for (size_t i = 0; i < s.size(); ++i) {
        if (s[i] == '%' && i + 2 < s.size() && HexValue(s[i + 1]) >= 0 && HexValue(s[i + 2]) >= 0) {
            out += static_cast<char>(HexValue(s[i + 1]) * 16 + HexValue(s[i + 2]));
            i += 2;
        } else {
            out += s[i];
        }
    }
    return out;
}

} // namespace

std::string NormalizeLink(std::string_view typed) {
    const std::string_view s = Trimmed(typed);
    if (s.empty())
        return {};
    for (const char c : s)
        if (static_cast<unsigned char>(c) <= ' ')
            return {};
    if (s.find("://") != std::string_view::npos) {
        if (!IsWebAddress(s) || s[s.find("://") + 3] == '/')
            return {};
        return std::string(s);
    }
    // "radio.example.org/live.mp3" typed without the scheme. A bare file name or a Windows path is not a link.
    const auto slash = s.find('/');
    if (slash == std::string_view::npos || s.find('\\') != std::string_view::npos
        || s.find(':') < 2 /* a drive letter */)
        return {};
    const std::string_view host = s.substr(0, slash);
    const auto dot = host.find('.');
    if (dot == std::string_view::npos || dot == 0 || host.back() == '.')
        return {};
    return "https://" + std::string(s);
}

std::string LinkTitle(std::string_view url) {
    std::string_view s = url;
    if (const auto at = s.find("://"); at != std::string_view::npos)
        s.remove_prefix(at + 3);
    if (const auto cut = s.find_first_of("?#"); cut != std::string_view::npos)
        s = s.substr(0, cut);
    const auto slash = s.find('/');
    std::string_view host = s.substr(0, slash);
    std::string_view path = slash == std::string_view::npos ? std::string_view() : s.substr(slash);
    if (const auto at = host.rfind('@'); at != std::string_view::npos)
        host.remove_prefix(at + 1);          // never a password in a name
    if (const auto port = host.find(':'); port != std::string_view::npos)
        host = host.substr(0, port);
    if (host.substr(0, 4) == "www.")
        host.remove_prefix(4);
    while (!path.empty() && path.back() == '/')
        path.remove_suffix(1);
    std::string name = PercentDecoded(path.substr(path.rfind('/') + 1));
    if (const auto dot = name.rfind('.'); dot != std::string::npos && dot > 0 && name.size() - dot <= 6)
        name.erase(dot);
    std::string lower = name;
    for (char& c : lower)
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    for (const char* says : {"", "index", "playlist", "master", "stream", "live", "manifest", "chunklist", "video",
                             "audio"})
        if (lower == says)
            return std::string(host);
    return name;
}

LinkCheck CheckLink(std::string_view typed, IFrameSource& player, int timeoutMs) {
    LinkCheck check;
    check.url = NormalizeLink(typed);
    if (check.url.empty())
        return check;
    check.title = LinkTitle(check.url);
    check.type = LinkType::Unreadable;
    const auto probe = player.Probe(check.url, timeoutMs);
    if (!probe.ok())
        return check;
    if (probe.value().hasVideo)
        check.type = LinkType::Video;
    else if (probe.value().hasAudio)
        check.type = LinkType::Audio;
    return check;
}

} // namespace bps::media
