#pragma once

#include "core/common/Common.hpp"
#include "core/config/Json.hpp"
#include "core/events/EventBus.hpp"
#include "core/events/Events.hpp"
#include "core/threading/QtThread.hpp"
#include "interfaces/IService.hpp"
#include "modules/bible/BibleFormatter.hpp"
#include "modules/bible/BibleTypes.hpp"
#include "modules/bible/IBibleProvider.hpp"
#include "modules/bible/ReferenceResolver.hpp"

#include <atomic>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <optional>
#include <thread>
#include <vector>

#include "core/cache/CborCache.hpp"   // SourceStamp (a pending cache request holds one by value)

namespace bps::bible {
class BibleEngine final : public IService {
public:
    static BibleEngine& Instance();
    ~BibleEngine();   // (out of line: the store cache is an incomplete type here)

    // --- Lifecycle (engine-wide contract) ---
    Result<void> Initialize() override;
    Result<void> Start() override;
    Result<void> Stop() override;
    Result<void> Shutdown() override;
    Result<void> Reload() override;
    Result<void> Reset() override;
    HealthReport GetHealth() const override;
    Metrics MetricsSnapshot() const override;
    const char* ServiceName() const noexcept override { return "BibleEngine"; }

    // --- Provider registry (docs/specs/24 §Plugin Support) ---
    Result<void> RegisterProvider(std::shared_ptr<IBibleProvider> provider);
    Result<void> UnregisterProvider(std::string_view name);

    void SetStorePath(std::string_view path);
    const std::string& StorePath() const noexcept { return storePath_; }
    // Whether the installed bibles came from the disposable CBOR cache beside the store instead of parsing its JSON
    // (see BibleStoreCache.hpp). False means the JSON was parsed — the cache was absent, stale or damaged.
    bool StoreLoadedFromCache() const noexcept { return storeFromCache_.load(std::memory_order_relaxed); }
    std::vector<std::string> ProviderNames() const;

    // --- Import pipeline: detect -> validate -> convert -> store -> index ---
    Result<std::string> Import(std::string_view source, std::string_view format,
                               const ImportOptions& options = {});
    Result<void> RemoveBible(std::string_view bibleId);
    std::vector<std::string> BibleIds() const;
    size_t BibleCount() const;

    // --- Lookup ---
    Result<BibleVersion> GetBible(std::string_view bibleId) const;
    Result<BibleBook> GetBook(std::string_view bibleId, std::string_view bookId) const;
    Result<std::vector<BibleVerse>> GetPassage(std::string_view bibleId,
                                               const PassageRef& ref) const;
    Result<BibleVerse> GetVerse(std::string_view bibleId, std::string_view bookId,
                                int chapter, int verse) const;
    Result<size_t> VerseCount(std::string_view bibleId) const;
    // The cheap ways to browse a Bible (GetBible / GetPassage copy the whole text): its details, its books with their
    // chapter and verse counts, and one chapter.
    Result<TranslationMetadata> Metadata(std::string_view bibleId) const;
    Result<std::vector<BookOutline>> Outline(std::string_view bibleId) const;
    Result<BibleChapter> GetChapter(std::string_view bibleId, std::string_view bookId, int chapter) const;

    // --- Reference resolution ---
    // `divider` is the Scripture reference divider ("Genesis 1:1" vs the user's
    // configured divider); defaults to ":" for the engine's canonical form.
    Result<PassageRef> ResolveReference(std::string_view text,
                                        std::string_view bibleId = "",
                                        std::string_view divider = ":") const;
    Result<std::vector<PassageRef>> ResolveReferences(std::string_view text,
                                                      std::string_view bibleId = "",
                                                      std::string_view divider = ":") const;

    // A typed reference first; then the verses that SAY the words (the sentence, then the words close together, then
    // far apart); then, unless `exactWords`, the index's looser matches (typos, completions). `exactWords` keeps whole
    // words only, together, as typed.
    Result<std::vector<BibleSearchHit>> Search(std::string_view query,
                                               std::string_view bibleId = "",
                                               std::string_view bookId = "",
                                               int chapter = 0,
                                               std::string_view divider = ":",
                                               bool exactWords = false) const;

    // --- Parallel Bible (align the same reference across versions) ---
    Result<std::vector<ParallelVerse>> Compare(std::string_view refText,
                                               const std::vector<std::string>& bibleIds) const;

    // --- Formatting ---
    Result<std::string> Format(std::string_view bibleId, const PassageRef& ref,
                               const FormatOptions& options = {}) const;

    // --- User data (stored separately from Scripture; persisted in the store) ---
    Result<void> AddNote(std::string_view bibleId, const PassageRef& ref,
                         const std::string& text);
    // A note removed is a note that never happened. Removing one that was
    // never stored is a benign Ok (idempotent, like SetHighlight off).
    Result<void> RemoveNote(std::string_view bibleId, const PassageRef& ref);
    Result<std::vector<UserNote>> Notes(std::string_view bibleId,
                                        const PassageRef& ref) const;
    Result<std::vector<UserNote>> Notes(std::string_view bibleId) const;
    Result<void> SetHighlight(std::string_view bibleId, const PassageRef& ref, bool on);
    Result<std::vector<PassageRef>> Highlights(std::string_view bibleId) const;
    struct UserDataWriteStats {
        long long lastBuildMs = -1;   // building the sidecar JSON (lock held)
        long long lastWriteMs = -1;   // WriteAtomic of the sidecar (lock released)
        size_t lastWriteBytes = 0;    // the sidecar's size
        size_t writes = 0;            // writes since boot
    };
    UserDataWriteStats LastUserDataWrite() const;

    Result<void> AddCollection(std::string_view name);
    Result<void> AddToCollection(std::string_view collection, const PassageRef& ref);
    Result<std::vector<PassageRef>> Collection(std::string_view collection) const;
    std::vector<std::string> CollectionNames() const;

    // --- Cross references ---
    Result<std::vector<CrossReference>> CrossReferences(std::string_view bibleId,
                                                        const PassageRef& ref) const;

    // --- Events ---
    void WireEvents();
    void UnwireEvents();
    void OnConfigReload(const events::ConfigHotReload& e);

private:
    BibleEngine() = default;

    // Validation runs inside Import after the provider parse (docs/specs/24
    // §Import & Validation). Returns the number of warnings.
    Result<size_t> Validate(const BibleVersion& bible) const;

    // Indexes verse content into the Search Engine (docs/specs/24 §Search).
    // `onProgress`, when given, is called per verse (indexed, total, bookId).
    // `cancelled`, when given, is polled before each verse: true stops the walk
    // with Err::Content_Cancelled.
    Result<size_t> IndexBible(const BibleVersion& bible,
                              const std::function<void(size_t, size_t, std::string_view)>* onProgress = nullptr,
                              const std::function<bool()>* cancelled = nullptr);

    // A Bible is never changed once installed — an import replaces it whole, a delete removes it — so the corpus holds
    // each one behind a shared const pointer: a reader or a save takes the pointer under mutex_ and does its work
    // after the lock is released, with no copy of the Bible.
    using BiblePtr = std::shared_ptr<const BibleVersion>;

    struct Snapshot {
        // The sidecar's text, or — only for a store that still carries the user data (schema 2, the one-time layout
        // from before the sidecar) — the whole store's text, built under the lock as it always was.
        std::string json;
        // THE STORE, AS POINTERS: the Bibles in store order, taken under the lock in microseconds. The write path turns
        // them into the JSON text and the CBOR cache with NO lock held (see WriteStoreFile), from per-Bible pieces that
        // are made once and reused until that Bible is replaced (see SerializedFor).
        std::vector<BiblePtr> corpus;
        bool assemble = false;   // `corpus` is the store (an empty store is still a store to write)
        std::uint64_t seq = 0;
        // The corpus state this snapshot describes (corpusSeq_ when it was taken). 0 = not a store snapshot.
        std::uint64_t corpusSeq = 0;
        // False when the store carries the user data: that layout is not cacheable (see BibleStoreCache.hpp).
        bool cacheable = false;
        bool empty() const { return json.empty() && !assemble; }
    };
    // One Bible's own part of the store, made once: its JSON text (an element of "bibles") and its CBOR item. Kept for
    // the Bible object it was made from — a replaced Bible is a new object and gets new pieces.
    struct SerializedBible {
        std::string json;
        std::vector<std::uint8_t> cbor;
    };
    std::shared_ptr<const SerializedBible> SerializedFor(const BiblePtr& bible, bool needJson);
    struct SerializedEntry {
        std::weak_ptr<const BibleVersion> of;            // the exact object these pieces describe
        std::shared_ptr<const SerializedBible> pieces;
    };
    std::mutex serializedMutex_;                         // guards serialized_ (never held across serializing)
    std::map<std::string, SerializedEntry, std::less<>> serialized_;
    // The Bible under that id, or null — the pointer is taken under mutex_ and read after it is released.
    BiblePtr FindBible(std::string_view bibleId) const;
    struct WriteSlot {
        Snapshot pending;
        std::uint64_t written = 0;
        bool inFlight = false;
    };
    // ""/seq 0 = nothing to write (no store path). Serializing cannot fail, so
    // there is no Result here: the caller writes the text or does not.
    // The store snapshot: under mutex_ it only takes the Bible POINTERS and bumps the counters (a store that still
    // carries the user data is the exception, built as text here — it happens once, before the sidecar exists).
    Snapshot BuildStoreJsonLocked();
    // Turns the snapshot into the store's JSON text and its CBOR cache from the per-Bible pieces, writes the JSON, and
    // publishes the cache stamped with the file just written (its size and mtime, and the FNV-1a of that exact text).
    // No lock is held for any of it.
    Result<void> WriteStoreFile(const Snapshot& snap);
    // Parks `snap` for the corpus and drains the slot (see WriteSlot). Never
    // called with mutex_ held; logs its own failure.
    void PersistStoreFile(Snapshot snap);
    Result<size_t> LoadStoreLocked(const json::Value& root, const json::Value* userRoot);
    // Writes the disposable cache on a worker, for the document named by `source` (a launch that parsed the JSON, or a
    // save that just wrote it; nothing waits for it). `corpusSeq` is the corpus state that document was read or built
    // from: the worker encodes bibles_ (under mutex_) ONLY while corpusSeq_ still equals it, so the cache it publishes
    // describes exactly the stamped file; a corpus change since means a newer save brings its own request. Requests
    // never get lost behind a busy worker: the newest one waits, and the worker takes it when it is done (latest wins).
    void ScheduleStoreCacheWrite(const cache::SourceStamp& source, bool carriedUserData, int schema,
                                 std::uint64_t corpusSeq);
    void RunStoreCacheWriter();   // the worker's loop (storeCacheThread_)

    // ---- THE SAVED SEARCH INDEX (<store>.search.cbor) --------------------------------------------------------------
    // Every launch used to tokenize every verse of every installed Bible into the search index (~0.5 s of CPU for one
    // Bible) although the Bibles had not changed. The index's Bible part is saved beside the store instead, and loaded
    // back with no tokenizing (SearchEngine::ImportDocuments). It is rebuilt only when it cannot be used: the store
    // changed (an import or a delete: the stamp it names is not the file on disk), the tokenizer is another build (an
    // app update), or it is damaged.
    // Loads it if it describes the store on disk now; false = index the Bibles the normal way.
    bool LoadSavedSearchIndex(const std::vector<BiblePtr>& bibles);
    // Saves the Bible part of the index, stamped with the store file on disk — only while the corpus is still the one
    // that file holds (storeOnDisk_.corpusSeq), so a saved index can never describe other Bibles than the store's.
    void SaveSearchIndex();
    void ScheduleSearchIndexSave();   // the same, on searchSaveThread_ (an import or a delete does not wait for it)
    void JoinSearchIndexSave();
    struct StoreOnDisk {
        cache::SourceStamp stamp;
        std::uint64_t corpusSeq = 0;
        bool known = false;
    };
    StoreOnDisk storeOnDisk_;                        // the store file as written or read, and its corpus state (storeCacheMutex_)
    std::unique_ptr<cache::CborCache> searchCache_;  // created with the store path, like storeCache_
    std::mutex searchSaveMutex_;                     // guards searchSaveThread_
    // The three background workers read and write files, which goes through Qt: they must be Qt threads. A
    // std::thread that has made a Qt object crashes as it ends (see QtThread.hpp) - this was the start-up crash.
    QtThread searchSaveThread_;
    // Waits for the worker to finish everything queued (Shutdown, a path change, the destructor). The thread is
    // taken out under storeCacheMutex_ — ScheduleStoreCacheWrite assigns it under the same mutex — and joined outside.
    void JoinStoreCacheWriter();

    // JSON (de)serialization of one bible (metadata + books + chapters). The reading half lives in BibleStoreCache.hpp,
    // shared with the cache decoder so the two can be compared (and the JSON stays the source of truth).
    static json::Value BibleToJson(const BibleVersion& bible);   // (reads only `bible`: no lock needed)
    void WriteUserDataLocked(json::Value::Object& root);
    void ReadUserDataLocked(const json::Value& root);
    Snapshot BuildUserDataJsonLocked();
    std::atomic<long long> lastUserDataBuildMs_{-1};
    std::atomic<long long> lastUserDataWriteMs_{-1};
    std::atomic<size_t> lastUserDataBytes_{0};
    std::atomic<size_t> userDataWrites_{0};
    // PAL: NEVER call with mutex_ held (same rule as WriteStoreFile).
    Result<void> WriteUserDataFile(const std::string& json);
    void PersistUserDataSidecar(Snapshot snap);
    // Parks `snap` in `slot` and drains it; `sidecar` selects the file and the
    // log line. No lock is held across the PAL write.
    void PumpSlot(WriteSlot& slot, Snapshot snap, bool sidecar);

    // Canonical reference key for user-data stores ("JHN 3:16").
    static std::string RefKey(const PassageRef& ref);
    // One reference <-> JSON object for the user-data arrays (single place).
    static json::Value RefToJson(const PassageRef& ref);
    static PassageRef RefFromJson(const json::Value& node);
    std::atomic<bool> userDataFileWritten_{ false };
    // Set while installing a corpus that CARRIED the user data (schema <= 2):
    // Initialize() then writes the sidecar from memory, once, off the lock.
    std::atomic<bool> userDataFromCorpus_{ false };

    // Books for resolution: the target Bible's table, or the first installed
    // Bible's table when bibleId is empty.
    std::vector<BibleBook> BooksFor(std::string_view bibleId) const;

    WriteSlot storeWrite_;
    WriteSlot userWrite_;
    std::unique_ptr<cache::CborCache> storeCache_;   // the disposable cache beside the store (SetStorePath)
    QtThread storeCacheThread_;                      // the one-write-at-a-time cache builder (joined by Shutdown)
    struct StoreCacheRequest {
        cache::SourceStamp source;
        bool carriedUserData = false;
        int schema = 0;
        std::uint64_t corpusSeq = 0;
    };
    std::mutex storeCacheMutex_;                     // guards the three below (never held across an encode or a write)
    std::optional<StoreCacheRequest> storeCachePending_;
    bool storeCacheBusy_ = false;
    std::atomic<bool> storeFromCache_{false};
    std::uint64_t snapshotSeq_ = 0;   // guarded by mutex_ — orders every snapshot, store and sidecar alike
    std::uint64_t corpusSeq_ = 0;     // guarded by mutex_ — moves only when the corpus (bibles_) is saved
    mutable std::mutex writeMutex_;   // guards the two slots only

    mutable std::mutex mutex_;
    QtThread reindexThread_;
    std::vector<std::shared_ptr<IBibleProvider>> providers_;
    std::map<std::string, BiblePtr, std::less<>> bibles_;   // never null; the Bible behind a pointer never changes
    std::string storePath_;
    std::string userDataPath_;
    // User data — never inside Scripture (docs/specs/24 §User Data).
    std::map<std::string, std::vector<UserNote>, std::less<>> notes_;       // bible|ref
    std::map<std::string, std::vector<PassageRef>, std::less<>> highlights_; // bibleId
    std::map<std::string, std::vector<PassageRef>, std::less<>> collections_;
    std::vector<Subscription> subscriptions_;
    std::atomic<bool> initialized_{false};
    std::atomic<bool> running_{false};
    std::atomic<uint64_t> errorCount_{0};
    std::atomic<uint64_t> importCount_{0};
    // mutable: ResolveReference() is const but counts resolutions.
    mutable std::atomic<uint64_t> resolveCount_{0};
};
} // namespace bps::bible