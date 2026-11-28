#pragma once

#include <QDateTime>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QPair>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QVector>

#include <algorithm>
#include <utility>

// FAVOURITE PARAGRAPHS, ONE IMPLEMENTATION for every reading tab (The Table, Scripture).
//
// A favourite paragraph is one picked piece — the paragraph (or verse), or the sub-paragraph a
// long one is cut into (`partIndex` > 0) — remembered with the words-per-slide it was cut at and
// the start of its own text, so opening it from the Favourite section puts back exactly that
// piece without searching for it again. Each tab keeps the list in its own reader record (its own
// file) and uses these helpers to read, change and write it, so the two cannot drift apart.
//
// A stored part: { key, bookId, chapter, number, partIndex, words, text }.
//   key = "<unitKey>:<number>:<partIndex>", where unitKey names the sermon or chapter the tab
//   already keys its record by ("Y1947:2", "JHN:3").
namespace favparts {

inline QString key(const QString &unitKey, int number, int partIndex)
{
    return unitKey + QLatin1Char(':') + QString::number(number) + QLatin1Char(':')
           + QString::number(partIndex);
}

// "2" for a whole paragraph, "2-1" for its first sub-paragraph (what the rows are numbered with).
inline QString label(int number, int partIndex)
{
    return QString::number(number)
           + (partIndex > 0 ? QLatin1Char('-') + QString::number(partIndex) : QString());
}

inline int indexOf(const QVariantList &parts, const QString &partKey)
{
    for (int i = 0; i < parts.size(); ++i)
        if (parts.at(i).toMap().value(QStringLiteral("key")).toString() == partKey)
            return i;
    return -1;
}

// Star (on) or un-star (!on) one piece, newest first. Returns true when the list CHANGED, so the
// caller writes its record only then.
inline bool set(QVariantList &parts, const QString &unitKey, const QString &bookId, int chapter,
                int number, int partIndex, int words, const QString &text, bool on)
{
    const QString partKey = key(unitKey, number, partIndex);
    const int at = indexOf(parts, partKey);
    if (on && at < 0) {
        QVariantMap part;
        part.insert(QStringLiteral("key"), partKey);
        part.insert(QStringLiteral("bookId"), bookId);
        part.insert(QStringLiteral("chapter"), chapter);
        part.insert(QStringLiteral("number"), number);
        part.insert(QStringLiteral("partIndex"), partIndex);
        part.insert(QStringLiteral("words"), words);
        // Enough of the piece to find it again by its words, not the whole paragraph.
        part.insert(QStringLiteral("text"), text.simplified().left(200));
        // When it was starred: the Favourite list files it by this day (a star made before has none).
        part.insert(QStringLiteral("starredAt"), static_cast<double>(QDateTime::currentMSecsSinceEpoch()));
        parts.prepend(part);
        return true;
    }
    if (!on && at >= 0) {
        parts.removeAt(at);
        return true;
    }
    return false;
}

// Fold a stored array into the in-memory list: anything already there (a click that landed while
// the file was being read) is kept, the file only adds what this run does not know yet.
inline void adopt(QVariantList &parts, const QJsonArray &stored)
{
    for (const QJsonValue &v : stored) {
        const QJsonObject part = v.toObject();
        const QString partKey = part.value(QStringLiteral("key")).toString();
        if (!partKey.isEmpty() && indexOf(parts, partKey) < 0)
            parts.append(part.toVariantMap());
    }
}

inline QJsonArray toJson(const QVariantList &parts)
{
    QJsonArray out;
    for (const QVariant &part : parts)
        out.append(QJsonObject::fromVariantMap(part.toMap()));
    return out;
}

// A stored part as a LIST row: the part plus its label and a citation made from the unit's own
// citation ("59-0409 - Mary s Belief 2 · ¶2-1", "John 3 · ¶16").
inline QVariantMap row(QVariantMap part, const QString &unitCitation)
{
    const QString piece = label(part.value(QStringLiteral("number")).toInt(),
                                part.value(QStringLiteral("partIndex")).toInt());
    part.insert(QStringLiteral("label"), piece);
    part.insert(QStringLiteral("citation"), unitCitation + QStringLiteral(" · ¶") + piece);
    return part;
}

} // namespace favparts

// READ PARAGRAPHS, ONE IMPLEMENTATION for every reading tab (The Table now, Scripture if it
// wants the same for verses).
//
// What the reader has actually been through in a book, paragraph by paragraph. Both ways a
// reader covers a sermon cost almost nothing here: straight through 23–30 is ONE run, a jumpy
// read is "1, 15, 16" — and two runs that meet merge (reading 15 and then 16 is 15-16), so
// going back over ground already read never grows the record.
//
// A stored run is [first, last]; a single paragraph is [n, n]. The runs live per book under
// the tab's own extra key in its reader record ("Y1947:2" -> [[1,1],[15,16],[23,30]]): the
// record carries them verbatim, the helpers here give them meaning.
namespace readparts {

// Sort and merge loose [first, last] pairs into the runs the tabs store: one sort, one
// merge pass, whatever the input. THE one primitive the rest are written on.
inline QVariantList mergedFrom(QVector<QPair<int, int>> all)
{
    std::sort(all.begin(), all.end(),
              [](const QPair<int, int> &x, const QPair<int, int> &y) { return x.first < y.first; });
    QVariantList out;
    out.reserve(all.size());
    for (const QPair<int, int> &run : std::as_const(all)) {
        if (!out.isEmpty()) {
            QVariantList back = out.last().toList();
            if (run.first <= back.at(1).toInt() + 1) {
                if (run.second > back.at(1).toInt()) {
                    back[1] = run.second;
                    out.last() = back;
                }
                continue;
            }
        }
        // A run goes in as ONE element. (QList::append(QList) would splice its two numbers in flat, and
        // every run read back would then be a bare number — "read" saved as {} and History listing nothing.)
        out.append(QVariant(QVariantList{run.first, run.second}));
    }
    return out;
}

// Every run in `runs`, plus [first, last] when first > 0, sorted and merged (touching runs
// become one).
inline QVariantList folded(const QVariantList &runs, int first = 0, int last = 0)
{
    QVector<QPair<int, int>> all;
    all.reserve(runs.size() + 1);
    for (const QVariant &v : runs) {
        const QVariantList run = v.toList();
        if (run.size() < 2)
            continue;
        const int a = run.at(0).toInt();
        if (a > 0)
            all.append({a, qMax(run.at(1).toInt(), a)});
    }
    if (first > 0)
        all.append({first, last < first ? first : last});
    return mergedFrom(std::move(all));
}

// A whole paragraph, or a stretch the reader worked straight through (23, 30): one run.
inline QVariantList added(const QVariantList &runs, int first, int last)
{
    return folded(runs, first, last);
}

// A picked set of paragraphs (the pane's `selected`): sparse or progressive, same call —
// adjacent numbers meet in one run. ONE sort-and-merge for the whole pick: the numbers used to be
// folded in one at a time, which re-sorted and re-merged the entire list once per number (a
// 30-paragraph read paid for 30 of them, and `includedLabel` for a whole sermon paid for one pass
// per paragraph again).
inline QVariantList added(const QVariantList &runs, const QVariantList &numbers)
{
    QVector<QPair<int, int>> all;
    all.reserve(runs.size() + numbers.size());
    for (const QVariant &v : runs) {
        const QVariantList run = v.toList();
        if (run.size() < 2)
            continue;
        const int a = run.at(0).toInt();
        if (a > 0)
            all.append({a, qMax(run.at(1).toInt(), a)});
    }
    for (const QVariant &n : numbers) {
        const int number = n.toInt();
        if (number > 0)
            all.append({number, number});
    }
    return mergedFrom(std::move(all));
}

inline bool contains(const QVariantList &runs, int number)
{
    for (const QVariant &v : runs) {
        const QVariantList run = v.toList();
        if (run.size() >= 2 && number >= run.at(0).toInt() && number <= run.at(1).toInt())
            return true;
    }
    return false;
}

// How many paragraphs the runs cover (a run of 23–30 is 8, not 1).
inline int count(const QVariantList &runs)
{
    int total = 0;
    for (const QVariant &v : runs) {
        const QVariantList run = v.toList();
        if (run.size() >= 2 && run.at(1).toInt() >= run.at(0).toInt())
            total += run.at(1).toInt() - run.at(0).toInt() + 1;
    }
    return total;
}

// The runs as the rail words them: "1, 15-16, 23-30".
inline QString label(const QVariantList &runs)
{
    QStringList pieces;
    for (const QVariant &v : runs) {
        const QVariantList run = v.toList();
        if (run.size() < 2 || run.at(0).toInt() <= 0)
            continue;
        const int a = run.at(0).toInt();
        const int b = run.at(1).toInt();
        pieces.append(a == b ? QString::number(a) : QStringLiteral("%1-%2").arg(a).arg(b));
    }
    return pieces.join(QStringLiteral(", "));
}

// The runs as a list row's payload: [{ first, last, count, label }], so a row can draw a
// range without re-deriving it.
inline QVariantList rows(const QVariantList &runs)
{
    QVariantList out;
    for (const QVariant &v : runs) {
        const QVariantList run = v.toList();
        if (run.size() < 2 || run.at(0).toInt() <= 0)
            continue;
        QVariantMap row;
        row.insert(QStringLiteral("first"), run.at(0).toInt());
        row.insert(QStringLiteral("last"), run.at(1).toInt());
        row.insert(QStringLiteral("count"), run.at(1).toInt() - run.at(0).toInt() + 1);
        row.insert(QStringLiteral("label"), label(QVariantList{run}));
        out.append(row);
    }
    return out;
}

// The file's whole map: { "<bookKey>": [[1,1],[15,16],[23,30]], ... }.
inline QJsonObject toJson(const QHash<QString, QVariantList> &byBook)
{
    QJsonObject out;
    for (auto it = byBook.constBegin(); it != byBook.constEnd(); ++it) {
        QJsonArray book;
        for (const QVariant &v : it.value()) {
            const QVariantList run = v.toList();
            if (run.size() < 2)
                continue;
            QJsonArray pair;
            pair.append(run.at(0).toInt());
            pair.append(run.at(1).toInt());
            book.append(pair);
        }
        if (!book.isEmpty())
            out.insert(it.key(), book);
    }
    return out;
}

// Fold the file's map into the in-memory one: a book in both is the union of the two, so a
// pick that landed while the file was being read is kept along with everything the file had.
inline void adopt(QHash<QString, QVariantList> &byBook, const QJsonObject &stored)
{
    for (auto it = stored.constBegin(); it != stored.constEnd(); ++it) {
        QVariantList runs = byBook.value(it.key());
        for (const QJsonValue &v : it.value().toArray()) {
            const QJsonArray pair = v.toArray();
            if (pair.size() >= 2)
                runs = folded(runs, pair.at(0).toInt(), pair.at(1).toInt());
        }
        if (!runs.isEmpty())
            byBook.insert(it.key(), runs);
    }
}

} // namespace readparts
