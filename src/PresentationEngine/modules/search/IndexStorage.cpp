#include "modules/search/IndexStorage.hpp"

#include "core/cache/Cbor.hpp"
#include "core/config/Json.hpp"
#include "modules/search/TextMatching.hpp"

#include <algorithm>
#include <chrono>
#include <format>
#include <cctype>
#include <memory>
#include <numeric>
#include <sstream>
#include <thread>
#include "core/common/Common.hpp"

namespace bps::search {
namespace {
// Simple tokenizer: lowercase alphanumeric runs. Multibyte UTF-8 is preserved
// as opaque runs (Bible/song content may be Unicode).
std::vector<std::string> Tokenize(std::string_view text) {
    std::vector<std::string> tokens;
    std::string cur;
    auto flush = [&]() {
        if (!cur.empty()) {
            tokens.push_back(cur);
            cur.clear();
        }
    };
    const std::string folded = textmatch::FoldLower(text);
    for (unsigned char c : folded) {
        if (std::isalnum(c) || c >= 0x80) {
            cur.push_back(static_cast<char>(c));
        } else {
            // "God's" is found under "gods" and under "god".
            if (c == static_cast<unsigned char>(textmatch::kPossessive) && cur.size() > 1)
                tokens.push_back(cur.substr(0, cur.size() - 1));
            flush();
        }
    }
    flush();
    return tokens;
}

std::vector<std::string> AllFields(const SearchDocument& doc) {
    std::vector<std::string> fields;
    fields.push_back(doc.title);
    fields.push_back(doc.content);
    fields.push_back(doc.author);
    fields.push_back(doc.type);
    for (const auto& t : doc.tags) fields.push_back(t);
    for (const auto& k : doc.keywords) fields.push_back(k);
    for (const auto& [k, v] : doc.metadata) {
        fields.push_back(k);
        fields.push_back(v);
    }
    return fields;
}


using VocabList = std::vector<std::pair<std::string, uint32_t>>;
// First entry of a sorted word list that is not before `term`.
VocabList::const_iterator VocabLower(const VocabList& list, std::string_view term) {
    return std::lower_bound(list.begin(), list.end(), term,
                            [](const auto& entry, std::string_view t) { return entry.first < t; });
}
// A word's document count across every vocabulary source (see IndexStorage::SetVocabulary).
template <class Vocabulary>
size_t VocabDf(const Vocabulary& vocabulary, std::string_view term) {
    size_t n = 0;
    for (const auto& [source, list] : vocabulary) {
        (void)source;
        const auto it = VocabLower(list, term);
        if (it != list.end() && it->first == term) n += it->second;
    }
    return n;
}
} // namespace

Result<void> IndexStorage::Initialize() {
    std::unique_lock lock(mutex_);
    initialized_ = true;
    return Ok();
}

Result<void> IndexStorage::Shutdown() {
    // THE INDEX IS LET GO ON A THREAD OF ITS OWN. It is a map of maps with one Posting per word and
    // document (each holding its own copy of the document id) plus every document twice over; with the
    // whole show library and the Table indexed that is gigabytes in millions of small blocks, and
    // clear() freed them one by one ON THE INTERFACE THREAD while the app was quitting: the window
    // froze for tens of seconds after "quit". Nothing reads the index once it is shut down, so the
    // containers are handed off whole (a move is instant) and freed in the background; when the process
    // is exiting the OS reclaims them and nothing waits.
    std::shared_ptr<decltype(index_)> oldIndex;
    std::shared_ptr<decltype(documents_)> oldDocuments;
    {
        std::unique_lock lock(mutex_);
        oldIndex = std::make_shared<decltype(index_)>(std::move(index_));
        oldDocuments = std::make_shared<decltype(documents_)>(std::move(documents_));
        index_.clear();        // (a moved-from container is valid but unspecified: make it empty)
        documents_.clear();
        slots_.clear();
        freeSlots_.clear();
        totalTokens_ = 0;
        vocabulary_.clear();
        initialized_ = false;
    }
    // NOT FREED AT ALL: Shutdown is the app quitting, and the operating system returns the whole address space a
    // moment later. The background thread this used to start kept freeing millions of small blocks for MINUTES while
    // the process tried to exit — it held the heap, so the exit waited behind it at ~2 cores of CPU (the zombie that
    // lingered after "close" and slowed the next start, worst on a loaded machine). The containers are parked in a
    // holder that is never destroyed; a test that re-initialises the engine simply keeps the old index until it exits.
    static auto *parked = new std::vector<std::shared_ptr<void>>;
    parked->push_back(std::move(oldIndex));
    parked->push_back(std::move(oldDocuments));
    return Ok();
}

void IndexStorage::ErasePostingsOf(const DocRecord& rec) {
    const uint32_t ord = rec.ordinal;
    for (const auto& field : AllFields(rec.doc)) {
        for (const auto& tok : Tokenize(field)) {
            const auto it = index_.find(tok);
            if (it == index_.end()) continue;
            auto& list = it->second;
            const auto at = std::lower_bound(list.begin(), list.end(), ord,
                [](const PostingEntry& e, uint32_t o) { return e.ordinal < o; });
            if (at != list.end() && at->ordinal == ord)
                list.erase(at);
        }
    }
    slots_[ord] = nullptr;
    freeSlots_.push_back(ord);
}

size_t IndexStorage::UpsertLocked(const SearchDocument& doc) {
    // Remove old postings for this doc first (incremental re-index).
    if (const auto old = documents_.find(doc.id); old != documents_.end()) {
        ErasePostingsOf(old->second);
        totalTokens_ -= old->second.tokenCount;
    }
    // Precompute the query-time views ONCE (was: every candidate lowercased its
    // whole content on every query — the megabytes-per-keystroke churn).
    DocRecord rec;
    rec.doc = doc;
    rec.lowerTitle = textmatch::FoldLower(doc.title);
    rec.lowerContent = textmatch::FoldLower(doc.content);

    std::map<std::string, size_t, std::less<>> freqs;
    for (const auto& field : AllFields(doc)) {
        for (auto& tok : Tokenize(field)) {
            ++freqs[tok];
        }
    }
    rec.tokenCount = freqs.empty() ? 0
        : std::accumulate(freqs.begin(), freqs.end(), size_t{0},
                          [](size_t a, const auto& kv) { return a + kv.second; });
    totalTokens_ += rec.tokenCount;
    // A slot: the most recently freed one, else a new one at the end (a source indexed in one go appends).
    uint32_t ord;
    if (!freeSlots_.empty()) { ord = freeSlots_.back(); freeSlots_.pop_back(); }
    else { ord = static_cast<uint32_t>(slots_.size()); slots_.push_back(nullptr); }
    rec.ordinal = ord;
    // The slot points at the KEY of this entry (an unordered_map node: it never moves).
    auto entry = documents_.try_emplace(doc.id).first;
    entry->second = std::move(rec);
    slots_[ord] = &entry->first;
    for (const auto& [term, freq] : freqs) {
        auto& list = index_[term];
        const PostingEntry pe{ord, static_cast<uint32_t>(std::min<size_t>(freq, 0xFFFFFFFFu))};
        if (list.empty() || list.back().ordinal < ord) { list.push_back(pe); continue; }
        const auto at = std::lower_bound(list.begin(), list.end(), ord,
            [](const PostingEntry& e, uint32_t o) { return e.ordinal < o; });
        list.insert(at, pe);
    }
    return freqs.size();
}

size_t IndexStorage::Upsert(const SearchDocument& doc) {
    std::unique_lock lock(mutex_);
    return UpsertLocked(doc);
}

Result<void> IndexStorage::Remove(std::string_view docId) {
    std::unique_lock lock(mutex_);
    const auto it = documents_.find(std::string(docId));
    if (it == documents_.end())
        return Error::Make(Err::Search_DocumentNotFound, "IndexStorage",
                           "document '" + std::string(docId) + "' not found");
    ErasePostingsOf(it->second);   // BEFORE the document: its slot points at the id
    totalTokens_ -= it->second.tokenCount;
    documents_.erase(it);
    return Ok();
}

std::vector<Posting> IndexStorage::Lookup(std::string_view term) const {
    std::shared_lock lock(mutex_);
    std::string key = Lower(term);
    auto it = index_.find(key);
    if (it == index_.end()) return {};
    std::vector<Posting> out;
    out.reserve(it->second.size());
    for (const auto& p : it->second) out.push_back(Posting{std::string(IdOfSlot(p.ordinal)), p.frequency, 0});
    return out;
}

std::vector<std::string> IndexStorage::LookupDocIds(std::string_view term) const {
    std::shared_lock lock(mutex_);
    std::string key = Lower(term);
    auto it = index_.find(key);
    if (it == index_.end()) return {};
    std::vector<std::string> out;
    out.reserve(it->second.size());
    for (const auto& p : it->second) out.emplace_back(IdOfSlot(p.ordinal));
    return out;
}

// BM25: a term's per-document term frequencies (and its doc frequency = size).
std::vector<IndexStorage::TermTf> IndexStorage::LookupTf(std::string_view term) const {
    std::shared_lock lock(mutex_);
    std::string key = Lower(term);
    auto it = index_.find(key);
    if (it == index_.end()) return {};
    std::vector<TermTf> out;
    out.reserve(it->second.size());
    for (const auto& p : it->second) out.push_back({std::string(IdOfSlot(p.ordinal)), p.frequency});
    return out;
}

size_t IndexStorage::DfOf(std::string_view term) const {
    std::shared_lock lock(mutex_);
    const std::string key = Lower(term);
    auto it = index_.find(key);
    return (it == index_.end() ? 0 : it->second.size()) + VocabDf(vocabulary_, key);
}

IndexStorage::CorpusStats IndexStorage::Corpus() const {
    std::shared_lock lock(mutex_);
    return {documents_.size(), totalTokens_};
}

std::vector<DocRecord> IndexStorage::DocumentsById(const std::vector<std::string>& ids) const {
    std::shared_lock lock(mutex_);
    std::vector<DocRecord> out;
    out.reserve(ids.size());
    for (const auto& id : ids) {
        auto it = documents_.find(id);
        if (it != documents_.end())
            out.push_back(it->second);   // one copy per doc per query (doc + precomputed views)
    }
    return out;
}

std::unordered_map<std::string, IndexStorage::DocMeta> IndexStorage::DocMetas(
    const std::vector<std::string>& ids) const {
    std::shared_lock lock(mutex_);
    std::unordered_map<std::string, DocMeta> out;
    out.reserve(ids.size() * 2);
    for (const auto& id : ids) {
        auto it = documents_.find(id);
        if (it != documents_.end())
            out.emplace(id, DocMeta{it->second.tokenCount, it->second.doc.type});
    }
    return out;
}

std::vector<std::string> IndexStorage::TermsWithPrefix(std::string_view prefix, size_t limit) const {
    std::shared_lock lock(mutex_);
    std::vector<std::string> out;
    std::string key = Lower(prefix);
    auto it = index_.lower_bound(key);
    while (it != index_.end() && out.size() < limit) {
        if (it->first.rfind(key, 0) != 0) break;
        out.push_back(it->first);
        ++it;
    }
    if (vocabulary_.empty())
        return out;
    // The word lists join the documents' terms: the first `limit` of the sorted union, each word once.
    for (const auto& [source, list] : vocabulary_) {
        (void)source;
        size_t taken = 0;
        for (auto v = VocabLower(list, key); v != list.end() && taken < limit; ++v, ++taken) {
            if (v->first.rfind(key, 0) != 0) break;
            out.push_back(v->first);
        }
    }
    std::sort(out.begin(), out.end());
    out.erase(std::unique(out.begin(), out.end()), out.end());
    if (out.size() > limit) out.resize(limit);
    return out;
}

void IndexStorage::ForEachTermWithDf(
    const std::function<bool(const std::string&, size_t)>& visit) const {
    std::shared_lock lock(mutex_);
    for (const auto& [term, postings] : index_)
        if (!visit(term, postings.size() + VocabDf(vocabulary_, term))) return;   // callback returns false: stop
    // Words only a word list knows (a word in both was visited above, with both counts).
    for (const auto& [source, list] : vocabulary_) {
        (void)source;
        for (const auto& [word, df] : list) {
            if (index_.find(word) != index_.end()) continue;
            if (!visit(word, VocabDf(vocabulary_, word))) return;
            (void)df;
        }
    }
}

void IndexStorage::SetVocabulary(std::string_view source, std::vector<std::pair<std::string, uint32_t>> terms) {
    std::sort(terms.begin(), terms.end(),
              [](const auto& a, const auto& b) { return a.first < b.first; });
    terms.shrink_to_fit();
    std::unique_lock lock(mutex_);
    vocabulary_[std::string(source)] = std::move(terms);
}

void IndexStorage::ClearVocabulary(std::string_view source) {
    std::unique_lock lock(mutex_);
    if (auto it = vocabulary_.find(source); it != vocabulary_.end())
        vocabulary_.erase(it);
}

size_t IndexStorage::VocabularyTermCount() const {
    std::shared_lock lock(mutex_);
    size_t n = 0;
    for (const auto& [source, list] : vocabulary_) { (void)source; n += list.size(); }
    return n;
}

const DocRecord* IndexStorage::FindRecordLocked(std::string_view docId) const {
    auto it = documents_.find(std::string(docId));
    return it == documents_.end() ? nullptr : &it->second;
}

Result<SearchDocument> IndexStorage::GetDocument(std::string_view docId) const {
    std::shared_lock lock(mutex_);
    const DocRecord* rec = FindRecordLocked(docId);
    if (!rec)
        return Error::Make(Err::Search_DocumentNotFound, "IndexStorage",
                           "document '" + std::string(docId) + "' not found");
    return rec->doc;
}

std::vector<std::string> IndexStorage::DocumentIds() const {
    std::shared_lock lock(mutex_);
    std::vector<std::string> ids;
    ids.reserve(documents_.size());
    for (const auto& [id, _] : documents_) ids.push_back(id);
    return ids;
}

size_t IndexStorage::DocumentCount() const {
    std::shared_lock lock(mutex_);
    return documents_.size();
}

size_t IndexStorage::TermCount() const {
    std::shared_lock lock(mutex_);
    size_t n = index_.size();
    for (const auto& [source, list] : vocabulary_) { (void)source; n += list.size(); }   // (a word in both counts twice: a health figure, not a key)
    return n;
}

size_t IndexStorage::TotalPostings() const {
    std::shared_lock lock(mutex_);
    size_t n = 0;
    for (const auto& [_, postings] : index_) n += postings.size();
    return n;
}

std::string IndexStorage::Snapshot() const {
    std::shared_lock lock(mutex_);
    json::Value::Array docs;
    for (const auto& [_, rec] : documents_) {
        const SearchDocument& doc = rec.doc;
        json::Value::Object d;
        d["id"] = json::Value::String(doc.id);
        d["type"] = json::Value::String(doc.type);
        d["title"] = json::Value::String(doc.title);
        d["content"] = json::Value::String(doc.content);
        d["author"] = json::Value::String(doc.author);
        d["language"] = json::Value::String(doc.language);
        d["source"] = json::Value::String(doc.source);
        d["version"] = json::Value::String(doc.version);
        d["createdMs"] = json::Value::Number(static_cast<double>(doc.createdMs));
        d["modifiedMs"] = json::Value::Number(static_cast<double>(doc.modifiedMs));
        d["rankBoost"] = json::Value::Number(static_cast<double>(doc.rankBoost));
        json::Value::Array tags;
        for (const auto& t : doc.tags) tags.push_back(json::Value::String(t));
        d["tags"] = json::Value(std::move(tags));
        json::Value::Array kw;
        for (const auto& k : doc.keywords) kw.push_back(json::Value::String(k));
        d["keywords"] = json::Value(std::move(kw));
        json::Value::Array rel;
        for (const auto& r : doc.relatedIds) rel.push_back(json::Value::String(r));
        d["related"] = json::Value(std::move(rel));
        json::Value::Object meta;
        for (const auto& [k, v] : doc.metadata) meta[k] = json::Value::String(v);
        d["metadata"] = json::Value(std::move(meta));
        docs.push_back(json::Value(std::move(d)));
    }
    json::Value::Object root;
    root["version"] = json::Value::Number(1);
    root["documents"] = json::Value(std::move(docs));
    return json::Value(std::move(root)).ToString();
}

Result<size_t> IndexStorage::Restore(std::string_view json) {
    auto parsed = json::Parse(json);
    if (!parsed.ok()) return parsed.error();
    const json::Value& root = parsed.value();
    const auto* arr = root.Find("documents") ? root.Find("documents")->asArray() : nullptr;
    if (!arr) return Error::Make(Err::Search_CorruptIndex, "IndexStorage",
                                 "snapshot missing documents array");
    std::unique_lock lock(mutex_);
    index_.clear();
    documents_.clear();
    slots_.clear();
    freeSlots_.clear();
    totalTokens_ = 0;
    size_t terms = 0;
    for (const auto& v : *arr) {
        SearchDocument doc;
        doc.id = std::string(v.Find("id") ? v.Find("id")->asString() : "");
        doc.type = std::string(v.Find("type") ? v.Find("type")->asString() : "");
        doc.title = std::string(v.Find("title") ? v.Find("title")->asString() : "");
        doc.content = std::string(v.Find("content") ? v.Find("content")->asString() : "");
        doc.author = std::string(v.Find("author") ? v.Find("author")->asString() : "");
        doc.language = std::string(v.Find("language") ? v.Find("language")->asString() : "");
        doc.source = std::string(v.Find("source") ? v.Find("source")->asString() : "");
        doc.version = std::string(v.Find("version") ? v.Find("version")->asString() : "");
        doc.createdMs = v.Find("createdMs") ? static_cast<int64_t>(v.Find("createdMs")->asInt()) : 0;
        doc.modifiedMs = v.Find("modifiedMs") ? static_cast<int64_t>(v.Find("modifiedMs")->asInt()) : 0;
        doc.rankBoost = v.Find("rankBoost") ? static_cast<int64_t>(v.Find("rankBoost")->asInt()) : 0;
        if (const auto* tags = v.Find("tags") ? v.Find("tags")->asArray() : nullptr)
            for (const auto& t : *tags) doc.tags.push_back(std::string(t.asString()));
        if (const auto* kw = v.Find("keywords") ? v.Find("keywords")->asArray() : nullptr)
            for (const auto& k : *kw) doc.keywords.push_back(std::string(k.asString()));
        if (const auto* rel = v.Find("related") ? v.Find("related")->asArray() : nullptr)
            for (const auto& r : *rel) doc.relatedIds.push_back(std::string(r.asString()));
        if (const auto* meta = v.Find("metadata") ? v.Find("metadata")->asObject() : nullptr)
            for (const auto& [k, val] : *meta)
                doc.metadata[std::string(k)] = std::string(val.asString());
        if (doc.id.empty()) continue;
        terms += UpsertLocked(doc);
    }
    return terms;
}

// ---------------------------------------------------------------------------
// The saved copy of one document type (ExportType / ImportType)
// ---------------------------------------------------------------------------
namespace {
constexpr uint64_t kSavedFormat = 1;
constexpr size_t kMaxText = 64u << 20;   // a damaged length must not ask for more than any real field holds
} // namespace

std::string_view IndexStorage::BuildId() {
    // THIS FILE holds the tokenizer (Tokenize / AllFields above): its build time changes whenever it — or anything it
    // includes — is rebuilt, so a saved index is used only by the build of the tokenizer that made it. A shipped release
    // therefore re-indexes once after an update, and never again until the Bibles change.
    static const std::string id = std::string("tok1 ") + __DATE__ + " " + __TIME__;
    return id;
}

std::vector<uint8_t> IndexStorage::ExportType(std::string_view type) const {
    std::shared_lock lock(mutex_);
    std::vector<const DocRecord*> docs;
    std::unordered_map<uint32_t, uint32_t> localOf;   // a document's slot -> its place in `docs`
    for (const auto& [id, rec] : documents_) {
        if (rec.doc.type != type) continue;
        localOf.emplace(rec.ordinal, static_cast<uint32_t>(docs.size()));
        docs.push_back(&rec);
    }
    // Each term's postings for these documents only, by their place in `docs` (another source's postings stay out).
    std::vector<std::pair<const std::string*, std::vector<std::pair<uint32_t, uint32_t>>>> terms;
    for (const auto& [term, list] : index_) {
        std::vector<std::pair<uint32_t, uint32_t>> mine;
        for (const PostingEntry& e : list)
            if (const auto it = localOf.find(e.ordinal); it != localOf.end()) mine.emplace_back(it->second, e.frequency);
        if (!mine.empty()) terms.emplace_back(&term, std::move(mine));
    }
    cache::CborWriter w;
    w.Map(5);
    w.Text("v");
    w.UInt(kSavedFormat);
    w.Text("build");
    w.Text(BuildId());
    w.Text("type");
    w.Text(type);
    w.Text("docs");
    w.Array(docs.size());
    for (const DocRecord* rec : docs) {
        const SearchDocument& d = rec->doc;
        w.Array(15);
        w.Text(d.id);
        w.Text(d.title);
        w.Text(d.content);
        w.Text(d.author);
        w.Text(d.language);
        w.Text(d.source);
        w.Text(d.version);
        w.Int(d.createdMs);
        w.Int(d.modifiedMs);
        w.Int(d.rankBoost);
        w.Array(d.tags.size());
        for (const auto& t : d.tags) w.Text(t);
        w.Array(d.keywords.size());
        for (const auto& k : d.keywords) w.Text(k);
        w.Array(d.relatedIds.size());
        for (const auto& r : d.relatedIds) w.Text(r);
        w.Array(d.metadata.size() * 2);
        for (const auto& [k, v] : d.metadata) { w.Text(k); w.Text(v); }
        w.UInt(rec->tokenCount);
    }
    w.Text("terms");
    w.Array(terms.size());
    for (const auto& [term, mine] : terms) {
        w.Array(2);
        w.Text(*term);
        w.Array(mine.size() * 2);   // flat: place, frequency, place, frequency…
        for (const auto& [local, freq] : mine) { w.UInt(local); w.UInt(freq); }
    }
    return w.Take();
}

Result<size_t> IndexStorage::ImportType(std::string_view bytes) {
    const auto refuse = [](std::string why) {
        return Error::Make(Err::Search_CorruptIndex, "IndexStorage", "saved index not used: " + std::move(why));
    };
    const auto tStart = std::chrono::steady_clock::now();
    // ---- read everything first: nothing reaches the index unless all of it decodes ----
    cache::CborReader r(bytes);
    if (!r.EnterMap(5)) return refuse("not a saved index");
    std::string type;
    std::vector<DocRecord> docs;
    std::vector<std::pair<std::string, std::vector<std::pair<uint32_t, uint32_t>>>> terms;
    int seen = 0;
    while (r.Next()) {
        const std::string key = r.Text(16);
        if (!r.Next()) return refuse("truncated");
        if (key == "v") {
            if (r.UInt() != kSavedFormat) return refuse("another format");
        } else if (key == "build") {
            if (r.Text(256) != BuildId()) return refuse("made by another build of the tokenizer");
        } else if (key == "type") {
            type = r.Text(256);
        } else if (key == "docs") {
            uint64_t n = 0;
            if (!r.EnterArray(&n) || n > 50'000'000) return refuse("damaged documents");
            docs.reserve(static_cast<size_t>(n));
            const auto strings = [&r](std::vector<std::string>& out) {
                uint64_t k = 0;
                if (!r.Next() || !r.EnterArray(&k) || k > 1'000'000) return false;
                for (uint64_t i = 0; i < k; ++i) { if (!r.Next()) return false; out.push_back(r.Text(kMaxText)); }
                return !r.Next();   // the array's end
            };
            for (uint64_t i = 0; i < n; ++i) {
                uint64_t fields = 0;
                if (!r.Next() || !r.EnterArray(&fields) || fields != 15) return refuse("damaged document");
                DocRecord rec;
                SearchDocument& d = rec.doc;
                d.type = type;
                r.Next(); d.id = r.Text(kMaxText);
                r.Next(); d.title = r.Text(kMaxText);
                r.Next(); d.content = r.Text(kMaxText);
                r.Next(); d.author = r.Text(kMaxText);
                r.Next(); d.language = r.Text(kMaxText);
                r.Next(); d.source = r.Text(kMaxText);
                r.Next(); d.version = r.Text(kMaxText);
                r.Next(); d.createdMs = r.Int();
                r.Next(); d.modifiedMs = r.Int();
                r.Next(); d.rankBoost = r.Int();
                if (!strings(d.tags) || !strings(d.keywords) || !strings(d.relatedIds)) return refuse("damaged document");
                std::vector<std::string> meta;
                if (!strings(meta) || meta.size() % 2 != 0) return refuse("damaged document");
                for (size_t m = 0; m < meta.size(); m += 2) d.metadata[meta[m]] = meta[m + 1];
                r.Next(); rec.tokenCount = static_cast<size_t>(r.UInt());
                if (r.Next() || !r.ok() || d.id.empty()) return refuse("damaged document");   // the document's end
                docs.push_back(std::move(rec));
            }
            if (r.Next()) return refuse("damaged documents");
        } else if (key == "terms") {
            uint64_t n = 0;
            if (!r.EnterArray(&n) || n > 50'000'000) return refuse("damaged terms");
            terms.reserve(static_cast<size_t>(n));
            for (uint64_t i = 0; i < n; ++i) {
                uint64_t two = 0, flat = 0;
                if (!r.Next() || !r.EnterArray(&two) || two != 2) return refuse("damaged term");
                r.Next();
                std::string term = r.Text(4096);
                if (!r.Next() || !r.EnterArray(&flat) || flat % 2 != 0) return refuse("damaged term");
                std::vector<std::pair<uint32_t, uint32_t>> mine;
                mine.reserve(static_cast<size_t>(flat / 2));
                for (uint64_t j = 0; j < flat; j += 2) {
                    r.Next(); const uint64_t local = r.UInt();
                    r.Next(); const uint64_t freq = r.UInt();
                    if (local >= docs.size() || freq > 0xFFFFFFFFu) return refuse("a posting names no document");
                    mine.emplace_back(static_cast<uint32_t>(local), static_cast<uint32_t>(freq));
                }
                if (r.Next() || r.Next() || !r.ok()) return refuse("damaged term");   // the list's end, the pair's end
                terms.emplace_back(std::move(term), std::move(mine));
            }
            if (r.Next()) return refuse("damaged terms");
        } else {
            return refuse("unknown field");
        }
        ++seen;
    }
    if (!r.ok() || !r.AtEnd() || seen != 5 || type.empty()) return refuse("damaged");

    // ---- then into the index, as UpsertLocked would have put them (minus the tokenizing) ----
    const auto tDecoded = std::chrono::steady_clock::now();
    std::unique_lock lock(mutex_);
    const auto tLocked = std::chrono::steady_clock::now();
    for (const DocRecord& rec : docs)
        if (documents_.count(rec.doc.id)) return refuse("a saved document is already indexed");
    std::vector<uint32_t> ordinalOf(docs.size());
    documents_.reserve(documents_.size() + docs.size());   // (no rehash per thousand documents)
    for (size_t i = 0; i < docs.size(); ++i) {
        DocRecord rec = std::move(docs[i]);
        rec.lowerTitle = textmatch::FoldLower(rec.doc.title);
        rec.lowerContent = textmatch::FoldLower(rec.doc.content);
        totalTokens_ += rec.tokenCount;
        uint32_t ord;
        if (!freeSlots_.empty()) { ord = freeSlots_.back(); freeSlots_.pop_back(); }
        else { ord = static_cast<uint32_t>(slots_.size()); slots_.push_back(nullptr); }
        rec.ordinal = ord;
        ordinalOf[i] = ord;
        auto entry = documents_.try_emplace(rec.doc.id).first;
        entry->second = std::move(rec);
        slots_[ord] = &entry->first;
    }
    size_t postings = 0;
    const auto bySlot = [](const PostingEntry& a, const PostingEntry& b) { return a.ordinal < b.ordinal; };
    for (auto& [term, mine] : terms) {
        auto& list = index_[term];
        const size_t before = list.size();
        list.reserve(before + mine.size());
        for (const auto& [local, freq] : mine) list.push_back(PostingEntry{ordinalOf[local], freq});
        postings += mine.size();
        // A list is sorted by slot. New slots come after every existing one, so appending keeps it sorted — the common
        // case, and it costs nothing here. Only a reused (lower) slot breaks the order: then the appended part is sorted
        // and merged in, in one linear pass. (Re-sorting every list a word already had — the shows share most of the
        // Bible's words — made a startup load six times slower than the same load into an empty index.)
        const auto mid = list.begin() + static_cast<std::ptrdiff_t>(before);
        if (!std::is_sorted(mid, list.end(), bySlot)) std::sort(mid, list.end(), bySlot);
        if (before > 0 && before < list.size() && bySlot(*mid, *(mid - 1)))
            std::inplace_merge(list.begin(), mid, list.end(), bySlot);
    }
    const auto msBetween = [](auto a, auto b) {
        return std::chrono::duration_cast<std::chrono::milliseconds>(b - a).count();
    };
    lastImportTiming_ = std::format("decode {} ms, waited for the index {} ms, inserted {} ms ({} postings)",
                                    msBetween(tStart, tDecoded), msBetween(tDecoded, tLocked),
                                    msBetween(tLocked, std::chrono::steady_clock::now()), postings);
    return docs.size();
}
} // namespace bps::search