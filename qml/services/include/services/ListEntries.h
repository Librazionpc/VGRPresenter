#pragma once

#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

#include <algorithm>

// THE RULES OF A LIST VARIABLE'S ENTRIES — pure functions on plain lists (Qt Core only), so the unit tests
// can hold them to their word without the service, its file or the engine. ListVariableService is the only
// owner of the stored lists and calls these; nothing else edits entries.
//
// An entry: { eid, source, key, bookId, chapter, label, parts, usedAt, on } — see ListVariableService.h.
namespace listvar {

// A source's History row as a list entry — the ONE shape every reading tab hands to a push.
inline QVariantMap entry(const QString &source, const QVariantMap &row, const QString &parts)
{
    QVariantMap e;
    e.insert(QStringLiteral("source"), source);
    e.insert(QStringLiteral("key"), row.value(QStringLiteral("key")));
    e.insert(QStringLiteral("bookId"), row.value(QStringLiteral("bookId")));
    e.insert(QStringLiteral("chapter"), row.value(QStringLiteral("chapter")));
    e.insert(QStringLiteral("label"), row.value(QStringLiteral("citation")));
    e.insert(QStringLiteral("parts"), parts);
    e.insert(QStringLiteral("usedAt"), row.value(QStringLiteral("usedAt")));
    return e;
}

// One entry's line as a slide draws it: "<label> [<parts>]" ("<label>" when no paragraphs are named).
inline QString lineFor(const QVariantMap &entry)
{
    const QString label = entry.value(QStringLiteral("label")).toString().trimmed();
    const QString parts = entry.value(QStringLiteral("parts")).toString().trimmed();
    return parts.isEmpty() ? label : label + QStringLiteral(" [") + parts + QLatin1Char(']');
}

// What a slide draws for a list: the entries that are ON, one line each, in list order.
inline QString text(const QVariantList &list)
{
    QStringList lines;
    for (const QVariant &v : list) {
        const QVariantMap e = v.toMap();
        if (!e.value(QStringLiteral("on"), true).toBool())
            continue;
        const QString line = lineFor(e);
        if (!line.isEmpty())
            lines.append(line);
    }
    return lines.join(QLatin1Char('\n'));
}

inline int indexOf(const QVariantList &list, const QString &eid)
{
    for (int i = 0; i < list.size(); ++i)
        if (list.at(i).toMap().value(QStringLiteral("eid")).toString() == eid)
            return i;
    return -1;
}

// A PUSH. Each incoming entry is keyed "<source>:<key>": a new one is added switched ON; one already there
// keeps ITS switch (a push never turns an entry back on) and takes the source's newer label / parts /
// usedAt. The list then sits in the order things were USED, oldest first (stable), so a sermon and a
// chapter pushed separately interleave by time. Answers how many entries were added or changed.
inline int merge(QVariantList &list, const QVariantList &incoming)
{
    int moved = 0;
    for (const QVariant &v : incoming) {
        QVariantMap e = v.toMap();
        const QString source = e.value(QStringLiteral("source")).toString();
        const QString key = e.value(QStringLiteral("key")).toString();
        if (source.isEmpty() || key.isEmpty())
            continue;
        const QString eid = source + QLatin1Char(':') + key;
        e.insert(QStringLiteral("eid"), eid);
        const int at = indexOf(list, eid);
        if (at < 0) {
            e.insert(QStringLiteral("on"), true);
            list.append(e);
            ++moved;
            continue;
        }
        const QVariantMap old = list.at(at).toMap();
        e.insert(QStringLiteral("on"), old.value(QStringLiteral("on"), true).toBool());
        if (e != old) {
            list[at] = e;
            ++moved;
        }
    }
    if (moved > 0)
        std::stable_sort(list.begin(), list.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value(QStringLiteral("usedAt")).toLongLong()
                   < b.toMap().value(QStringLiteral("usedAt")).toLongLong();
        });
    return moved;
}

// REPLACE / A NEW SERVICE: take out ONE TAB's entries that are not in `keep` (the eids inside the current
// window). Another tab's entries in the same list are never touched. Answers how many were removed.
inline int pruneSource(QVariantList &list, const QString &source, const QSet<QString> &keep)
{
    int removed = 0;
    for (int i = static_cast<int>(list.size()) - 1; i >= 0; --i) {
        const QVariantMap e = list.at(i).toMap();
        if (e.value(QStringLiteral("source")).toString() == source
                && !keep.contains(e.value(QStringLiteral("eid")).toString())) {
            list.removeAt(i);
            ++removed;
        }
    }
    return removed;
}

} // namespace listvar
