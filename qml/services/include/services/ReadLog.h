#pragma once

#include "services/FavouriteParts.h"
#include "services/ReaderRecord.h"

#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QList>
#include <QSet>
#include <QString>
#include <QVariantList>
#include <QVariantMap>

#include <algorithm>
#include <utility>

// WHAT WENT ON AIR, per sermon or chapter — ONE implementation for every reading tab (The Table's
// paragraphs, Scripture's verses).
//
// A tab's reader record (ReaderRecord, its own file) carries two things under the tab's extra keys:
//   "read"    — the runs the reader has put on air, per unit ("Y1947:2" -> [[1,1],[15,16],[23,30]]),
//               folded by readparts (FavouriteParts.h): a stretch is one run, adjacent picks merge;
//   "readOff" — the read numbers the reader switched OFF again (History's switches): they stay read,
//               they just do not go into a push or a show built from the reads.
// The tab keys its units its own way and owns the signal it re-publishes on; everything else is here.
class ReadLog
{
public:
    explicit ReadLog(ReaderRecord &record) : record_(record) {}

    // The record's file landed (call from the record's `loaded` hook): reads only ever add, so a unit
    // in both places keeps the union, and a switch flipped during the read is not lost.
    void adopt()
    {
        readparts::adopt(runs_, record_.extra(QStringLiteral("read")).toObject());
        const QJsonObject stored = record_.extra(QStringLiteral("readOff")).toObject();
        for (auto it = stored.constBegin(); it != stored.constEnd(); ++it) {
            QSet<int> excluded = off_.value(it.key());
            for (const QJsonValue &v : it.value().toArray())
                excluded.insert(v.toInt());
            if (!excluded.isEmpty())
                off_.insert(it.key(), excluded);
        }
    }

    // A pick, a walk step, a whole stretch — the same call. Answers true when the record CHANGED (and
    // was written); reading back over ground already covered writes nothing.
    bool note(const QString &unit, const QVariantList &numbers)
    {
        if (unit.isEmpty() || numbers.isEmpty())
            return false;
        record_.load();
        const QVariantList before = runs_.value(unit);
        const QVariantList after = readparts::added(before, numbers);
        if (after == before)
            return false;
        runs_.insert(unit, after);
        record_.setExtra(QStringLiteral("read"), readparts::toJson(runs_));
        record_.save();
        return true;
    }

    // [{ first, last, count, label, included, includedCount, excludedCount }], ascending. Per number, not
    // per run: a 23-30 run with 25 switched off is neither fully in nor fully out.
    QVariantList rows(const QString &unit) const
    {
        const QSet<int> excluded = off_.value(unit);
        QVariantList rows = readparts::rows(runs_.value(unit));
        for (QVariant &v : rows) {
            QVariantMap row = v.toMap();
            const int first = row.value(QStringLiteral("first")).toInt();
            const int last = row.value(QStringLiteral("last")).toInt();
            int includedCount = 0;
            for (int n = first; n <= last; ++n)
                if (!excluded.contains(n))
                    ++includedCount;
            row.insert(QStringLiteral("included"), includedCount == (last - first + 1));
            row.insert(QStringLiteral("includedCount"), includedCount);
            row.insert(QStringLiteral("excludedCount"), (last - first + 1) - includedCount);
            v = row;
        }
        return rows;
    }

    // The read runs with the switched-off numbers cut out of them: 23-30 with 25 off is 23-24 and
    // 26-30. The runs are merged and ascending already, so one pass per run is the whole job — no
    // per-number membership test against a growing list, and nothing to sort afterwards.
    QVariantList includedRuns(const QString &unit) const
    {
        const QSet<int> excluded = off_.value(unit);
        QVariantList out;
        for (const QVariant &v : runs_.value(unit)) {
            const QVariantList run = v.toList();
            if (run.size() < 2)
                continue;
            const int last = run.at(1).toInt();
            int start = 0;
            for (int n = qMax(run.at(0).toInt(), 1); n <= last; ++n) {
                if (!excluded.contains(n)) {
                    if (start == 0)
                        start = n;
                    continue;
                }
                if (start > 0) {
                    out.append(QVariant(QVariantList{start, n - 1}));
                    start = 0;
                }
            }
            if (start > 0)
                out.append(QVariant(QVariantList{start, last}));
        }
        return out;
    }

    // The read numbers still switched on, ascending: one pass over the runs (merged and ascending already),
    // skipping the switched-off numbers as it goes — no intermediate run list (includedRuns) to unpack, no sort.
    QVariantList includedNumbers(const QString &unit) const
    {
        const QSet<int> excluded = off_.value(unit);
        QVariantList numbers;
        for (const QVariant &v : runs_.value(unit)) {
            const QVariantList run = v.toList();
            if (run.size() < 2)
                continue;
            const int last = run.at(1).toInt();
            for (int n = qMax(run.at(0).toInt(), 1); n <= last; ++n)
                if (!excluded.contains(n))
                    numbers.append(n);
        }
        return numbers;
    }

    // Every run, as the rail words it ("1, 15, 16, 23-30").
    QString label(const QString &unit) const { return readparts::label(runs_.value(unit)); }
    // Only the numbers still switched on, worded the same way — what a push names.
    QString includedLabel(const QString &unit) const { return readparts::label(includedRuns(unit)); }

    bool contains(const QString &unit, int number) const
    {
        return readparts::contains(runs_.value(unit), number);
    }

    // Switching a read number off does NOT erase the read — it only keeps it out of a push or a show.
    // Answers true when something CHANGED (and was written).
    bool setIncluded(const QString &unit, int number, bool on)
    {
        if (unit.isEmpty() || number <= 0)
            return false;
        record_.load();
        QSet<int> excluded = off_.value(unit);
        const bool wasExcluded = excluded.contains(number);
        if (on == !wasExcluded)
            return false;
        if (on)
            excluded.remove(number);
        else
            excluded.insert(number);
        if (excluded.isEmpty())
            off_.remove(unit);
        else
            off_.insert(unit, excluded);
        saveOff();
        return true;
    }

    bool isIncluded(const QString &unit, int number) const
    {
        return !off_.value(unit).contains(number);
    }

private:
    void saveOff()
    {
        QJsonObject out;
        for (auto it = off_.constBegin(); it != off_.constEnd(); ++it) {
            QJsonArray arr;
            for (int n : it.value())
                arr.append(n);
            if (!arr.isEmpty())
                out.insert(it.key(), arr);
        }
        record_.setExtra(QStringLiteral("readOff"), out);
        record_.save();
    }

    ReaderRecord &record_;
    QHash<QString, QVariantList> runs_;   // unit -> runs
    QHash<QString, QSet<int>> off_;       // unit -> read numbers switched off
};
