#include "core/cache/CborCache.hpp"

#include "platform/IFilesystem.hpp"
#include "platform/PlatformAccessor.hpp"

namespace bps::cache {
namespace {
constexpr const char* kModule = "CborCache";

std::vector<uint8_t> EncodeManifest(const CacheManifest& m) {
    CborWriter w;
    w.Map(6);
    w.Text("v");
    w.UInt(m.format);
    w.Text("source");
    w.UInt(m.source.bytes);
    w.Text("mtime");
    w.Int(m.source.mtimeNs);
    w.Text("hash");
    w.UInt(m.source.hash);
    w.Text("bytes");
    w.UInt(m.cacheBytes);
    w.Text("cbor");
    w.UInt(m.cacheHash);
    return w.Take();
}

// A manifest is ours and tiny: every key must be one this build knows, at the type it expects, or it is not trusted
// (a newer manifest from a newer build is simply rebuilt from the document).
bool DecodeManifest(std::string_view bytes, uint32_t format, CacheManifest* out) {
    CborReader rd(bytes);
    if (!rd.EnterMap(6)) return false;
    CacheManifest m;
    int seen = 0;
    while (rd.Next()) {
        const std::string key = rd.Text(64);
        if (key == "v") { m.format = static_cast<uint32_t>(rd.UInt()); ++seen; }
        else if (key == "source") { m.source.bytes = rd.UInt(); ++seen; }
        else if (key == "mtime") { m.source.mtimeNs = rd.Int(); ++seen; }
        else if (key == "hash") { m.source.hash = rd.UInt(); ++seen; }
        else if (key == "bytes") { m.cacheBytes = rd.UInt(); ++seen; }
        else if (key == "cbor") { m.cacheHash = rd.UInt(); ++seen; }
        else return false;
        if (!rd.ok()) return false;
    }
    if (!rd.ok() || !rd.AtEnd() || seen != 6 || m.format != format) return false;
    *out = m;
    return true;
}
} // namespace

CborCache::CborCache(std::string documentPath, uint32_t format, std::string_view suffix)
    : documentPath_(std::move(documentPath)),
      cachePath_(documentPath_ + std::string(suffix)),
      manifestPath_(cachePath_ + ".manifest"),
      format_(format) {}

CborCache::~CborCache() = default;

bool CborCache::Matches(CacheManifest* out, std::string* whyNot) const {
    const auto fail = [whyNot](std::string_view why) {
        if (whyNot) *whyNot = std::string(why);
        return false;
    };
    if (documentPath_.empty()) return fail("no document");
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    if (!fs.Exists(manifestPath_)) return fail("no manifest");
    auto manifestBytes = fs.ReadBinary(manifestPath_);
    if (!manifestBytes.ok()) return fail("the manifest could not be read");
    const std::string_view text(reinterpret_cast<const char*>(manifestBytes.value().data()),
                                manifestBytes.value().size());
    CacheManifest manifest;
    if (!DecodeManifest(text, format_, &manifest)) return fail("the manifest is not one this build wrote");
    auto document = fs.Metadata(documentPath_);
    if (!document.ok()) return fail("the document is missing");
    if (document.value().sizeBytes != manifest.source.bytes) return fail("the document's size changed");
    if (document.value().modifiedEpochNs != manifest.source.mtimeNs) return fail("the document's mtime changed");
    auto cached = fs.Metadata(cachePath_);
    if (!cached.ok()) return fail("the cache file is missing");
    if (cached.value().sizeBytes != manifest.cacheBytes) return fail("the cache file's size changed");
    if (out) *out = manifest;
    return true;
}

Result<std::vector<uint8_t>> CborCache::ReadPayload(const CacheManifest& manifest) const {
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    auto bytes = fs.ReadBinary(cachePath_);
    if (!bytes.ok()) return bytes.error();
    const auto& data = bytes.value();
    if (data.size() != manifest.cacheBytes)
        return Error::Make(Err::IoError, kModule, "the cache file is not the size its manifest names");
    // A cache stored whole is still worth one pass: a flipped bit inside a text string decodes as a plausible word, and
    // the library must never show one it did not hold.
    const std::string_view view(reinterpret_cast<const char*>(data.data()), data.size());
    if (HashBytes(view) != manifest.cacheHash)
        return Error::Make(Err::IoError, kModule, "the cache file does not match its manifest's hash");
    return bytes;
}

Result<void> CborCache::Publish(const std::vector<uint8_t>& payload, const SourceStamp& source) const {
    if (documentPath_.empty())
        return Error::Make(Err::InvalidState, kModule, "no document to cache");
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    const std::string_view view(reinterpret_cast<const char*>(payload.data()), payload.size());
    CacheManifest manifest;
    manifest.format = format_;
    manifest.source = source;
    manifest.cacheBytes = payload.size();
    manifest.cacheHash = HashBytes(view);
    std::lock_guard<std::mutex> lock(writeMutex_);
    // The cache replaces atomically (the PAL writes a sibling temp, reads it back and renames it), and the manifest
    // that names it is written LAST. A crash between the two leaves a cache nothing describes — the next launch parses
    // the document and writes both again.
    if (auto written = fs.WriteBinaryAtomic(cachePath_, payload); !written.ok())
        return written.error();
    const std::vector<uint8_t> manifestBytes = EncodeManifest(manifest);
    const std::string_view manifestView(reinterpret_cast<const char*>(manifestBytes.data()), manifestBytes.size());
    if (auto written = fs.WriteAtomic(manifestPath_, manifestView); !written.ok()) {
        (void)fs.Remove(manifestPath_);   // never leave a manifest naming a cache it does not describe
        return written.error();
    }
    return Ok();
}

void CborCache::Discard() const {
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    std::lock_guard<std::mutex> lock(writeMutex_);
    (void)fs.Remove(manifestPath_);
    (void)fs.Remove(cachePath_);
}

Result<SourceStamp> CborCache::Stamp(std::string_view documentPath, std::string_view documentText) {
    auto stamp = StampHashed(documentPath, HashBytes(documentText));
    return stamp;
}

Result<SourceStamp> CborCache::StampHashed(std::string_view documentPath, uint64_t textHash) {
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    auto meta = fs.Metadata(documentPath);
    if (!meta.ok()) return meta.error();
    SourceStamp stamp;
    stamp.bytes = meta.value().sizeBytes;
    stamp.mtimeNs = meta.value().modifiedEpochNs;
    stamp.hash = textHash;
    return stamp;
}
} // namespace bps::cache
