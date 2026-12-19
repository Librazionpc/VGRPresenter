#pragma once

#include "services/ReaderRecord.h"

#include <QDateTime>
#include <QJsonArray>
#include <QJsonObject>
#include <QList>
#include <QString>
#include <QVariantList>
#include <QVariantMap>

#include <algorithm>

// WHAT WAS SEARCHED FOR (the rail's Search History) — ONE implementation for both reading tabs, carried in the
// tab's own reader record (ReaderRecord) under "searches".
//
// One entry per set of words, whatever their capitals or spacing: searching them again moves the entry to the top
// with the new time. The newest kKeep are kept.
class SearchLog
{
public:
    static constexpr qsizetype kKeep = 300;

    explicit SearchLog(ReaderRecord &record) : record_(record) {}

    // The record's file landed (call from the record's `loaded` hook): what it held is added to what was searched
    // while it was being read.
    void adopt()
    {
        const QJsonArray stored = record_.extra(kKey()).toArray();
        for (const QJsonValue &v : stored) {
            const QJsonObject o = v.toObject();
            add(o.value(QStringLiteral("words")).toString(), static_cast<qint64>(o.value(QStringLiteral("at")).toDouble()));
        }
        trim();
        if (pending_)
            write();
    }

    // True when the list changed. Fewer than two letters is not a search.
    // `paused`: the reader only stopped typing for a moment. Words typed on (or back) from what such a pause saved
    // replace it, so half a word is not left behind; words that were already listed before are never taken off.
    bool note(const QString &words, qint64 nowMs, bool paused = false)
    {
        record_.load();
        const QString clean = words.simplified().left(200);
        if (clean.size() < 2)
            return false;
        const bool same = provisional_.compare(clean, Qt::CaseInsensitive) == 0;
        if (!same && !provisional_.isEmpty()
            && (clean.startsWith(provisional_, Qt::CaseInsensitive)
                || provisional_.startsWith(clean, Qt::CaseInsensitive))) {
            const qsizetype half = indexOf(provisional_);
            if (half >= 0)
                entries_.removeAt(half);
        }
        const bool isNew = indexOf(clean) < 0;
        provisional_ = paused && (isNew || same) ? clean : QString();
        if (!add(clean, nowMs))
            return false;
        trim();
        write();
        return true;
    }

    bool remove(const QString &key)
    {
        record_.load();
        const qsizetype at = indexOf(key);
        if (at < 0)
            return false;
        entries_.removeAt(at);
        write();
        return true;
    }

    // Newest first: { search, key, words, citation, usedAt } — the shape the rail's lists read.
    QVariantList rows() const
    {
        record_.load();
        QVariantList out;
        out.reserve(entries_.size());
        for (const Entry &e : entries_)
            out.append(QVariantMap{
                { QStringLiteral("search"), true },
                { QStringLiteral("key"), e.words.toLower() },
                { QStringLiteral("words"), e.words },
                { QStringLiteral("citation"), e.words },
                { QStringLiteral("usedAt"), static_cast<double>(e.at) },
            });
        return out;
    }

    int count() const
    {
        record_.load();
        return int(entries_.size());
    }

private:
    struct Entry {
        QString words;
        qint64 at = 0;
    };

    static QString kKey() { return QStringLiteral("searches"); }

    qsizetype indexOf(const QString &words) const
    {
        for (qsizetype i = 0; i < entries_.size(); ++i)
            if (entries_.at(i).words.compare(words, Qt::CaseInsensitive) == 0)
                return i;
        return -1;
    }

    // Kept newest first. An older time for words already there changes nothing.
    bool add(const QString &words, qint64 at)
    {
        const QString clean = words.simplified().left(200);
        if (clean.size() < 2)
            return false;
        const qsizetype had = indexOf(clean);
        if (had >= 0) {
            if (entries_.at(had).at >= at)
                return false;
            entries_.removeAt(had);
        }
        const auto after = std::find_if(entries_.cbegin(), entries_.cend(),
                                        [at](const Entry &e) { return e.at <= at; });
        entries_.insert(after - entries_.cbegin(), Entry{ clean, at });
        return true;
    }

    void trim()
    {
        if (entries_.size() > kKeep)
            entries_.resize(kKeep);
    }

    void write()
    {
        // Until the file is read, its own list must not be replaced by this run's: adopt() merges, then writes.
        if (!record_.loaded()) {
            pending_ = true;
            return;
        }
        pending_ = false;
        QJsonArray out;
        for (const Entry &e : entries_)
            out.append(QJsonObject{ { QStringLiteral("words"), e.words }, { QStringLiteral("at"), static_cast<double>(e.at) } });
        record_.setExtra(kKey(), out);
        record_.save();
    }

    ReaderRecord &record_;
    QList<Entry> entries_;
    QString provisional_;   // newly listed by a pause in typing (see note)
    bool pending_ = false;
};
