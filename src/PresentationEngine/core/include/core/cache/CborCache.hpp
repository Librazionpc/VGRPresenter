#pragma once

#include "core/cache/Cbor.hpp"
#include "core/common/Common.hpp"

#include <cstdint>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

namespace bps::cache {
// ---------------------------------------------------------------------------
// A disposable CBOR cache beside a JSON document
// ---------------------------------------------------------------------------
// The JSON document stays the one source of truth: the user's data, the backups and the recovery path all go through
// it, and every byte of the cache below can be rebuilt from it. The cache exists because opening the large libraries
// (Scripture's store, The Table's structure) meant parsing and re-walking the same multi-megabyte JSON on every launch.
//
//   <document>.cbor            the cache
//   <document>.cbor.manifest   what it was built from, and how to check it — WRITTEN LAST
//
// The manifest is a CBOR map:
//   "v"      uint   the cache's format version: a decoder that meets a newer one discards the cache
//   "source" uint   the JSON file's size
//   "mtime"  int    its modification time (ns since the epoch)
//   "hash"   uint   FNV-1a of the JSON text, taken when that text was written or read (never on every launch)
//   "bytes"  uint   the cache file's size
//   "cbor"   uint   FNV-1a of the cache bytes (a bit flip inside a string would otherwise decode as a different word)
//
// WHAT IS CHECKED AT STARTUP IS TWO STATS AND A SMALL READ, not a hash of the JSON: the manifest names the document by
// size and modification time, and the cache by size and hash. That is why the source hash is recorded at write time
// (see SourceStamp) instead of being recomputed on every launch — hashing the document at startup would give back most
// of what the cache saves. A document whose size or mtime does not match is parsed the normal way and the cache is
// rebuilt from it.
//
// The caller's contract: Publish() only bytes encoded from the document named by `source`; a decoder refuses a cache
// whose format it does not know; a cache that fails to decode is discarded with Discard() and the JSON is read.
struct SourceStamp {
    uint64_t bytes = 0;
    int64_t mtimeNs = 0;
    uint64_t hash = 0;
};

struct CacheManifest {
    uint32_t format = 0;
    SourceStamp source;
    uint64_t cacheBytes = 0;
    uint64_t cacheHash = 0;
};

class CborCache final {
public:
    // `suffix` names the cache beside the document (`<document><suffix>` and `<document><suffix>.manifest`), so one
    // document can carry more than one cache (the Bible store: its corpus, and its saved search index).
    CborCache(std::string documentPath, uint32_t format, std::string_view suffix = ".cbor");
    ~CborCache();
    CborCache(const CborCache&) = delete;
    CborCache& operator=(const CborCache&) = delete;

    const std::string& DocumentPath() const noexcept { return documentPath_; }
    const std::string& CachePath() const noexcept { return cachePath_; }
    const std::string& ManifestPath() const noexcept { return manifestPath_; }

    // Whether the cache on disk was built from the document as it is NOW. Two stats and one small file: no hashing and
    // no decoding. `whyNot` (optional) says which check failed, for the one log line at startup.
    bool Matches(CacheManifest* out = nullptr, std::string* whyNot = nullptr) const;

    // The cache bytes, checked against the manifest's size and hash. Only meaningful after Matches().
    Result<std::vector<uint8_t>> ReadPayload(const CacheManifest& manifest) const;

    // Replaces the cache and then its manifest (atomic writes, manifest last). A failure leaves the previous cache
    // alone or unnamed — never a cache that the manifest misdescribes, and never a document the caller marked as
    // saved.
    Result<void> Publish(const std::vector<uint8_t>& payload, const SourceStamp& source) const;

    // Removes both files. The document is untouched: a cache is disposable by definition.
    void Discard() const;

    // The stamp for a document whose text the caller already holds (it was just written, or just read): the size and
    // modification time come from the file, the hash from the text in hand.
    static Result<SourceStamp> Stamp(std::string_view documentPath, std::string_view documentText);

    // The same, for a caller that hashed the text itself (the store build hashes the document it produced): only the
    // file's size and modification time are read here.
    static Result<SourceStamp> StampHashed(std::string_view documentPath, uint64_t textHash);

private:
    std::string documentPath_;
    std::string cachePath_;
    std::string manifestPath_;
    uint32_t format_ = 0;
    mutable std::mutex writeMutex_;   // (the cache writer and a save can meet)
};
} // namespace bps::cache
