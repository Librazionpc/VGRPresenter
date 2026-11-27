#include "services/ListVariableService.h"

#include "modules/presentation/LiveOutputController.hpp"
#include "modules/presentation/VariableText.hpp"
#include "platform/PlatformAccessor.hpp"
#include "services/EngineBridge.h"
#include "services/EngineWorker.h"

#include <QJSEngine>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMetaObject>
#include <QPointer>

#include <algorithm>
#include <string>
#include <unordered_map>
#include <utility>

namespace {

// The store's own file beside the readers' records — NOT a settings key (a Text setting is capped at
// 4,096 characters, and a day's History can be longer than that).
const QString kFileName = QStringLiteral("list_variables.json");
const QString kListsKey = QStringLiteral("lists");

std::string storePath()
{
    auto &platform = bps::platform::PlatformAccessor::Get();
    return platform.Filesystem().Join(platform.Paths().UserDataDir(), kFileName.toStdString());
}

QString str(const QVariantMap &m, const char *key)
{
    return m.value(QLatin1String(key)).toString();
}

} // namespace

ListVariableService &ListVariableService::instance()
{
    static ListVariableService service;
    return service;
}

ListVariableService *ListVariableService::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    QJSEngine::setObjectOwnership(&instance(), QJSEngine::CppOwnership);
    return &instance();
}

ListVariableService::ListVariableService(QObject *parent) : QObject(parent) {}

// ---- persistence ---------------------------------------------------------------------------
// One read, on the shared worker (never the interface thread: the Functions page binds to this), answered
// back here; a write is serialized here and written atomically on that same FIFO worker. A change made
// before the first read has landed is kept in memory and written once the file has been folded in — saving
// an unread store would empty the file.
void ListVariableService::warm()
{
    load();
}

void ListVariableService::load()
{
    if (loaded_ || requested_ || !EngineBridge::instance().booted())
        return;
    requested_ = true;
    QPointer<ListVariableService> self(this);
    vgr::EngineWorker::instance().runOffThread([self]() {
        std::string body;
        const auto read = bps::platform::PlatformAccessor::Get().Filesystem().ReadText(storePath());
        if (read.ok())
            body = read.value();   // a missing file is a first run, not a failure
        if (!self)
            return;
        vgr::EngineWorker::onInterfaceThread(self.data(), [self, body]() {
            if (self)
                self->adopt(QByteArray::fromStdString(body));
        });
    });
}

void ListVariableService::adopt(const QByteArray &body)
{
    loaded_ = true;
    requested_ = false;
    const QJsonDocument doc = QJsonDocument::fromJson(body);
    if (doc.isObject()) {
        const QJsonObject stored = doc.object().value(kListsKey).toObject();
        for (auto it = stored.constBegin(); it != stored.constEnd(); ++it) {
            QVariantList mine = lists_.value(it.key());
            for (const QJsonValue &v : it.value().toArray()) {
                const QVariantMap entry = v.toObject().toVariantMap();
                const QString eid = str(entry, "eid");
                // Whatever this run already holds is newer than the file: the file only adds.
                if (!eid.isEmpty() && listvar::indexOf(mine, eid) < 0)
                    mine.append(entry);
            }
            if (!lists_.contains(it.key()))
                order_.append(it.key());
            lists_.insert(it.key(), mine);
        }
    }
    if (savePending_)
        save();
    touched();
}

void ListVariableService::save()
{
    if (!loaded_ || !EngineBridge::instance().booted()) {
        savePending_ = true;   // adopt() writes it after the merge
        return;
    }
    savePending_ = false;
    QJsonObject lists;
    for (const QString &id : std::as_const(order_)) {
        QJsonArray arr;
        for (const QVariant &v : lists_.value(id))
            arr.append(QJsonObject::fromVariantMap(v.toMap()));
        lists.insert(id, arr);
    }
    QJsonObject doc;
    doc.insert(kListsKey, lists);
    const QByteArray body = QJsonDocument(doc).toJson(QJsonDocument::Compact);
    const std::string payload(body.constData(), static_cast<size_t>(body.size()));
    vgr::EngineWorker::instance().runOffThread([payload]() {
        (void)bps::platform::PlatformAccessor::Get().Filesystem().WriteAtomic(storePath(), payload);
    });
}

// ---- publishing to the engine ----------------------------------------------------------------
// The engine's list layer is replaced as a whole whenever anything moved, on the interface thread but
// queued out of the call that changed it (so a click never waits on the engine's catalog lock).
void ListVariableService::schedulePublish()
{
    if (publishQueued_)
        return;
    publishQueued_ = true;
    QMetaObject::invokeMethod(this, [this]() {
        publishQueued_ = false;
        publishNow();
    }, Qt::QueuedConnection);
}

void ListVariableService::publishNow()
{
    std::unordered_map<std::string, std::string> texts;
    for (const QString &id : std::as_const(order_))
        texts[id.toStdString()] = textFor(id).toStdString();
    // A scene's words are fixed when it is built, so a slide already on air is asked to compose once
    // more — the same nudge a text variable's edit gives (SettingsService::publishVariables).
    if (bps::presentation::SetListTexts(std::move(texts)))
        bps::live::LiveOutputController::Instance().RequestVariableRefresh();
}

void ListVariableService::touched()
{
    ++revision_;
    emit changed();
    schedulePublish();
}

// ---- reading ---------------------------------------------------------------------------------

QVariantList ListVariableService::entries(const QString &listId)
{
    load();
    return lists_.value(listId);
}

int ListVariableService::entryCount(const QString &listId)
{
    load();
    return static_cast<int>(lists_.value(listId).size());
}

QString ListVariableService::lineFor(const QVariantMap &entry)
{
    return listvar::lineFor(entry);
}

QString ListVariableService::textFor(const QString &listId)
{
    load();
    return listvar::text(lists_.value(listId));
}

// ---- writing ---------------------------------------------------------------------------------
int ListVariableService::push(const QString &listId, const QVariantList &incoming)
{
    if (listId.isEmpty())
        return 0;
    load();
    QVariantList list = lists_.value(listId);
    // The rules (keyed by source:key, switches kept, oldest first) are listvar::merge — see ListEntries.h.
    const int moved = listvar::merge(list, incoming);
    if (moved == 0)
        return 0;
    if (!lists_.contains(listId))
        order_.append(listId);
    lists_.insert(listId, list);
    save();
    touched();
    return moved;
}

bool ListVariableService::setEntryOn(const QString &listId, const QString &eid, bool on)
{
    load();
    QVariantList list = lists_.value(listId);
    const int at = listvar::indexOf(list, eid);
    if (at < 0)
        return false;
    QVariantMap entry = list.at(at).toMap();
    if (entry.value(QStringLiteral("on"), true).toBool() == on)
        return true;
    entry.insert(QStringLiteral("on"), on);
    list[at] = entry;
    lists_.insert(listId, list);
    save();
    touched();
    return true;
}

bool ListVariableService::setAllOn(const QString &listId, bool on)
{
    load();
    QVariantList list = lists_.value(listId);
    bool any = false;
    for (QVariant &v : list) {
        QVariantMap entry = v.toMap();
        if (entry.value(QStringLiteral("on"), true).toBool() != on) {
            entry.insert(QStringLiteral("on"), on);
            v = entry;
            any = true;
        }
    }
    if (!any)
        return false;
    lists_.insert(listId, list);
    save();
    touched();
    return true;
}

bool ListVariableService::removeEntry(const QString &listId, const QString &eid)
{
    load();
    QVariantList list = lists_.value(listId);
    const int at = listvar::indexOf(list, eid);
    if (at < 0)
        return false;
    list.removeAt(at);
    lists_.insert(listId, list);
    save();
    touched();
    return true;
}

void ListVariableService::clear(const QString &listId)
{
    load();
    if (lists_.value(listId).isEmpty())
        return;
    lists_.insert(listId, QVariantList());
    save();
    touched();
}

void ListVariableService::removeList(const QString &listId)
{
    load();
    if (!lists_.contains(listId))
        return;
    lists_.remove(listId);
    order_.removeAll(listId);
    save();
    touched();
}

int ListVariableService::pruneSource(const QString &listId, const QString &source, const QStringList &keepEids)
{
    load();
    if (!lists_.contains(listId) || source.isEmpty())
        return 0;
    QVariantList list = lists_.value(listId);
    const int removed = listvar::pruneSource(list, source, QSet<QString>(keepEids.begin(), keepEids.end()));
    if (removed == 0)
        return 0;
    lists_.insert(listId, list);
    save();
    touched();
    return removed;
}
