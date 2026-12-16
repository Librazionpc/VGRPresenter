#include "services/MixService.h"

#include "models/BusListModel.h"
#include "models/VideoSourceListModel.h"
#include "services/EngineBridge.h"
#include "services/EngineWorker.h"
#include "services/SpeakerService.h"

#include "modules/production/AudioMixer.hpp"
#include "modules/production/EffectRack.hpp"
#include "modules/production/ProductionEngine.hpp"

#include <QCoreApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QQmlEngine>

#include <algorithm>
#include <cmath>
#include <set>
#include <string>
#include <vector>

namespace prod = bps::production;

namespace {
constexpr const char *kBusEffectsMeta = "uiEffects";   // the bus node's own rack (as the speaker node keeps its)

QString EffectsToText(const QList<AudioEffect> &effects)
{
    return QString::fromUtf8(
        QJsonDocument(AudioInputListModel::effectsToJson(effects)).toJson(QJsonDocument::Compact));
}

void ApplyEffectsText(const std::string &text, QList<AudioEffect> &effects)
{
    AudioInputListModel::applyEffectsJson(QJsonDocument::fromJson(QByteArray::fromStdString(text)).array(), effects);
}

std::vector<prod::ProcessingStage> ChainOf(const QList<AudioEffect> &effects)
{
    std::vector<prod::rack::EffectSetting> settings;
    for (const AudioEffect &e : effects) {
        prod::rack::EffectSetting setting{e.key.toStdString(), e.enabled, e.value, {}};
        for (int slot = 0; slot < e.eqGains.size() && slot < prod::rack::kEqBands; ++slot)
            setting.eqGainsDb[slot] = e.eqGains.at(slot);
        settings.push_back(setting);
    }
    return prod::rack::Chain(settings);
}

bool IsSilentBus(const prod::NodeInfo &node)
{
    return node.kind != prod::NodeKind::Bus || node.signalType != prod::SignalType::Audio;
}
} // namespace

MixService *MixService::instance()
{
    static MixService *service = new MixService(QCoreApplication::instance());
    return service;
}

MixService *MixService::create(QQmlEngine *, QJSEngine *)
{
    MixService *service = instance();
    QQmlEngine::setObjectOwnership(service, QQmlEngine::CppOwnership);
    return service;
}

MixService::MixService(QObject *parent)
    : QObject(parent)
{
    writeTimer_.setSingleShot(true);
    writeTimer_.setInterval(120);
    connect(&writeTimer_, &QTimer::timeout, this, &MixService::write);
}

QVariantList MixService::sources() const
{
    QVariantList list;
    for (const Entry &e : entries_) {
        const bool shaped = e.delayMs > 0
            || std::any_of(e.effects.cbegin(), e.effects.cend(), [](const AudioEffect &fx) { return fx.enabled; });
        list.append(QVariantMap{
            {QStringLiteral("id"), e.id},
            {QStringLiteral("name"), e.name},
            {QStringLiteral("kind"), e.kind},
            {QStringLiteral("left"), e.left},
            {QStringLiteral("right"), e.right},
            {QStringLiteral("level"), e.level},
            {QStringLiteral("delayMs"), e.delayMs},
            {QStringLiteral("shaped"), shaped},
        });
    }
    return list;
}

int MixService::overallDelayMs() const
{
    return overall_.delayMs;
}

QString MixService::nameOf(const QString &nodeId, const QString &kind) const
{
    if (kind == QLatin1String("media"))
        return tr("File on air");
    if (kind == QLatin1String("bus")) {
        if (BusListModel *buses = BusListModel::Instance())
            for (int row = 0; row < buses->rowCount(); ++row) {
                const QVariantMap bus = buses->getBus(row);
                if (bus.value(QStringLiteral("engineId")).toString() == nodeId)
                    return bus.value(QStringLiteral("name")).toString();
            }
        return tr("Bus");
    }
    const bool video = kind == QLatin1String("video");
    QAbstractListModel *roster = video ? static_cast<QAbstractListModel *>(VideoSourceListModel::Instance())
                                       : static_cast<QAbstractListModel *>(AudioInputListModel::Instance());
    const int role = video ? static_cast<int>(VideoSourceListModel::NameRole)
                           : static_cast<int>(AudioInputListModel::NameRole);
    if (roster)
        for (int row = 0; row < roster->rowCount(); ++row) {
            const QString id = video ? BusListModel::videoSourceNodeId(row) : BusListModel::audioSourceNodeId(row);
            if (id == nodeId)
                return roster->data(roster->index(row, 0), role).toString();
        }
    return tr("Source");
}

void MixService::open(const QString &destination)
{
    if (writeTimer_.isActive()) {   // what was being edited is saved to ITS destination first
        writeTimer_.stop();
        write();
    }
    destination_ = destination;
    entries_.clear();
    before_.clear();
    overall_ = Entry();
    overall_.effects = SpeakerService::startingEffects();
    overallBefore_ = overall_;
    dirty_.clear();
    gainsBefore_.clear();
    matrixBefore_.clear();
    loaded_ = false;
    touched_ = false;
    const int asked = ++opened_;
    ++revision_;
    emit changed();
    if (destination.isEmpty() || !EngineBridge::instance().booted())
        return;

    const QList<AudioEffect> starting = SpeakerService::startingEffects();
    const std::string dest = destination.toStdString();
    vgr::EngineWorker::instance().runOffThread([this, asked, dest, starting] {
        auto &graph = prod::ProductionEngine::Instance().Graph();
        const auto node = graph.GetNode(dest);
        if (!node.ok())
            return;
        const prod::NodeInfo info = node.value();

        // What feeds this destination, as { node id, kind }.
        std::vector<std::pair<std::string, QString>> feeds;
        const auto add = [&feeds](const std::string &id, const QString &kind) {
            for (const auto &have : feeds)
                if (have.first == id)
                    return;
            feeds.emplace_back(id, kind);
        };
        if (info.kind == prod::NodeKind::Bus) {
            // A video source's sound arrives on the bus's sound plane too (see the mixer's FeedsForBus).
            std::vector<std::string> planes{dest};
            if (dest.ends_with("#a"))
                planes.push_back(dest.substr(0, dest.size() - 2) + "#v");
            for (const std::string &plane : planes)
                for (const std::string &up : graph.Upstream(plane)) {
                    const auto source = graph.GetNode(up);
                    if (source.ok() && source.value().kind == prod::NodeKind::Source)
                        add(up, up.starts_with("vsrc:") ? QStringLiteral("video") : QStringLiteral("audio"));
                }
        } else if (const auto snap = graph.PublishedSnapshot()) {
            // The speakers hear a bus wired to them, or to an output that is itself on the speakers.
            const bool speakers = dest == prod::kSpeakersOutputId;
            const auto reaches = [&](std::string_view plane) {
                for (const std::string &to : prod::SoundTargetsOf(*snap, plane)) {
                    if (to == dest)
                        return true;
                    const auto target = snap->nodes.find(to);
                    if (speakers && target != snap->nodes.end() && target->second.kind == prod::NodeKind::Output
                        && prod::OutputOnSpeakers(target->second))
                        return true;
                }
                return false;
            };
            for (const auto &[id, bus] : snap->nodes)
                if (!IsSilentBus(bus) && reaches(id))
                    add(id, QStringLiteral("bus"));
            if (prod::SoundTargetsOf(*snap, prod::kMediaSoundNodeId).count(dest) != 0)
                add(prod::kMediaSoundNodeId, QStringLiteral("media"));
        }

        QList<Entry> entries;
        for (const auto &[id, kind] : feeds) {
            Entry entry;
            entry.id = QString::fromStdString(id);
            entry.kind = kind;
            entry.effects = starting;
            const auto send = info.sends.find(id);
            if (send != info.sends.end()) {
                const prod::SendSettings &s = send->second;
                entry.level = s.mute ? 0.0 : std::clamp(100.0 * std::pow(10.0, s.gainDb / 20.0), 0.0, 100.0);
                entry.delayMs = std::clamp(s.delayMs, 0, 1000);
                entry.left = s.left;
                entry.right = s.right;
                if (!s.ui.empty())
                    ApplyEffectsText(s.ui, entry.effects);
            }
            entries.append(entry);
        }
        Entry overall;
        overall.effects = starting;
        if (info.kind == prod::NodeKind::Bus) {
            const auto delay = info.meta.find(prod::kDelayMeta);
            if (delay != info.meta.end())
                overall.delayMs = std::clamp(QString::fromStdString(delay->second).toInt(), 0, 1000);
            const auto fx = info.meta.find(kBusEffectsMeta);
            if (fx != info.meta.end())
                ApplyEffectsText(fx->second, overall.effects);
        }

        vgr::EngineWorker::onInterfaceThread(this, [this, asked, entries, overall]() mutable {
            if (asked != opened_)
                return;
            // Names come from the lists the screens show (interface thread only).
            for (Entry &entry : entries)
                entry.name = nameOf(entry.id, entry.kind);
            std::sort(entries.begin(), entries.end(), [](const Entry &a, const Entry &b) {
                return a.name.localeAwareCompare(b.name) < 0;
            });
            entries_ = entries;
            before_ = entries;
            overall_ = overall;
            overallBefore_ = overall;
            loaded_ = true;
            ++revision_;
            emit changed();
        });
    });
}

void MixService::close()
{
    if (writeTimer_.isActive()) {
        writeTimer_.stop();
        write();
    }
    destination_.clear();
    ++opened_;
}

void MixService::revert()
{
    if (!loaded_ || !touched_)
        return;
    touched_ = false;
    entries_ = before_;
    overall_ = overallBefore_;
    restoreChannels();
    // Everything goes back, including what an earlier write already sent to the engine.
    for (const Entry &entry : entries_)
        dirty_.insert(entry.id);
    dirty_.insert(QString());
    writeTimer_.stop();
    write();
    ++revision_;
    emit changed();
}

int MixService::rosterRow(const QString &source) const
{
    for (const Entry &entry : entries_) {
        if (entry.id != source || (entry.kind != QLatin1String("audio") && entry.kind != QLatin1String("video")))
            continue;
        const bool video = entry.kind == QLatin1String("video");
        const QAbstractListModel *roster = video
            ? static_cast<QAbstractListModel *>(VideoSourceListModel::Instance())
            : static_cast<QAbstractListModel *>(AudioInputListModel::Instance());
        for (int row = 0; roster && row < roster->rowCount(); ++row)
            if ((video ? BusListModel::videoSourceNodeId(row) : BusListModel::audioSourceNodeId(row)) == source)
                return row;
    }
    return -1;
}

void MixService::forget(const QString &source)
{
    const qsizetype removed = entries_.removeIf([&source](const Entry &e) { return e.id == source; });
    if (removed == 0)
        return;
    dirty_.remove(source);
    ++revision_;
    emit changed();
}

MixService::Entry *MixService::find(const QString &source)
{
    if (!loaded_)
        return nullptr;
    if (source.isEmpty())
        return &overall_;
    for (Entry &entry : entries_)
        if (entry.id == source)
            return &entry;
    return nullptr;
}

const MixService::Entry *MixService::find(const QString &source) const
{
    return const_cast<MixService *>(this)->find(source);
}

void MixService::edited(const QString &source)
{
    dirty_.insert(source);
    touched_ = true;
    ++revision_;
    emit changed();
    writeTimer_.start();
}

void MixService::setSide(const QString &source, int side, bool on)
{
    Entry *entry = find(source);
    if (!entry || source.isEmpty())
        return;
    bool &value = side == 0 ? entry->left : entry->right;
    if (value == on)
        return;
    value = on;
    edited(source);
}

void MixService::setLevel(const QString &source, qreal level)
{
    Entry *entry = find(source);
    const qreal clamped = std::clamp(level, 0.0, 100.0);
    if (!entry || source.isEmpty() || qFuzzyCompare(entry->level + 1.0, clamped + 1.0))
        return;
    entry->level = clamped;
    edited(source);
}

void MixService::setDelayMs(const QString &source, int delayMs)
{
    Entry *entry = find(source);
    const int clamped = std::clamp(delayMs, 0, 1000);
    if (!entry || entry->delayMs == clamped)
        return;
    entry->delayMs = clamped;
    edited(source);
}

QVariantList MixService::effects(const QString &source) const
{
    QVariantList list;
    const Entry *entry = find(source);
    const QList<AudioEffect> effects = entry ? entry->effects : SpeakerService::startingEffects();
    for (const AudioEffect &effect : effects)
        list.append(AudioInputListModel::effectToVariant(effect));
    return list;
}

void MixService::setEffectEnabled(const QString &source, const QString &key, bool enabled)
{
    Entry *entry = find(source);
    if (!entry)
        return;
    for (AudioEffect &e : entry->effects) {
        if (e.key != key || e.enabled == enabled)
            continue;
        e.enabled = enabled;
        edited(source);
        return;
    }
}

void MixService::setEffectValue(const QString &source, const QString &key, qreal value)
{
    Entry *entry = find(source);
    if (entry && AudioInputListModel::changeEffectValue(entry->effects, key, value))
        edited(source);
}

void MixService::setEqBand(const QString &source, int slot, qreal gainDb)
{
    Entry *entry = find(source);
    if (entry && AudioInputListModel::changeEqGain(entry->effects, slot, gainDb))
        edited(source);
}

bool MixService::isVideo(const QString &source) const
{
    const Entry *entry = find(source);
    return entry && entry->kind == QLatin1String("video");
}

qreal MixService::channelGain(const QString &source, int channel) const
{
    const int row = rosterRow(source);
    if (row < 0)
        return 1.0;
    return isVideo(source) ? VideoSourceListModel::Instance()->channelGain(row, channel)
                           : AudioInputListModel::Instance()->channelGain(row, channel);
}

qreal MixService::channelTrim(const QString &source, int channel) const
{
    const int row = rosterRow(source);
    if (row < 0)
        return 1.0;
    return isVideo(source) ? VideoSourceListModel::Instance()->channelTrim(row, channel)
                           : AudioInputListModel::Instance()->channelTrim(row, channel);
}

int MixService::channelMatrix(const QString &source) const
{
    const int row = rosterRow(source);
    if (row < 0)
        return -1;
    return isVideo(source) ? VideoSourceListModel::Instance()->channelMatrix(row)
                           : AudioInputListModel::Instance()->channelMatrix(row);
}

void MixService::setChannelGain(const QString &source, int channel, qreal gain)
{
    const int row = rosterRow(source);
    if (row < 0 || channel < 0)
        return;
    QHash<int, qreal> &before = gainsBefore_[source];
    if (!before.contains(channel))
        before.insert(channel, channelGain(source, channel));
    touched_ = true;
    if (isVideo(source))
        VideoSourceListModel::Instance()->setChannelGain(row, channel, gain);
    else
        AudioInputListModel::Instance()->setChannelGain(row, channel, gain);
}

void MixService::setChannelMatrix(const QString &source, int matrix)
{
    const int row = rosterRow(source);
    if (row < 0)
        return;
    if (!matrixBefore_.contains(source))
        matrixBefore_.insert(source, channelMatrix(source));
    touched_ = true;
    if (isVideo(source))
        VideoSourceListModel::Instance()->setChannelMatrix(row, matrix);
    else
        AudioInputListModel::Instance()->setChannelMatrix(row, matrix);
}

void MixService::restoreChannels()
{
    for (auto source = gainsBefore_.cbegin(); source != gainsBefore_.cend(); ++source) {
        const int row = rosterRow(source.key());
        if (row < 0)
            continue;
        for (auto channel = source.value().cbegin(); channel != source.value().cend(); ++channel) {
            if (isVideo(source.key()))
                VideoSourceListModel::Instance()->setChannelGain(row, channel.key(), channel.value());
            else
                AudioInputListModel::Instance()->setChannelGain(row, channel.key(), channel.value());
        }
    }
    for (auto source = matrixBefore_.cbegin(); source != matrixBefore_.cend(); ++source) {
        const int row = rosterRow(source.key());
        if (row < 0)
            continue;
        if (isVideo(source.key()))
            VideoSourceListModel::Instance()->setChannelMatrix(row, source.value());
        else
            AudioInputListModel::Instance()->setChannelMatrix(row, source.value());
    }
    gainsBefore_.clear();
    matrixBefore_.clear();
}

void MixService::write()
{
    if (destination_.isEmpty() || dirty_.isEmpty() || !EngineBridge::instance().booted())
        return;
    const std::string dest = destination_.toStdString();
    const QList<AudioEffect> starting = SpeakerService::startingEffects();
    const QString untouched = EffectsToText(starting);

    std::vector<std::pair<std::string, prod::SendSettings>> sends;
    for (const Entry &entry : std::as_const(entries_)) {
        if (!dirty_.contains(entry.id))
            continue;
        prod::SendSettings send;
        send.mute = entry.level <= 0.0;
        send.gainDb = send.mute ? 0.0 : 20.0 * std::log10(entry.level / 100.0);
        send.left = entry.left;
        send.right = entry.right;
        send.delayMs = entry.delayMs;
        send.processing = ChainOf(entry.effects);
        const QString fx = EffectsToText(entry.effects);
        if (fx != untouched)   // a switched-off effect keeps its value; an untouched rack keeps nothing
            send.ui = fx.toStdString();
        sends.emplace_back(entry.id.toStdString(), send);
    }
    const bool overall = dirty_.contains(QString());
    const Entry bus = overall_;
    dirty_.clear();

    vgr::EngineWorker::instance().runOffThread([this, dest, sends, overall, bus] {
        auto &graph = prod::ProductionEngine::Instance().Graph();
        const auto node = graph.GetNode(dest);
        if (!node.ok())
            return;
        const bool ownsEdit = graph.BeginEdit().ok();
        for (const auto &[source, send] : sends)
            (void)graph.SetSend(dest, source, send);
        if (overall && node.value().kind == prod::NodeKind::Bus) {
            (void)graph.SetMeta(dest, prod::kDelayMeta, std::to_string(bus.delayMs));
            (void)graph.SetMeta(dest, kBusEffectsMeta, EffectsToText(bus.effects).toStdString());
            AudioInputListModel::writeProcessing(graph, dest, bus.effects);
        }
        if (ownsEdit)
            (void)graph.CommitEdit();
        // A file on air has to go through the mixer when the speakers treat it: the Speakers service decides that.
        if (dest == prod::kSpeakersOutputId)
            vgr::EngineWorker::onInterfaceThread(this, [] { SpeakerService::instance()->reload(); });
    });
}
