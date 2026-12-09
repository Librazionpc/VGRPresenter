#pragma once

#include <QByteArray>
#include <QHash>
#include <QJsonValue>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

#include <functional>

// ONE READER'S RECORD, shared by the two tabs that keep one — The Table and Scripture.
//
// A tab remembers three things about the reader: the passages they starred, the ones
// they opened or put on air, and how often they used each. The FILE is each tab's own
// (`the_table_reader.json`, `scripture_reader.json` under UserDataDir), so the storage
// stays separate: neither tab can overwrite the other's. The logic is the same, so it
// lives here once:
//
//   * load()   — one read of the file, on the shared EngineWorker (never the interface
//                thread: the rail's lists and badges are QML bindings), answered back on
//                this thread through `loaded` once and `changed` every time.
//   * save()   — serialized in memory, written atomically on that same FIFO worker, so
//                two clicks land in the order they happened.
//   * rows()   — the rows the record's keys are cited against, built once per SOURCE
//                (whatever a tab's citations hang off: The Table's library, Scripture's
//                open Bible) with a by-key index, and cut fresh whenever the source moves.
//   * recent() / favourite() / frequent() — the three lists, cut from those rows, so a
//                badge count is always the length of the list it labels.
//
// The owner supplies the row building (only it knows how to cite a passage: a sermon
// row, a chapter row) and names each row with a "key" field on the map; everything else
// is here. Keys are the owner's own ("JHN:3"), and a key the rows cannot cite is simply
// not in them — which is what keeps a stale entry from badging or listing.
//
// What is the OWNER's alone (The Table's starred paragraphs) rides along untouched in
// `extra()` — written under its own top-level keys, handed back verbatim.

class ReaderRecord : public QObject
{
public:
    using Changed = std::function<void()>;        // re-publish (lists landed / moved)
    using RowBuilder = std::function<QVariantList()>;

    explicit ReaderRecord(QObject *parent = nullptr);

    // The file this record lives in, and what to tell the owner on this thread: `changed`
    // after the first read lands, a star flips or a use is noted; `loaded` once, just
    // before that first `changed` (the owner folds its own extra state in there).
    void attach(QObject *owner, const QString &fileName, Changed changed, Changed loaded = Changed());
    bool attached() const { return !fileName_.isEmpty(); }
    // A USE is told apart from every other change: it happens on EVERY go-live, and all it moves is the
    // History / Frequently used order — the stars, the notes and (unless the key is new to the record) the
    // rail's counts stay as they were. With this set, noteUsed calls it instead of `changed`;
    // `newEntry` is true when the key had never been used (only then do the counts move).
    using Used = std::function<void(bool newEntry)>;
    void onUsed(Used used) { used_ = std::move(used); }

    // At most one read, ever. Safe to call from any query; a read asked for before the
    // engine is up is not remembered as done, so the next ask tries again.
    void load() const;
    bool loaded() const { return loaded_; }

    // ---- favourites: keys, most recently starred first ----
    const QStringList &favourites() const { return favourites_; }
    bool isFavourite(const QString &key) const;
    // Flips one star. False only for an empty key; a flip that changes nothing writes
    // nothing and does not re-publish.
    bool setFavourite(const QString &key, bool on);

    // ---- usage ----
    void noteUsed(const QString &key, qint64 nowMs);
    // Every key the record knows (starred, or used at least once), each once — what a tab
    // that cites only the record's own passages builds its rows from.
    QStringList keys() const;
    int uses(const QString &key) const { return uses_.value(key); }
    qint64 lastUsed(const QString &key) const { return lastUsed_.value(key); }

    // ---- the rows, and the lists cut from them ----
    // Built once per source, then cached; the caller checks its own readiness first (a
    // tab with no library / no open Bible asks with nothing to cite, and an empty answer
    // is then the answer).
    const QVariantList &rows(const QString &source, const RowBuilder &build) const;
    const QHash<QString, QVariantMap> &rowsByKey() const { return byKey_; }
    // The corpus moved (the library reloaded, another Bible opened): forget the rows.
    void invalidateRows() const;
    void invalidateLists() const;
    // `key` was just used or (un)starred: re-cut the lists, and the rows too if they lack it.
    void refreshFor(const QString &key) const;

    const QVariantList &recent() const;      // newest use first
    const QVariantList &favourite() const;   // the starred ones, in star order
    const QVariantList &frequent() const;    // most used first
    // (Every row of recent() carries its own "usedAt" stamp — when it was last used — so a tab can
    // group and filter History by day.)
    // One row of the current walk by its key, with "usedAt"; empty when the key cannot be cited.
    QVariantMap rowWithUse(const QString &key) const;

    // ---- the owner's own state, carried in the same file ----
    // Set a key before save(); `extra(key)` answers with what the file held (the owner's
    // in-memory value wins when the read lands, exactly as for favourites and usage).
    void setExtra(const QString &key, const QJsonValue &value);
    QJsonValue extra(const QString &key) const { return extra_.value(key); }
    // Writes the record out. Before the first read has landed (or the engine is not up) it
    // writes nothing — an unread record saved over the file would empty it — and remembers
    // the change, which adopt() then writes: a click made during the first frames is kept.
    void save() const;

private:
    void adopt(const QByteArray &body);
    void ensureLists() const;

    QPointer<QObject> owner_;
    QString fileName_;
    Changed changed_;
    Changed loadedHook_;
    Used used_;

    mutable bool requested_ = false;
    mutable bool loaded_ = false;
    mutable bool savePending_ = false;   // changed before the file was read: write after the merge
    mutable QStringList favourites_;
    mutable QHash<QString, int> uses_;
    mutable QHash<QString, qint64> lastUsed_;
    mutable QHash<QString, qint64> favouriteAt_;   // when each favourite was starred (the Favourite list's day filter)
    mutable QHash<QString, QJsonValue> extra_;

    mutable QString rowsSource_;
    mutable bool rowsValid_ = false;
    // Rows built before the file was read cannot be trusted: a tab that cites only the
    // record's own keys had almost none to cite yet (see adopt).
    mutable bool rowsBeforeLoad_ = false;
    mutable QVariantList rows_;
    mutable QHash<QString, QVariantMap> byKey_;

    mutable bool listsValid_ = false;
    mutable QVariantList recent_;
    mutable QVariantList favourite_;
    mutable QVariantList frequent_;
};
