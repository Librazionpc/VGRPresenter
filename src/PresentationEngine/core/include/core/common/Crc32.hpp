#pragma once

// CRC-32 (IEEE 802.3: polynomial 0xEDB88320, reflected, inverted in and out) — the checksum zip, PNG and the .vgr
// format all use, and the one the content store stamps on assets. One implementation: the VFS, the zip writer, the
// PNG codec and the .vgr format each carried their own (a lazily built table behind a mutex, a function-local table,
// zlib's crc32, and a bitwise loop), all computing this same value.
//
// `seed` chains: Crc32(b, n2, Crc32(a, n1)) == Crc32(a ++ b) — zlib's crc32(seed, ...) convention.

#include <array>
#include <cstddef>
#include <cstdint>
#include <string_view>
#include <vector>

namespace bps {

namespace detail {
inline constexpr std::array<std::uint32_t, 256> kCrc32Table = [] {
    std::array<std::uint32_t, 256> t{};
    for (std::uint32_t n = 0; n < 256; ++n) {
        std::uint32_t c = n;
        for (int k = 0; k < 8; ++k)
            c = (c & 1u) ? 0xEDB88320u ^ (c >> 1) : c >> 1;
        t[n] = c;
    }
    return t;
}();
} // namespace detail

inline std::uint32_t Crc32(const void* data, std::size_t len, std::uint32_t seed = 0) {
    const auto* p = static_cast<const unsigned char*>(data);
    std::uint32_t c = seed ^ 0xFFFFFFFFu;
    for (std::size_t i = 0; i < len; ++i)
        c = detail::kCrc32Table[(c ^ p[i]) & 0xFFu] ^ (c >> 8);
    return c ^ 0xFFFFFFFFu;
}

inline std::uint32_t Crc32(std::string_view bytes, std::uint32_t seed = 0) {
    return Crc32(bytes.data(), bytes.size(), seed);
}

inline std::uint32_t Crc32(const std::vector<std::uint8_t>& bytes, std::uint32_t seed = 0) {
    return Crc32(bytes.data(), bytes.size(), seed);
}

} // namespace bps
