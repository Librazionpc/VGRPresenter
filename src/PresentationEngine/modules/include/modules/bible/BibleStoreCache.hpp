#pragma once

#include "core/common/Common.hpp"
#include "core/config/Json.hpp"
#include "modules/bible/BibleTypes.hpp"

#include <cstdint>
#include <map>
#include <string>
#include <vector>

namespace bps::bible {
// ---------------------------------------------------------------------------
// The installed-bible store, as a disposable CBOR cache
// ---------------------------------------------------------------------------
// `bibles.json` is the source of truth (see BibleEngine::SetStorePath); this is the same document in a compact binary
// form, written beside it and rebuilt from it whenever the JSON changed — see cache::CborCache for the manifest,
// atomicity and fallback rules. The fields are a positional array per record rather than a map of names: both ends are
// this file, so a name per verse would be bytes spent on nothing.
//
// The cache holds the CORPUS only. Notes, highlights and collections have their own file (the schema-3 sidecar), which
// is read exactly as before; a store whose JSON still carries them (schema 1/2, from before the split) is recorded with
// `carriedUserData`, and the cache is refused when no sidecar exists — the corpus's copy would be the only one.
namespace storecache {
inline constexpr uint32_t kFormat = 1;

struct Contents {
    std::map<std::string, BibleVersion, std::less<>> bibles;
    bool carriedUserData = false;   // the JSON this was built from still held notes/highlights/collections
    int schema = 0;                 // that JSON's "schema" field (diagnostic)
};

// The whole document: every Bible, in the store's order.
std::vector<uint8_t> Encode(const std::map<std::string, BibleVersion, std::less<>>& bibles,
                            bool carriedUserData, int schema);
// The same document in two halves, so a Bible that did not change is never encoded again: EncodeBible makes one
// Bible's item (a complete CBOR value), and Assemble puts the header in front of the items, in the given order. The
// result is byte-for-byte what Encode writes for the same Bibles.
std::vector<uint8_t> EncodeBible(const BibleVersion& bible);
std::vector<uint8_t> Assemble(const std::vector<const std::vector<uint8_t>*>& bibles, bool carriedUserData, int schema);

// False when the bytes are not a cache this build wrote, or are damaged; `out` is untouched then (a caller falls back
// to the JSON, which is the point of the cache being disposable).
bool Decode(const std::vector<uint8_t>& bytes, Contents& out);

// One Bible out of its JSON node, and the flattened verse list every reader walks. Here rather than in BibleEngine so
// the two halves of the store (JSON and CBOR) are read by the same code the cache is checked against.
BibleVersion ReadBibleJson(const json::Value& node);
void FlattenVerses(BibleVersion& bible);
} // namespace storecache
} // namespace bps::bible
