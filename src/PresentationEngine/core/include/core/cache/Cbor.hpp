#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

// ---------------------------------------------------------------------------
// A small CBOR writer/reader — the encoding under the disposable library caches
// ---------------------------------------------------------------------------
// RFC 8949's core data model, restricted to what a cache of text records needs: definite-length maps, arrays and text
// strings, unsigned and signed integers, and booleans. Nothing here can allocate from a length the file claims: a
// length is checked against a caller's ceiling BEFORE the bytes behind it are touched, and every read is bounds-checked
// (see CborCache and BibleStoreCache for the ceilings).
//
// It is written in standard C++ on purpose: core/ is the platform-free engine (docs/platform/qt_first_platform.md), so
// a Qt codec would have to sit behind the PAL for no gain — a cache format is not OS work — and the benchmark that
// measures the caches can then run without the engine.
namespace bps::cache {

// FNV-1a (64-bit) over the bytes. The caches use it to name the bytes they were built from: cheap, and its collisions
// only cost a rebuild, since a stale or wrong cache is thrown away and the JSON is read.
uint64_t HashBytes(std::string_view bytes);

class CborWriter final {
public:
    CborWriter() = default;
    ~CborWriter();
    CborWriter(const CborWriter&) = delete;
    CborWriter& operator=(const CborWriter&) = delete;

    // Containers take their member count up front (that is the definite-length encoding). A container is finished once
    // that many items are written — the count is the only bookkeeping CBOR needs — and a new item closes any container
    // that is already full, so the nesting in the code reads exactly like the document and a count can never disagree
    // with the items written under it.
    void Map(uint64_t entries);
    void Array(uint64_t items);
    void Text(std::string_view text);
    void UInt(uint64_t value);
    void Int(int64_t value);
    void Bool(bool value);

    // The encoded bytes; also closes any container a caller left open (which would be a bug, but must not produce a
    // truncated file).
    std::vector<uint8_t> Take();

private:
    void BeforeItem();
    void Head(uint8_t major, uint64_t argument);

    struct Level {
        uint64_t total = 0;   // items this container declared (a map counts keys and values)
        uint64_t written = 0;
    };
    std::vector<uint8_t> bytes_;
    std::vector<Level> stack_;
};

class CborReader final {
public:
    explicit CborReader(std::string_view bytes);
    ~CborReader();
    CborReader(const CborReader&) = delete;
    CborReader& operator=(const CborReader&) = delete;

    // A map of exactly `expectedEntries` pairs, or an array (whose length goes into `items`). Both reject anything
    // whose length is not known up front: this encoder writes none, so an indefinite one is not our file.
    bool EnterMap(uint64_t expectedEntries);
    bool EnterArray(uint64_t* items);

    // Advances to the next item; false at the end of the current container (and leaves it), or on damage. Every item
    // must be consumed by exactly one of Text/UInt/Int/Bool or entered as a container; calling Next() twice is damage.
    bool Next();

    // The item read by the last Next(). Each rejects a type it does not expect, and Text rejects a length above maxLen
    // before reading anything.
    std::string Text(size_t maxLen);
    uint64_t UInt();
    int64_t Int();
    bool Bool();

    bool IsText() const;
    bool IsInteger() const;
    bool IsBool() const;

    // Everything read and consumed: the whole byte string was one value.
    bool AtEnd() const;
    bool ok() const noexcept { return ok_; }

private:
    // The head of the item in hand: its major type and argument, payload not yet consumed.
    struct Item {
        uint8_t major = 0xFF;
        uint64_t argument = 0;
        bool pending = false;
    };
    bool Fail();
    bool Take(Item* out);          // the pending item, or the next head for a container call
    bool ParseHead(Item* out);
    bool Need(size_t bytes);

    struct Level {
        uint64_t remaining = 0;
    };
    std::string_view bytes_;
    size_t pos_ = 0;
    std::vector<Level> stack_;
    Item item_;
    bool ok_ = true;
};
} // namespace bps::cache
