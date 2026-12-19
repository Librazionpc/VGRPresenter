#pragma once

#include <atomic>
#include <functional>
#include <memory>
#include <optional>

#include "core/threading/QtThread.hpp"

#include <QByteArray>
#include <QHash>
#include <QObject>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include "services/ReaderRecord.h"
#include "services/ReadLog.h"
#include "services/SearchLog.h"
#include "services/SlideBuilder.h"

#include <QtQml/qqmlregistration.h>

class QQmlEngine;
class QJSEngine;

class TheTableService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(QVariantMap document READ document NOTIFY changed)
    Q_PROPERTY(bool loading READ loading NOTIFY changed)
    // Total paragraph count (the sidebar's count badge).
    Q_PROPERTY(qlonglong verseCount READ verseCount NOTIFY changed)

public:
    static TheTableService &instance();
    static TheTableService *create(QQmlEngine *engine, QJSEngine *jsEngine);

    QVariantMap document() const;
    bool loading() const;
    qlonglong verseCount() const;

    // One sermon's paragraphs: [{ number, text, heading }]
    Q_INVOKABLE QVariantList chapter(const QString &bookId, int chapter) const;
    // Search-result hover preview: fetch the sermon without making the UI wait on
    // the library lock held by an in-flight corpus search.
    Q_INVOKABLE void previewChapterAsync(const QString &bookId, int chapter, int token);
    // Loads a chapter off the UI thread; stale requests are discarded.
    Q_INVOKABLE void chapterAsync(const QString &bookId, int chapter, int token);
    Q_INVOKABLE QString paragraphPair(const QString &bookId, int chapter, int verse, int count = 2) const;
    Q_INVOKABLE QVariantList search(const QString &text, int limit = 60,
                                    bool exactWords = false, bool includeFullText = false,
                                    const QString &scopeBookId = QString(),
                                    int scopeChapter = 0) const;
    // C++ aggregate-search path: lets a superseded query stop its corpus scan
    // rather than making the newest Quick Search wait behind it.
    QVariantList searchCancellable(const QString &text, int limit, bool exactWords,
                                   bool includeFullText, const QString &scopeBookId,
                                   int scopeChapter, const std::function<bool()>& cancelled) const;
    Q_INVOKABLE void searchAsync(const QString &text, int limit, int token,
                                 bool exactWords = false, const QString &scopeBookId = QString(),
                                 int scopeChapter = 0);

    // ---- the shared reference-pane adapter (the same calls ScriptureService
    Q_INVOKABLE QVariantList sources() const;
    // A source's books in order: [{ id, name, chapters: [1, 2, ...] }]
    Q_INVOKABLE QVariantList books(const QString &sourceId) const;

    // ---- the tab's own left rail: Sermons / History / Favourite / Frequently used ----
    // Every sermon in the library, in the library's own order:
    // [{ key, bookId, year, chapter, citation }] ("key" = "Y1953:12", the form the reader's record stores).
    Q_INVOKABLE QVariantList sermons() const;
    Q_INVOKABLE int sermonCount() const;
    // The reader's record, persisted in "the_table_reader.json" beside the library (a
    // settings Text is capped at 4 KB and the library holds over a thousand sermons):
    // History is the sermons opened or put on air (newest first), Frequently used is the
    // same record ordered by how often they were used, Favourite is the ones starred here.
    Q_INVOKABLE QVariantList recentSermons() const;
    Q_INVOKABLE QVariantList favouriteSermons() const;
    Q_INVOKABLE QVariantList frequentSermons() const;
    Q_INVOKABLE int recentSermonCount() const;
    // SEARCH HISTORY: what was searched for in this tab, newest first (SearchLog.h), [{ search, key, words,
    // citation, usedAt }]. Kept in the tab's own record file.
    Q_INVOKABLE QVariantList searchHistory() const;
    Q_INVOKABLE int searchHistoryCount() const;
    Q_INVOKABLE void noteSearch(const QString &words, bool paused = false);
    Q_INVOKABLE void removeSearch(const QString &key);
    Q_INVOKABLE int favouriteSermonCount() const;
    Q_INVOKABLE int frequentSermonCount() const;
    // PUSHING HISTORY into a list variable (Functions · Variables): the sermons used in [fromMs, toMs)
    // (epoch ms, toMs <= 0 = no end; newest first), or one sermon, as list entries — { source, key, bookId, chapter, label,
    // parts, usedAt }, `parts` being the paragraphs read that still go on air ("1, 2, 3-10"). Read-only.
    Q_INVOKABLE QVariantMap historyEntry(const QString &bookId, int chapter) const;
    Q_INVOKABLE bool isSermonFavourite(const QString &bookId, int chapter) const;
    Q_INVOKABLE bool setSermonFavourite(const QString &bookId, int chapter, bool on);
    // FAVOURITE PARAGRAPHS: one picked piece of a sermon (a paragraph, or the sub-paragraph a long
    // one is cut into: `partIndex` > 0), remembered with the words-per-slide it was cut at and the
    // start of its own text, so opening it puts back exactly that piece without searching again.
    // favouriteParts() rows: [{ key, bookId, chapter, number, partIndex, words, text, citation, label }]
    // (newest first); `citation` is the sermon's own line, `label` the piece ("2", "2-1").
    Q_INVOKABLE QVariantList favouriteParts() const;
    Q_INVOKABLE int favouritePartCount() const;
    Q_INVOKABLE bool isPartFavourite(const QString &bookId, int chapter, int number, int partIndex) const;
    Q_INVOKABLE bool setPartFavourite(const QString &bookId, int chapter, int number, int partIndex,
                                      int words, const QString &text, bool on);
    // READ PARAGRAPHS: what the reader has been through in a sermon, paragraph by paragraph,
    // kept as RUNS so both ways of reading cost almost nothing — straight through 23–30 is one
    // entry, a jumpy read is "1, 15, 16" — in this tab's record file under "read".
    //   notePartsRead: a pick, a walk step or a whole stretch (adjacent numbers merge);
    //                  writes only when the record actually grows.
    //   readParts:     [{ first, last, count, label }], ascending;
    //   readPartsLabel: the same as the rail words it ("1, 15, 16, 23-30").
    Q_INVOKABLE void notePartsRead(const QString &bookId, int chapter, const QVariantList &numbers);
    Q_INVOKABLE QVariantList readParts(const QString &bookId, int chapter) const;
    Q_INVOKABLE QString readPartsLabel(const QString &bookId, int chapter) const;
    Q_INVOKABLE bool isPartRead(const QString &bookId, int chapter, int number) const;
    // The paragraph numbers that are both READ and INCLUDED (not turned off) — the input a
    // show is built from (slides(bookId, chapter, numbers)). Expanded from the runs, so a
    // 23-30 run with 25 turned off yields 23,24,26,27,28,29,30 — not the whole run.
    Q_INVOKABLE QVariantList readIncludedNumbers(const QString &bookId, int chapter) const;
    // TURN ONE READ PARAGRAPH OFF (or back on) in the list that goes on air — the run stays
    // (the reader did read it), but an excluded paragraph is skipped when the show is built.
    Q_INVOKABLE bool setPartReadIncluded(const QString &bookId, int chapter, int number, bool on);
    Q_INVOKABLE bool isPartReadIncluded(const QString &bookId, int chapter, int number) const;
    // One use of a sermon: it was opened, or it went on air.
    Q_INVOKABLE void noteSermonUsed(const QString &bookId, int chapter);
    // A passage written the engine's way: "1953 12" + picked verse numbers ->
    // "1953 12:3-5" ("1953 12" when nothing is picked).
    Q_INVOKABLE QString reference(const QString &book, int chapter, const QVariantList &verses) const;
    // "1953 12:3" typed into search -> { bookId, book, chapter, verseStart, verseEnd }, else {}.
    Q_INVOKABLE QVariantMap resolve(const QString &text) const;
    QVariantMap resolveCitation(const QString &text) const;
    Q_INVOKABLE QString citationNeedle(const QString &handle) const;
    // The preview slide for the picked paragraphs, in the Edit screen's block
    // shape (DesignPreview draws it): { blocks, background, reference, slideCount }.
    Q_INVOKABLE QVariantMap preview(const QString &bookId, int chapter, const QVariantList &verses) const;
    // The picked paragraphs as show slides ({ title, background, blocks }) —
    // the chosen template split by the tab's own "table." options.
    Q_INVOKABLE QVariantList slides(const QString &bookId, int chapter, const QVariantList &verses) const;
    // The same, but ONE GROUP PER PARAGRAPH — [{ number, slides }] — for a show that represents every read piece on
    // its own slides. The sermon and the template are read ONCE for the whole selection: building such a show by
    // calling slides() once per paragraph re-read the whole sermon (a full chapter copy plus four library lookups)
    // and re-cut the template for each paragraph of the read.
    Q_INVOKABLE QVariantList slidesEach(const QString &bookId, int chapter, const QVariantList &verses) const;

    Q_INVOKABLE QString templateId() const;
    Q_INVOKABLE QString defaultTemplateId() const;
    Q_INVOKABLE QString templateName(const QString &id) const;
    Q_INVOKABLE QVariantList templates() const;
    Q_INVOKABLE bool templateHasValues(const QString &id) const;
    Q_INVOKABLE void setTemplate(const QString &id) const;

    // "New sermon": asks for a .txt/.pdf and imports it through the engine.
    // Returns true when a sermon landed in the library.
    Q_INVOKABLE bool newSermon();

    void shutdownIndexing();

    // ---- User data (the ScriptureService calls, the shared pane's drawer) ----
    Q_INVOKABLE bool setNote(const QString &reference, const QString &text);
    Q_INVOKABLE QString note(const QString &reference) const;
    Q_INVOKABLE QVariantList notes() const;
    Q_INVOKABLE bool setHighlighted(const QString &reference, bool on);
    Q_INVOKABLE bool isHighlighted(const QString &reference) const;
    Q_INVOKABLE QVariantList highlights() const;
    // The Highlights section: the marked paragraphs, paragraphs in a row as ONE entry, in library order:
    // [{ key, bookId, chapter, number, verseEnd, citation, text, highlight: true }].
    Q_INVOKABLE QVariantList highlightRows() const;
    // Id-shaped reads (no reference synthesis in QML): the ONE batched call the rows read —
    // { "5": { highlight: true, note: "..." } }. (It replaced isVerseHighlighted / verseNote, which
    // asked the same two questions one paragraph at a time — a whole-library sweep for each row.)
    Q_INVOKABLE QVariantMap chapterUserData(const QString &bookId, int chapter) const;

    Q_INVOKABLE bool newSermonFolder();   // gui-ok: a modal native picker parks the interface thread on PURPOSE — the user is looking at the dialog, and its own event loop keeps the window painting; the work after the pick (import, scan, copy) already runs off the interface thread
    Q_INVOKABLE bool importSermonFolder(const QString &root);
    Q_PROPERTY(bool importing READ importing NOTIFY importingChanged)
    bool importing() const { return importing_; }
    Q_PROPERTY(QVariantMap progress READ progress NOTIFY progressChanged)
    QVariantMap progress() const { return progress_; }

signals:
    void importingChanged();
    void progressChanged();
    void changed();
    // searchAsync's answer: token matches the request, rows are the hits
    // (search()'s shape). Stale tokens never emit.
    void searchResultsReady(int token, const QVariantList &rows);
    void chapterReady(int token, const QString &bookId, int chapter, const QVariantList &rows);
    void previewChapterReady(int token, const QString &bookId, int chapter, const QVariantList &rows);
    void userDataChanged();
    // A GO-LIVE's own changes, apart from userDataChanged so they refresh only what they move: a sermon
    // used (History / Frequently used order; the rail's counts only when `newEntry`), and the paragraphs
    // read or switched in History (History's read labels and switches).
    void usesChanged(bool newEntry);
    void readsChanged();

private:
    std::atomic<int> latestSearchToken_{0};   // searchAsync: only the newest emits
    std::atomic<int> latestChapterToken_{0};  // chapterAsync: only the newest emits
    std::atomic<int> latestPreviewToken_{0};  // previewChapterAsync: latest hovered row wins
    explicit TheTableService(QObject *parent = nullptr);

    SlideBuilder::ChapterKey chapterKey(const QString &bookId, int chapter) const;
    // `forOutput`: see ScriptureService::warmFor.
    std::optional<SlideBuilder::WarmSlides> warmFor(const QString &bookId, int chapter, int number, bool forOutput = false) const;
    mutable bool warmServeLogged_ = false;
    mutable bool warmMissLogged_ = false;

    // The sermon on screen and the key its split was cut with — see ScriptureService's
    // own pair (the same contract and the same guard).
    QString cutBookId_;
    int cutChapter_ = 0;
    int cutToken_ = 0;
    std::optional<SlideBuilder::ChapterKey> cutKey_;
    bool cutStale_ = false;
    void libraryMoved();

    void loadLibrary();
    QVariantMap documentFromEngine() const;
    void startIndexing();
    void indexPassDone();

    // The reader's record — History / Favourite / Frequently used — is the SHARED helper
    // (ReaderRecord), told this tab's own file and the one thing only this tab knows: the
    // walk its keys are cited from. Read and write live there (see it for the worker
    // rules); `mutable` because every reader of the record is a const query.
    void prepareSermonRecord() const;                 // one read of the file + the walk
    const QVariantList &sermonRows() const;           // the walk, built once per library version
    QVariantList buildSermonRows() const;
    mutable ReaderRecord record_;

    // THIS TAB'S OWN state in that same file, under its own key ("parts"): the starred
    // pieces. The record carries them verbatim; only this tab knows what they mean.
    void adoptSermonParts();                          // the file's pieces, on the first read
    void saveSermonParts() const;
    QVariantList partRows() const;                    // each cited from its sermon's row
    mutable QVariantList favouriteParts_;             // newest first

    // ...and what went ON AIR, per sermon: the shared ReadLog (ReadLog.h) keeps the runs under "read"
    // and the ones switched off again under "readOff", in this same file.
    mutable ReadLog reads_{record_};
    mutable SearchLog searches_{record_};   // what was searched for (SearchLog.h)

    void *library_ = nullptr;   // bps::library::TheTableLibrary* (void* keeps the engine header out of QML builds)
    std::shared_ptr<void> libraryOwner_;
    bool loadStarted_ = false;
    bool loadFailed_ = false;
    bool loading_ = false;
    bool importing_ = false;
    QVariantMap progress_;

    bps::QtThread indexWorker_;
    std::atomic<bool> indexCancel_{false};   // shutdownIndexing: end the walk between documents
    std::atomic<bool> indexReindex_{false};  // a startIndexing() arrived while a pass ran
};