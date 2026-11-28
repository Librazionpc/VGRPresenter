#include "core/cache/Cbor.hpp"

#include <cstring>

namespace bps::cache {
namespace {
// RFC 8949 major types.
constexpr uint8_t kUnsigned = 0;
constexpr uint8_t kNegative = 1;
constexpr uint8_t kText = 3;
constexpr uint8_t kArray = 4;
constexpr uint8_t kMap = 5;
constexpr uint8_t kSimple = 7;

constexpr uint8_t kFalse = 20;
constexpr uint8_t kTrue = 21;
} // namespace

uint64_t HashBytes(std::string_view bytes) {
    uint64_t h = 1469598103934665603ull;   // FNV-1a (64-bit)
    for (const char c : bytes) {
        h ^= static_cast<uint8_t>(c);
        h *= 1099511628211ull;
    }
    return h;
}

// ---------------------------------------------------------------------------
// Writer
// ---------------------------------------------------------------------------
CborWriter::~CborWriter() = default;

void CborWriter::BeforeItem() {
    // A container whose item count is reached is finished: close it (and any parent this close finishes too) before the
    // next item is written. The count was given at the start, so the end can never disagree with the items written.
    while (!stack_.empty() && stack_.back().written >= stack_.back().total) {
        stack_.pop_back();   // (the encoding marks an end by the count alone)
    }
    if (!stack_.empty()) ++stack_.back().written;
}

void CborWriter::Head(uint8_t major, uint64_t argument) {
    const uint8_t m = static_cast<uint8_t>(major << 5);
    if (argument < 24) {
        bytes_.push_back(static_cast<uint8_t>(m | argument));
        return;
    }
    if (argument < 0x100) {
        bytes_.push_back(static_cast<uint8_t>(m | 24));
        bytes_.push_back(static_cast<uint8_t>(argument));
        return;
    }
    if (argument < 0x10000) {
        bytes_.push_back(static_cast<uint8_t>(m | 25));
        bytes_.push_back(static_cast<uint8_t>(argument >> 8));
        bytes_.push_back(static_cast<uint8_t>(argument));
        return;
    }
    if (argument < 0x100000000ull) {
        bytes_.push_back(static_cast<uint8_t>(m | 26));
        for (int shift = 24; shift >= 0; shift -= 8) bytes_.push_back(static_cast<uint8_t>(argument >> shift));
        return;
    }
    bytes_.push_back(static_cast<uint8_t>(m | 27));
    for (int shift = 56; shift >= 0; shift -= 8) bytes_.push_back(static_cast<uint8_t>(argument >> shift));
}

void CborWriter::Map(uint64_t entries) {
    BeforeItem();
    Head(kMap, entries);
    stack_.push_back(Level{entries * 2, 0});
}

void CborWriter::Array(uint64_t items) {
    BeforeItem();
    Head(kArray, items);
    stack_.push_back(Level{items, 0});
}

void CborWriter::Text(std::string_view text) {
    BeforeItem();
    Head(kText, text.size());
    bytes_.insert(bytes_.end(), text.begin(), text.end());
}

void CborWriter::UInt(uint64_t value) {
    BeforeItem();
    Head(kUnsigned, value);
}

void CborWriter::Int(int64_t value) {
    BeforeItem();
    if (value >= 0) Head(kUnsigned, static_cast<uint64_t>(value));
    else Head(kNegative, static_cast<uint64_t>(-(value + 1)));   // -1 - value, without overflowing at INT64_MIN
}

void CborWriter::Bool(bool value) {
    BeforeItem();
    bytes_.push_back(static_cast<uint8_t>((kSimple << 5) | (value ? kTrue : kFalse)));
}

std::vector<uint8_t> CborWriter::Take() {
    stack_.clear();   // the counts are the only bookkeeping; the bytes are complete either way
    return std::move(bytes_);
}

// ---------------------------------------------------------------------------
// Reader
// ---------------------------------------------------------------------------
CborReader::CborReader(std::string_view bytes) : bytes_(bytes) {}
CborReader::~CborReader() = default;

bool CborReader::Fail() {
    ok_ = false;
    return false;
}

bool CborReader::Need(size_t bytes) { return ok_ && bytes <= bytes_.size() - pos_; }

bool CborReader::ParseHead(Item* out) {
    if (!ok_) return false;
    if (pos_ >= bytes_.size()) return Fail();
    const uint8_t first = static_cast<uint8_t>(bytes_[pos_++]);
    const uint8_t major = first >> 5;
    const uint8_t info = first & 0x1F;
    uint64_t argument = 0;
    if (info < 24) {
        argument = info;
    } else {
        size_t width = 0;
        if (info == 24) width = 1;
        else if (info == 25) width = 2;
        else if (info == 26) width = 4;
        else if (info == 27) width = 8;
        else return Fail();   // 28-31: reserved here, and the indefinite lengths this encoder never writes
        if (!Need(width)) return Fail();
        for (size_t i = 0; i < width; ++i)
            argument = (argument << 8) | static_cast<uint8_t>(bytes_[pos_ + i]);
        pos_ += width;
    }
    out->major = major;
    out->argument = argument;
    out->pending = true;
    return true;
}

bool CborReader::Take(Item* out) {
    if (!ok_) return false;
    if (item_.pending) {
        *out = item_;
        item_.pending = false;
        return true;
    }
    // A head read straight from the stream (a container the caller met itself, e.g. right after its key, or the whole
    // document's) is an item of the enclosing container as much as one Next() handed over: count it there, or the
    // parent would believe that item never existed and run one short at its end.
    if (!ParseHead(out)) return false;
    if (!stack_.empty()) {
        if (stack_.back().remaining == 0) return Fail();   // one item more than the container declared
        --stack_.back().remaining;
    }
    return true;
}

bool CborReader::EnterMap(uint64_t expectedEntries) {
    Item item;
    if (!Take(&item)) return false;
    // CBOR's map head counts PAIRS; the stack counts items, and a pair is a key and a value.
    if (item.major != kMap || item.argument != expectedEntries) return Fail();
    stack_.push_back(Level{expectedEntries * 2});
    return true;
}

bool CborReader::EnterArray(uint64_t* items) {
    if (!items) return Fail();
    Item item;
    if (!Take(&item)) return false;
    if (item.major != kArray) return Fail();
    *items = item.argument;
    stack_.push_back(Level{item.argument});
    return true;
}

bool CborReader::Next() {
    if (!ok_ || stack_.empty()) return false;
    if (item_.pending) return Fail();   // an item was read and never consumed: the caller is out of step
    if (stack_.back().remaining == 0) {
        // This container is finished: leave it so the caller's loop ends, and report only that end.
        stack_.pop_back();
        return false;
    }
    --stack_.back().remaining;
    return ParseHead(&item_);
}

std::string CborReader::Text(size_t maxLen) {
    Item item;
    if (!Take(&item)) return {};
    if (item.major != kText) {
        Fail();
        return {};
    }
    // The claimed length is checked against the caller's ceiling and the bytes actually left BEFORE anything is read.
    if (item.argument > maxLen || !Need(static_cast<size_t>(item.argument))) {
        Fail();
        return {};
    }
    std::string text(bytes_.substr(pos_, static_cast<size_t>(item.argument)));
    pos_ += static_cast<size_t>(item.argument);
    return text;
}

uint64_t CborReader::UInt() {
    Item item;
    if (!Take(&item)) return 0;
    if (item.major != kUnsigned) {
        Fail();
        return 0;
    }
    return item.argument;
}

int64_t CborReader::Int() {
    Item item;
    if (!Take(&item)) return 0;
    if (item.major == kUnsigned) {
        if (item.argument > static_cast<uint64_t>(INT64_MAX)) {
            Fail();
            return 0;
        }
        return static_cast<int64_t>(item.argument);
    }
    if (item.major == kNegative) {
        if (item.argument > static_cast<uint64_t>(INT64_MAX)) {
            Fail();
            return 0;
        }
        return -1 - static_cast<int64_t>(item.argument);
    }
    Fail();
    return 0;
}

bool CborReader::Bool() {
    Item item;
    if (!Take(&item)) return false;
    if (item.major != kSimple || (item.argument != kFalse && item.argument != kTrue)) {
        Fail();
        return false;
    }
    return item.argument == kTrue;
}

bool CborReader::IsText() const { return ok_ && item_.pending && item_.major == kText; }
bool CborReader::IsInteger() const {
    return ok_ && item_.pending && (item_.major == kUnsigned || item_.major == kNegative);
}
bool CborReader::IsBool() const {
    return ok_ && item_.pending && item_.major == kSimple && (item_.argument == kFalse || item_.argument == kTrue);
}

bool CborReader::AtEnd() const {
    if (!ok_ || item_.pending || pos_ != bytes_.size()) return false;
    // A container whose items were all read is spent even if its closing Next() was never called.
    for (const Level& level : stack_) {
        if (level.remaining != 0) return false;
    }
    return true;
}
} // namespace bps::cache
