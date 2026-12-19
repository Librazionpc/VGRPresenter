#include "services/CallTrace.h"
#include "services/SearchService.h"

#include <QThread>
#include <QThreadPool>

#include "services/EngineBridge.h"
#include "services/EngineWorker.h"
#include "services/MediaLibraryService.h"
#include "services/EventBus.h"
#include "services/ShowService.h"

#include "modules/bible/BibleEngine.hpp"
#include "modules/library/TheTableLibrary.hpp"
#include "modules/search/SearchEngine.hpp"
#include "modules/search/TextMatching.hpp"
#include "modules/songs/SongEngine.hpp"
#include "services/TheTableService.h"
#include "services/QmlStrings.h"

#include <QDebug>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QRegularExpression>
#include <QFileInfo>
#include <QJSEngine>
#include <QQmlEngine>
#include <QCoreApplication>
#include <QSet>
#include <QStandardPaths>
#include <QThread>

#include <atomic>
#include <memory>
#include <mutex>

#include <algorithm>
#include <functional>
#include <limits>
#include <string>
#include <utility>
#include <vector>

namespace bb = bps::bible;
namespace bl = bps::library;
namespace bs = bps::search;
namespace sg = bps::song;
namespace ts = bps::search::textmatch;

namespace {
using Scored = std::pair<int, QVariantMap>;   // lower score = better match
constexpr int kFolderOnlyScore = 1000;        // a show listed only for its folder's name: behind every name match

QVariantMap makeResult(const QString &kind, const QString &title, const QString &subtitle,
                       const QString &id, const QString &path = QString(),
                       const QString &text = QString(), const QString &key = QString())
{
    return {
        { QStringLiteral("kind"), kind },
        { QStringLiteral("title"), title },
        { QStringLiteral("subtitle"), subtitle },
        { QStringLiteral("text"), text },
        { QStringLiteral("id"), id },
        { QStringLiteral("path"), path },
        { QStringLiteral("key"), key },
    };
}

// Text or a query without the marks nobody types in a hurry: "don’t" -> "dont", "144,000" -> "144000" (the rule of
// textmatch::FoldLower, which the engines read their text with).
QString plainText(const QString &s)
{
    QString out;
    out.reserve(s.size());
    for (qsizetype i = 0; i < s.size(); ++i) {
        const QChar c = s.at(i);
        const bool inside = i > 0 && i + 1 < s.size();
        if (inside && (c == QLatin1Char('\'') || c.unicode() == 0x2018 || c.unicode() == 0x2019)
            && s.at(i - 1).isLetterOrNumber() && s.at(i + 1).isLetter())
            continue;
        if (inside && c == QLatin1Char(',') && s.at(i - 1).isDigit() && i + 3 < s.size() && s.at(i + 1).isDigit()
            && s.at(i + 2).isDigit() && s.at(i + 3).isDigit() && (i + 4 == s.size() || !s.at(i + 4).isDigit()))
            continue;
        out += c;
    }
    return out;
}

// The query's words, lower-cased (word = letter/digit run).
QStringList splitWords(const QString &text)
{
    const QString s = plainText(text);
    QStringList out;
    QString cur;
    for (const QChar &c : s) {
        if (c.isLetterOrNumber()) cur += c.toLower();
        else if (!cur.isEmpty()) { out << cur; cur.clear(); }
    }
    if (!cur.isEmpty()) out << cur;
    return out;
}

int wholeWordAt(const QString &hay, const QString &needle)
{
    int from = 0;
    while (true) {
        const int at = hay.indexOf(needle, from, Qt::CaseInsensitive);
        if (at < 0)
            return -1;
        const int end = at + needle.length();
        const bool leftOk = at == 0 || !hay.at(at - 1).isLetterOrNumber();
        const bool rightOk = end >= hay.length() || !hay.at(end).isLetterOrNumber();
        if (leftOk && rightOk)
            return at;
        from = at + 1;
    }
}

int proximityScore(const QString &field, const QStringList &words)
{
    if (words.size() < 2) return 0;
    const QStringList hay = splitWords(field);
    int bestGap = std::numeric_limits<int>::max();
    for (int start = 0; start < hay.size(); ++start) {
        if (hay[start] != words.front()) continue;
        int pos = start;
        int gaps = 0;
        bool ordered = true;
        for (int w = 1; w < words.size(); ++w) {
            int next = pos + 1;
            while (next < hay.size() && next <= pos + 3 && hay[next] != words[w]) ++next;
            if (next >= hay.size() || next > pos + 3) { ordered = false; break; }
            gaps += next - pos - 1;
            pos = next;
        }
        if (ordered) bestGap = qMin(bestGap, gaps);
    }
    if (bestGap == 0) return 0;       // verbatim words, punctuation ignored
    if (bestGap != std::numeric_limits<int>::max()) return 10 + bestGap;
    return 30;                        // all words are present, but scattered/reversed
}

int matchScoreList(const QString &needle, const QStringList &fields, bool exactWords)
{
    const QStringList words = splitWords(needle);
    if (words.isEmpty()) return needle.trimmed().isEmpty() ? 0 : -1;
    int best = -1;
    for (const QString &raw : fields) {
        if (raw.isEmpty()) continue;
        const QString f = plainText(raw);
        // Exact pass: every word present (as a WHOLE word when the search is locked).
        bool all = true;
        int worst = 0;
        for (const QString &w : words) {
            const int at = exactWords ? wholeWordAt(f, w)
                                      : f.indexOf(w, 0, Qt::CaseInsensitive);
            if (at < 0) { all = false; break; }
            const int ws = at == 0 ? 0 : (!f.at(at - 1).isLetterOrNumber() ? 1 : 2);
            worst = qMax(worst, ws);
        }
        if (all) {
            const int score = proximityScore(f, words) * 10 + worst;
            if (best < 0 || score < best) best = score;
            continue;
        }
        // Fuzzy pass: each missing word must correct to a word of this field.
        // (Never when locked: refusing this pass is what the padlock means.)
        if (exactWords)
            continue;
        std::vector<std::string> vocab;
        for (const QString &w : splitWords(f))
            vocab.push_back(w.toStdString());
        all = true;
        for (const QString &w : words) {
            if (f.indexOf(w, 0, Qt::CaseInsensitive) >= 0) continue;
            const std::string q = w.toLower().toStdString();
            const size_t maxDist = q.size() <= 4 ? size_t(1) : size_t(2);
            bool fixed = false;
            for (const std::string &v : vocab)
                if (!v.empty() && v[0] == q[0]
                    && bs::textmatch::EditDistanceBounded(q, v, maxDist) <= maxDist) { fixed = true; break; }
            if (!fixed) { all = false; break; }
        }
        if (all && (best < 0 || 400 < best)) best = 400;
    }
    return best;
}

int matchScore(const QString &needle, std::initializer_list<QString> fields, bool exactWords)
{
    return matchScoreList(needle, QStringList(fields), exactWords);
}

// Appends the best `limit` of `found` (stable, so ties keep their source order).
void take(QVariantList &out, std::vector<Scored> &found, int limit)
{
    std::stable_sort(found.begin(), found.end(),
                     [](const Scored &a, const Scored &b) { return a.first < b.first; });
    for (int i = 0; i < int(found.size()) && i < limit; ++i)
        out.append(found[size_t(i)].second);
}


struct SettingEntry { const char *label; const char *section; const char *key; };
constexpr SettingEntry kSettings[] = {
    { "General", "Settings", "general" },
    { "Smart Config", "Settings", "smart" },
    { "Outputs", "Settings", "outputs" },
    { "Styles", "Settings", "styles" },
    { "Audio & Video", "Settings", "av" },
    { "Recording", "Settings", "recording" },
    { "Plugins", "Settings", "plugins" },
    { "Resource profile", "General", "general" },
    { "Appearance", "General", "general" },
    { "Highlighter color", "General", "general" },
    { "Lock In Mode", "General", "general" },
    { "Autosave", "General", "general" },
    { "Backups & recovery", "General", "general" },
    { "Crash recovery", "General", "general" },
    { "Notifications & logs", "General", "general" },
    { "Configuration mode", "Smart Config", "smart" },
    { "Hardware detected", "Smart Config", "smart" },
    { "Resource budgets", "Smart Config", "smart" },
    { "Stream platform", "Recording & Streaming", "recording" },
    { "Stream key", "Recording & Streaming", "recording" },
    { "Video bitrate", "Recording & Streaming", "recording" },
    { "Encoder", "Recording & Streaming", "recording" },
    { "Screens to record", "Recording & Streaming", "recording" },
    { "Recording & Streaming", "Recording & Streaming", "recording" },
    { "Installed plugins", "Plugins", "plugins" },
    { "Browse plugin store", "Plugins", "plugins" },
};

// The Settings entries that match `text` (name first, then section), best first.
QVariantList settingsMatches(const QString &text, int limit, bool exactWords)
{
    std::vector<Scored> found;
    for (const SettingEntry &e : kSettings) {
        const QString label = QString::fromUtf8(e.label);
        const QString section = QString::fromUtf8(e.section);
        int score = matchScore(text, { label }, exactWords);
        if (score < 0) {
            score = matchScore(text, { section }, exactWords);
            if (score < 0) continue;
            score += 3;   // an entry that only matches through its section comes after real name matches
        }
        QVariantMap r = makeResult(QStringLiteral("setting"), label,
                                   QObject::tr("Settings · %1").arg(section), QString(), QString(),
                                   QString(), QString::fromUtf8(e.key));
        r.insert(QStringLiteral("section"), section);
        found.emplace_back(score, r);
    }
    QVariantList out;
    take(out, found, limit);
    return out;
}

QString slideNumberLabel(int index) { return QStringLiteral("Slide %1").arg(index + 1); }

QString cleanVerse(QString s)
{
    s.remove(QChar(0x00B6)).remove(QChar(0x2039)).remove(QChar(0x203A)).remove(QLatin1Char('[')).remove(QLatin1Char(']'));
    return s.simplified();
}

// The Bible's own name for a book ("Psalms"), falling back to a capitalised id/alias.
QString bookNameFor(const bb::BibleEngine &bible, const std::string &bibleId, const std::string &bookId,
                    const std::string &fallback)
{
    auto book = bible.GetBook(bibleId, bookId);
    if (book.ok() && !book.value().name.empty())
        return qstr(book.value().name);
    QString name = qstr(fallback.empty() ? bookId : fallback);
    if (!name.isEmpty()) name[0] = name[0].toUpper();
    return name;
}

// "John 3:16" / "Psalms 23" / "Genesis 1:1-3" from a resolved reference.
QString referenceLabel(const bb::PassageRef &ref, const QString &book)
{
    if (ref.IsWholeChapter())
        return QStringLiteral("%1 %2").arg(book).arg(ref.chapter);
    QString label = QStringLiteral("%1 %2:%3").arg(book).arg(ref.chapter).arg(ref.verseStart);
    if (ref.verseEnd > ref.verseStart)
        label += QStringLiteral("-%1").arg(ref.verseEnd);
    return label;
}

QString bibleLabel(const std::string &bibleId) { return qstr(bibleId).toUpper(); }

// Reads one Bible file into the engine. Format comes from the file extension.
bool importOne(const QString &path, QString *why, const std::function<bool()> &cancelled)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (why) *why = QStringLiteral("cannot open %1").arg(path);
        return false;
    }
    const QByteArray data = file.readAll();
    QString ext = QFileInfo(path).suffix().toLower();
    if (ext == QLatin1String("sfm")) ext = QStringLiteral("usfm");
    bb::ImportOptions options;
    options.cancelled = cancelled;
    auto r = bb::BibleEngine::Instance().Import(std::string_view(data.constData(), size_t(data.size())),
                                                ext.toStdString(), options);
    if (!r.ok()) {
        if (why) *why = qstr(r.error().message);
        return false;
    }
    return true;
}
} // namespace

SearchService::SearchService(QObject *parent)
    : QObject(parent)
{
}

SearchService::~SearchService() = default;

SearchService &SearchService::instance()
{
    static SearchService s;
    return s;
}

SearchService *SearchService::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    QJSEngine::setObjectOwnership(&instance(), QJSEngine::CppOwnership);
    return &instance();
}

QStringList SearchService::bibles() const
{
    // Only until the first answer: an empty list is an answer, and every later change
    // (a first-run load, an import) asks for a new read itself.
    if (!biblesInFlight_ && !biblesLoaded_)
        refreshBiblesOffThread();
    return biblesCache_;
}

QStringList SearchService::readBibles() const
{
    QStringList out;
    if (!EngineBridge::instance().booted())
        return out;
    for (const std::string &id : bb::BibleEngine::Instance().BibleIds())
        out << qstr(id);
    return out;
}

void SearchService::refreshBiblesOffThread() const
{
    if (!EngineBridge::instance().booted())
        return;
    if (biblesInFlight_) {
        biblesAgain_ = true;   // the read under way may have started before this change
        return;
    }
    biblesInFlight_ = true;
    QPointer<SearchService> guard(const_cast<SearchService *>(this));
    vgr::EngineWorker::instance().runPooledOffThread([guard]() {
        const QStringList ids = guard ? guard->readBibles() : QStringList();
        if (!guard)
            return;
        QMetaObject::invokeMethod(guard, [guard, ids]() {
            SearchService *self = guard.data();
            if (!self)
                return;
            self->biblesInFlight_ = false;
            self->biblesCache_ = ids;
            self->biblesLoaded_ = true;
            const bool again = std::exchange(self->biblesAgain_, false);
            emit self->bibleChanged();
            if (again)
                self->refreshBiblesOffThread();
        }, Qt::QueuedConnection);
    });
}

QVariantList SearchService::resolveWords(const QString &text) const
{
    const QString typed = text.trimmed();
    if (typed.isEmpty())
        return {};
    const auto it = wordsCache_.constFind(typed);
    if (it == wordsCache_.constEnd()) {
        refreshResolveWordsOffThread(typed);
        return {};
    }
    return *it;
}

void SearchService::refreshResolveWordsOffThread(const QString &text) const
{
    if (wordsInFlight_.contains(text))
        return;
    wordsInFlight_.insert(text);
    QPointer<SearchService> guard(const_cast<SearchService *>(this));
    vgr::EngineWorker::instance().runPooledOffThread([guard, text]() {
        if (!guard)
            return;
        const QVariantList rows = guard->readResolveWords(text);
        QMetaObject::invokeMethod(guard, [guard, text, rows]() {
            SearchService *self = guard.data();
            if (!self)
                return;
            self->wordsInFlight_.remove(text);
            self->wordsCache_.insert(text, rows);
            // The sync resolveWords()'s answer has landed (see the header).
            emit self->wordsCached(text);
        }, Qt::QueuedConnection);
    });
}

QVariantList SearchService::readResolveWords(const QString &text) const
{
    QVariantList out;
    const auto words = bs::textmatch::TokenizeWords(text.toStdString());
    if (words.empty()) return out;
    auto resolved = bs::SearchEngine::Instance().ResolveTermsWithSplits(words);
    if (!resolved.ok()) return out;
    for (size_t i = 0; i < resolved.value().size() && i < words.size(); ++i) {
        const std::string &r = resolved.value()[i].term;
        const std::string &typed = words[i];
        if (r.empty()) continue;
        QVariantMap m;
        m.insert(QStringLiteral("typed"), QString::fromStdString(typed));
        m.insert(QStringLiteral("resolved"), QString::fromStdString(r));
        m.insert(QStringLiteral("weight"), resolved.value()[i].weight);
        m.insert(QStringLiteral("changed"), r != typed);
        m.insert(QStringLiteral("known"), resolved.value()[i].known);
        if (i + 1 == words.size()) {
            std::vector<std::string> ladder =
                bs::SearchEngine::Instance().PrefixCandidates(typed);
            if (!ladder.empty()) {
                QStringList rows;
                for (const std::string &w : ladder)
                    rows << QString::fromStdString(w);
                m.insert(QStringLiteral("candidates"), rows);
            }
        }
        out.append(m);
    }
    return out;
}

void SearchService::resolveWordsAsync(const QString &text, int token)
{
    latestResolveToken_ = token;   // newest request wins (set before the job can look)
    vgr::EngineWorker::instance().runPooledOffThread([this, text, token] {
        if (token != latestResolveToken_.load(std::memory_order_acquire))
            return;
        const QVariantList rows = readResolveWords(text);
        QMetaObject::invokeMethod(this, [this, token, rows] {
            if (token == latestResolveToken_)
                emit wordsResolved(token, rows);
        }, Qt::QueuedConnection);
    });
}

QVariantList SearchService::searchSettings(const QString &text, int limit) const
{
    const QString q = text.trimmed();        return q.isEmpty() ? QVariantList{} : settingsMatches(q, limit, false);
}

QString SearchService::fullVerse(const QString &bibleId, const QString &bookId,
                                 int chapter, int verse) const
{
    if (bibleId.isEmpty() || bookId.isEmpty() || chapter <= 0 || verse <= 0)
        return {};
    const auto it = verseCache_.constFind(verseCacheKey(bibleId, bookId, chapter, verse));
    if (it == verseCache_.constEnd()) {
        refreshFullVerseOffThread(bibleId, bookId, chapter, verse);
        return {};
    }
    return *it;
}

QString SearchService::verseCacheKey(const QString &bibleId, const QString &bookId, int chapter, int verse)
{
    return bibleId + QLatin1Char('\n') + bookId + QLatin1Char('\n') + QString::number(chapter)
           + QLatin1Char(':') + QString::number(verse);
}

void SearchService::refreshFullVerseOffThread(const QString &bibleId, const QString &bookId,
                                              int chapter, int verse) const
{
    const QString key = verseCacheKey(bibleId, bookId, chapter, verse);
    if (verseInFlight_.contains(key) || !EngineBridge::instance().booted())
        return;
    verseInFlight_.insert(key);
    QPointer<SearchService> guard(const_cast<SearchService *>(this));
    vgr::EngineWorker::instance().runPooledOffThread([guard, bibleId, bookId, chapter, verse, key]() {
        if (!guard)
            return;
        const QString text = guard->readFullVerse(bibleId, bookId, chapter, verse);
        QMetaObject::invokeMethod(guard, [guard, bibleId, bookId, chapter, verse, key, text]() {
            SearchService *self = guard.data();
            if (!self)
                return;
            self->verseInFlight_.remove(key);
            self->verseCache_.insert(key, text);
            emit self->verseCached(bibleId, bookId, chapter, verse);
        }, Qt::QueuedConnection);
    });
}

QString SearchService::readFullVerse(const QString &bibleId, const QString &bookId,
                                     int chapter, int verse) const
{
    if (!EngineBridge::instance().booted())
        return {};
    auto &bible = bb::BibleEngine::Instance();
    auto v = bible.GetVerse(bibleId.toStdString(), bookId.toStdString(), chapter, verse);
    return v.ok() ? cleanVerse(qstr(v.value().text)) : QString();
}

// ===========================================================================
// Search
// ===========================================================================

QVariantList SearchService::search(const QString &rawText, int perKind, bool exactWords) const
{
    const QString typed = rawText.trimmed();
    if (typed.isEmpty() || !EngineBridge::instance().booted())
        return {};
    const QString key = QString::number(perKind) + QLatin1Char('\n')
                        + (exactWords ? QStringLiteral("1") : QStringLiteral("0"))
                        + QLatin1Char('\n') + typed;
    const auto it = aggregateCache_.constFind(key);
    if (it == aggregateCache_.constEnd()) {
        refreshAggregateOffThread(typed, perKind, exactWords);
        return {};
    }
    return *it;
}

void SearchService::refreshAggregateOffThread(const QString &text, int perKind, bool exactWords) const
{
    const QString key = QString::number(perKind) + QLatin1Char('\n')
                        + (exactWords ? QStringLiteral("1") : QStringLiteral("0"))
                        + QLatin1Char('\n') + text;
    if (aggregateInFlight_.contains(key) || !EngineBridge::instance().booted())
        return;
    aggregateInFlight_.insert(key);
    QPointer<SearchService> guard(const_cast<SearchService *>(this));
    vgr::EngineWorker::instance().runPooledOffThread([guard, text, perKind, exactWords, key]() {
        if (!guard)
            return;
        const QVariantList rows = guard->readSearch(text, perKind, exactWords);
        QMetaObject::invokeMethod(guard, [guard, text, key, rows]() {
            SearchService *self = guard.data();
            if (!self)
                return;
            self->aggregateInFlight_.remove(key);
            self->aggregateCache_.insert(key, rows);
            // The sync search()'s answer has landed: what re-asks it (the caller
            // of that entry point has no token to match — see the header).
            emit self->searchCached(text);
        }, Qt::QueuedConnection);
    });
}

QVariantList SearchService::readSearch(const QString &rawText, int perKind, bool exactWords,
                                       const std::function<bool()>& cancelled,
                                       const std::function<void(const QVariantList&)>& progress) const
{
    QVariantList out;
    QString text = rawText.trimmed();
    if (text.isEmpty() || !EngineBridge::instance().booted())
        return out;
    if (cancelled && cancelled())
        return out;
    const int limit = qMax(1, perKind);
    if (exactWords) {
        QVariantList resolved = resolveWords(text);
        if (resolved.isEmpty())
            resolved = readResolveWords(text);
        for (const QVariant &row : resolved) {
            const QVariantMap word = row.toMap();
            // (A word the libraries really have is never put right: "wept" is not a slip for "west".)
            if (!word.value(QStringLiteral("changed")).toBool()
                || word.value(QStringLiteral("known")).toBool()
                || word.value(QStringLiteral("weight")).toDouble() >= 1.0)
                continue;
            const QString typed = word.value(QStringLiteral("typed")).toString();
            const QString fixed = word.value(QStringLiteral("resolved")).toString();
            if (!typed.isEmpty() && !fixed.isEmpty()) {
                const QRegularExpression re(QStringLiteral("\\b") + QRegularExpression::escape(typed)
                                            + QStringLiteral("\\b"),
                                            QRegularExpression::CaseInsensitiveOption);
                text.replace(re, fixed);
            }
        }
    }
    if (cancelled && cancelled())
        return {};
    // ---- A typed Bible reference goes first ("john 3:16", "ps 23") ------------
    const std::vector<std::string> bibleIds = bb::BibleEngine::Instance().BibleIds();
    bool referenceFound = false;
    if (!bibleIds.empty()) {
        auto &bible = bb::BibleEngine::Instance();
        auto ref = bible.ResolveReference(text.toStdString(), bibleIds.front());
        if (ref.ok() && ref.value().Valid() && !ref.value().IsWholeBook()) {
            auto verses = bible.GetPassage(bibleIds.front(), ref.value());
            if (verses.ok() && !verses.value().empty()) {
                QStringList lines;
                const auto &vs = verses.value();
                const bool many = vs.size() > 1;
                for (size_t i = 0; i < vs.size() && i < 3; ++i)
                    lines << (many ? QStringLiteral("%1 ").arg(vs[i].verse) : QString()) + cleanVerse(qstr(vs[i].text));
                QString body = lines.join(QLatin1Char(' '));
                if (vs.size() > 3) body += QStringLiteral(" …");
                // What a slide gets: the passage itself (capped, so a whole chapter can't flood one slide).
                QStringList all;
                for (size_t i = 0; i < vs.size() && i < 8; ++i)
                    all << (many ? QStringLiteral("%1 ").arg(vs[i].verse) : QString()) + cleanVerse(qstr(vs[i].text));
                const QString bookName = bookNameFor(bible, bibleIds.front(), ref.value().bookId, ref.value().bookName);
                QVariantMap r = makeResult(QStringLiteral("bible"), referenceLabel(ref.value(), bookName),
                                           bibleLabel(bibleIds.front()),
                                           qstr(ref.value().ToString()), QString(), body);
                r.insert(QStringLiteral("bibleId"), qstr(bibleIds.front()));
                r.insert(QStringLiteral("fullText"), all.join(QLatin1Char(' ')));
                out.append(r);
                referenceFound = true;
            }
        }
    }

    // ---- Shows in the library ---------------------------------------------------
    {
        std::vector<Scored> found;
        for (const QVariant &v : ShowService::instance().searchLibrary(text)) {
            const QVariantMap s = v.toMap();
            const QString category = s.value(QStringLiteral("category")).toString();
            const int slides = s.value(QStringLiteral("slideCount")).toInt();
            const QString name = s.value(QStringLiteral("name")).toString();
            int score = matchScore(text, { name }, exactWords);
            // The words are the FOLDER's, not this show's: a song book called "Only Believe SongBook" matched
            // "only believe" with every song in it, and "ONLY BELIEVE" itself was lost among them. Those rows come
            // after every real name match, and say why they are listed.
            const bool folderOnly = score < 0 && matchScore(text, { category }, exactWords) >= 0;
            if (folderOnly)
                score = kFolderOnlyScore;
            else if (score < 0)
                score = matchScore(text, { name, category }, exactWords);
            // Locked, the library's own fuzzy hit is not enough — the name (or
            // category) must carry the typed words whole, or the show drops out.
            if (exactWords && score < 0)
                continue;
            QVariantMap row = makeResult(QStringLiteral("show"), name,
                                         (category.isEmpty() ? QString() : category + QStringLiteral(" · "))
                                             + QObject::tr("%n slide(s)", "", slides),
                                         s.value(QStringLiteral("id")).toString(),
                                         s.value(QStringLiteral("path")).toString());
            if (folderOnly)
                row.insert(QStringLiteral("folderOnly"), true);
            found.emplace_back(score, row);
        }
        // matchScore is -1 when only the engine's fuzzier matching hit: keep those, last of the name matches.
        for (auto &f : found) if (f.first < 0) f.first = 3;
        take(out, found, limit);
    }
    if (cancelled && cancelled())
        return {};

    // ---- The working show: slides, templates, overlays, categories ------------------
    ShowService &shows = ShowService::instance();
    if (shows.hasShow()) {
        const QVariantMap show = shows.currentShow();

        std::vector<Scored> slides;
        const QVariantList slideList = show.value(QStringLiteral("slides")).toList();
        for (int i = 0; i < slideList.size(); ++i) {
            const QVariantMap s = slideList[i].toMap();
            const QString title = s.value(QStringLiteral("title")).toString();
            const QString line1 = s.value(QStringLiteral("line1")).toString();
            const QString line2 = s.value(QStringLiteral("line2")).toString();
            const QString ref = s.value(QStringLiteral("ref")).toString();
            const int score = matchScore(text, { title, line1, line2, ref }, exactWords);
            if (score < 0) continue;
            slides.emplace_back(score,
                makeResult(QStringLiteral("slide"), title.isEmpty() ? slideNumberLabel(i) : title,
                           (!line1.isEmpty() ? line1 : (!ref.isEmpty() ? ref : slideNumberLabel(i)))
                               + QStringLiteral(" · ") + show.value(QStringLiteral("name")).toString(),
                           s.value(QStringLiteral("id")).toString()));
        }
        take(out, slides, limit);

        auto named = [&](const QString &listKey, const QString &kind,
                         const std::function<QString(const QVariantMap &)> &subtitle) {
            std::vector<Scored> found;
            for (const QVariant &v : show.value(listKey).toList()) {
                const QVariantMap m = v.toMap();
                const QString name = m.value(QStringLiteral("name")).toString();
                const int score = matchScore(text, { name }, exactWords);
                if (score < 0) continue;
                found.emplace_back(score, makeResult(kind, name, subtitle(m),
                                                     m.value(QStringLiteral("id")).toString()));
            }
            take(out, found, limit);
        };
        named(QStringLiteral("templates"), QStringLiteral("template"), [](const QVariantMap &m) {
            const QString type = m.value(QStringLiteral("contentType")).toString();
            return type.isEmpty() ? QObject::tr("Template") : QObject::tr("Template · %1").arg(type);
        });
        named(QStringLiteral("overlays"), QStringLiteral("overlay"), [](const QVariantMap &m) {
            return QObject::tr("Overlay · %1%2").arg(m.value(QStringLiteral("scope")).toString(),
                m.value(QStringLiteral("enabled")).toBool() ? QString() : QObject::tr(" · off"));
        });
        named(QStringLiteral("categories"), QStringLiteral("category"), [](const QVariantMap &m) {
            const QString type = m.value(QStringLiteral("contentType")).toString();
            return type.isEmpty() ? QObject::tr("Category") : QObject::tr("Category · %1").arg(type);
        });
    }

    // ---- Settings -------------------------------------------------------------------
    out += settingsMatches(text, limit, exactWords);

    // ---- Media: images and videos by name (the media library's folders) ------------------------
    {
        std::vector<Scored> found;
        for (const QVariant &v : MediaLibraryService::instance().items(QString(), text)) {
            const QVariantMap m = v.toMap();
            const QString name = m.value(QStringLiteral("name")).toString();
            int score = matchScore(text, { name }, exactWords);
            // The media index can return fuzzy candidates in unlocked mode;
            // keep those behind exact whole-word/proximity matches.
            if (exactWords && score < 0) continue;
            if (score < 0) score = 500;
            const QString mediaKind = m.value(QStringLiteral("kind")).toString();
            found.emplace_back(score, makeResult(QStringLiteral("media"), name,
                                (mediaKind == QLatin1String("video") ? QObject::tr("Video")
                                 : mediaKind == QLatin1String("audio") ? QObject::tr("Audio") : QObject::tr("Image")) + QStringLiteral(" \u00b7 ")
                                    + QFileInfo(m.value(QStringLiteral("folder")).toString()).fileName(),
                                m.value(QStringLiteral("id")).toString(), m.value(QStringLiteral("path")).toString()));
        }
        take(out, found, limit);
    }
    if (cancelled && cancelled())
        return {};

    // ---- Songs (engine) -------------------------------------------------------------
    if (text.size() >= 2) {
        auto songs = sg::SongEngine::Instance().Search(text.toStdString());
        if (songs.ok()) {
            std::vector<Scored> found;
            for (const sg::Song &s : songs.value()) {
                QStringList authors;
                for (const std::string &a : s.metadata.authors) authors << qstr(a);
                QStringList fields{ qstr(s.metadata.title) };
                fields += authors;
                int score = matchScoreList(text, fields, exactWords);
                if (exactWords && score < 0) continue;
                if (score < 0) score = 500;
                found.emplace_back(score, makeResult(QStringLiteral("song"), qstr(s.metadata.title),
                                    authors.isEmpty() ? QObject::tr("Song") : authors.join(QStringLiteral(", ")),
                                    qstr(s.id)));
            }
            take(out, found, limit);
        }
    }
    if (cancelled && cancelled())
        return {};

    // ---- Bible text (engine, every installed Bible) ---------------------------------
    // Let quick local matches render while this whole-Bible index search runs.
    if (progress)
        progress(out);
    if (cancelled && cancelled())
        return {};
    if (!bibleIds.empty() && !referenceFound && text.size() >= 3) {
        auto &bible = bb::BibleEngine::Instance();
        // Locked, the engine itself answers with whole words said together (and nothing else).
        auto hits = bible.Search(text.toStdString(), {}, {}, 0, ":", exactWords);
        if (hits.ok()) {
            int n = 0;
            for (const bb::BibleSearchHit &h : hits.value()) {
                if (n >= qMax(limit, 6)) break;
                QString exactVerseText;
                auto wholeVerse = bible.GetVerse(h.bibleId, h.bookId, h.chapter, h.verse);
                if (wholeVerse.ok())
                    exactVerseText = qstr(wholeVerse.value().text);
                ++n;
                const QString name = bookNameFor(bible, h.bibleId, h.bookId, std::string());
                QString body = cleanVerse(qstr(h.snippet));
                if (body.isEmpty()) {
                    auto verse = bible.GetVerse(h.bibleId, h.bookId, h.chapter, h.verse);
                    if (verse.ok()) body = cleanVerse(qstr(verse.value().text));
                }
                QVariantMap r = makeResult(QStringLiteral("bible"),
                                           QStringLiteral("%1 %2:%3").arg(name).arg(h.chapter).arg(h.verse),
                                           bibleLabel(h.bibleId), qstr(h.reference), QString(), body);
                r.insert(QStringLiteral("bibleId"), qstr(h.bibleId));
                // Where the verse lives — the dialog's hover preview fetches the FULL
                // text through fullVerse() with these (the snippet is only an excerpt).
                r.insert(QStringLiteral("bookId"), qstr(h.bookId));
                r.insert(QStringLiteral("chapter"), h.chapter);
                r.insert(QStringLiteral("verse"), h.verse);
                if (!exactVerseText.isEmpty())
                    r.insert(QStringLiteral("fullText"), cleanVerse(exactVerseText));
                out.append(r);
            }
        }
    }
    if (cancelled && cancelled())
        return {};

    if (progress && !(cancelled && cancelled()))
        progress(out);
    if (cancelled && cancelled())
        return {};

    // ---- Sermon paragraphs (The Table's library) -------------------------------------
    bool codeShaped = false;
    {
        const QStringList tokens = text.split(QRegularExpression("[^A-Za-z0-9]+"), Qt::SkipEmptyParts);
        QRegularExpression codeTok(QStringLiteral("^\\d+[a-z]*$"));
        bool digits = false, allCode = !tokens.isEmpty();
        int digitCount = 0;
        for (const QString &t : tokens) {
            if (!t.contains(codeTok)) { allCode = false; break; }
            for (const QChar &c : t) if (c.isDigit()) { digits = true; ++digitCount; }
        }
        codeShaped = allCode && digits
                         && (text.contains(QLatin1Char('-')) || digitCount >= 3);
    }
    QVariantList tableRows;
    if (text.size() >= 2) {
        const int tableLimit = qMin(30, codeShaped ? qMax(limit * 4, 40) : qMax(limit * 3, 24));
        const QVariantList hits = TheTableService::instance().searchCancellable(
            text, tableLimit, exactWords, true, QString(), 0, cancelled);
        for (const QVariant &v : hits) {
            const QVariantMap h = v.toMap();
            const QString cite = h.value(QStringLiteral("citation")).toString();
            const QString title = cite.isEmpty()
                                      ? h.value(QStringLiteral("reference")).toString()
                                      : cite.mid(cite.indexOf(QStringLiteral(" - ")) + 3);
            // Sermon-level rows (a code match: verse 0) are the sermon itself —
            // no paragraph marker.
            const int verseNo = h.value(QStringLiteral("verse")).toInt();
            QVariantMap r = makeResult(QStringLiteral("table"),
                                       verseNo > 0
                                           ? QStringLiteral("%1 · ¶%2").arg(title).arg(verseNo)
                                           : title,
                                       cite.isEmpty() ? tr("The Table") : cite,
                                       h.value(QStringLiteral("bookId")).toString(),
                                       QString(), h.value(QStringLiteral("snippet")).toString());
            r.insert(QStringLiteral("bookId"), h.value(QStringLiteral("bookId")));
            r.insert(QStringLiteral("chapter"), h.value(QStringLiteral("chapter")));
            r.insert(QStringLiteral("verse"), h.value(QStringLiteral("verse")));
            r.insert(QStringLiteral("spanned"), h.value(QStringLiteral("spanned")));
            r.insert(QStringLiteral("fullText"), h.value(QStringLiteral("fullText")));
            if (h.contains(QStringLiteral("score")))
                r.insert(QStringLiteral("score"), h.value(QStringLiteral("score")));
            out.append(r);
            tableRows.append(r);
        }
    }
    if (codeShaped)
        return tableRows;   // citation-shaped queries match sermon codes only;
                            // never fall through to fuzzy paragraph / Bible hits
    return out;
}

void SearchService::searchAsync(const QString &text, int perKind, int token, bool exactWords)
{
    VGR_CALL_TRACE("SearchService.searchAsync");
    static std::mutex asyncSearchMutex;
    latestToken_ = token;   // newest request wins (set before the job can look; it also cancels the running scan)
    vgr::EngineWorker::instance().runPooledOffThread([this, text, perKind, token, exactWords] {
        if (token != latestToken_.load(std::memory_order_acquire))
            return;
        std::unique_lock<std::mutex> searchLock(asyncSearchMutex);
        if (token != latestToken_.load(std::memory_order_acquire))
            return;
        const auto cancelled = [this, token] {
            return token != latestToken_.load(std::memory_order_acquire);
        };
        const auto progress = [this, token](const QVariantList &rows) {
            QMetaObject::invokeMethod(this, [this, token, rows] {
                if (token == latestToken_)
                    emit resultsProgress(token, rows);
            }, Qt::QueuedConnection);
        };
        const QVariantList rows = readSearch(text, perKind, exactWords, cancelled, progress);
        QMetaObject::invokeMethod(this, [this, token, rows] {
            if (token == latestToken_)
                emit resultsReady(token, rows);
        }, Qt::QueuedConnection);
    });
}

// ===========================================================================
// Bible files
// ===========================================================================

QStringList SearchService::candidateBibleFiles()
{
    QStringList files;
    const QString env = qEnvironmentVariable("VGR_BIBLE_FILE");
    if (!env.isEmpty() && QFileInfo::exists(env))
        files << env;

    const QDir userDir(QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation)
                       + QStringLiteral("/VGR Presenter/Bibles"));
    QSet<QString> bases;
    for (const QFileInfo &fi : userDir.entryInfoList(
             { "*.json", "*.xml", "*.osis", "*.usfm", "*.sfm", "*.txt" }, QDir::Files, QDir::Name)) {
        files << fi.absoluteFilePath();
        bases << fi.completeBaseName().toLower();
    }

#ifdef VGR_DEV_DATA_DIR
    // Development builds: the KJV that ships in the source tree, unless the user
    // already has one of their own.
    const QString dev = QStringLiteral(VGR_DEV_DATA_DIR "/kjv.json");
    if (QFileInfo::exists(dev) && !bases.contains(QStringLiteral("kjv")))
        files << dev;
#endif
    return files;
}

void SearchService::refreshBibles()
{
    refreshBiblesOffThread();
}

void SearchService::loadBibles()
{
    if (loadStarted_ || !EngineBridge::instance().booted())
        return;
    loadStarted_ = true;
    const QStringList files = candidateBibleFiles();
    if (files.isEmpty())
        return;

    loading_ = true;
    refreshBiblesOffThread();   // the notify comes with the fresh published list

    QThread *thread = QThread::create([this, files] {
        for (const QString &path : files) {
            QString why;
            if (!importOne(path, &why, [this] { return closing_.load(std::memory_order_relaxed); })) {
                if (closing_.load(std::memory_order_relaxed))
                    break;   // quitting: the remaining files are not read either
                qWarning().noquote() << "Bible import skipped:" << path << "-" << why;
            }
        }
    });
    loader_ = thread;
    connect(thread, &QThread::finished, this, [this] {
        loading_ = false;
        refreshBiblesOffThread();
    });
    connect(thread, &QThread::finished, thread, &QObject::deleteLater);
    thread->start();
}

bool SearchService::importBibleFile(const QString &path)
{
    if (!EngineBridge::instance().booted() || importing_ || closing_.load(std::memory_order_relaxed))
        return false;   // no import may start once shutdown() has joined the last one

    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        EventBus::instance().notify(QStringLiteral("cannot open %1").arg(path), QStringLiteral("error"),
                                    QObject::tr("Couldn't install the Bible"), QStringLiteral("bible.import"));
        return false;
    }
    const QByteArray data = file.readAll();
    QString ext = QFileInfo(path).suffix().toLower();
    if (ext == QLatin1String("sfm"))
        ext = QStringLiteral("usfm");

    importing_ = true;
    progress_ = { { QStringLiteral("done"), 0 }, { QStringLiteral("total"), 0 },
                  { QStringLiteral("current"), QFileInfo(path).fileName() } };
    emit bibleImportingChanged();
    emit bibleProgressChanged();

    auto *worker = QThread::create([this, data, ext = ext.toStdString(),
                                    name = QFileInfo(path).fileName()] {
        // The bar moves every 50th verse (and at the end) — a queued event per
        // one of 31k verses would flood the GUI loop for nothing.
        const auto ticks = std::make_shared<std::atomic<int>>(0);
        bb::ImportOptions options;
        options.cancelled = [this] { return closing_.load(std::memory_order_relaxed); };
        options.onProgress = [this, ticks](size_t done, size_t total, std::string_view book) {
            if (done != total && ticks->fetch_add(1) % 50 != 0)
                return;
            const QString bookName = QString::fromUtf8(book.data(), int(book.size()));
            QMetaObject::invokeMethod(this, [this, done, total, bookName] {
                progress_ = { { QStringLiteral("done"), qulonglong(done) },
                              { QStringLiteral("total"), qulonglong(total) },
                              { QStringLiteral("current"), bookName } };
                emit bibleProgressChanged();
            }, Qt::QueuedConnection);
        };
        auto r = bb::BibleEngine::Instance().Import(
            std::string_view(data.constData(), size_t(data.size())), ext, options);
        QMetaObject::invokeMethod(this, [this, r, name] {
            importing_ = false;
            progress_ = {};
            emit bibleImportingChanged();
            emit bibleProgressChanged();
            if (!r.ok()) {
                EventBus::instance().notify(qstr(r.error().message), QStringLiteral("error"),
                                            QObject::tr("Couldn't install the Bible"),
                                            QStringLiteral("bible.import"));
                return;
            }
            refreshBiblesOffThread();
            EventBus::instance().notify(name, QStringLiteral("success"),
                                        QObject::tr("Bible installed"), QStringLiteral("bible.import"));
        }, Qt::QueuedConnection);
    });
    loader_ = worker;
    connect(worker, &QThread::finished, worker, &QObject::deleteLater);
    // Nothing is waited for here: SearchService::shutdown() (aboutToQuit, before
    // the engine teardown) cancels this import and joins it — see the header.
    worker->start();
    return true;
}

void SearchService::shutdown()
{
    // The ONE join that keeps a Bible import from reading the engine after
    // Kernel::Shutdown() has cleared it: main.cpp calls this before the engine
    // goes down, and the import is the only work here that owns its thread.
    // The import polls closing_ before each verse, so once indexing is under way
    // this waits out a single verse; only the provider parse of the file being
    // read cannot be interrupted (the old 20 s ceiling sat in a later
    // aboutToQuit handler, i.e. AFTER the teardown, so it delayed the exit
    // without protecting anything).
    closing_.store(true, std::memory_order_relaxed);
    if (!loader_)
        return;
    QElapsedTimer clock;
    clock.start();
    loader_->wait();
    if (clock.elapsed() > 250)
        qInfo().noquote() << QStringLiteral("SearchService: the Bible import stopped after %1 ms")
                                 .arg(clock.elapsed());
}