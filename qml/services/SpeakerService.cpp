#include "services/SpeakerService.h"

#include "models/ChannelTrim.h"
#include "models/OutputListModel.h"
#include "services/EngineBridge.h"
#include "services/EngineWorker.h"
#include "services/EventBus.h"
#include "services/RoutingService.h"

#include "modules/audio/AudioEngine.hpp"
#include "modules/production/ProductionEngine.hpp"

#include <QAudioDevice>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMediaDevices>

#include <algorithm>
#include <cmath>
#include <string>

namespace {
constexpr const char *kEffectsMeta = "uiEffects";

std::string SideKey(const char *what, int side)
{
    return std::string(what) + std::to_string(side);
}

// The rack as the node keeps it. The processing chain holds the ENABLED effects alone,
// so an effect switched off would otherwise forget its value.
std::string EffectsToText(const QList<AudioEffect> &effects)
{
    return QJsonDocument(AudioInputListModel::effectsToJson(effects))
        .toJson(QJsonDocument::Compact).toStdString();
}

void ApplyEffectsText(const QByteArray &text, QList<AudioEffect> &effects)
{
    AudioInputListModel::applyEffectsJson(QJsonDocument::fromJson(text).array(), effects);
}
} // namespace

QPointer<SpeakerService> SpeakerService::s_instance;

SpeakerService *SpeakerService::instance()
{
    if (!s_instance)
        s_instance = new SpeakerService(nullptr);
    return s_instance;
}

SpeakerService *SpeakerService::create(QQmlEngine *, QJSEngine *)
{
    // engine-owned: instance() `new`s it (never a static), so the engine deleting it at teardown is correct; s_instance is a QPointer.
    return instance();
}

SpeakerService::SpeakerService(QObject *parent)
    : QObject(parent)
{
    state_.effects = startingEffects();
    writeTimer_.setSingleShot(true);
    writeTimer_.setInterval(120);
    connect(&writeTimer_, &QTimer::timeout, this, &SpeakerService::write);

    auto &bridge = EngineBridge::instance();
    connect(&bridge, &EngineBridge::bootedChanged, this, &SpeakerService::reload);
    QTimer::singleShot(0, this, &SpeakerService::reload);
}

SpeakerService::~SpeakerService() = default;

// The input rack's own list (everything starts off), with the speakers' gain starting
// level: switching it on changes nothing until it is moved.
QList<AudioEffect> SpeakerService::startingEffects()
{
    QList<AudioEffect> effects = AudioInputListModel::defaultEffects();
    for (AudioEffect &e : effects)
        if (e.key == QLatin1String("gain"))
            e.value = 0;
    return effects;
}

bool SpeakerService::shapesSound() const
{
    if (state_.mediaShaped || state_.delayMs > 0 || channelGain(0) < 1.0 || channelGain(1) < 1.0)
        return true;
    return std::any_of(state_.effects.cbegin(), state_.effects.cend(),
                       [](const AudioEffect &e) { return e.enabled; });
}

QVariantList SpeakerService::effects() const
{
    QVariantList list;
    for (const AudioEffect &effect : cur().effects)
        list.append(AudioInputListModel::effectToVariant(effect));
    return list;
}

void SpeakerService::useOutput(const QString &nodeId)
{
    if (bound_ == nodeId)
        return;
    if (writeTimer_.isActive()) {   // what was being edited is saved to ITS node first
        writeTimer_.stop();
        write();
    }
    bound_ = nodeId;
    boundLoaded_ = false;
    reloadRetries_ = 0;
    extra_ = State();
    extra_.effects = startingEffects();
    ++edits_;       // a read that was asking for the other node is stale
    ++revision_;
    emit changed();
    if (!bound_.isEmpty())
        reload();
}

QVariantMap SpeakerService::devicesInUse(int exceptRow, bool forSpeakersCard) const
{
    QVariantMap out;
    const QVariantList devices = EngineBridge::instance().audioDevices();
    // `wanted` is a device id, a device name, or empty for the system's default.
    const auto take = [&devices, &out](const QString &wanted, const QString &holder) {
        for (const QVariant &entry : devices) {
            const QVariantMap device = entry.toMap();
            if (device.value(QStringLiteral("isInput")).toBool())
                continue;
            const QString id = device.value(QStringLiteral("id")).toString();
            const QString name = device.value(QStringLiteral("label")).toString();
            if (wanted.isEmpty() ? !device.value(QStringLiteral("isDefault")).toBool()
                                 : wanted != id && wanted != name)
                continue;
            out.insert(id, holder);
            out.insert(name, holder);
        }
    };
    const auto *routing = RoutingService::instance();
    if (!forSpeakersCard && routing && routing->speakersEnabled())
        take(state_.device, tr("the Speakers"));
    const auto *outputs = OutputListModel::instance();
    for (int row = 0; outputs && row < outputs->rowCount(); ++row) {
        if (row == exceptRow)
            continue;
        const QModelIndex index = outputs->index(row);
        const QString device = outputs->data(index, OutputListModel::AudioDeviceRole).toString();
        if (!device.isEmpty())
            take(device, tr("“%1”").arg(outputs->data(index, OutputListModel::NameRole).toString()));
    }
    return out;
}

void SpeakerService::setDevice(const QString &name)
{
    if (cur().device == name)
        return;
    cur().device = name;
    edited();
}

void SpeakerService::setLevel(qreal level)
{
    const qreal clamped = std::clamp(level, 0.0, 100.0);
    if (qFuzzyCompare(cur().level + 1.0, clamped + 1.0))
        return;
    cur().level = clamped;
    edited();
}

void SpeakerService::setDelayMs(int delayMs)
{
    const int clamped = std::clamp(delayMs, 0, 1000);
    if (cur().delayMs == clamped)
        return;
    cur().delayMs = clamped;
    edited();
}

qreal SpeakerService::channelGain(int channel) const
{
    return channel >= 0 && channel < cur().gains.size() ? cur().gains.at(channel) : 1.0;
}

void SpeakerService::setChannelGain(int channel, qreal gain)
{
    if (channel < 0 || channel >= cur().gains.size())
        return;
    const qreal clamped = std::clamp(gain, 0.0, 1.0);
    if (!channeltrim::setChannelValue(cur().gains, channel, clamped, channeltrim::unity()))
        return;
    if (channeltrim::remembersTrim(clamped))
        channeltrim::setChannelValue(cur().trims, channel, clamped, channeltrim::closed());
    edited();
}

qreal SpeakerService::channelTrim(int channel) const
{
    const qreal remembered = channel >= 0 && channel < cur().trims.size()
        ? cur().trims.at(channel) : channeltrim::closed();
    return channeltrim::reopenGain(remembered, channelGain(channel));
}

void SpeakerService::setEffectEnabled(const QString &key, bool enabled)
{
    for (AudioEffect &e : cur().effects) {
        if (e.key != key || e.enabled == enabled)
            continue;
        e.enabled = enabled;
        edited();
        return;
    }
}

void SpeakerService::setEffectValue(const QString &key, qreal value)
{
    if (AudioInputListModel::changeEffectValue(cur().effects, key, value))
        edited();
}

void SpeakerService::setEqBand(int slot, qreal gainDb)
{
    if (AudioInputListModel::changeEqGain(cur().effects, slot, gainDb))
        edited();
}

QVariantMap SpeakerService::snapshot() const
{
    return {
        {QStringLiteral("device"), cur().device},
        {QStringLiteral("level"), cur().level},
        {QStringLiteral("delayMs"), cur().delayMs},
        {QStringLiteral("left"), channelGain(0)},
        {QStringLiteral("right"), channelGain(1)},
        {QStringLiteral("effects"), QString::fromStdString(EffectsToText(cur().effects))},
    };
}

void SpeakerService::restore(const QVariantMap &saved)
{
    if (saved.isEmpty() || saved == snapshot())
        return;
    State &s = cur();
    s.device = saved.value(QStringLiteral("device")).toString();
    s.level = saved.value(QStringLiteral("level"), 100).toDouble();
    s.delayMs = saved.value(QStringLiteral("delayMs")).toInt();
    s.gains = {saved.value(QStringLiteral("left"), 1.0).toDouble(),
               saved.value(QStringLiteral("right"), 1.0).toDouble()};
    s.effects = startingEffects();
    ApplyEffectsText(saved.value(QStringLiteral("effects")).toString().toUtf8(), s.effects);
    edited();
}

QVariantList SpeakerService::meterLevels() const
{
    const auto &engine = bps::audio::AudioEngine::Instance();
    return {engine.SpeakerFeedPeak(0), engine.SpeakerFeedPeak(1)};
}

void SpeakerService::watchForFeedback()
{
    if (feedbackTimer_.isActive())
        return;
    feedbackTimer_.setInterval(2000);
    connect(&feedbackTimer_, &QTimer::timeout, this, &SpeakerService::checkFeedback);
    feedbackTimer_.start();
}

void SpeakerService::checkFeedback()
{
    if (!EngineBridge::instance().booted())
        return;
    vgr::EngineWorker::instance().runPooledOffThread([this] {
        QStringList heard;
        for (const std::string &device : bps::audio::AudioEngine::Instance().DevicesOnSpeakers())
            heard.append(QString::fromStdString(device));
        vgr::EngineWorker::onInterfaceThread(this, [this, heard] {
            QString microphone;
            if (!heard.isEmpty()) {
                const QString speakers = state_.device.isEmpty()
                    ? QMediaDevices::defaultAudioOutput().description() : state_.device;
                for (const QString &name : heard)
                    if (bps::audio::AudioEngine::CanFeedBack(name.toStdString(), speakers.toStdString())) {
                        microphone = name;
                        break;
                    }
            }
            if (!microphone.isEmpty() && microphone != feedbackWarned_)
                EventBus::instance().notify(
                    tr("“%1” is playing through this computer’s own speakers. If you hear a whistle, "
                       "mute one of them or use headphones.").arg(microphone),
                    QStringLiteral("warning"), tr("Speakers"), QStringLiteral("audio.feedback"));
            feedbackWarned_ = microphone;
        });
    });
}

void SpeakerService::edited()
{
    if (!loaded())
        return;   // the dialog waits for loaded; a write now would save defaults over the user's
    ++edits_;
    ++revision_;
    emit changed();
    writeTimer_.start();
}

void SpeakerService::write()
{
    if (!EngineBridge::instance().booted())
        return;
    const State state = cur();
    const bool extra = !bound_.isEmpty();
    const std::string boundNode = bound_.toStdString();
    vgr::EngineWorker::instance().runOffThread([state, extra, boundNode] {
        namespace prod = bps::production;
        auto &graph = prod::ProductionEngine::Instance().Graph();
        const std::string node = extra ? boundNode : std::string(prod::kSpeakersOutputId);
        if (!graph.HasNode(node))
            return;
        const bool ownsEdit = graph.BeginEdit().ok();

        prod::VolumeControl volume;
        if (auto current = graph.Volume(node); current.ok())
            volume = current.value();
        volume.mute = state.level <= 0.0;
        volume.gainDb = volume.mute ? 0.0 : 20.0 * std::log10(state.level / 100.0);
        (void)graph.SetVolume(node, volume);

        // An extra output's device is the roster row's, not this node meta (see useOutput).
        if (!extra)
            (void)graph.SetMeta(node, prod::kSpeakerDeviceMeta, state.device.toStdString());
        (void)graph.SetMeta(node, prod::kDelayMeta, std::to_string(state.delayMs));
        for (int side = 0; side < 2; ++side) {
            (void)graph.SetMeta(node, SideKey("uiChannelGain", side),
                                std::to_string(state.gains.value(side, 1.0)));
            (void)graph.SetMeta(node, SideKey("uiChannelTrim", side),
                                std::to_string(state.trims.value(side, 1.0)));
        }
        (void)graph.SetMeta(node, kEffectsMeta, EffectsToText(state.effects));
        AudioInputListModel::writeProcessing(graph, node, state.effects);

        if (ownsEdit)
            (void)graph.CommitEdit();
    });
}

void SpeakerService::reload()
{
    if (!EngineBridge::instance().booted())
        return;
    if (writeTimer_.isActive()) {   // what is waiting to be saved goes first (one ordered worker)
        writeTimer_.stop();
        write();
    }
    const int asked = edits_;
    const QString boundAtAsk = bound_;
    vgr::EngineWorker::instance().runOffThread([this, asked, boundAtAsk] {
        namespace prod = bps::production;
        const std::string wanted = boundAtAsk.isEmpty() ? std::string(prod::kSpeakersOutputId)
                                                        : boundAtAsk.toStdString();
        const auto node = prod::ProductionEngine::Instance().Graph().GetNode(wanted);
        if (!node.ok()) {
            // A speaker output just added: its graph node is made by the routing refresh, a moment behind.
            vgr::EngineWorker::onInterfaceThread(this, [this, boundAtAsk] {
                if (boundAtAsk.isEmpty() || boundAtAsk != bound_ || boundLoaded_ || ++reloadRetries_ > 30)
                    return;
                QTimer::singleShot(100, this, &SpeakerService::reload);
            });
            return;
        }
        const prod::NodeInfo &info = node.value();
        const auto meta = [&info](const std::string &key) {
            const auto it = info.meta.find(key);
            return it == info.meta.end() ? QString() : QString::fromStdString(it->second);
        };
        State state;
        state.device = meta(prod::kSpeakerDeviceMeta);
        state.level = info.volume.mute ? 0.0
            : std::clamp(100.0 * std::pow(10.0, info.volume.gainDb / 20.0), 0.0, 100.0);
        state.delayMs = std::clamp(meta(prod::kDelayMeta).toInt(), 0, 1000);
        for (int side = 0; side < 2; ++side) {
            const QString gain = meta(SideKey("uiChannelGain", side));
            const QString trim = meta(SideKey("uiChannelTrim", side));
            if (!gain.isEmpty())
                state.gains[side] = std::clamp(gain.toDouble(), 0.0, 1.0);
            if (!trim.isEmpty())
                state.trims[side] = std::clamp(trim.toDouble(), 0.0, 1.0);
        }
        state.effects = startingEffects();
        ApplyEffectsText(meta(kEffectsMeta).toUtf8(), state.effects);
        const auto media = info.sends.find(prod::kMediaSoundNodeId);
        state.mediaShaped = media != info.sends.end() && !media->second.Neutral();

        vgr::EngineWorker::onInterfaceThread(this, [this, asked, state, boundAtAsk] {
            if (asked != edits_ || boundAtAsk != bound_)
                return;
            if (boundAtAsk.isEmpty()) {
                state_ = state;
                loaded_ = true;
            } else {
                extra_ = state;
                boundLoaded_ = true;
            }
            ++revision_;
            emit changed();
        });
    });
}
