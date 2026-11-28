#pragma once

#include "core/common/Common.hpp"

#include <atomic>
#include <concepts>
#include <array>
#include <functional>
#include <map>
#include <unordered_map>
#include <memory>
#include <mutex>
#include <shared_mutex>
#include <string>
#include <string_view>
#include <vector>

namespace bps::search {
class SearchEngine;
}

namespace bps::library {
// A paragraph's text, READ-ONLY once made. It either owns its string, or BORROWS a view into a memory-mapped file
// (TheTableLibrary::Load keeps the ~100 MB of sermon text in a file the operating system pages in and out, instead of
// 225,000 private heap strings). A borrowed text holds a share of what keeps the mapping alive, so a copy of a verse
// (GetChapter hands copies out) stays valid after the library lets go of the file; copying one is cheap either way.
// Reads like a std::string_view; `str()` makes a std::string.
class VerseText {
public:
    VerseText() = default;
    VerseText(std::string s) {   // NOLINT: implicit on purpose — `verse.text = someString` stays valid
        auto own = std::make_shared<const std::string>(std::move(s));
        view_ = *own;
        keep_ = std::move(own);
    }
    VerseText(const char* s) : VerseText(std::string(s ? s : "")) {}   // NOLINT
    static VerseText Borrowed(std::string_view view, std::shared_ptr<const void> keepAlive) {
        VerseText t;
        t.view_ = view;
        t.keep_ = std::move(keepAlive);
        return t;
    }

    operator std::string_view() const noexcept { return view_; }   // NOLINT
    std::string_view view() const noexcept { return view_; }
    std::string str() const { return std::string(view_); }
    const char* data() const noexcept { return view_.data(); }
    size_t size() const noexcept { return view_.size(); }
    size_t length() const noexcept { return view_.size(); }
    bool empty() const noexcept { return view_.empty(); }
    char operator[](size_t i) const noexcept { return view_[i]; }
    auto begin() const noexcept { return view_.begin(); }
    auto end() const noexcept { return view_.end(); }
    size_t find(std::string_view s, size_t pos = 0) const noexcept { return view_.find(s, pos); }
    size_t find(char c, size_t pos = 0) const noexcept { return view_.find(c, pos); }
    // (a copy, like std::string::substr — a hit's snippet outlives the verse it was cut from)
    std::string substr(size_t pos = 0, size_t n = std::string_view::npos) const {
        return std::string(view_.substr(pos, n));
    }
    friend bool operator==(const VerseText& a, const VerseText& b) noexcept { return a.view_ == b.view_; }
    template <class S>
        requires(std::convertible_to<const S&, std::string_view> && !std::same_as<S, VerseText>)
    friend bool operator==(const VerseText& a, const S& b) noexcept { return a.view_ == std::string_view(b); }
    friend std::string operator+(std::string_view a, const VerseText& b) {
        std::string out(a);
        out.append(b.view_);
        return out;
    }
    friend std::string operator+(const VerseText& a, std::string_view b) {
        std::string out(a.view_);
        out.append(b);
        return out;
    }

private:
    std::string_view view_;
    std::shared_ptr<const void> keep_;   // the owned string, or whatever keeps the mapped file alive
};

struct TheTableVerse {
    int number = 0;          // 1-based paragraph index within the chapter
    VerseText text;
    std::string heading;     // sermon title on verse 1 (display only)
    // THE SAME PARAGRAPH LOWERCASED — what Search() scans. One-to-one with `text` (same letters, so the same byte
    // length: one span list serves both files), and borrowed from a mapped file beside the text when the library is
    // mapped. Empty means "no copy": a library below the mapping threshold, or a paragraph added since the load —
    // the search lowercases those itself, exactly as it used to lower every one of them on every query.
    VerseText lower;
};

struct TheTableChapter {
    int number = 0;          // 1-based sermon index within the year
    std::string title;       // "0217 Only Believe" (from the file name)
    std::string code;        // the sermon's own date-code number ("0217"), when the file name carries one
    std::vector<TheTableVerse> verses;
};

struct TheTableBook {
    std::string id;          // "Y1953"
    std::string name;        // "1953" (display)
    int order = 0;
    std::vector<TheTableChapter> chapters;
};

struct TheTableSearchHit {
    std::string reference;   // "1953 12:3" (book display name + chapter + verse)
    std::string bookId;
    int chapter = 0;
    int verse = 0;
    std::string snippet;     // the hit's paragraph (trimmed)
    std::string fullText;    // matched paragraph (and successor when spanned)
    double score = 0.0;
    bool spanned = false;
};

// A reader's note on one paragraph, persisted with the library (the Bible
// module's UserNote, keyed the table way: "bookId:chapter:verse").
struct TableNote {
    std::string id;          // "note-<ms>" (the Bible module's shape)
    std::string ref;         // "1953 12:3" (the display reference as stored)
    std::string bookId;      // "Y1953"
    int chapter = 0;
    int verse = 0;
    std::string text;
    int64_t createdMs = 0;
    int64_t modifiedMs = 0;
};

struct SermonParts {
    std::string year;     // the year book's display name: "1947"
    std::string code;     // "47-0412"
    std::string title;    // "Faith Is The Substance" (the stored code prefix removed)
    std::string citation; // the whole line: "47-0412 - Faith Is The Substance"
};

class TheTableLibrary final {
public:
    // Opens (or creates) the library persisted at `filePath`.
    static std::shared_ptr<TheTableLibrary> Open(const std::string& filePath);

    // --- Browsing -----------------------------------------------------------------
    std::vector<TheTableBook> Books() const;
    // The years and their sermons WITHOUT the words. Books() copies every paragraph of every sermon; once hundreds of sermons are in, that
    // is a copy of the whole library, so anything that only lists (the year list, a reference lookup) asks for this instead.
    struct ChapterInfo {
        int number = 0;
        std::string title;
        size_t verseCount = 0;
    };
    struct BookInfo {
        std::string id;
        std::string name;
        int order = 0;
        std::vector<ChapterInfo> chapters;
    };
    std::vector<BookInfo> BookIndex() const;
    // One chapter (paragraphs in order); error when the book/chapter is unknown.
    Result<TheTableChapter> GetChapter(std::string_view bookId, int chapter) const;
    size_t VerseCount() const;
    // Whether there is any text at all: stops at the first paragraph (VerseCount walks every chapter of every year).
    bool HasVerses() const;

    Result<std::vector<TheTableSearchHit>> Search(std::string_view query, size_t limit = 60,
                                                 bool exactWords = false,
                                                 std::string_view scopeBookId = "",
                                                 int scopeChapter = 0,
                                                 const std::function<bool()>& cancelled = {}) const;

    std::string Citation(std::string_view bookId, int chapter, int verse = 0) const;

    std::string CitationCode(std::string_view bookId, int chapter) const;

    SermonParts Parts(std::string_view bookId, int chapter) const;

    static std::string CitationNeedle(std::string_view handle);

    Result<void> AddNote(std::string_view bookId, int chapter, int verse,
                         const std::string& text);
    // A note removed is a note that never happened — the JSON write-through
    // keeps the file truthful (the Bible module's RemoveNote, table-shaped).
    Result<void> RemoveNote(std::string_view bookId, int chapter, int verse);
    Result<std::vector<TableNote>> Notes(std::string_view bookId, int chapter,
                                         int verse) const;
    // Every note in the library, most-recently-modified first (the drawer).
    Result<std::vector<TableNote>> Notes() const;
    Result<void> SetHighlight(std::string_view bookId, int chapter, int verse, bool on);
    Result<std::vector<std::string>> Highlights() const;   // "Y1953:3:5" keys
    Result<bool> IsHighlighted(std::string_view bookId, int chapter, int verse) const;

    Result<size_t> IndexWithSearchEngine(const std::atomic<bool>* cancelled = nullptr);
    // What the APP uses: the sermons' WORD LIST goes to the Search Engine (typo correction, completions) and the
    // per-sermon word summaries are built, but no sermon document is stored there (a few MB, not ~370 MB).
    Result<size_t> IndexVocabularyWithSearchEngine(const std::atomic<bool>* cancelled = nullptr);
    // Drops this library's documents ("table:*") from the Search Engine index.
    Result<void> UnindexFromSearchEngine();

    Result<std::string> ImportSermon(std::string_view fileName, std::string_view content);

    static bool IsSermonFile(std::string_view fileName, std::string_view content,
                             std::string& whyNot);

    static Result<std::string> ConvertToCleanText(std::string_view fileName, std::string_view content);

    struct ImportReport {
        int imported = 0;
        int skipped = 0;   // a sermon with the same year + title is already in
        int failed = 0;    // a .txt/.pdf that could not be read or parsed
        int unsupported = 0;
        std::vector<std::string> rejected;
    };
    Result<ImportReport> ImportFolder(
        std::string_view folderPath,
        const std::function<void(int done, int total, std::string_view current)>& progress = {},
        std::string_view convertedRoot = {});

    // --- Persistence ---------------------------------------------------------------
    Result<void> Save() const;   // user-dir JSON (atomic write)
    Result<void> Load();
    // A library file at least this big keeps its sermon text in a memory-mapped file (default 4 MB). Tests set 0 to map a tiny one.
    static void SetMapThresholdBytes(size_t bytes);
    // Whether this library was ADOPTED from the persisted cache beside the library file instead of parsed from the
    // JSON (see Load): true means the library file's size and modification time matched the cache and nothing was
    // re-parsed or re-tokenized.
    bool LoadedFromCache() const { return loadedFromCache_.load(std::memory_order_relaxed); }

private:
    explicit TheTableLibrary(std::string filePath);

    TheTableBook& BookForYear(std::string_view year);
    // Is this paragraph real? Called with mutex_ held (the user-data writes
    // validate before storing — a note on an unknown sermon is an error).
    bool VerseKnownLocked(std::string_view bookId, int chapter, int verse) const;
    // The citation line, mutex_ already held (the user-data writes build it).
    std::string CitationLocked(std::string_view bookId, int chapter, int verse) const;
    // Adds one sermon's clean text (see ConvertToCleanText) to the books WITHOUT saving; returns its reference ("1953 12:1").
    // With `replaceUnreadable`, a stored sermon of the same title that does not read as text (see ReadableText) is replaced.
    Result<std::string> AddCleanText(std::string_view fileName, const std::string& text, bool replaceUnreadable = false);
    // Writes a snapshot of the books to the library file. It takes no lock: it works on the copy it is given, so browsing is never
    // held up behind a file write. The library file holds the SERMONS only: notes and highlights have their own file.
    Result<void> Persist(const std::vector<TheTableBook>& books) const;

    // ---- NOTES AND HIGHLIGHTS: THEIR OWN SMALL FILE (<library without .json>.userdata.json) ------------------------
    // They used to ride the 110 MB library file, so a note or a highlight rewrote all of it (seconds) and re-keyed the
    // cache, and every cached launch still READ the whole library and walked it just to find those two sections. Now:
    // a note or a highlight writes only this file, the library file (and its cache) is untouched, and a cached launch
    // reads this file instead of the library. A library from before the split still carries them: it is read once more,
    // and Open() writes this file right after (the next launch is the fast one).
    std::string UserDataPath() const;
    // Writes notes_ and highlights_ to UserDataPath(): the newest snapshot always wins (one drainer writes; no lock is
    // held across the file write — see the WriteSlot pattern in BibleEngine).
    Result<void> SaveUserData() const;
    std::string UserDataJsonLocked() const;   // MUST hold mutex_ (shared is enough)
    // The two sections out of the user-data file, when it exists and reads; false = no such file (or damaged: set aside).
    bool ReadUserDataFile(std::map<std::string, TableNote>& notes, std::map<std::string, bool>& highlights) const;
    std::atomic<bool> userDataNeedsFile_{false};   // this load read them from the library file: Open() writes the file
    struct UserDataSlot {
        std::string pending;
        uint64_t pendingSeq = 0;
        uint64_t writtenSeq = 0;
        bool inFlight = false;
    };
    mutable std::mutex userDataWriteMutex_;   // guards userDataSlot_ only (never held across the write)
    mutable UserDataSlot userDataSlot_;
    mutable std::atomic<uint64_t> userDataSeq_{0};
    std::string NextFilePath() const;

    // A READER-WRITER LOCK: a search scans the whole library (~100 MB) for seconds, and every other reader (the book index,
    // a chapter, a citation, the reference label) used to queue behind it on the interface thread — a freeze as long as the
    // search (20+ s on a loaded machine; the hang watchdog caught it in TheTableLibrary::BookIndex). Readers now share.
    mutable std::shared_mutex mutex_;
    mutable std::mutex scanMutex_;
    std::string filePath_;
    std::vector<TheTableBook> books_;
    std::map<std::string, TableNote> notes_;
    std::map<std::string, bool> highlights_;
    int64_t lastNoteMs_ = 0;
    uint32_t importSeq_ = 0;   // disambiguates same-named sermons
    // 16k bits keeps false positives low for a sermon with thousands of unique
    // words, while staying small enough to keep summaries for the whole library.
    using WordBloom = std::array<uint64_t, 256>;
    std::unordered_map<std::string, WordBloom> exactWordBlooms_;
    bool exactWordBloomsReady_ = false;
    uint64_t libraryRevision_ = 0;

    // ---- The persisted cache beside the library file (see Load) ----------------------------------
    // <library>.cache.text / .cache.lower hold every paragraph's bytes (and their lowercase copy); the cache payload
    // names each paragraph's span in them along with the books, notes, highlights, word list and blooms; the key says
    // which library file (size + modification time) they were made from, and is written LAST.
    std::string cacheTextPath_;
    std::string cacheLowerPath_;
    std::string cachePayloadPath_;
    std::string cacheKeyPath_;
    const char* cacheMappedBase_ = nullptr;   // the mapped text's first byte (a span is an offset from it)
    uint64_t cacheMappedBytes_ = 0;
    std::vector<std::pair<std::string, uint32_t>> cachedVocabulary_;   // from the payload; published, not re-tokenized
    mutable std::atomic<bool> cacheWritable_{false};   // the mapped blobs are current, so a cache may be (re)written
    mutable std::atomic<bool> cacheDirty_{false};   // the books changed (an import): the blobs no longer hold every paragraph
    std::atomic<bool> loadedFromCache_{false};
    // Reads the cache; true means "adopted, do not parse". Discards a cache it cannot fully trust.
    bool AdoptCache();
    // Serialises books + notes + highlights + `words` + `blooms` and installs the payload, then the key.
    Result<void> WriteCachePayload(const std::vector<std::pair<std::string, uint32_t>>& words,
                                   const std::unordered_map<std::string, WordBloom>& blooms) const;
    // A save that left the paragraph text alone (a note, a highlight) re-keys the cache to the file it just wrote, so
    // the next launch still maps instead of parsing 110 MB again.
    void RefreshCacheAfterSave() const;
    void DropCacheKey() const;
    void DiscardCacheFiles();
    // Writes the structure half of the cache after a Load that mapped fresh text (Open calls it: a file write must not
    // happen under Load's locks). The word-list pass adds the words and blooms when it runs.
    void StoreCacheAfterLoad();
};
} // namespace bps::library