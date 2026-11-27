#include "TestHarness.hpp"

// The app's pure History rules (header-only, Qt Core): what went on air (readparts) and what a list
// variable holds (listvar). The services that own the files call exactly these.
#include "services/FavouriteParts.h"
#include "services/ListEntries.h"

#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

namespace {

QVariantMap row(const char* key, const char* citation, qint64 usedAt) {
    QVariantMap r;
    r.insert(QStringLiteral("key"), QString::fromUtf8(key));
    r.insert(QStringLiteral("citation"), QString::fromUtf8(citation));
    r.insert(QStringLiteral("usedAt"), usedAt);
    return r;
}

QStringList eids(const QVariantList& list) {
    QStringList out;
    for (const QVariant& v : list)
        out.append(v.toMap().value(QStringLiteral("eid")).toString());
    return out;
}

} // namespace

// ---------------------------------------------------------------------------
// What went on air: runs stay runs (the regression that saved "read": {})
// ---------------------------------------------------------------------------
// QList::append(QList) splices a list's ITEMS in, so every [first, last] run used to land as two bare
// numbers: toJson skipped them and History never listed a single read paragraph.
void TestHistoryReadRuns() {
    QVariantList runs;
    runs = readparts::added(runs, 4, 4);
    CHECK(runs.size() == 1);
    CHECK(runs.at(0).toList().size() == 2);   // ONE run of two numbers, not two numbers
    runs = readparts::added(runs, QVariantList{5, 6});
    runs = readparts::added(runs, 10, 12);
    CHECK(readparts::label(runs) == QStringLiteral("4-6, 10-12"));   // adjacent picks merge
    CHECK(readparts::count(runs) == 6);
    CHECK(readparts::contains(runs, 5) && readparts::contains(runs, 12) && !readparts::contains(runs, 7));

    // Reading back over ground already covered changes nothing.
    CHECK(readparts::added(runs, 5, 5) == runs);

    // The file round trip keeps every run.
    QHash<QString, QVariantList> byBook;
    byBook.insert(QStringLiteral("Y1961:72"), runs);
    const QJsonObject json = readparts::toJson(byBook);
    CHECK(json.value(QStringLiteral("Y1961:72")).toArray().size() == 2);
    QHash<QString, QVariantList> back;
    readparts::adopt(back, json);
    CHECK(readparts::label(back.value(QStringLiteral("Y1961:72"))) == QStringLiteral("4-6, 10-12"));
}

// ---------------------------------------------------------------------------
// A push: keyed by source:key, switches kept, oldest first across both tabs
// ---------------------------------------------------------------------------
void TestHistoryListMerge() {
    QVariantList list;
    // The Table pushes two sermons (used 10:20 and 10:00).
    int moved = listvar::merge(list, {
        listvar::entry(QStringLiteral("table"), row("Y1961:72", "61-0723E - God Being Misunderstood", 1020), QStringLiteral("1-2")),
        listvar::entry(QStringLiteral("table"), row("Y1959:16", "59-0409 - Mary s Belief", 1000), QStringLiteral("8-9")),
    });
    CHECK(moved == 2);
    CHECK(eids(list) == QStringList({ QStringLiteral("table:Y1959:16"), QStringLiteral("table:Y1961:72") }));   // by time

    // Scripture pushes into the SAME variable later — its chapter (used 10:05) interleaves by time.
    moved = listvar::merge(list, { listvar::entry(QStringLiteral("scripture"), row("JHN:3", "John 3", 1005), QStringLiteral("16-18")) });
    CHECK(moved == 1);
    CHECK(eids(list) == QStringList({ QStringLiteral("table:Y1959:16"), QStringLiteral("scripture:JHN:3"),
                                      QStringLiteral("table:Y1961:72") }));
    CHECK(listvar::text(list) == QStringLiteral("59-0409 - Mary s Belief [8-9]\nJohn 3 [16-18]\n"
                                                "61-0723E - God Being Misunderstood [1-2]"));

    // Switched off by hand, then pushed again with more paragraphs read: the entry takes the new
    // paragraphs but STAYS off (a push never turns an entry back on), and it is not duplicated.
    for (QVariant& v : list) {
        QVariantMap e = v.toMap();
        if (e.value(QStringLiteral("eid")).toString() == QStringLiteral("table:Y1961:72")) {
            e.insert(QStringLiteral("on"), false);
            v = e;
        }
    }
    moved = listvar::merge(list, { listvar::entry(QStringLiteral("table"), row("Y1961:72", "61-0723E - God Being Misunderstood", 1020), QStringLiteral("1-2, 25")) });
    CHECK(moved == 1);
    CHECK(list.size() == 3);
    const QVariantMap again = list.at(listvar::indexOf(list, QStringLiteral("table:Y1961:72"))).toMap();
    CHECK(again.value(QStringLiteral("parts")).toString() == QStringLiteral("1-2, 25"));
    CHECK(again.value(QStringLiteral("on")).toBool() == false);
    CHECK(!listvar::text(list).contains(QStringLiteral("God Being Misunderstood")));   // off draws nothing

    // The same push twice changes nothing; an entry without a key is ignored.
    CHECK(listvar::merge(list, { listvar::entry(QStringLiteral("scripture"), row("JHN:3", "John 3", 1005), QStringLiteral("16-18")) }) == 0);
    CHECK(listvar::merge(list, { listvar::entry(QStringLiteral("table"), row("", "nothing", 1), QString()) }) == 0);

    // No paragraphs named: the line is just the citation.
    CHECK(listvar::lineFor(listvar::entry(QStringLiteral("table"), row("Y1947:4", "47-1123 - The Children Of Israel", 1), QString()))
          == QStringLiteral("47-1123 - The Children Of Israel"));
}

// ---------------------------------------------------------------------------
// Replace / a new service: only ONE tab's entries outside the window go
// ---------------------------------------------------------------------------
void TestHistoryListPrune() {
    QVariantList list;
    listvar::merge(list, {
        listvar::entry(QStringLiteral("table"), row("Y1959:16", "First service sermon", 900), QString()),
        listvar::entry(QStringLiteral("table"), row("Y1961:72", "Second service sermon", 1100), QString()),
        listvar::entry(QStringLiteral("scripture"), row("JHN:3", "John 3", 905), QString()),
    });

    // The window moved to the second service: The Table keeps only what is inside it ...
    const int removed = listvar::pruneSource(list, QStringLiteral("table"), { QStringLiteral("table:Y1961:72") });
    CHECK(removed == 1);
    CHECK(listvar::indexOf(list, QStringLiteral("table:Y1959:16")) < 0);
    CHECK(listvar::indexOf(list, QStringLiteral("table:Y1961:72")) >= 0);
    // ... and Scripture's chapter in the same variable is not The Table's to remove.
    CHECK(listvar::indexOf(list, QStringLiteral("scripture:JHN:3")) >= 0);

    // Nothing outside the window: nothing removed.
    CHECK(listvar::pruneSource(list, QStringLiteral("table"), { QStringLiteral("table:Y1961:72") }) == 0);
    // A whole fresh service with nothing used yet empties that tab's entries only.
    CHECK(listvar::pruneSource(list, QStringLiteral("scripture"), {}) == 1);
    CHECK(list.size() == 1);
}
