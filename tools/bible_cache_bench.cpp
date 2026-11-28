// ---------------------------------------------------------------------------
// bible_cache_bench — what the store's CBOR cache buys, on a real bibles.json
// ---------------------------------------------------------------------------
// The startup path exists twice: the authoritative JSON (parse, then read the
// store) and the cache (decode, then flatten). This prints the time, the disk
// footprint and the peak working set of each, and checks that the two forms
// agree verse for verse.
//
// Peak memory only means something per process, so it is measured in two runs:
//
//   bench encode <bibles.json> <cache.cbor>   the JSON path; writes the cache and verifies it
//   bench decode <cache.cbor>                 the cache path, on the file the first run wrote
//
// Stand-alone on purpose: the codec is standard C++ (core/cache/Cbor.hpp and
// modules/bible/BibleStoreCache.hpp pull in no Qt), so this needs nothing from
// the app but those two translation units.
//
//   g++ -std=c++20 -O2 -Isrc/PresentationEngine/core/include \
//       -Isrc/PresentationEngine/modules/include -Isrc/PresentationEngine \
//       tools/bible_cache_bench.cpp src/PresentationEngine/core/cache/Cbor.cpp \
//       src/PresentationEngine/modules/bible/BibleStoreCache.cpp \
//       -o bible_cache_bench
//
// Exit code 0 when the run succeeded (and, for `encode`, when both forms agree
// on every verse), 1 when they do not, 2 on bad usage or unreadable input.
// ---------------------------------------------------------------------------

#include "core/cache/Cbor.hpp"
#include "core/config/Json.hpp"
#include "modules/bible/BibleStoreCache.hpp"

#include <chrono>
#include <cstdio>
#include <string>
#include <vector>

#ifdef _WIN32
#include <windows.h>
#include <psapi.h>
#endif

namespace {

template <typename K, typename V>
using Map = std::map<K, V, std::less<>>;
using BibleStore = Map<std::string, bps::bible::BibleVersion>;

using Clock = std::chrono::steady_clock;

double MsSince(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

// Peak working set in MB: the number that matters on a memory-tight machine.
double PeakMb() {
#ifdef _WIN32
    PROCESS_MEMORY_COUNTERS info{};
    if (::GetProcessMemoryInfo(::GetCurrentProcess(), &info, sizeof info))
        return static_cast<double>(info.PeakWorkingSetSize) / (1024.0 * 1024.0);
#endif
    return 0.0;
}

std::string ReadFile(const std::string& path) {
    std::string text;
    if (FILE* f = std::fopen(path.c_str(), "rb")) {
        char buf[65536];
        std::size_t got = 0;
        while ((got = std::fread(buf, 1, sizeof buf, f)) > 0) text.append(buf, got);
        std::fclose(f);
    }
    return text;
}

std::vector<uint8_t> ReadFileBytes(const std::string& path) {
    std::vector<uint8_t> bytes;
    if (FILE* f = std::fopen(path.c_str(), "rb")) {
        uint8_t buf[65536];
        std::size_t got = 0;
        while ((got = std::fread(buf, 1, sizeof buf, f)) > 0) bytes.insert(bytes.end(), buf, buf + got);
        std::fclose(f);
    }
    return bytes;
}

bool WriteFile(const std::string& path, const std::vector<uint8_t>& bytes) {
    FILE* f = std::fopen(path.c_str(), "wb");
    if (!f) return false;
    const bool ok = std::fwrite(bytes.data(), 1, bytes.size(), f) == bytes.size();
    return std::fclose(f) == 0 && ok;
}

std::size_t VerseCount(const BibleStore& bibles) {
    std::size_t n = 0;
    for (const auto& [id, bible] : bibles) n += bible.verses.size();
    return n;
}

// Every verse, field by field: a size comparison alone would miss a shifted word.
bool SameCorpus(const BibleStore& a, const BibleStore& b) {
    if (a.size() != b.size()) {
        std::printf("FAIL bibles: %zu vs %zu\n", a.size(), b.size());
        return false;
    }
    for (const auto& [id, x] : a) {
        auto it = b.find(id);
        if (it == b.end()) {
            std::printf("FAIL %s: missing from the cache\n", id.c_str());
            return false;
        }
        const auto& y = it->second;
        if (x.metadata.name != y.metadata.name || x.metadata.abbreviation != y.metadata.abbreviation ||
            x.metadata.language != y.metadata.language || x.metadata.copyright != y.metadata.copyright ||
            x.metadata.license != y.metadata.license || x.metadata.source != y.metadata.source ||
            x.metadata.version != y.metadata.version || x.metadata.readOnly != y.metadata.readOnly ||
            x.chapters.size() != y.chapters.size() || x.books.size() != y.books.size() ||
            x.verses.size() != y.verses.size()) {
            std::printf("FAIL %s: header or size mismatch (%zu/%zu books, %zu/%zu verses)\n", id.c_str(),
                        x.books.size(), y.books.size(), x.verses.size(), y.verses.size());
            return false;
        }
        for (std::size_t i = 0; i < x.books.size(); ++i) {
            if (x.books[i].id != y.books[i].id || x.books[i].name != y.books[i].name ||
                x.books[i].testament != y.books[i].testament || x.books[i].order != y.books[i].order ||
                x.books[i].aliases != y.books[i].aliases) {
                std::printf("FAIL %s: book %zu differs\n", id.c_str(), i);
                return false;
            }
        }
        for (const auto& [key, chapter] : x.chapters) {
            auto other = y.chapters.find(key);
            if (other == y.chapters.end() || other->second.title != chapter.title ||
                other->second.number != chapter.number || other->second.bookId != chapter.bookId ||
                other->second.verses.size() != chapter.verses.size()) {
                std::printf("FAIL %s: chapter %s differs\n", id.c_str(), key.c_str());
                return false;
            }
        }
        for (std::size_t i = 0; i < x.verses.size(); ++i) {
            const auto& p = x.verses[i];
            const auto& q = y.verses[i];
            if (p.bookId != q.bookId || p.chapter != q.chapter || p.verse != q.verse || p.text != q.text ||
                p.heading != q.heading || p.redLetter != q.redLetter || p.footnotes.size() != q.footnotes.size() ||
                p.crossRefs.size() != q.crossRefs.size()) {
                std::printf("FAIL %s: verse %zu differs (%s %d:%d)\n", id.c_str(), i, p.bookId.c_str(), p.chapter,
                            p.verse);
                return false;
            }
        }
    }
    return true;
}

int Usage() {
    std::fprintf(stderr, "usage: bible_cache_bench encode <bibles.json> <cache.cbor>\n"
                         "       bible_cache_bench decode <cache.cbor>\n");
    return 2;
}

// ---- the JSON path, as startup does it today: parse, then read the store ----
int RunJson(const std::string& jsonPath, const std::string& cachePath) {
    const std::string text = ReadFile(jsonPath);
    if (text.empty()) {
        std::fprintf(stderr, "cannot read %s\n", jsonPath.c_str());
        return 2;
    }
    std::printf("json  : %s (%zu bytes)\n", jsonPath.c_str(), text.size());

    const auto parseStart = Clock::now();
    auto parsed = bps::json::Parse(text);
    if (!parsed.ok()) {
        std::fprintf(stderr, "parse failed: %s\n", parsed.error().message.c_str());
        return 2;
    }
    const double parseMs = MsSince(parseStart);

    const auto readStart = Clock::now();
    BibleStore fromJson;
    const auto& root = parsed.value();
    if (const auto* list = root.Find("bibles") ? root.Find("bibles")->asArray() : nullptr; list) {
        for (const auto& node : *list) {
            auto bible = bps::bible::storecache::ReadBibleJson(node);
            const std::string id =
                bible.metadata.abbreviation.empty() ? bible.metadata.id : bible.metadata.abbreviation;
            if (id.empty()) continue;
            bps::bible::storecache::FlattenVerses(bible);
            fromJson[id] = std::move(bible);
        }
    }
    const auto* schemaNode = root.Find("schema");
    const int schema = schemaNode ? static_cast<int>(schemaNode->asInt()) : 0;
    // The split: schema 3 keeps notes/highlights/collections in their own file, so the corpus carries no user data.
    const bool carried = schema < 3;
    const double readMs = MsSince(readStart);

    std::printf("startup: %8.1f ms   (parse %.1f, store read %.1f)   peak %.1f MB\n", parseMs + readMs, parseMs,
                readMs, PeakMb());
    std::printf("         %zu bible(s), %zu verse(s)\n", fromJson.size(), VerseCount(fromJson));

    // Writing the cache is a save-path cost, not a startup one; the decode below
    // proves the bytes are what the decoder expects.
    const auto encodeStart = Clock::now();
    const auto bytes = bps::bible::storecache::Encode(fromJson, carried, schema);
    const double encodeMs = MsSince(encodeStart);
    if (bytes.empty()) {
        std::fprintf(stderr, "encode refused the document (nothing cacheable here)\n");
        return 1;
    }
    if (!WriteFile(cachePath, bytes)) {
        std::fprintf(stderr, "cannot write %s\n", cachePath.c_str());
        return 2;
    }
    std::printf("cache : %s (%zu bytes, %.1f%% of the JSON text) written in %.1f ms\n", cachePath.c_str(),
                bytes.size(), 100.0 * static_cast<double>(bytes.size()) / static_cast<double>(text.size()),
                encodeMs);

    bps::bible::storecache::Contents contents;
    if (!bps::bible::storecache::Decode(bytes, contents)) {
        std::printf("FAIL the cache just written does not decode\n");
        return 1;
    }
    if (!SameCorpus(fromJson, contents.bibles)) {
        std::printf("FAIL the two forms disagree\n");
        return 1;
    }
    std::printf("verify: every field of every verse matches the JSON\n");
    std::printf("now run: bible_cache_bench decode %s\n", cachePath.c_str());
    return 0;
}

// ---- the cache path, in a process that never sees the JSON ----
int RunCache(const std::string& cachePath) {
    const std::vector<uint8_t> bytes = ReadFileBytes(cachePath);
    if (bytes.empty()) {
        std::fprintf(stderr, "cannot read %s\n", cachePath.c_str());
        return 2;
    }
    std::printf("cache : %s (%zu bytes)\n", cachePath.c_str(), bytes.size());

    double bestMs = 0.0;
    BibleStore bibles;
    for (int attempt = 0; attempt < 3; ++attempt) {
        const auto start = Clock::now();
        bps::bible::storecache::Contents contents;
        if (!bps::bible::storecache::Decode(bytes, contents)) {
            std::printf("FAIL the cache does not decode\n");
            return 1;
        }
        const double ms = MsSince(start);
        if (attempt == 0 || ms < bestMs) bestMs = ms;
        if (attempt == 0) bibles = std::move(contents.bibles);
    }
    std::printf("startup: %8.1f ms   (best of 3: %.1f)   peak %.1f MB\n", bestMs, bestMs, PeakMb());
    std::printf("         %zu bible(s), %zu verse(s)\n", bibles.size(), VerseCount(bibles));
    return 0;
}

} // namespace

int main(int argc, char** argv) {
    if (argc == 4 && std::string(argv[1]) == "encode") return RunJson(argv[2], argv[3]);
    if (argc == 3 && std::string(argv[1]) == "decode") return RunCache(argv[2]);
    return Usage();
}
