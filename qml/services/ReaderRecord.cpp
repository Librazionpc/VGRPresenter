#include "services/ReaderRecord.h"

#include "platform/PlatformAccessor.hpp"
#include "services/EngineBridge.h"
#include "services/EngineWorker.h"

#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSet>

#include <algorithm>
#include <string>
#include <utility>
#include <vector>

namespace {

// The record's file under the platform's user-data directory.
std::string recordPath(const QString &fileName)
{
    auto &platform = bps::platform::PlatformAccessor::Get();
    return platform.Filesystem().Join(platform.Paths().UserDataDir(), fileName.toStdString());
}

const QString kFavouritesKey = QStringLiteral("favourites");
const QString kUsageKey = QStringLiteral("usage");
const QString kFavouriteAtKey = QStringLiteral("favouriteAt");   // key -> when it was starred (epoch ms)

} // namespace

ReaderRecord::ReaderRecord(QObject *parent) : QObject(parent) {}

void ReaderRecord::attach(QObject *owner, const QString &fileName, Changed changed, Changed loaded)
{
    owner_ = owner;
    fileName_ = fileName;
    changed_ = std::move(changed);
    loadedHook_ = std::move(loaded);
}

// ASKED FOR ONCE, READ ON THE WORKER. The rail's lists and badges are QML bindings, so
// the read must never come from the interface thread (that parks the GUI); the worker
// answers through adopt() on the interface thread.
void ReaderRecord::load() const
{
    if (loaded_ || requested_ || !owner_ || fileName_.isEmpty()
            || !EngineBridge::instance().booted())
        return;
    requested_ = true;
    QPointer<ReaderRecord> self(const_cast<ReaderRecord *>(this));
    const QString file = fileName_;
    vgr::EngineWorker::instance().runOffThread([self, file]() {
        std::string body;
        const auto read = bps::platform::PlatformAccessor::Get().Filesystem().ReadText(recordPath(file));
        if (read.ok())
            body = read.value();   // a missing file is a first run, not a failure
        if (!self)
            return;   // shutting down: nothing to publish to
        vgr::EngineWorker::onInterfaceThread(self.data(), [self, body]() {
            if (self)
                self->adopt(QByteArray::fromStdString(body));
        });
    });
}

// Interface thread. Anything the record already holds (a click that landed while the read
// was in flight) is kept: the file only fills in what this run does not know yet.
void ReaderRecord::adopt(const QByteArray &body)
{
    loaded_ = true;
    requested_ = false;
    invalidateLists();   // a list cut before the record landed was cut from an empty one
    const QJsonDocument doc = QJsonDocument::fromJson(body);
    if (doc.isObject()) {
        const QJsonObject obj = doc.object();
        for (const QJsonValue &v : obj.value(kFavouritesKey).toArray()) {
            const QString key = v.toString();
            if (!key.isEmpty() && !favourites_.contains(key))
                favourites_.append(key);
        }
        // When each was starred (a star made before this was kept has none: it is listed under "All dates" only).
        const QJsonObject starred = obj.value(kFavouriteAtKey).toObject();
        for (auto it = starred.constBegin(); it != starred.constEnd(); ++it)
            if (!favouriteAt_.contains(it.key()))
                favouriteAt_.insert(it.key(), static_cast<qint64>(it.value().toDouble()));
        const QJsonObject use = obj.value(kUsageKey).toObject();
        for (auto it = use.constBegin(); it != use.constEnd(); ++it) {
            if (uses_.contains(it.key()))
                continue;
            const QJsonObject rec = it.value().toObject();
            uses_.insert(it.key(), rec.value(QStringLiteral("uses")).toInt());
            lastUsed_.insert(it.key(),
                             static_cast<qint64>(rec.value(QStringLiteral("last")).toDouble()));
        }
        // Everything else in the file is the owner's own (its `extra`), unless this run
        // already wrote that key — its in-memory state is newer.
        for (auto it = obj.constBegin(); it != obj.constEnd(); ++it) {
            if (it.key() == kFavouritesKey || it.key() == kUsageKey || it.key() == kFavouriteAtKey
                    || extra_.contains(it.key()))
                continue;
            extra_.insert(it.key(), it.value());
        }
    }
    // A walk built before the file was read had only what this run already knew to cite;
    // for a tab whose rows ARE the record's keys that is nearly nothing.
    if (rowsBeforeLoad_)
        invalidateRows();
    if (loadedHook_)
        loadedHook_();        // the owner folds its own part in first, so it is written too
    if (savePending_) {
        savePending_ = false;
        save();               // a click that landed while the file was being read
    }
    if (changed_)
        changed_();
}

// Serialized HERE (it is only the in-memory record) and written on the worker; the worker
// is one FIFO queue, so a click followed by another click lands in that order.
void ReaderRecord::save() const
{
    if (fileName_.isEmpty())
        return;
    if (!loaded_ || !EngineBridge::instance().booted()) {
        // Nothing read yet: saving would overwrite the file with an empty record. The change
        // is remembered and adopt() writes it once the merge has happened.
        savePending_ = true;
        return;
    }
    savePending_ = false;
    // SERIALISED ON THE WORKER. The record is the tab's whole history — every starred piece, every use,
    // every read run — and building that JSON here charged each star, note and read step for all of it on
    // the interface thread. The state is copied instead (Qt's implicit sharing keeps the copy cheap until
    // one side writes), and the worker builds the document and writes it; the worker is one FIFO queue, so
    // the writes still land in the order the calls were made.
    const QStringList favourites = favourites_;
    const QHash<QString, int> uses = uses_;
    const QHash<QString, qint64> lastUsed = lastUsed_;
    const QHash<QString, qint64> favouriteAt = favouriteAt_;
    const QHash<QString, QJsonValue> extra = extra_;
    const QString file = fileName_;
    vgr::EngineWorker::instance().runOffThread([favourites, uses, lastUsed, favouriteAt, extra, file]() {
        QJsonArray fav;
        for (const QString &key : favourites)
            fav.append(key);
        QJsonObject use;
        for (auto it = uses.constBegin(); it != uses.constEnd(); ++it) {
            QJsonObject rec;
            rec.insert(QStringLiteral("uses"), it.value());
            rec.insert(QStringLiteral("last"), static_cast<double>(lastUsed.value(it.key())));
            use.insert(it.key(), rec);
        }
        QJsonObject doc;
        for (auto it = extra.constBegin(); it != extra.constEnd(); ++it)
            doc.insert(it.key(), it.value());
        doc.insert(kFavouritesKey, fav);
        doc.insert(kUsageKey, use);
        QJsonObject starred;
        for (auto it = favouriteAt.constBegin(); it != favouriteAt.constEnd(); ++it)
            if (favourites.contains(it.key()))
                starred.insert(it.key(), static_cast<double>(it.value()));
        doc.insert(kFavouriteAtKey, starred);
        const QByteArray body = QJsonDocument(doc).toJson(QJsonDocument::Compact);
        const std::string payload(body.constData(), static_cast<size_t>(body.size()));
        (void)bps::platform::PlatformAccessor::Get().Filesystem().WriteAtomic(recordPath(file), payload);
    });
}

bool ReaderRecord::isFavourite(const QString &key) const
{
    load();
    return !key.isEmpty() && favourites_.contains(key);
}

bool ReaderRecord::setFavourite(const QString &key, bool on)
{
    if (key.isEmpty())
        return false;
    load();
    const int at = favourites_.indexOf(key);
    if (on && at < 0) {
        favourites_.prepend(key);
        favouriteAt_.insert(key, QDateTime::currentMSecsSinceEpoch());   // the Favourite list files it by this day
    } else if (!on && at >= 0) {
        favourites_.removeAt(at);
        favouriteAt_.remove(key);
    } else {
        return true;   // already this way: nothing to write
    }
    refreshFor(key);
    save();
    if (changed_)
        changed_();
    return true;
}

void ReaderRecord::noteUsed(const QString &key, qint64 nowMs)
{
    if (key.isEmpty())
        return;
    load();
    const bool newEntry = !uses_.contains(key) && !lastUsed_.contains(key);
    uses_.insert(key, uses_.value(key) + 1);
    lastUsed_.insert(key, nowMs);
    refreshFor(key);
    save();
    if (used_)
        used_(newEntry);
    else if (changed_)
        changed_();
}

QStringList ReaderRecord::keys() const
{
    QStringList out = favourites_;
    // One membership set for both walks: the list used to be scanned again for every key, which is
    // quadratic on a record that names a thousand passages.
    QSet<QString> seen;
    seen.reserve(favourites_.size() + uses_.size() + lastUsed_.size());
    for (const QString &key : std::as_const(favourites_))
        seen.insert(key);
    const auto add = [&out, &seen](const QString &key) {
        if (seen.contains(key))
            return;
        seen.insert(key);
        out.append(key);
    };
    for (auto it = uses_.constBegin(); it != uses_.constEnd(); ++it)
        add(it.key());
    for (auto it = lastUsed_.constBegin(); it != lastUsed_.constEnd(); ++it)
        add(it.key());
    return out;
}

// THE ROWS THE RECORD IS SHOWN AGAINST, built once per source. The caller has already
// decided it has something to cite; an empty answer from the builder is then the answer.
const QVariantList &ReaderRecord::rows(const QString &source, const RowBuilder &build) const
{
    if (rowsValid_ && rowsSource_ == source)
        return rows_;
    rows_.clear();
    byKey_.clear();
    if (build)
        rows_ = build();
    for (const QVariant &v : rows_) {
        const QVariantMap row = v.toMap();
        byKey_.insert(row.value(QStringLiteral("key")).toString(), row);
    }
    rowsSource_ = source;
    rowsValid_ = true;
    rowsBeforeLoad_ = !loaded_;
    invalidateLists();   // the old lists name rows that no longer exist
    return rows_;
}

void ReaderRecord::invalidateRows() const
{
    rowsValid_ = false;
    rowsSource_.clear();
    rows_.clear();
    byKey_.clear();
    invalidateLists();
}

// The lists are cut from the rows, so a passage the rows do not hold yet (one never used or
// starred before, for a tab whose rows are the record's own keys) needs the rows built again —
// or it is saved but not listed until the next launch.
void ReaderRecord::refreshFor(const QString &key) const
{
    if (byKey_.contains(key))
        invalidateLists();
    else
        invalidateRows();
}

void ReaderRecord::invalidateLists() const
{
    listsValid_ = false;
    recent_.clear();
    favourite_.clear();
    frequent_.clear();
}

// The three lists, cut from the SAME rows the pane draws — so a record naming a passage
// its tab can no longer cite can neither badge nor list it, and each count is simply the
// length of its list. Built once per walk (or per record change), not per refresh.
void ReaderRecord::ensureLists() const
{
    if (listsValid_)
        return;
    recent_.clear();
    favourite_.clear();
    frequent_.clear();

    // Ranked by the row's index, so two entries with the same stamp keep a stable order
    // instead of shuffling on every rebuild.
    struct Ranked {
        int at;
        int uses;
        qint64 last;
    };
    std::vector<Ranked> recent;
    std::vector<Ranked> frequent;
    recent.reserve(static_cast<size_t>(lastUsed_.size()));
    frequent.reserve(static_cast<size_t>(uses_.size()));
    for (int i = 0; i < static_cast<int>(rows_.size()); ++i) {
        const QString key = rows_.at(i).toMap().value(QStringLiteral("key")).toString();
        const bool used = lastUsed_.contains(key);
        const int uses = uses_.value(key);
        if (used)
            recent.push_back({ i, uses, lastUsed_.value(key) });
        if (uses > 0)
            frequent.push_back({ i, uses, lastUsed_.value(key) });
    }
    std::sort(recent.begin(), recent.end(), [](const Ranked &a, const Ranked &b) {
        return a.last != b.last ? a.last > b.last : a.at < b.at;
    });
    std::sort(frequent.begin(), frequent.end(), [](const Ranked &a, const Ranked &b) {
        if (a.uses != b.uses)
            return a.uses > b.uses;
        return a.last != b.last ? a.last > b.last : a.at < b.at;
    });
    // History rows carry WHEN they were last used, so a tab can group and filter them by day.
    for (const Ranked &r : recent) {
        QVariantMap row = rows_.at(r.at).toMap();
        row.insert(QStringLiteral("usedAt"), r.last);
        recent_.append(row);
    }
    // ...and so do Frequently used (by when last used) and Favourite (by when starred; 0 = before that was kept).
    for (const Ranked &r : frequent) {
        QVariantMap row = rows_.at(r.at).toMap();
        row.insert(QStringLiteral("usedAt"), r.last);
        frequent_.append(row);
    }
    for (const QString &key : favourites_) {
        const auto it = byKey_.constFind(key);
        if (it != byKey_.constEnd()) {
            QVariantMap row = it.value();
            row.insert(QStringLiteral("starredAt"), favouriteAt_.value(key, 0));
            favourite_.append(row);
        }
    }
    listsValid_ = true;
}

const QVariantList &ReaderRecord::recent() const
{
    ensureLists();
    return recent_;
}

const QVariantList &ReaderRecord::favourite() const
{
    ensureLists();
    return favourite_;
}

const QVariantList &ReaderRecord::frequent() const
{
    ensureLists();
    return frequent_;
}

QVariantMap ReaderRecord::rowWithUse(const QString &key) const
{
    ensureLists();
    QVariantMap row = byKey_.value(key);
    if (!row.isEmpty())
        row.insert(QStringLiteral("usedAt"), lastUsed_.value(key));
    return row;
}

void ReaderRecord::setExtra(const QString &key, const QJsonValue &value)
{
    if (key.isEmpty())
        return;
    extra_.insert(key, value);
}
