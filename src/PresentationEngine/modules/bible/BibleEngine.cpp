#include "modules/bible/BibleEngine.hpp"

#include "core/cache/CborCache.hpp"
#include "core/logging/Logger.hpp"
#include "core/recovery/DocumentRecovery.hpp"
#include "modules/bible/BibleStoreCache.hpp"
#include "modules/search/SearchEngine.hpp"
#include "modules/search/TextMatching.hpp"
#include "platform/PlatformAccessor.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <format>
#include <thread>
#include "core/common/Common.hpp"

namespace bps::bible {
namespace {
class BibleIndexAdapter final : public search::IIndexAdapter {
public:
    const char* Type() const noexcept override { return "bible"; }
    bool CanIndex(const search::SearchDocument& doc) const override {
        return doc.type == "bible";
    }
    Result<std::string> ExtractContent(const search::SearchDocument& doc) const override {
        return doc.content;
    }
};


std::string Slug(std::string_view s) {
    std::string out;
    for (char c : s) {
        if (std::isalnum(static_cast<unsigned char>(c))) out.push_back(c);
        else if (!out.empty() && out.back() != '-') out.push_back('-');
    }
    while (!out.empty() && out.back() == '-') out.pop_back();
    if (out.empty()) out = "bible";
    return out;
}

// Canonical Search Engine document id for one verse:
// "bible:<bibleId>:<book>:<chapter>:<verse>".
std::string DocId(std::string_view bibleId, const BibleVerse& v) {
    return std::format("bible:{}:{}:{}:{}", bibleId, v.bookId, v.chapter, v.verse);
}
} // namespace

// PassageRef::ToString (declared in BibleTypes.hpp).
std::string PassageRef::ToString(const std::string& divider) const {
    std::string out = bookId;
    if (IsWholeBook()) return out;
    out += std::format(" {}", chapter);
    if (IsWholeChapter()) return out;
    const std::string d = divider.empty() ? std::string(":") : divider;
    out += std::format("{}{}", d, verseStart);
    if (verseEnd != verseStart) out += std::format("-{}", verseEnd);
    return out;
}

BibleEngine& BibleEngine::Instance() {
    static BibleEngine instance;
    return instance;
}

// ---------------------------------------------------------------------------
// Lifecycle
// ---------------------------------------------------------------------------
Result<void> BibleEngine::Initialize() {
    std::vector<BiblePtr> reindex;   // the Bibles to re-index for search — shared, not copied
    json::Value store;
    bool haveStore = false;

    // ---- the disposable CBOR cache, before the document is touched ---------------------------------------------
    // A launch whose store is the one the cache was built from adopts it: no JSON read, no parse, no tree. A cache
    // that cannot be fully checked is thrown away and the JSON below is read, which is the whole reason a cache may
    // exist at all — it can never make the library unavailable.
    const auto clock = [] { return std::chrono::steady_clock::now(); };
    const auto elapsedMs = [](auto from, auto to) {
        return std::chrono::duration_cast<std::chrono::milliseconds>(to - from).count();
    };
    storecache::Contents cached;
    bool cacheTrusted = false;
    bool manifestMatched = false;
    std::string cacheMiss;
    size_t cacheBytes = 0;
    auto phaseStart = clock();
    cache::CacheManifest manifest;   // (kept: a trusted cache's manifest names the store file on disk — see storeOnDisk_)
    if (storeCache_) {
        if (storeCache_->Matches(&manifest, &cacheMiss)) {
            manifestMatched = true;
            if (auto payload = storeCache_->ReadPayload(manifest); !payload.ok()) {
                cacheMiss = payload.error().message;
            } else if (!storecache::Decode(payload.value(), cached)) {
                cacheMiss = "the cache does not decode";
            } else {
                cacheTrusted = true;
                cacheBytes = payload.value().size();
            }
        }
    }
    const auto cacheMs = elapsedMs(phaseStart, clock());

    json::Value userStore;
    bool haveUserStore = false;
    if (!userDataPath_.empty()) {
        auto& fsys = platform::PlatformAccessor::Get().Filesystem();
        if (fsys.Exists(userDataPath_)) {
            auto body = fsys.ReadText(userDataPath_);
            if (body.ok()) {
                if (auto parsed = json::Parse(body.value()); parsed.ok()) {
                    userStore = std::move(parsed.value());
                    haveUserStore = true;
                } else {
                    (void)recovery::SetAsideDamagedDocument(
                        userDataPath_, "BibleEngine", parsed.error().message);
                }
            }
        }
    }
    // The cache holds the corpus ONLY. A store whose JSON still carries the user data (the schema-1/2 layout, from
    // before the sidecar existed) is cacheable only while a sidecar holds that data: otherwise the corpus's copy would
    // be the only one, and adopting the cache would drop it.
    if (cacheTrusted && cached.carriedUserData && !haveUserStore) {
        cacheMiss = "the store carries the user data and no sidecar exists yet";
        cacheTrusted = false;
        cached = storecache::Contents{};
    }
    if (manifestMatched && !cacheTrusted && storeCache_) storeCache_->Discard();

    std::string storeText;   // kept for the source hash the cache manifest records (see ScheduleStoreCacheWrite)
    long long jsonMs = 0;
    if (!cacheTrusted && !storePath_.empty()) {
        auto& fsys = platform::PlatformAccessor::Get().Filesystem();
        if (fsys.Exists(storePath_)) {
            phaseStart = clock();
            auto body = fsys.ReadText(storePath_);
            if (body.ok()) {
                storeText = std::move(body.value());
                if (auto parsed = json::Parse(storeText); parsed.ok()) {
                    store = std::move(parsed.value());
                    haveStore = true;
                } else {
                    (void)recovery::SetAsideDamagedDocument(
                        storePath_, "BibleEngine", parsed.error().message);
                }
            }
            jsonMs = elapsedMs(phaseStart, clock());
        }
    }

    size_t restored = 0;
    std::uint64_t seqAtLoad = 0;
    bool carriedUserData = false;
    int storeSchema = 0;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (initialized_.load()) return Ok();
        initialized_.store(true);
        if (providers_.empty()) {
            providers_.push_back(CreateXmlBibleProvider());
            providers_.push_back(CreateJsonBibleProvider());
            providers_.push_back(CreateUsfmBibleProvider());
            providers_.push_back(CreateOsisBibleProvider());
            providers_.push_back(CreatePlainTextBibleProvider());
        }
        WireEvents();
        if (cacheTrusted) {
            for (auto& [id, bible] : cached.bibles) bibles_[id] = std::make_shared<const BibleVersion>(std::move(bible));
            // User data always comes from its own file; the cache never holds it (see BibleStoreCache.hpp).
            if (haveUserStore) {
                ReadUserDataLocked(userStore);
                userDataFileWritten_.store(true);
                userDataFromCorpus_.store(false);
            } else {
                userDataFromCorpus_.store(false);
            }
            restored = bibles_.size();
            carriedUserData = cached.carriedUserData;
            storeSchema = cached.schema;
        } else if (haveStore) {
            carriedUserData = store.Find("notes") != nullptr || store.Find("highlights") != nullptr
                              || store.Find("collections") != nullptr;
            const json::Value* schema = store.Find("schema");
            storeSchema = schema ? static_cast<int>(schema->asInt()) : 0;
            if (auto loaded = LoadStoreLocked(store, haveUserStore ? &userStore : nullptr); loaded.ok())
                restored = loaded.value();
            else
                Logger::Instance().Warning("BibleEngine: bible store restore failed: " +
                                               loaded.error().message, "BibleEngine");
        }
        seqAtLoad = corpusSeq_;   // the corpus state the cache below must describe
        if (restored > 0) {
            for (const auto& [id, b] : bibles_) reindex.push_back(b);
            Logger::Instance().Info(std::format("BibleEngine: restored {} bible(s) from store",
                                                bibles_.size()), "BibleEngine");
        }
    }
    storeFromCache_.store(cacheTrusted);
    if (cacheTrusted) {
        Logger::Instance().Info(
            std::format("BibleEngine: store adopted from the CBOR cache in {} ms (cache {} bytes, {} bible(s))",
                        cacheMs, cacheBytes, restored), "BibleEngine");
    } else if (haveStore) {
        Logger::Instance().Info(
            std::format("BibleEngine: store parsed from JSON in {} ms ({} bytes, {} bible(s)); cache not used: {}",
                        jsonMs, storeText.size(), restored, cacheMiss.empty() ? "none" : cacheMiss),
            "BibleEngine");
    }
    // ---- the user data moves to its own file (a store from before the sidecar existed) --------------------------
    // FIRST, so the cache decision below sees whether a sidecar now holds that data. (It used to run after, which
    // refused the cache on the very launch that wrote the sidecar: the cache only came one launch later.)
    if (userDataFromCorpus_.load() && !haveUserStore && !userDataPath_.empty()) {
        Snapshot sidecar;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            sidecar = BuildUserDataJsonLocked();
        }
        PersistUserDataSidecar(std::move(sidecar));   // synchronous here: it drains on this thread
    }
    // ---- leave the next launch a cache -------------------------------------------------------------------------
    // Only when the JSON was the source this time, and only for a store that can be cached: a corpus that carries the
    // user data is cached only once that data has a home of its own (the sidecar read at startup, or written just
    // above) — the cache never holds user data, so adopting it must never be the thing that drops it. The work happens
    // on a worker (see ScheduleStoreCacheWrite): the launch never waits for it, and a save that lands first wins.
    // ---- the store file on disk, as read (what the saved search index is stamped with) --------------------------
    // From the trusted cache's manifest (no hashing), or from the JSON text just read (hashed once, here).
    StoreOnDisk disk;
    disk.corpusSeq = seqAtLoad;
    if (cacheTrusted) {
        disk.stamp = manifest.source;
        disk.known = true;
    } else if (haveStore && !storeText.empty()) {
        if (auto stamp = cache::CborCache::Stamp(storePath_, storeText); stamp.ok()) {
            disk.stamp = stamp.value();
            disk.known = true;
        }
    }
    {
        std::lock_guard<std::mutex> lock(storeCacheMutex_);
        storeOnDisk_ = disk;
    }
    const bool sidecarHoldsUserData = haveUserStore || userDataFileWritten_.load();
    if (!cacheTrusted && haveStore && storeCache_ && disk.known && (!carriedUserData || sidecarHoldsUserData))
        ScheduleStoreCacheWrite(disk.stamp, carriedUserData, storeSchema, seqAtLoad);
    if (!reindex.empty()) {
        if (reindexThread_.joinable()) reindexThread_.join();   // a prior restore's re-index
        reindexThread_ = QtThread([this, bibles = std::move(reindex)] {
            // NO RE-INDEX WHEN NOTHING CHANGED: the saved index of these Bibles is loaded as it is (no tokenizing).
            if (LoadSavedSearchIndex(bibles)) return;
            const auto t0 = std::chrono::steady_clock::now();
            for (const BiblePtr& b : bibles) {
                auto indexed = IndexBible(*b);
                if (indexed.ok())
                    (void)EventBus::Instance().Publish(
                        events::BibleIndexed{b->metadata.id, indexed.value()});
                else
                    Logger::Instance().Warning("BibleEngine: re-index failed for " +
                                                   b->metadata.id + ": " + indexed.error().message,
                                               "BibleEngine");
            }
            Logger::Instance().Info(std::format("BibleEngine: restored bibles re-indexed for search in {} ms",
                                                std::chrono::duration_cast<std::chrono::milliseconds>(
                                                    std::chrono::steady_clock::now() - t0).count()),
                                    "BibleEngine");
            SaveSearchIndex();   // the next launch loads this instead of tokenizing again
        });
    }
    return Ok();
}

Result<void> BibleEngine::Start() {
    running_.store(true);
    return Ok();
}

Result<void> BibleEngine::Stop() {
    running_.store(false);
    return Ok();
}

Result<void> BibleEngine::Shutdown() {
    if (!initialized_.load()) return Ok();
    // The restore re-index must FINISH before systems go down under it (joined,
    // never orphaned — see the member comment).
    if (reindexThread_.joinable()) reindexThread_.join();
    // The cache builder reads bibles_ and the store path: it goes first, and nothing is left running when this
    // returns (a write it was in the middle of has already published or failed on its own).
    JoinStoreCacheWriter();
    JoinSearchIndexSave();
    UnwireEvents();
    {
        std::lock_guard<std::mutex> lock(mutex_);
        providers_.clear();
        bibles_.clear();
        notes_.clear();
        highlights_.clear();
        collections_.clear();
        initialized_.store(false);
    }
    return Ok();
}

Result<void> BibleEngine::Reload() {
    // Re-validate every installed Bible (docs/specs/24 §Import & Validation).
    std::vector<std::string> ids;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        for (const auto& [id, b] : bibles_) ids.push_back(id);
    }
    size_t failures = 0;
    for (const auto& id : ids) {
        auto bible = GetBible(id);
        if (!bible.ok()) continue;
        auto w = Validate(bible.value());
        if (!w.ok()) {
            ++failures;
            Logger::Instance().Warning("BibleEngine: re-validation failed for " + id +
                                           ": " + w.error().message, "BibleEngine");
        }
    }
    if (failures > 0) errorCount_.fetch_add(failures);
    return Ok();
}

Result<void> BibleEngine::Reset() {
    Snapshot storeJson;
    Snapshot userJson;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        notes_.clear();
        highlights_.clear();
        collections_.clear();
        bibles_.clear();   // (a Bible still in use elsewhere — a running re-index — goes when that is done with it)
        // An emptied library persists as an empty store (no path = tests, no-op).
        // BUILT here, WRITTEN below with the lock released (see the header).
        if (!storePath_.empty()) storeJson = BuildStoreJsonLocked();
        if (userDataFileWritten_.load()) userJson = BuildUserDataJsonLocked();
    }
    // Through the write slots, so an older snapshot can never undo this clear
    // (see WriteSlot): the newest document is the one that ends up on disk.
    PersistUserDataSidecar(std::move(userJson));
    PersistStoreFile(std::move(storeJson));
    return Ok();
}

HealthReport BibleEngine::GetHealth() const {
    HealthReport h;
    h.state = errorCount_.load() > 0 ? HealthState::Degraded : HealthState::Healthy;
    h.errorCount = errorCount_.load();
    h.detail = std::format("{} bibles installed", bibles_.size());
    return h;
}

Metrics BibleEngine::MetricsSnapshot() const {
    Metrics m;
    m.errorCount = errorCount_.load();
    m.queueLength = importCount_.load();
    m.health = GetHealth().state;
    return m;
}

// ---------------------------------------------------------------------------
// Provider registry
// ---------------------------------------------------------------------------
Result<void> BibleEngine::RegisterProvider(std::shared_ptr<IBibleProvider> provider) {
    if (!provider)
        return Error::Make(Err::InvalidArgument, "BibleEngine", "null provider");
    std::lock_guard<std::mutex> lock(mutex_);
    for (const auto& p : providers_)
        if (std::string(p->Name()) == provider->Name())
            return Error::Make(Err::AlreadyExists, "BibleEngine",
                               "provider already registered: " + std::string(provider->Name()));
    providers_.push_back(std::move(provider));
    return Ok();
}

Result<void> BibleEngine::UnregisterProvider(std::string_view name) {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto it = providers_.begin(); it != providers_.end(); ++it)
        if (std::string((*it)->Name()) == name) {
            providers_.erase(it);
            return Ok();
        }
    return Error::Make(Err::NotFound, "BibleEngine", "provider not found: " + std::string(name));
}

std::vector<std::string> BibleEngine::ProviderNames() const {
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<std::string> out;
    for (const auto& p : providers_) out.push_back(p->Name());
    return out;
}

// ---------------------------------------------------------------------------
// Import pipeline (docs/specs/24 §Import & Validation)
// ---------------------------------------------------------------------------
Result<std::string> BibleEngine::Import(std::string_view source, std::string_view format,
                                        const ImportOptions& options) {
    std::string fmt = Lower(format);
    if (fmt.empty())
        return Error::Make(Err::Bible_UnsupportedFormat, "BibleEngine", "no format given");
    // A caller that is already quitting must not pay for the parse below.
    if (options.cancelled && options.cancelled())
        return Error::Make(Err::Content_Cancelled, "BibleEngine", "import cancelled");

    std::vector<std::shared_ptr<IBibleProvider>> candidates;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        for (const auto& p : providers_)
            if (Lower(p->Format()) == fmt) candidates.push_back(p);
        for (const auto& p : providers_) {
            if (Lower(p->Format()) == fmt) continue;
            for (const auto& ext : p->SupportedExtensions()) {
                // Extensions carry a leading dot (".xml"); the requested
                // format is the bare suffix ("xml") — compare without it.
                std::string e = Lower(ext);
                if (!e.empty() && e.front() == '.') e.erase(0, 1);
                if (e == fmt) { candidates.push_back(p); break; }
            }
        }
    }
    if (candidates.empty())
        return Error::Make(Err::Bible_UnsupportedFormat, "BibleEngine",
                           "no provider for format: " + std::string(format));

    Result<BibleVersion> parsed = Error::Make(Err::Bible_UnsupportedFormat, "BibleEngine",
                                              "no provider could parse format: " +
                                                  std::string(format));
    for (const auto& provider : candidates) {
        parsed = provider->Parse(source, fmt);
        if (parsed.ok()) break;
    }
    if (!parsed.ok()) return parsed.error();
    // Before anything is installed: a cancelled import leaves the store, the
    // sidecar and the search index exactly as they were.
    if (options.cancelled && options.cancelled())
        return Error::Make(Err::Content_Cancelled, "BibleEngine", "import cancelled");

    BibleVersion bible = std::move(parsed.value());
    if (bible.metadata.id.empty()) {
        bible.metadata.id = !options.id.empty() ? options.id
                                                : Slug(bible.metadata.name.empty()
                                                           ? std::string(format)
                                                           : bible.metadata.name);
    }
    if (!options.id.empty()) bible.metadata.id = options.id;
    if (!options.name.empty()) bible.metadata.name = options.name;
    if (bible.metadata.name.empty()) bible.metadata.name = bible.metadata.id;
    if (bible.metadata.abbreviation.empty())
        bible.metadata.abbreviation = bible.metadata.id;

    auto warnings = Validate(bible);
    if (!warnings.ok()) return warnings.error();
    if (warnings.value() > 0)
        (void)EventBus::Instance().Publish(events::BibleValidationFailed{
            bible.metadata.id,
            std::format("import completed with {} warnings", warnings.value())});

    // Installed as a shared, never-changing object: made here, before the lock, so nothing under the lock copies a Bible
    // (the old code copied the replaced Bible and then the new one into the map, both with every reader waiting).
    const BiblePtr installed = std::make_shared<const BibleVersion>(std::move(bible));
    const BibleVersion& bibleRef = *installed;
    BiblePtr oldBible;
    Snapshot storeJson;
    Snapshot userJson;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = bibles_.find(bibleRef.metadata.id);
        if (it != bibles_.end()) {
            if (!options.replace)
                return Error::Make(Err::Bible_AlreadyExists, "BibleEngine",
                                   "bible already installed: " + bibleRef.metadata.id);
            oldBible = it->second;
        }
        if (oldBible) {
            const std::string prefix = bibleRef.metadata.id + "|";
            for (auto it = notes_.lower_bound(prefix); it != notes_.end() && it->first.starts_with(prefix);)
                it = notes_.erase(it);
            highlights_.erase(bibleRef.metadata.id);
        }
        bibles_[bibleRef.metadata.id] = installed;
        if (!storePath_.empty()) storeJson = BuildStoreJsonLocked();
        if (oldBible && userDataFileWritten_.load()) userJson = BuildUserDataJsonLocked();
    }
    // The write slots (see WriteSlot in the header) put these on disk in the
    // order they were BUILT, and log their own failures.
    PersistUserDataSidecar(std::move(userJson));
    PersistStoreFile(std::move(storeJson));

    if (oldBible) {
        auto& search = search::SearchEngine::Instance();
        for (const auto& v : oldBible->verses)
            (void)search.RemoveDocument(DocId(bibleRef.metadata.id, v));
    }
    // (`bible` was moved into `installed` above: everything below reads the installed object)
    bool indexComplete = false;
    if (options.index) {
        auto indexed = IndexBible(bibleRef, options.onProgress ? &options.onProgress : nullptr,
                                  options.cancelled ? &options.cancelled : nullptr);
        indexComplete = indexed.ok();
        if (indexed.ok())
            (void)EventBus::Instance().Publish(
                events::BibleIndexed{bibleRef.metadata.id, indexed.value()});
        else if (indexed.error().code != Err::Content_Cancelled)
            Logger::Instance().Warning("BibleEngine: indexing failed for " +
                                           bibleRef.metadata.id + ": " +
                                           indexed.error().message, "BibleEngine");
    }
    // AN UPSERT RE-SAVES THE SEARCH INDEX (in the background): the next launch loads it instead of tokenizing. An index
    // that is not complete for the new store (indexing skipped, cancelled or failed) is not saved — the old one names
    // the old store file, so it is refused at the next launch and the Bibles are indexed then.
    if (indexComplete) ScheduleSearchIndexSave();
    else if (searchCache_) searchCache_->Discard();

    importCount_.fetch_add(1);
    (void)EventBus::Instance().Publish(
        events::BibleImported{bibleRef.metadata.id, bibleRef.metadata.name, bibleRef.verses.size()});
    (void)EventBus::Instance().Publish(
        events::BibleValidationCompleted{bibleRef.metadata.id, warnings.value()});
    Logger::Instance().Info("Bible imported: " + bibleRef.metadata.id + " (" +
                                std::format("{} verses)", bibleRef.verses.size()), "BibleEngine");
    return bibleRef.metadata.id;
}

Result<size_t> BibleEngine::Validate(const BibleVersion& bible) const {
    size_t warnings = 0;
    if (bible.metadata.id.empty())
        return Error::Make(Err::Bible_ValidationFailed, "BibleEngine",
                           "translation id is empty");
    if (bible.books.empty())
        return Error::Make(Err::Bible_ValidationFailed, "BibleEngine",
                           "bible has no books");
    if (bible.verses.empty())
        return Error::Make(Err::Bible_ValidationFailed, "BibleEngine",
                           "bible has no verses");
    for (const auto& v : bible.verses) {
        if (v.chapter <= 0 || v.verse <= 0) {
            ++warnings;
            continue;
        }
        bool knownBook = false;
        for (const auto& b : bible.books)
            if (b.id == v.bookId) { knownBook = true; break; }
        if (!knownBook) ++warnings;
        if (v.text.empty()) ++warnings;
    }
    return warnings;
}

Result<size_t> BibleEngine::IndexBible(const BibleVersion& bible,
                                       const std::function<void(size_t, size_t, std::string_view)>* onProgress,
                                       const std::function<bool()>* cancelled) {
    auto& search = search::SearchEngine::Instance();
    size_t indexed = 0;
    // Note: on error the loop aborts (partial index) — Import logs the failure
    // and the installed Bible remains readable through the in-memory store.
    for (const auto& v : bible.verses) {
        // A quitting app stops the walk within one verse; the restore path
        // re-indexes what a cancelled import left behind.
        if (cancelled && *cancelled)
            return Error::Make(Err::Content_Cancelled, "BibleEngine", "indexing cancelled");
        search::SearchDocument doc;
        PassageRef ref;
        ref.bookId = v.bookId;
        ref.chapter = v.chapter;
        ref.verseStart = v.verse;
        ref.verseEnd = v.verse;
        doc.id = DocId(bible.metadata.id, v);
        doc.type = "bible";
        doc.title = ref.ToString();
        doc.content = v.text;
        // The author field carries the stable bible id so filters (type + author)
        // can scope searches to one translation.
        doc.author = bible.metadata.id;
        doc.language = bible.metadata.language;
        doc.source = bible.metadata.id;
        // No metadata map and no tags: nothing reads them for a verse (the hit is built from the document id, the title
        // and the snippet), yet every one of them was kept in the index AND tokenized — five map nodes, a vector and
        // ~8 extra postings per verse, about 30 MB for one Bible that sat in memory all day. The reference is the title.
        auto r = search.IndexDocument(doc);
        if (!r.ok()) return r.error();
        ++indexed;
        if (onProgress && *onProgress)
            (*onProgress)(indexed, bible.verses.size(), v.bookId);
    }
    return indexed;
}

Result<void> BibleEngine::RemoveBible(std::string_view bibleId) {
    BiblePtr removed;
    Snapshot storeJson;
    Snapshot userJson;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = bibles_.find(std::string(bibleId));
        if (it == bibles_.end())
            return Error::Make(Err::Bible_NotFound, "BibleEngine",
                               "bible not found: " + std::string(bibleId));
        removed = it->second;
        bibles_.erase(it);
        {
            const std::string prefix = std::string(bibleId) + "|";
            for (auto it = notes_.lower_bound(prefix); it != notes_.end() && it->first.starts_with(prefix);)
                it = notes_.erase(it);
            highlights_.erase(std::string(bibleId));
        }
        if (!storePath_.empty()) storeJson = BuildStoreJsonLocked();
        // The removal dropped this translation's user data: its sidecar follows.
        if (userDataFileWritten_.load()) userJson = BuildUserDataJsonLocked();
    }
    PersistUserDataSidecar(std::move(userJson));
    PersistStoreFile(std::move(storeJson));
    // Drop this translation's documents from the global search index.
    auto& search = search::SearchEngine::Instance();
    for (const auto& v : removed->verses) (void)search.RemoveDocument(DocId(bibleId, v));
    ScheduleSearchIndexSave();   // the index without this Bible, for the next launch (see Import)
    (void)EventBus::Instance().Publish(events::BibleRemoved{std::string(bibleId)});
    return Ok();
}

// ---------------------------------------------------------------------------
// Installed-bible persistence (docs/specs/24 §Import — restart survival)
// ---------------------------------------------------------------------------
BibleEngine::~BibleEngine() {
    // Never leave a builder running into a destroyed engine (Shutdown joins as well; this is the belt to its braces).
    JoinStoreCacheWriter();
    JoinSearchIndexSave();
}

void BibleEngine::SetStorePath(std::string_view path) {
    std::string store(path);
    std::string sidecar;
    if (!store.empty()) {
        static const std::string kJson = ".json";
        std::string base = store;
        if (base.ends_with(kJson)) base.erase(base.size() - kJson.size());
        sidecar = base + ".userdata.json";
    }
    bool liveChange = false;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        liveChange = initialized_.load();
        storePath_ = std::move(store);
        userDataPath_ = std::move(sidecar);
        if (!liveChange) {
            userDataFileWritten_.store(false);
            userDataFromCorpus_.store(false);
            // The disposable cache lives beside the document it describes, so it is created with the path.
            if (storePath_.empty()) {
                storeCache_.reset();
                searchCache_.reset();
            } else {
                storeCache_ = std::make_unique<cache::CborCache>(storePath_, storecache::kFormat);
                // The saved search index lives beside the store too, and is stamped with it (see SaveSearchIndex).
                searchCache_ = std::make_unique<cache::CborCache>(storePath_, /*format=*/1, ".search.cbor");
            }
        }
    }
    if (liveChange) {
        // This boot keeps using the store it loaded (and its cache would name the old file): no cache from here on.
        JoinStoreCacheWriter();
        JoinSearchIndexSave();
        storeCache_.reset();
        searchCache_.reset();
        storeFromCache_.store(false);
        Logger::Instance().Warning(
            "BibleEngine: SetStorePath called after Initialize — the new location takes "
            "effect on the next boot; the user-data layout is left as loaded",
            "BibleEngine");
    }
}

json::Value BibleEngine::BibleToJson(const BibleVersion& bible) {
    using J = json::Value;
    J::Object meta;
    meta["id"] = J::String(bible.metadata.id);
    meta["name"] = J::String(bible.metadata.name);
    meta["language"] = J::String(bible.metadata.language);
    meta["copyright"] = J::String(bible.metadata.copyright);
    meta["license"] = J::String(bible.metadata.license);
    meta["source"] = J::String(bible.metadata.source);
    meta["version"] = J::String(bible.metadata.version);
    meta["abbreviation"] = J::String(bible.metadata.abbreviation);
    meta["readOnly"] = J::Bool(bible.metadata.readOnly);

    J::Array books;
    for (const BibleBook& b : bible.books) {
        J::Object bo;
        bo["id"] = J::String(b.id);
        bo["name"] = J::String(b.name);
        bo["testament"] = J::String(b.testament);
        bo["order"] = J::Number(b.order);
        if (!b.aliases.empty()) {
            J::Array al;
            for (const std::string& a : b.aliases) al.push_back(J::String(a));
            bo["aliases"] = J(std::move(al));
        }
        books.push_back(J(std::move(bo)));
    }

    J::Array chapters;
    for (const auto& [key, ch] : bible.chapters) {
        J::Object co;
        co["key"] = J::String(key);
        co["bookId"] = J::String(ch.bookId);
        co["number"] = J::Number(ch.number);
        if (!ch.title.empty()) co["title"] = J::String(ch.title);
        J::Array vs;
        for (const BibleVerse& v : ch.verses) {
            J::Object vo;
            vo["bookId"] = J::String(v.bookId);
            vo["chapter"] = J::Number(v.chapter);
            vo["verse"] = J::Number(v.verse);
            vo["text"] = J::String(v.text);
            if (!v.heading.empty()) vo["heading"] = J::String(v.heading);
            if (v.redLetter) vo["redLetter"] = J::Bool(true);
            vs.push_back(J(std::move(vo)));
        }
        co["verses"] = J(std::move(vs));
        chapters.push_back(J(std::move(co)));
    }

    J::Object root;
    root["metadata"] = J(std::move(meta));
    root["books"] = J(std::move(books));
    root["chapters"] = J(std::move(chapters));
    return J(std::move(root));
}


Result<size_t> BibleEngine::LoadStoreLocked(const json::Value& root, const json::Value* userRoot) {
    bibles_.clear();
    size_t count = 0;
    if (const json::Value* arr = root.Find("bibles"); arr && arr->asArray()) {
        for (const json::Value& bv : *arr->asArray()) {
            BibleVersion bible = storecache::ReadBibleJson(bv);
            if (bible.metadata.id.empty() || bible.books.empty() || bible.chapters.empty())
                continue;   // skip a damaged entry, keep the rest
            const std::string id = bible.metadata.id;
            bibles_[id] = std::make_shared<const BibleVersion>(std::move(bible));
            ++count;
        }
    }
    if (userRoot) {
        ReadUserDataLocked(*userRoot);
        userDataFileWritten_.store(true);
        userDataFromCorpus_.store(false);
    } else {
        const bool carried = root.Find("notes") != nullptr || root.Find("highlights") != nullptr
                             || root.Find("collections") != nullptr;
        ReadUserDataLocked(root);
        userDataFromCorpus_.store(carried);
    }
    return count;
}

BibleEngine::Snapshot BibleEngine::BuildStoreJsonLocked() {
    Snapshot out;
    if (storePath_.empty()) return out;
    out.seq = ++snapshotSeq_;
    out.corpusSeq = ++corpusSeq_;
    const bool corpusCarriesUserData = !userDataFileWritten_.load();
    out.cacheable = !corpusCarriesUserData;
    if (corpusCarriesUserData) {
        // THE ONE-TIME LAYOUT (schema 2: the user data still lives in the corpus file, before its sidecar exists): built
        // as text here, under the lock, exactly as it always was — it must carry notes_ and highlights_ consistently with
        // the corpus, and it is written once in the life of a store.
        using J = json::Value;
        J::Array arr;
        for (const auto& [id, bible] : bibles_) arr.push_back(BibleToJson(*bible));
        J::Object root;
        root["schema"] = J::Number(2);
        root["bibles"] = J(std::move(arr));
        WriteUserDataLocked(root);   // still ONE file: never orphan user data
        out.json = J(std::move(root)).ToString();
        return out;
    }
    // THE STORE, AS POINTERS: everything else — the JSON text, its hash and the CBOR cache — is made by the write path
    // with no lock held (WriteStoreFile), from pieces each Bible keeps for itself (SerializedFor). Under the lock this is
    // a copy of a few pointers, where it used to be the whole document built, hashed and encoded with readers waiting.
    out.assemble = true;
    out.corpus.reserve(bibles_.size());
    for (const auto& [id, bible] : bibles_) out.corpus.push_back(bible);
    return out;
}

BibleEngine::BiblePtr BibleEngine::FindBible(std::string_view bibleId) const {
    std::lock_guard<std::mutex> lock(mutex_);
    const auto it = bibles_.find(bibleId);
    return it == bibles_.end() ? BiblePtr{} : it->second;
}

std::shared_ptr<const BibleEngine::SerializedBible> BibleEngine::SerializedFor(const BiblePtr& bible, bool needJson) {
    // MADE ONCE PER BIBLE OBJECT. An installed Bible never changes (an import replaces it with a new object), so its
    // part of the store is the same on every save: a second save reuses it, and only a newly imported Bible is ever
    // serialized. The entry remembers the object it describes (a replaced Bible gets new pieces).
    {
        std::lock_guard<std::mutex> lock(serializedMutex_);
        const auto it = serialized_.find(bible->metadata.id);
        if (it != serialized_.end() && it->second.of.lock() == bible && (!needJson || !it->second.pieces->json.empty()))
            return it->second.pieces;
    }
    auto pieces = std::make_shared<SerializedBible>();
    if (needJson) pieces->json = BibleToJson(*bible).ToString();
    pieces->cbor = storecache::EncodeBible(*bible);
    std::shared_ptr<const SerializedBible> done = std::move(pieces);
    std::lock_guard<std::mutex> lock(serializedMutex_);
    serialized_[bible->metadata.id] = SerializedEntry{bible, done};
    return done;
}

Result<void> BibleEngine::WriteStoreFile(const Snapshot& snap) {
    if (storePath_.empty() || snap.empty()) return Ok();
    const auto t0 = std::chrono::steady_clock::now();
    // ---- the document and its cache, put together from the per-Bible pieces (no lock held) ----
    std::string json;
    std::vector<std::uint8_t> cbor;
    if (snap.assemble) {
        std::vector<std::shared_ptr<const SerializedBible>> pieces;
        pieces.reserve(snap.corpus.size());
        size_t jsonBytes = 32;
        for (const BiblePtr& bible : snap.corpus) {
            pieces.push_back(SerializedFor(bible, /*needJson=*/true));
            jsonBytes += pieces.back()->json.size() + 1;
        }
        // Exactly the text the whole-document build wrote: json::Value objects keep their keys sorted ("bibles" before
        // "schema") and print compact, so this is the same bytes, made without re-serializing an unchanged Bible.
        json.reserve(jsonBytes);
        json += "{\"bibles\":[";
        for (size_t i = 0; i < pieces.size(); ++i) {
            if (i) json += ',';
            json += pieces[i]->json;
        }
        json += "],\"schema\":";
        json += json::Value::Number(3).ToString();
        json += '}';
        std::vector<const std::vector<std::uint8_t>*> items;
        items.reserve(pieces.size());
        for (const auto& p : pieces) items.push_back(&p->cbor);
        cbor = storecache::Assemble(items, /*carriedUserData=*/false, /*schema=*/3);
    } else {
        json = snap.json;
    }
    const auto built = std::chrono::steady_clock::now();
    auto& platform = platform::PlatformAccessor::Get();
    auto written = platform.Filesystem().WriteAtomic(storePath_, json);
    if (written.ok())
        Logger::Instance().Info(
            std::format("BibleEngine: store written (corpus) in {} ms ({} bytes; put together off the lock in {} ms)",
                        std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - built)
                            .count(),
                        json.size(),
                        std::chrono::duration_cast<std::chrono::milliseconds>(built - t0).count()),
            "BibleEngine");
    // THE CACHE FOLLOWS THE DOCUMENT IT DESCRIBES, in the same save: stamped with THIS file (its size and mtime, read
    // now) and THIS text (hashed here — the exact bytes just written), and encoded from the same Bibles the text was.
    // An interrupted save leaves the old cache naming the old file, whose stat no longer matches, so the next launch
    // parses the JSON and rebuilds. A cache that cannot be written is not a failed save.
    if (!written.ok()) return written;
    const auto stamp = cache::CborCache::StampHashed(storePath_, cache::HashBytes(json));
    if (stamp.ok()) {
        std::lock_guard<std::mutex> lock(storeCacheMutex_);
        // Writes are drained in the order they were BUILT (PumpSlot), so the newest corpus state is the one on disk.
        if (snap.corpusSeq >= storeOnDisk_.corpusSeq) storeOnDisk_ = StoreOnDisk{stamp.value(), snap.corpusSeq, true};
    }
    if (storeCache_) {
        if (!snap.cacheable) {
            storeCache_->Discard();   // this store's layout is not cacheable (it carries the user data)
        } else if (stamp.ok()) {
            if (auto published = storeCache_->Publish(cbor, stamp.value()); !published.ok())
                Logger::Instance().Warning("BibleEngine: CBOR cache not written: " + published.error().message,
                                           "BibleEngine");
        }
    }
    return written;
}

// --- User-data <-> JSON -----------------------------------------------------

BibleEngine::Snapshot BibleEngine::BuildUserDataJsonLocked() {
    const auto t0 = std::chrono::steady_clock::now();
    using J = json::Value;
    J::Object root;
    root["schema"] = J::Number(1);   // the sidecar's own schema, not the corpus's
    WriteUserDataLocked(root);
    Snapshot out;
    out.json = J(std::move(root)).ToString();
    out.seq = ++snapshotSeq_;
    lastUserDataBuildMs_.store(std::chrono::duration_cast<std::chrono::milliseconds>(
                                   std::chrono::steady_clock::now() - t0)
                                   .count());
    lastUserDataBytes_.store(out.json.size());
    return out;
}

Result<void> BibleEngine::WriteUserDataFile(const std::string& json) {
    if (userDataPath_.empty() || json.empty()) return Ok();
    auto& platform = platform::PlatformAccessor::Get();
    // ATOMIC, like the corpus: the sidecar holds the user's notes and
    // highlights, so an interrupted save must never damage it.
    const auto t0 = std::chrono::steady_clock::now();
    auto written = platform.Filesystem().WriteAtomic(userDataPath_, json);
    lastUserDataWriteMs_.store(std::chrono::duration_cast<std::chrono::milliseconds>(
                                   std::chrono::steady_clock::now() - t0)
                                   .count());
    return written;
}

BibleEngine::UserDataWriteStats BibleEngine::LastUserDataWrite() const {
    UserDataWriteStats s;
    s.lastBuildMs = lastUserDataBuildMs_.load();
    s.lastWriteMs = lastUserDataWriteMs_.load();
    s.lastWriteBytes = lastUserDataBytes_.load();
    s.writes = userDataWrites_.load();
    return s;
}

void BibleEngine::PersistUserDataSidecar(Snapshot snap) {
    if (userDataPath_.empty() || snap.empty()) return;
    PumpSlot(userWrite_, std::move(snap), true);
}

void BibleEngine::PersistStoreFile(Snapshot snap) {
    if (storePath_.empty() || snap.empty()) return;
    PumpSlot(storeWrite_, std::move(snap), false);
}

void BibleEngine::ScheduleStoreCacheWrite(const cache::SourceStamp& source, bool carriedUserData, int schema,
                                          std::uint64_t corpusSeq) {
    if (!storeCache_) return;
    std::lock_guard<std::mutex> lock(storeCacheMutex_);
    // LATEST WINS: a request still waiting is replaced (it names an older document); one is never dropped behind a busy
    // worker — the running worker takes the newest when it finishes (RunStoreCacheWriter).
    storeCachePending_ = StoreCacheRequest{source, carriedUserData, schema, corpusSeq};
    if (storeCacheBusy_) return;
    // A worker that has finished leaves its thread joinable until here (it cleared storeCacheBusy_ under this same
    // mutex and only returns after that, so this join waits at most for its last instruction). NOT JoinStoreCacheWriter:
    // that takes storeCacheMutex_, which this already holds.
    if (storeCacheThread_.joinable()) storeCacheThread_.join();
    storeCacheBusy_ = true;
    storeCacheThread_ = QtThread([this] { RunStoreCacheWriter(); });
}

void BibleEngine::JoinStoreCacheWriter() {
    QtThread worker;
    {
        std::lock_guard<std::mutex> lock(storeCacheMutex_);
        worker = std::move(storeCacheThread_);
    }
    if (worker.joinable()) worker.join();
}

void BibleEngine::RunStoreCacheWriter() {
    for (;;) {
        StoreCacheRequest request;
        {
            std::lock_guard<std::mutex> lock(storeCacheMutex_);
            if (!storeCachePending_) {
                storeCacheBusy_ = false;
                return;
            }
            request = *storeCachePending_;
            storeCachePending_.reset();
        }
        std::vector<BiblePtr> corpus;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            // THE RULE: the cache describes the stamped document or nothing. The corpus moved since that document was
            // read or built, so bibles_ is no longer what it says — skip; the save that moved it brings its own request.
            if (corpusSeq_ != request.corpusSeq) continue;
            corpus.reserve(bibles_.size());
            for (const auto& [id, bible] : bibles_) corpus.push_back(bible);   // pointers only: encoded below, unlocked
        }
        // Encoded straight from the shared Bibles, with no lock held. Not through SerializedFor: this is the one cache a
        // launch that had to parse the JSON leaves the next one, and keeping its pieces in memory for a save that may
        // never come would only cost memory.
        const auto t0 = std::chrono::steady_clock::now();
        std::vector<std::vector<std::uint8_t>> items;
        items.reserve(corpus.size());
        for (const BiblePtr& bible : corpus) items.push_back(storecache::EncodeBible(*bible));
        std::vector<const std::vector<std::uint8_t>*> parts;
        parts.reserve(items.size());
        for (const auto& item : items) parts.push_back(&item);
        const std::vector<std::uint8_t> payload = storecache::Assemble(parts, request.carriedUserData, request.schema);
        const long long encodeMs =
            std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - t0).count();
        // Published with the stamp of the file it was encoded for. Should a newer save land between the encode and
        // this write, the manifest names the older file — the startup check (size + mtime) refuses it and the JSON is
        // read; the newer save's own request then replaces it.
        if (auto published = storeCache_->Publish(payload, request.source); !published.ok())
            Logger::Instance().Warning("BibleEngine: CBOR cache not written: " + published.error().message,
                                       "BibleEngine");
        else
            Logger::Instance().Info(std::format("BibleEngine: CBOR cache written ({} bytes, encoded in {} ms) in the "
                                                "background", payload.size(), encodeMs),
                                    "BibleEngine");
    }
}

// ---- the saved search index (see the header) -----------------------------------------------------------------------
bool BibleEngine::LoadSavedSearchIndex(const std::vector<BiblePtr>& bibles) {
    if (!searchCache_) return false;
    const auto t0 = std::chrono::steady_clock::now();
    cache::CacheManifest manifest;
    std::string whyNot;
    // The store file on disk is the one this index was saved against (size + mtime: two stats), and its bytes are whole.
    if (!searchCache_->Matches(&manifest, &whyNot)) {
        Logger::Instance().Info("BibleEngine: saved search index not used (" + whyNot + "): indexing the Bibles",
                                "BibleEngine");
        return false;
    }
    auto payload = searchCache_->ReadPayload(manifest);
    if (!payload.ok()) {
        searchCache_->Discard();
        return false;
    }
    const std::vector<std::uint8_t>& bytes = payload.value();
    const auto tRead = std::chrono::steady_clock::now();
    auto loaded = search::SearchEngine::Instance().ImportDocuments(
        std::string_view(reinterpret_cast<const char*>(bytes.data()), bytes.size()));
    if (!loaded.ok()) {
        // Another tokenizer build (an app update) or damage: index the normal way; a new one is saved after.
        Logger::Instance().Info("BibleEngine: " + loaded.error().message + ": indexing the Bibles", "BibleEngine");
        searchCache_->Discard();
        return false;
    }
    const auto tImport = std::chrono::steady_clock::now();
    for (const BiblePtr& b : bibles)
        (void)EventBus::Instance().Publish(events::BibleIndexed{b->metadata.id, b->verses.size()});
    const auto tDone = std::chrono::steady_clock::now();
    const auto ms = [](auto a, auto b) { return std::chrono::duration_cast<std::chrono::milliseconds>(b - a).count(); };
    Logger::Instance().Info(
        std::format("BibleEngine: search index loaded from the saved copy in {} ms (read + check {} ms, load {} ms [{}], "
                    "events {} ms; {} verse documents, {} bytes) — no re-index",
                    ms(t0, tDone), ms(t0, tRead), ms(tRead, tImport),
                    search::SearchEngine::Instance().LastImportTiming(), ms(tImport, tDone), loaded.value(), bytes.size()),
        "BibleEngine");
    return true;
}

void BibleEngine::SaveSearchIndex() {
    if (!searchCache_) return;
    StoreOnDisk disk;
    {
        std::lock_guard<std::mutex> lock(storeCacheMutex_);
        disk = storeOnDisk_;
    }
    if (!disk.known) return;
    const auto corpusIs = [this](std::uint64_t seq) {
        std::lock_guard<std::mutex> lock(mutex_);
        return corpusSeq_ == seq;
    };
    // THE RULE: the saved index describes the Bibles in the store file it is stamped with, or it is not saved. Checked
    // before and after the export: a corpus change in between means the index is mid-update for a newer store.
    if (!corpusIs(disk.corpusSeq)) return;
    const auto t0 = std::chrono::steady_clock::now();
    const std::vector<std::uint8_t> bytes = search::SearchEngine::Instance().ExportDocuments("bible");
    if (!corpusIs(disk.corpusSeq)) return;
    if (auto published = searchCache_->Publish(bytes, disk.stamp); !published.ok())
        Logger::Instance().Warning("BibleEngine: search index not saved: " + published.error().message, "BibleEngine");
    else
        Logger::Instance().Info(
            std::format("BibleEngine: search index saved for the next launch ({} bytes, {} ms)", bytes.size(),
                        std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - t0)
                            .count()),
            "BibleEngine");
}

void BibleEngine::ScheduleSearchIndexSave() {
    std::lock_guard<std::mutex> lock(searchSaveMutex_);
    if (searchSaveThread_.joinable()) searchSaveThread_.join();   // the previous save (a fraction of a second) first
    searchSaveThread_ = QtThread([this] { SaveSearchIndex(); });
}

void BibleEngine::JoinSearchIndexSave() {
    QtThread worker;
    {
        std::lock_guard<std::mutex> lock(searchSaveMutex_);
        worker = std::move(searchSaveThread_);
    }
    if (worker.joinable()) worker.join();
}

void BibleEngine::PumpSlot(WriteSlot& slot, Snapshot snap, bool sidecar)
{
    {
        std::lock_guard<std::mutex> lock(writeMutex_);
        if (snap.seq > slot.pending.seq)
            slot.pending = std::move(snap);
        if (slot.inFlight)
            return;              // the drainer already running will pick it up
        slot.inFlight = true;
    }
    for (;;) {
        Snapshot take;
        {
            std::lock_guard<std::mutex> lock(writeMutex_);
            if (slot.pending.empty() || slot.pending.seq <= slot.written) {
                slot.pending = Snapshot{};
                slot.inFlight = false;
                return;
            }
            take = std::move(slot.pending);
            slot.pending = Snapshot{};
        }
        const Result<void> written = sidecar ? WriteUserDataFile(take.json)
                                             : WriteStoreFile(take);
        if (!written.ok()) {
            Logger::Instance().Warning(
                sidecar ? ("BibleEngine: user-data store save failed: " + written.error().message)
                        : ("BibleEngine: bible store save failed: " + written.error().message),
                "BibleEngine");
            std::lock_guard<std::mutex> lock(writeMutex_);
            slot.inFlight = false;   // a later mark pumps whatever is parked
            return;
        }
        {
            std::lock_guard<std::mutex> lock(writeMutex_);
            slot.written = take.seq;
        }
        if (sidecar) {
            // The layout only turns over once the data is REALLY on disk.
            userDataFileWritten_.store(true);
            const auto stats = LastUserDataWrite();
            Logger::Instance().Info(
                "BibleEngine: user-data sidecar written in " +
                    std::to_string(stats.lastWriteMs) + " ms (" +
                    std::to_string(take.json.size()) + " bytes, JSON built in " +
                    std::to_string(stats.lastBuildMs) + " ms; corpus untouched, write " +
                    std::to_string(stats.writes + 1) + ")",
                "BibleEngine");
            userDataWrites_.fetch_add(1);
        }
    }
}

// --- User-data <-> JSON (schema 2) -----------------------------------------

json::Value BibleEngine::RefToJson(const PassageRef& ref) {
    using J = json::Value;
    J::Object o;
    o["bookId"] = J::String(ref.bookId);
    o["chapter"] = J::Number(ref.chapter);
    o["verseStart"] = J::Number(ref.verseStart);
    o["verseEnd"] = J::Number(ref.verseEnd);
    return J(std::move(o));
}

PassageRef BibleEngine::RefFromJson(const json::Value& node) {
    PassageRef ref;
    if (const json::Value* b = node.Find("bookId"); b) ref.bookId = std::string(b->asString());
    if (const json::Value* c = node.Find("chapter"); c) ref.chapter = static_cast<int>(c->asInt());
    if (const json::Value* vs = node.Find("verseStart"); vs) ref.verseStart = static_cast<int>(vs->asInt());
    if (const json::Value* ve = node.Find("verseEnd"); ve) ref.verseEnd = static_cast<int>(ve->asInt());
    return ref;
}

void BibleEngine::WriteUserDataLocked(json::Value::Object& root) {
    using J = json::Value;
    J::Array notes;
    for (const auto& [key, list] : notes_) {
        const size_t sep = key.find('|');
        const std::string bibleId = sep == std::string::npos ? key : key.substr(0, sep);
        for (const UserNote& n : list) {
            J::Object no;
            no["bible"] = J::String(bibleId);
            no["id"] = J::String(n.id);
            no["ref"] = RefToJson(n.ref);
            no["text"] = J::String(n.text);
            no["createdMs"] = J::Number(static_cast<double>(n.createdMs));
            no["modifiedMs"] = J::Number(static_cast<double>(n.modifiedMs));
            notes.push_back(J(std::move(no)));
        }
    }
    J::Array highlights;
    for (const auto& [bibleId, refs] : highlights_)
        for (const PassageRef& r : refs) {
            J::Object ho;
            ho["bible"] = J::String(bibleId);
            ho["ref"] = RefToJson(r);
            highlights.push_back(J(std::move(ho)));
        }
    J::Array collections;
    for (const auto& [name, refs] : collections_) {
        J::Object co;
        co["name"] = J::String(name);
        J::Array cr;
        for (const PassageRef& r : refs) cr.push_back(RefToJson(r));
        co["refs"] = J(std::move(cr));
        collections.push_back(J(std::move(co)));
    }
    root["notes"] = J(std::move(notes));
    root["highlights"] = J(std::move(highlights));
    root["collections"] = J(std::move(collections));
}

void BibleEngine::ReadUserDataLocked(const json::Value& root) {
    notes_.clear();
    highlights_.clear();
    collections_.clear();
    if (const json::Value* arr = root.Find("notes"); arr && arr->asArray()) {
        for (const json::Value& nv : *arr->asArray()) {
            const json::Value* bible = nv.Find("bible");
            const json::Value* id = nv.Find("id");
            const json::Value* ref = nv.Find("ref");
            if (!bible || !id || !ref) continue;   // a damaged entry, not a lost store
            UserNote n;
            n.id = std::string(id->asString());
            n.ref = RefFromJson(*ref);
            if (n.id.empty() || !n.ref.Valid()) continue;
            if (const json::Value* t = nv.Find("text"); t) n.text = std::string(t->asString());
            if (const json::Value* c = nv.Find("createdMs"); c) n.createdMs = c->asInt();
            if (const json::Value* m = nv.Find("modifiedMs"); m) n.modifiedMs = m->asInt();
            notes_[std::string(bible->asString()) + "|" + RefKey(n.ref)].push_back(std::move(n));
        }
    }
    if (const json::Value* arr = root.Find("highlights"); arr && arr->asArray()) {
        for (const json::Value& hv : *arr->asArray()) {
            const json::Value* bible = hv.Find("bible");
            const json::Value* ref = hv.Find("ref");
            if (!bible || !ref) continue;
            PassageRef r = RefFromJson(*ref);
            if (!r.Valid()) continue;
            highlights_[std::string(bible->asString())].push_back(std::move(r));
        }
    }
    if (const json::Value* arr = root.Find("collections"); arr && arr->asArray()) {
        for (const json::Value& cv : *arr->asArray()) {
            const json::Value* name = cv.Find("name");
            if (!name) continue;
            auto& list = collections_[std::string(name->asString())];
            if (const json::Value* refs = cv.Find("refs"); refs && refs->asArray())
                for (const json::Value& rv : *refs->asArray()) {
                    PassageRef r = RefFromJson(rv);
                    if (r.Valid()) list.push_back(std::move(r));
                }
        }
    }
}

std::vector<std::string> BibleEngine::BibleIds() const {
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<std::string> out;
    for (const auto& [id, b] : bibles_) out.push_back(id);
    return out;
}

size_t BibleEngine::BibleCount() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return bibles_.size();
}

// ---------------------------------------------------------------------------
// Lookup
// ---------------------------------------------------------------------------
Result<BibleVersion> BibleEngine::GetBible(std::string_view bibleId) const {
    const BiblePtr bible = FindBible(bibleId);   // the pointer under the lock; the copy below is made after it
    if (!bible)
        return Error::Make(Err::Bible_NotFound, "BibleEngine",
                           "bible not found: " + std::string(bibleId));
    return *bible;
}

Result<BibleBook> BibleEngine::GetBook(std::string_view bibleId, std::string_view bookId) const {
    // THE BOOK ALONE, UNDER THE LOCK: this used to copy the WHOLE Bible (every chapter and every verse, twice over)
    // to hand back one book's name — measured as the bulk of a scripture pick on the interface thread.
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = bibles_.find(std::string(bibleId));
    if (it == bibles_.end())
        return Error::Make(Err::Bible_NotFound, "BibleEngine",
                           "bible not found: " + std::string(bibleId));
    for (const auto& b : it->second->books)
        if (b.id == bookId) return b;
    return Error::Make(Err::Bible_NotFound, "BibleEngine",
                       "book not found: " + std::string(bookId));
}

Result<std::vector<BibleVerse>> BibleEngine::GetPassage(std::string_view bibleId,
                                                        const PassageRef& ref) const {
    // THE SHARED BIBLE, NOT A COPY OF IT: this used to copy the whole translation (every chapter and verse, under the
    // lock) to hand back a few verses — on every reference search and scripture lookup. The pointer is taken under the
    // lock and the verses are read after it; the Bible behind it never changes.
    const BiblePtr found = FindBible(bibleId);
    if (!found)
        return Error::Make(Err::Bible_NotFound, "BibleEngine",
                           "bible not found: " + std::string(bibleId));
    const BibleVersion& bible = *found;
    if (!ref.Valid())
        return Error::Make(Err::Bible_InvalidReference, "BibleEngine", "invalid reference");

    std::vector<BibleVerse> out;
    if (ref.IsWholeBook()) {
        for (const auto& [key, ch] : bible.chapters) {
            if (key.starts_with(ref.bookId + "."))
                out.insert(out.end(), ch.verses.begin(), ch.verses.end());
        }
        if (out.empty())
            return Error::Make(Err::Bible_NotFound, "BibleEngine",
                               "book not found: " + ref.bookId);
        return out;
    }
    auto chIt = bible.chapters.find(std::format("{}.{}", ref.bookId, ref.chapter));
    if (chIt == bible.chapters.end())
        return Error::Make(Err::Bible_NotFound, "BibleEngine",
                           "chapter not found: " + ref.ToString());
    if (ref.IsWholeChapter()) return chIt->second.verses;
    for (const auto& v : chIt->second.verses)
        if (v.verse >= ref.verseStart && v.verse <= ref.verseEnd)
            out.push_back(v);
    if (out.empty())
        return Error::Make(Err::Bible_NotFound, "BibleEngine",
                           "verse not found: " + ref.ToString());
    return out;
}

Result<BibleVerse> BibleEngine::GetVerse(std::string_view bibleId, std::string_view bookId,
                                         int chapter, int verse) const {
    PassageRef ref;
    ref.bookId = std::string(bookId);
    ref.chapter = chapter;
    ref.verseStart = verse;
    ref.verseEnd = verse;
    auto passage = GetPassage(bibleId, ref);
    if (!passage.ok()) return passage.error();
    return passage.value().front();
}

Result<TranslationMetadata> BibleEngine::Metadata(std::string_view bibleId) const {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = bibles_.find(std::string(bibleId));
    if (it == bibles_.end())
        return Error::Make(Err::Bible_NotFound, "BibleEngine", "bible not found: " + std::string(bibleId));
    return it->second->metadata;
}

Result<std::vector<BookOutline>> BibleEngine::Outline(std::string_view bibleId) const {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = bibles_.find(std::string(bibleId));
    if (it == bibles_.end())
        return Error::Make(Err::Bible_NotFound, "BibleEngine", "bible not found: " + std::string(bibleId));
    // The chapters are keyed "GEN.10" (sorted as text), so group them per book and order them as numbers.
    std::map<std::string, std::vector<std::pair<int, int>>, std::less<>> perBook;
    for (const auto& [key, chapter] : it->second->chapters)
        perBook[chapter.bookId].emplace_back(chapter.number, static_cast<int>(chapter.verses.size()));
    std::vector<BookOutline> out;
    for (const BibleBook& book : it->second->books) {
        auto found = perBook.find(book.id);
        if (found == perBook.end() || found->second.empty()) continue;   // a book the Bible does not contain
        std::sort(found->second.begin(), found->second.end());
        BookOutline o;
        o.book = book;
        for (const auto& [number, verses] : found->second) {
            o.chapters.push_back(number);
            o.verseCounts.push_back(verses);
        }
        out.push_back(std::move(o));
    }
    return out;
}

Result<BibleChapter> BibleEngine::GetChapter(std::string_view bibleId, std::string_view bookId, int chapter) const {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = bibles_.find(std::string(bibleId));
    if (it == bibles_.end())
        return Error::Make(Err::Bible_NotFound, "BibleEngine", "bible not found: " + std::string(bibleId));
    auto ch = it->second->chapters.find(std::format("{}.{}", bookId, chapter));
    if (ch == it->second->chapters.end())
        return Error::Make(Err::Bible_NotFound, "BibleEngine", std::format("chapter not found: {} {}", bookId, chapter));
    return ch->second;
}

Result<size_t> BibleEngine::VerseCount(std::string_view bibleId) const {
    std::lock_guard<std::mutex> lock(mutex_);   // (a count, not a copy of the whole Bible)
    auto it = bibles_.find(std::string(bibleId));
    if (it == bibles_.end())
        return Error::Make(Err::Bible_NotFound, "BibleEngine", "bible not found: " + std::string(bibleId));
    return it->second->verses.size();
}

// ---------------------------------------------------------------------------
// Reference resolution
// ---------------------------------------------------------------------------
std::vector<BibleBook> BibleEngine::BooksFor(std::string_view bibleId) const {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!bibleId.empty()) {
        const auto it = bibles_.find(std::string(bibleId));
        if (it != bibles_.end())
            return it->second->books;   // (the books only: not a copy of every verse first)
    }
    if (!bibles_.empty()) return bibles_.begin()->second->books;
    return {};
}

Result<PassageRef> BibleEngine::ResolveReference(std::string_view text,
                                                 std::string_view bibleId,
                                                 std::string_view divider) const {
    resolveCount_.fetch_add(1);
    auto ref = ReferenceResolver::Resolve(text, BooksFor(bibleId), std::string(divider));
    if (ref.ok())
        (void)EventBus::Instance().Publish(events::BiblePassageResolved{
            std::string(text), ref.value().bookId, ref.value().chapter,
            ref.value().verseStart, ref.value().verseEnd});
    return ref;
}

Result<std::vector<PassageRef>> BibleEngine::ResolveReferences(std::string_view text,
                                                               std::string_view bibleId,
                                                               std::string_view divider) const {
    return ReferenceResolver::ResolveAll(text, BooksFor(bibleId), std::string(divider));
}

// ---------------------------------------------------------------------------
// Search (docs/specs/24 §Search Integration)
// ---------------------------------------------------------------------------
Result<std::vector<BibleSearchHit>> BibleEngine::Search(std::string_view query,
                                                        std::string_view bibleId,
                                                        std::string_view bookId,
                                                        int chapter,
                                                        std::string_view divider,
                                                        bool exactWords) const {
    const std::string joiner = divider.empty() ? std::string(":") : std::string(divider);
    std::vector<BibleSearchHit> hits;
    const auto inScope = [&](std::string_view hitBible, std::string_view hitBook, int hitChapter) {
        if (!bookId.empty() && hitBook != bookId) return false;
        if (chapter > 0 && hitChapter != chapter) return false;
        if (!bibleId.empty() && hitBible != bibleId) return false;
        return true;
    };
    // 1. Reference resolution: "John 3:16" is a lookup, not a text search.
    if (auto refs = ResolveReferences(query, bibleId, joiner); refs.ok()) {
        std::vector<std::string> ids;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (!bibleId.empty()) {
                ids.push_back(std::string(bibleId));
            } else {
                for (const auto& [id, b] : bibles_) ids.push_back(id);
            }
        }
        for (const auto& id : ids) {
            for (const auto& ref : refs.value()) {
                if (auto passage = GetPassage(id, ref); passage.ok()) {
                    for (const auto& v : passage.value()) {
                        BibleSearchHit hit;
                        hit.bibleId = id;
                        PassageRef r = ref;
                        r.verseStart = v.verse;
                        r.verseEnd = v.verse;
                        hit.reference = r.ToString(joiner);
                        hit.bookId = v.bookId;
                        hit.chapter = v.chapter;
                        hit.verse = v.verse;
                        hit.snippet = v.text;
                        hit.score = 100.0;   // exact reference beats text ranking
                        // Locked, even a typed reference stays inside the open
                        // passage: the search box must not jump the lock.
                        if (!inScope(hit.bibleId, hit.bookId, hit.chapter))
                            continue;
                        hits.push_back(std::move(hit));
                    }
                }
            }
        }
    }

    namespace textmatch = search::textmatch;
    const auto listed = [&hits](const BibleSearchHit& hit) {
        return std::any_of(hits.begin(), hits.end(), [&](const BibleSearchHit& h) {
            return h.bibleId == hit.bibleId && h.bookId == hit.bookId
                && h.chapter == hit.chapter && h.verse == hit.verse;
        });
    };

    // 2. THE VERSES THAT SAY THE WORDS. Read from the text itself, every verse in scope: the index below answers with
    // its best few dozen guesses, ranked by how often the words occur and how short the verse is, so the verse that
    // actually says "came from the west" could miss the list altogether behind shorter ones that merely contain it.
    // Ranked: the sentence; then the words in the order typed, closest together first; then in any order, closest
    // first. Loose, a single word is left to the index (nothing to be close to), and the last word may still be half
    // typed. Locked, whole words only, and only the sentence - or, when no verse says it, the words in order with at
    // most two others between them.
    const std::vector<std::string> words = textmatch::TokenizeWords(query);
    if (!words.empty() && hits.empty() && (exactWords || words.size() > 1)) {
        std::vector<std::pair<std::string, BiblePtr>> versions;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            for (const auto& [id, b] : bibles_)
                if (bibleId.empty() || id == bibleId) versions.emplace_back(id, b);
        }
        std::vector<std::string> distinct;
        for (const std::string& w : words)
            if (std::find(distinct.begin(), distinct.end(), w) == distinct.end()) distinct.push_back(w);
        const std::string& last = words.back();
        const auto matches = [&](std::string_view word, const std::string& term) {
            if (textmatch::WordIs(word, term)) return true;
            return !exactWords && term == last && word.size() > term.size()
                && word.compare(0, term.size(), term) == 0;
        };
        struct Said {
            int tier;       // 0 the sentence, 1 in order, 2 any order
            size_t span;    // words from the first typed word to the last
            const std::string* bible;
            const BibleVerse* verse;
        };
        std::vector<Said> said;
        std::string hay;
        std::vector<std::string_view> spans;
        std::vector<int> have(distinct.size(), 0);
        for (const auto& [id, version] : versions) {
            for (const BibleVerse& v : version->verses) {
                if (!inScope(id, v.bookId, v.chapter)) continue;
                textmatch::FoldLowerInto(v.text, hay);
                const bool all = std::all_of(distinct.begin(), distinct.end(), [&](const std::string& term) {
                    const textmatch::TermPresence seen = textmatch::PresenceOf(hay, term);
                    return seen.whole || (!exactWords && term == last && seen.start);
                });
                if (!all) continue;
                if (textmatch::ContainsPhrase(hay, words, nullptr, exactWords)) {
                    said.push_back({0, words.size(), &id, &v});
                    continue;
                }
                spans.clear();
                const std::string_view whole(hay);
                textmatch::AppendWordSpans(&whole, 1, spans);
                size_t inOrder = 0;
                for (size_t s = 0; s < spans.size(); ++s) {
                    if (!matches(spans[s], words[0])) continue;
                    size_t end = s, k = 1;
                    for (size_t w = s + 1; w < spans.size() && k < words.size(); ++w)
                        if (matches(spans[w], words[k])) { ++k; end = w; }
                    if (k < words.size()) continue;
                    if (inOrder == 0 || end - s + 1 < inOrder) inOrder = end - s + 1;
                }
                if (inOrder != 0) {
                    said.push_back({1, inOrder, &id, &v});
                    continue;
                }
                if (exactWords) continue;
                std::fill(have.begin(), have.end(), 0);
                size_t best = 0, covered = 0, left = 0;
                for (size_t right = 0; right < spans.size(); ++right) {
                    for (size_t d = 0; d < distinct.size(); ++d)
                        if (matches(spans[right], distinct[d]) && have[d]++ == 0) ++covered;
                    while (covered == distinct.size()) {
                        const size_t span = right - left + 1;
                        if (best == 0 || span < best) best = span;
                        for (size_t d = 0; d < distinct.size(); ++d)
                            if (matches(spans[left], distinct[d]) && --have[d] == 0) --covered;
                        ++left;
                    }
                }
                if (best != 0) said.push_back({2, best, &id, &v});
            }
        }
        if (exactWords) {
            const bool sentence = std::any_of(said.begin(), said.end(), [](const Said& s) { return s.tier == 0; });
            said.erase(std::remove_if(said.begin(), said.end(), [&](const Said& s) {
                return sentence ? s.tier != 0 : s.span > words.size() + 2;
            }), said.end());
        }
        // (stable: equals keep the order of the Bible)
        std::stable_sort(said.begin(), said.end(), [](const Said& a, const Said& b) {
            if (a.tier != b.tier) return a.tier < b.tier;
            return a.span < b.span;
        });
        constexpr size_t kMostSaid = 200;
        if (said.size() > kMostSaid) said.resize(kMostSaid);
        for (const Said& s : said) {
            BibleSearchHit hit;
            hit.bibleId = *s.bible;
            hit.bookId = s.verse->bookId;
            hit.chapter = s.verse->chapter;
            hit.verse = s.verse->verse;
            hit.reference = std::format("{} {}{}{}", hit.bookId, hit.chapter, joiner, hit.verse);
            hit.snippet = s.verse->text;
            hit.score = 1000.0 - 250.0 * s.tier - static_cast<double>(std::min<size_t>(s.span, 200));
            hits.push_back(std::move(hit));
        }
    }

    // 3. The index's looser matches (typos, completions) come after all of that. Locked, there are none.
    const size_t ahead = hits.size();
    auto& search = search::SearchEngine::Instance();
    search::SearchFilter filter;
    filter.type = "bible";
    if (!bibleId.empty()) filter.author = std::string(bibleId);
    if (!bookId.empty() && !bibleId.empty()) {
        filter.idPrefix = std::format("bible:{}:{}:", bibleId, bookId);
        if (chapter > 0) filter.idPrefix += std::format("{}:", chapter);
    }
    if (auto results = exactWords ? Result<std::vector<search::SearchResult>>(std::vector<search::SearchResult>{})
                                  : search.Search(query, filter, 50);
        results.ok()) {
        for (const auto& r : results.value()) {
            // Document id: bible:<bible>:<book>:<chapter>:<verse>
            size_t p1 = r.documentId.find(':');
            size_t p2 = p1 == std::string::npos ? std::string::npos : r.documentId.find(':', p1 + 1);
            size_t p3 = p2 == std::string::npos ? std::string::npos : r.documentId.find(':', p2 + 1);
            size_t p4 = p3 == std::string::npos ? std::string::npos : r.documentId.find(':', p3 + 1);
            if (p1 == std::string::npos || p2 == std::string::npos || p3 == std::string::npos ||
                p4 == std::string::npos)
                continue;
            BibleSearchHit hit;
            hit.bibleId = r.documentId.substr(p1 + 1, p2 - p1 - 1);
            hit.bookId = r.documentId.substr(p2 + 1, p3 - p2 - 1);
            hit.chapter = std::atoi(r.documentId.substr(p3 + 1, p4 - p3 - 1).c_str());
            hit.verse = std::atoi(r.documentId.substr(p4 + 1).c_str());
            hit.reference = std::format("{} {}{}{}", hit.bookId, hit.chapter, joiner, hit.verse);
            hit.snippet = r.snippet.empty() ? r.title : r.snippet;
            hit.score = r.score;
            // (The id prefix above already narrowed the slice; this keeps the
            // scope honest when only a book was named, or no bible id was.)
            if (!inScope(hit.bibleId, hit.bookId, hit.chapter))
                continue;
            if (!listed(hit)) hits.push_back(std::move(hit));
        }
    }

    std::stable_sort(hits.begin() + static_cast<std::ptrdiff_t>(ahead), hits.end(),
                     [](const BibleSearchHit& a, const BibleSearchHit& b) { return a.score > b.score; });
    (void)EventBus::Instance().Publish(
        events::BibleSearchCompleted{std::string(query), hits.size()});
    return hits;
}

// ---------------------------------------------------------------------------
// Parallel Bible (docs/specs/24 §Parallel Bible Support)
// ---------------------------------------------------------------------------
Result<std::vector<ParallelVerse>> BibleEngine::Compare(
    std::string_view refText, const std::vector<std::string>& bibleIds) const {
    auto refs = ResolveReferences(refText, bibleIds.empty() ? "" : bibleIds.front());
    if (!refs.ok()) return refs.error();

    std::vector<ParallelVerse> out;
    for (const auto& ref : refs.value()) {
        // Determine the verse span to align.
        if (ref.IsWholeBook() || ref.IsWholeChapter()) {
            auto first = GetPassage(bibleIds.front(), ref);
            if (!first.ok()) continue;
            int maxVerse = 0;
            for (const auto& v : first.value()) maxVerse = std::max(maxVerse, v.verse);
            for (int v = 1; v <= maxVerse; ++v) {
                PassageRef single = ref;
                single.verseStart = v;
                single.verseEnd = v;
                for (const auto& id : bibleIds) {
                    ParallelVerse pv;
                    pv.bibleId = id;
                    pv.reference = single.ToString();
                    if (auto passage = GetPassage(id, single); passage.ok() && !passage.value().empty()) {
                        pv.present = true;
                        pv.text = passage.value().front().text;
                    }
                    out.push_back(std::move(pv));
                }
            }
            continue;
        }
        for (int v = ref.verseStart; v <= ref.verseEnd; ++v) {
            PassageRef single = ref;
            single.verseStart = v;
            single.verseEnd = v;
            for (const auto& id : bibleIds) {
                ParallelVerse pv;
                pv.bibleId = id;
                pv.reference = single.ToString();
                if (auto passage = GetPassage(id, single); passage.ok() && !passage.value().empty()) {
                    pv.present = true;
                    pv.text = passage.value().front().text;
                }
                out.push_back(std::move(pv));
            }
        }
    }
    if (out.empty())
        return Error::Make(Err::Bible_NotFound, "BibleEngine", "nothing to compare");
    return out;
}

// ---------------------------------------------------------------------------
// Formatting
// ---------------------------------------------------------------------------
Result<std::string> BibleEngine::Format(std::string_view bibleId, const PassageRef& ref,
                                        const FormatOptions& options) const {
    const BiblePtr bible = FindBible(bibleId);   // read in place: no copy of the translation to format a passage
    if (!bible)
        return Error::Make(Err::Bible_NotFound, "BibleEngine", "bible not found: " + std::string(bibleId));
    return BibleFormatter::Format(*bible, ref, options);
}

// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------
std::string BibleEngine::RefKey(const PassageRef& ref) {
    std::string key = std::format("{}:{}", ref.bookId, ref.chapter);
    if (ref.IsWholeChapter() || ref.IsWholeBook()) return key;
    key += std::format(":{}-{}", ref.verseStart, ref.verseEnd);
    return key;
}

Result<void> BibleEngine::AddNote(std::string_view bibleId, const PassageRef& ref,
                                  const std::string& text) {
    if (!ref.Valid())
        return Error::Make(Err::Bible_InvalidReference, "BibleEngine", "invalid reference");
    if (text.empty())
        return Error::Make(Err::InvalidArgument, "BibleEngine", "note text is empty");
    UserNote note;
    note.id = std::format(
        "note-{}",
        std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::system_clock::now().time_since_epoch())
            .count());
    note.ref = ref;
    note.text = text;
    note.createdMs = note.modifiedMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                                          std::chrono::system_clock::now().time_since_epoch())
                                          .count();
    Snapshot userJson;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        notes_[std::string(bibleId) + "|" + RefKey(ref)].push_back(std::move(note));
        userJson = BuildUserDataJsonLocked();
    }
    // The write leaves the lock AND the corpus: a note is kilobytes, and the
    // click that made it is a QML call on the interface thread.
    PersistUserDataSidecar(std::move(userJson));
    return Ok();
}

Result<void> BibleEngine::RemoveNote(std::string_view bibleId, const PassageRef& ref) {
    if (!ref.Valid())
        return Error::Make(Err::Bible_InvalidReference, "BibleEngine", "invalid reference");
    Snapshot userJson;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        notes_.erase(std::string(bibleId) + "|" + RefKey(ref));
        userJson = BuildUserDataJsonLocked();
    }
    PersistUserDataSidecar(std::move(userJson));
    return Ok();
}

Result<std::vector<UserNote>> BibleEngine::Notes(std::string_view bibleId,
                                                 const PassageRef& ref) const {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = notes_.find(std::string(bibleId) + "|" + RefKey(ref));
    return it == notes_.end() ? std::vector<UserNote>() : it->second;
}

Result<std::vector<UserNote>> BibleEngine::Notes(std::string_view bibleId) const {
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<UserNote> out;
    const std::string prefix = std::string(bibleId) + "|";
    for (auto it = notes_.lower_bound(prefix); it != notes_.end() && it->first.starts_with(prefix); ++it)
        out.insert(out.end(), it->second.begin(), it->second.end());
    std::sort(out.begin(), out.end(),
              [](const UserNote& a, const UserNote& b) { return a.modifiedMs > b.modifiedMs; });
    return out;
}

Result<void> BibleEngine::SetHighlight(std::string_view bibleId, const PassageRef& ref,
                                       bool on) {
    if (!ref.Valid())
        return Error::Make(Err::Bible_InvalidReference, "BibleEngine", "invalid reference");
    Snapshot userJson;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        auto& list = highlights_[std::string(bibleId)];
        auto it = std::find_if(list.begin(), list.end(), [&](const PassageRef& r) {
            return RefKey(r) == RefKey(ref);
        });
        if (on && it == list.end())
            list.push_back(ref);
        else if (!on && it != list.end())
            list.erase(it);
        userJson = BuildUserDataJsonLocked();
    }
    // One small sidecar write, off the lock: a highlight click is a QML call on
    // the interface thread and used to re-read, re-parse and rewrite the corpus.
    PersistUserDataSidecar(std::move(userJson));
    return Ok();
}

Result<std::vector<PassageRef>> BibleEngine::Highlights(std::string_view bibleId) const {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = highlights_.find(std::string(bibleId));
    return it == highlights_.end() ? std::vector<PassageRef>() : it->second;
}

Result<void> BibleEngine::AddCollection(std::string_view name) {
    if (std::string(name).empty())
        return Error::Make(Err::InvalidArgument, "BibleEngine", "collection name is empty");
    std::lock_guard<std::mutex> lock(mutex_);
    collections_.emplace(std::string(name), std::vector<PassageRef>{});
    return Ok();
}

Result<void> BibleEngine::AddToCollection(std::string_view collection, const PassageRef& ref) {
    if (!ref.Valid())
        return Error::Make(Err::Bible_InvalidReference, "BibleEngine", "invalid reference");
    Snapshot userJson;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = collections_.find(std::string(collection));
        if (it == collections_.end())
            return Error::Make(Err::NotFound, "BibleEngine",
                               "collection not found: " + std::string(collection));
        it->second.push_back(ref);
        userJson = BuildUserDataJsonLocked();
    }
    PersistUserDataSidecar(std::move(userJson));
    return Ok();
}

Result<std::vector<PassageRef>> BibleEngine::Collection(std::string_view collection) const {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = collections_.find(std::string(collection));
    if (it == collections_.end())
        return Error::Make(Err::NotFound, "BibleEngine",
                           "collection not found: " + std::string(collection));
    return it->second;
}

std::vector<std::string> BibleEngine::CollectionNames() const {
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<std::string> out;
    for (const auto& [name, refs] : collections_) out.push_back(name);
    return out;
}

// ---------------------------------------------------------------------------
// Cross references
// ---------------------------------------------------------------------------
Result<std::vector<CrossReference>> BibleEngine::CrossReferences(std::string_view bibleId,
                                                                 const PassageRef& ref) const {
    const BiblePtr bible = FindBible(bibleId);   // read in place: no copy of the translation
    if (!bible) return Error::Make(Err::Bible_NotFound, "BibleEngine", "bible not found: " + std::string(bibleId));
    if (ref.IsWholeBook() || ref.IsWholeChapter()) {
        std::vector<CrossReference> out;
        if (ref.IsWholeChapter()) {
            auto chIt = bible->chapters.find(std::format("{}.{}", ref.bookId, ref.chapter));
            if (chIt == bible->chapters.end()) return out;
            for (const auto& v : chIt->second.verses)
                out.insert(out.end(), v.crossRefs.begin(), v.crossRefs.end());
        }
        return out;
    }
    auto passage = GetPassage(bibleId, ref);
    if (!passage.ok()) return passage.error();
    std::vector<CrossReference> out;
    for (const auto& v : passage.value())
        out.insert(out.end(), v.crossRefs.begin(), v.crossRefs.end());
    return out;
}

// ---------------------------------------------------------------------------
// Events
// ---------------------------------------------------------------------------
void BibleEngine::WireEvents() {
    if (!subscriptions_.empty()) return;
    subscriptions_.push_back(EventBus::Instance().Subscribe<events::ConfigHotReload>(
        [this](const events::ConfigHotReload& e) { OnConfigReload(e); }, 0));
}

void BibleEngine::UnwireEvents() {
    for (const auto& s : subscriptions_) (void)EventBus::Instance().Unsubscribe(s);
    subscriptions_.clear();
}

void BibleEngine::OnConfigReload(const events::ConfigHotReload&) {
    (void)Reload();
}
} // namespace bps::bible