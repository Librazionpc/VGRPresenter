#include "modules/bible/BibleStoreCache.hpp"

#include "core/cache/Cbor.hpp"

#include <format>
#include <utility>

namespace bps::bible::storecache {
namespace {
// What a cache is allowed to ask for. A damaged length must fail the decode (and fall back to the JSON) rather than
// allocate what it claims; these ceilings are far above any real Bible.
constexpr uint64_t kMaxBibles = 512;
constexpr uint64_t kMaxBooks = 2000;
constexpr uint64_t kMaxChapters = 10000;
constexpr uint64_t kMaxVersesPerChapter = 100000;
constexpr uint64_t kMaxAliases = 512;
constexpr size_t kMaxName = 4096;       // ids, book names, titles, abbreviations
constexpr size_t kMaxMeta = 65536;      // copyright and licence notices
constexpr size_t kMaxVerseText = 16u << 20;

bool ReadVerse(cache::CborReader& rd, BibleVerse& v) {
    uint64_t items = 0;
    if (!rd.EnterArray(&items) || items != 6) return false;
    uint64_t i = 0;
    while (rd.Next()) {
        switch (i++) {
            case 0: v.bookId = rd.Text(kMaxName); break;
            case 1: v.chapter = static_cast<int>(rd.Int()); break;
            case 2: v.verse = static_cast<int>(rd.Int()); break;
            case 3: v.text = rd.Text(kMaxVerseText); break;
            case 4: v.heading = rd.Text(kMaxVerseText); break;
            case 5: v.redLetter = rd.Bool(); break;
            default: return false;
        }
    }
    return rd.ok() && i == 6;
}

bool ReadChapter(cache::CborReader& rd, BibleChapter& ch) {
    uint64_t items = 0;
    if (!rd.EnterArray(&items) || items != 5) return false;
    uint64_t i = 0;
    std::string key;
    while (rd.Next()) {
        switch (i++) {
            case 0: key = rd.Text(kMaxName); break;
            case 1: ch.bookId = rd.Text(kMaxName); break;
            case 2: ch.number = static_cast<int>(rd.Int()); break;
            case 3: ch.title = rd.Text(kMaxName); break;
            case 4: {
                uint64_t verses = 0;
                if (!rd.EnterArray(&verses) || verses > kMaxVersesPerChapter) return false;
                ch.verses.reserve(static_cast<size_t>(verses));
                uint64_t read = 0;
                while (rd.Next()) {
                    BibleVerse v;
                    if (!ReadVerse(rd, v)) return false;
                    ch.verses.push_back(std::move(v));
                    ++read;
                }
                if (!rd.ok() || read != verses) return false;
                break;
            }
            default: return false;
        }
        if (!rd.ok()) return false;
    }
    // The key is exactly what the JSON reader derives, or this is not a cache of that document (see ReadBibleJson).
    if (i != 5 || std::format("{}.{}", ch.bookId, ch.number) != key) return false;
    return rd.ok();
}

bool ReadBible(cache::CborReader& rd, BibleVersion& bible) {
    if (!rd.EnterMap(3)) return false;
    int seen = 0;
    while (rd.Next()) {
        const std::string key = rd.Text(32);
        if (key == "meta") {
            uint64_t items = 0;
            if (!rd.EnterArray(&items) || items != 9) return false;
            uint64_t i = 0;
            while (rd.Next()) {
                switch (i++) {
                    case 0: bible.metadata.id = rd.Text(kMaxName); break;
                    case 1: bible.metadata.name = rd.Text(kMaxName); break;
                    case 2: bible.metadata.language = rd.Text(kMaxName); break;
                    case 3: bible.metadata.copyright = rd.Text(kMaxMeta); break;
                    case 4: bible.metadata.license = rd.Text(kMaxMeta); break;
                    case 5: bible.metadata.source = rd.Text(kMaxMeta); break;
                    case 6: bible.metadata.version = rd.Text(kMaxName); break;
                    case 7: bible.metadata.abbreviation = rd.Text(kMaxName); break;
                    case 8: bible.metadata.readOnly = rd.Bool(); break;
                    default: return false;
                }
            }
            if (!rd.ok() || i != 9) return false;
            ++seen;
        } else if (key == "books") {
            uint64_t items = 0;
            if (!rd.EnterArray(&items) || items > kMaxBooks) return false;
            uint64_t read = 0;
            while (rd.Next()) {
                BibleBook b;
                uint64_t fields = 0;
                if (!rd.EnterArray(&fields) || fields != 5) return false;
                uint64_t i = 0;
                while (rd.Next()) {
                    switch (i++) {
                        case 0: b.id = rd.Text(kMaxName); break;
                        case 1: b.name = rd.Text(kMaxName); break;
                        case 2: b.testament = rd.Text(kMaxName); break;
                        case 3: b.order = static_cast<int>(rd.Int()); break;
                        case 4: {
                            uint64_t aliases = 0;
                            if (!rd.EnterArray(&aliases) || aliases > kMaxAliases) return false;
                            b.aliases.reserve(static_cast<size_t>(aliases));
                            uint64_t got = 0;
                            while (rd.Next()) {
                                b.aliases.push_back(rd.Text(kMaxName));
                                ++got;
                            }
                            if (!rd.ok() || got != aliases) return false;
                            break;
                        }
                        default: return false;
                    }
                }
                if (!rd.ok() || i != 5) return false;
                bible.books.push_back(std::move(b));
                ++read;
            }
            if (!rd.ok() || read != items) return false;
            ++seen;
        } else if (key == "chapters") {
            uint64_t items = 0;
            if (!rd.EnterArray(&items) || items > kMaxChapters) return false;
            uint64_t read = 0;
            while (rd.Next()) {
                // The key is not carried over from the cache: the JSON reader derives it too (see ReadBibleJson).
                BibleChapter ch;
                if (!ReadChapter(rd, ch)) return false;
                bible.chapters[std::format("{}.{}", ch.bookId, ch.number)] = std::move(ch);
                ++read;
            }
            if (!rd.ok() || read != items) return false;
            ++seen;
        } else {
            return false;
        }
        if (!rd.ok()) return false;
    }
    return rd.ok() && seen == 3;
}
} // namespace

std::vector<uint8_t> Encode(const std::map<std::string, BibleVersion, std::less<>>& bibles,
                            bool carriedUserData, int schema) {
    std::vector<std::vector<uint8_t>> items;
    items.reserve(bibles.size());
    for (const auto& [id, bible] : bibles) {
        (void)id;
        items.push_back(EncodeBible(bible));
    }
    std::vector<const std::vector<uint8_t>*> parts;
    for (const auto& item : items) parts.push_back(&item);
    return Assemble(parts, carriedUserData, schema);
}

std::vector<uint8_t> Assemble(const std::vector<const std::vector<uint8_t>*>& bibles, bool carriedUserData, int schema) {
    cache::CborWriter w;
    w.Map(4);
    w.Text("v");
    w.UInt(kFormat);
    w.Text("schema");
    w.UInt(static_cast<uint64_t>(schema < 0 ? 0 : schema));
    w.Text("carried");
    w.Bool(carriedUserData);
    w.Text("bibles");
    w.Array(bibles.size());
    // The header ends with the array's count; the items follow it as they are (each one is a complete CBOR value), so
    // the bytes are exactly what writing them through the same writer would have produced.
    std::vector<uint8_t> out = w.Take();
    size_t total = out.size();
    for (const auto* item : bibles) total += item->size();
    out.reserve(total);
    for (const auto* item : bibles) out.insert(out.end(), item->begin(), item->end());
    return out;
}

std::vector<uint8_t> EncodeBible(const BibleVersion& bible) {
    cache::CborWriter w;
    {
        w.Map(3);
        w.Text("meta");
        w.Array(9);
        w.Text(bible.metadata.id);
        w.Text(bible.metadata.name);
        w.Text(bible.metadata.language);
        w.Text(bible.metadata.copyright);
        w.Text(bible.metadata.license);
        w.Text(bible.metadata.source);
        w.Text(bible.metadata.version);
        w.Text(bible.metadata.abbreviation);
        w.Bool(bible.metadata.readOnly);
        w.Text("books");
        w.Array(bible.books.size());
        for (const BibleBook& b : bible.books) {
            w.Array(5);
            w.Text(b.id);
            w.Text(b.name);
            w.Text(b.testament);
            w.Int(b.order);
            w.Array(b.aliases.size());
            for (const std::string& a : b.aliases) w.Text(a);
        }
        w.Text("chapters");
        w.Array(bible.chapters.size());
        for (const auto& [key, ch] : bible.chapters) {
            w.Array(5);
            w.Text(key);
            w.Text(ch.bookId);
            w.Int(ch.number);
            w.Text(ch.title);
            w.Array(ch.verses.size());
            for (const BibleVerse& v : ch.verses) {
                w.Array(6);
                w.Text(v.bookId);
                w.Int(v.chapter);
                w.Int(v.verse);
                w.Text(v.text);
                w.Text(v.heading);
                w.Bool(v.redLetter);
            }
        }
    }
    return w.Take();
}

bool Decode(const std::vector<uint8_t>& bytes, Contents& out) {
    const std::string_view view(reinterpret_cast<const char*>(bytes.data()), bytes.size());
    cache::CborReader rd(view);
    if (!rd.EnterMap(4)) return false;
    Contents contents;
    uint32_t version = 0;
    int seen = 0;
    while (rd.Next()) {
        const std::string key = rd.Text(32);
        if (key == "v") {
            version = static_cast<uint32_t>(rd.UInt());
            ++seen;
        } else if (key == "schema") {
            contents.schema = static_cast<int>(rd.UInt());
            ++seen;
        } else if (key == "carried") {
            contents.carriedUserData = rd.Bool();
            ++seen;
        } else if (key == "bibles") {
            uint64_t items = 0;
            if (!rd.EnterArray(&items) || items > kMaxBibles) return false;
            uint64_t read = 0;
            while (rd.Next()) {
                BibleVersion bible;
                if (!ReadBible(rd, bible)) return false;
                FlattenVerses(bible);   // the reader-facing list the JSON path also builds
                // The store's own rule (BibleEngine::LoadStoreLocked): a damaged entry is skipped, the rest stand.
                if (!bible.metadata.id.empty() && !bible.books.empty() && !bible.chapters.empty())
                    contents.bibles[bible.metadata.id] = std::move(bible);
                ++read;
            }
            if (!rd.ok() || read != items) return false;
            ++seen;
        } else {
            return false;
        }
        if (!rd.ok()) return false;
    }
    if (!rd.ok() || !rd.AtEnd() || seen != 4 || version != kFormat) return false;
    out = std::move(contents);
    return true;
}

BibleVersion ReadBibleJson(const json::Value& node) {
    using J = json::Value;
    BibleVersion bible;
    const J* meta = node.Find("metadata");
    if (meta && meta->asObject()) {
        bible.metadata.id = std::string(meta->Find("id") ? meta->Find("id")->asString() : "");
        bible.metadata.name = std::string(meta->Find("name") ? meta->Find("name")->asString() : "");
        bible.metadata.language = std::string(meta->Find("language") ? meta->Find("language")->asString() : "");
        bible.metadata.copyright = std::string(meta->Find("copyright") ? meta->Find("copyright")->asString() : "");
        bible.metadata.license = std::string(meta->Find("license") ? meta->Find("license")->asString() : "");
        bible.metadata.source = std::string(meta->Find("source") ? meta->Find("source")->asString() : "");
        bible.metadata.version = std::string(meta->Find("version") ? meta->Find("version")->asString() : "");
        bible.metadata.abbreviation = std::string(meta->Find("abbreviation") ? meta->Find("abbreviation")->asString() : "");
        bible.metadata.readOnly = meta->Find("readOnly") ? meta->Find("readOnly")->asBool() : false;
    }
    if (const J* books = node.Find("books"); books && books->asArray()) {
        for (const J& bv : *books->asArray()) {
            BibleBook b;
            b.id = std::string(bv.Find("id") ? bv.Find("id")->asString() : "");
            b.name = std::string(bv.Find("name") ? bv.Find("name")->asString() : "");
            b.testament = std::string(bv.Find("testament") ? bv.Find("testament")->asString() : "");
            b.order = bv.Find("order") ? static_cast<int>(bv.Find("order")->asInt()) : 0;
            if (const J* aliases = bv.Find("aliases"); aliases && aliases->asArray())
                for (const J& a : *aliases->asArray()) b.aliases.emplace_back(a.asString());
            bible.books.push_back(std::move(b));
        }
    }
    if (const J* chapters = node.Find("chapters"); chapters && chapters->asArray()) {
        for (const J& cv : *chapters->asArray()) {
            BibleChapter ch;
            ch.bookId = std::string(cv.Find("bookId") ? cv.Find("bookId")->asString() : "");
            ch.number = cv.Find("number") ? static_cast<int>(cv.Find("number")->asInt()) : 0;
            ch.title = std::string(cv.Find("title") ? cv.Find("title")->asString() : "");
            if (const J* vs = cv.Find("verses"); vs && vs->asArray()) {
                for (const J& vv : *vs->asArray()) {
                    BibleVerse v;
                    v.bookId = std::string(vv.Find("bookId") ? vv.Find("bookId")->asString() : "");
                    v.chapter = vv.Find("chapter") ? static_cast<int>(vv.Find("chapter")->asInt()) : 0;
                    v.verse = vv.Find("verse") ? static_cast<int>(vv.Find("verse")->asInt()) : 0;
                    v.text = std::string(vv.Find("text") ? vv.Find("text")->asString() : "");
                    v.heading = std::string(vv.Find("heading") ? vv.Find("heading")->asString() : "");
                    v.redLetter = vv.Find("redLetter") ? vv.Find("redLetter")->asBool() : false;
                    ch.verses.push_back(std::move(v));
                }
            }
            bible.chapters[std::format("{}.{}", ch.bookId, ch.number)] = std::move(ch);
        }
    }
    FlattenVerses(bible);
    return bible;
}

void FlattenVerses(BibleVersion& bible) {
    bible.verses.clear();
    for (const BibleBook& b : bible.books) {
        for (const auto& [key, ch] : bible.chapters) {
            if (ch.bookId != b.id) continue;
            for (const BibleVerse& v : ch.verses) bible.verses.push_back(v);
        }
    }
}
} // namespace bps::bible::storecache
