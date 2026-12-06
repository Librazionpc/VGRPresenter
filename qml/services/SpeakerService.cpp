#include "services/SpeakerService.h"

#include "models/ChannelTrim.h"
#include "services/EngineBridge.h"
#include "services/EngineWorker.h"
#include "services/EventBus.h"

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
    if (state_.delayMs > 0 || channelGain(0) < 1.0 || channelGain(1) < 1.0)
        return true;
    return std::any_of(state_.effects.cbegin(), state_.effects.cend(),
                       [](const AudioEffect &e) { return e.enabled; });
}

QVariantList SpeakerService::effects() const
{
    QVariantList list;
    for (const AudioEffect &effect : state_.effects)
        list.append(AudioInputListModel::effectToVariant(effect));
    return list;
}

void SpeakerService::setDevice(const QString &name)
{
    if (state_.device == name)
        return;
    state_.device = name;
    edited();
}

void SpeakerService::setLevel(qreal level)
{
    const qreal clamped = std::clamp(level, 0.0, 100.0);
    if (qFuzzyCompare(state_.level + 1.0, clamped + 1.0))
        return;
    state_.level = clamped;
    edited();
}

void SpeakerService::setDelayMs(int delayMs)
{
    const int clamped = std::clamp(delayMs, 0, 1000);
    if (state_.delayMs == clamped)
        return;
    state_.delayMs = clamped;
    edited();
}

qreal SpeakerService::channelGain(int channel) const
{
    return channel >= 0 && channel < state_.gains.size() ? state_.gains.at(channel) : 1.0;
}

void SpeakerService::setChannelGain(int channel, qreal gain)
{
    if (channel < 0 || channel >= state_.gains.size())
        return;
    const qreal clamped = std::clamp(gain, 0.0, 1.0);
    if (!channeltrim::setChannelValue(state_.gains, channel, clamped, channeltrim::unity()))
        return;
    if (channeltrim::remembersTrim(clamped))
        channeltrim::setChannelValue(state_.trims, channel, clamped, channeltrim::closed());
    edited();
}

qreal SpeakerService::channelTrim(int channel) const
{
    const qreal remembered = channel >= 0 && channel < state_.trims.size()
        ? state_.trims.at(channel) : channeltrim::closed();
    return channeltrim::reopenGain(remembered, channelGain(channel));
}

void SpeakerService::setEffectEnabled(const QString &key, bool enabled)
{
    for (AudioEffect &e : state_.effects) {
        if (e.key != key || e.enabled == enabled)
            continue;
        e.enabled = enabled;
        edited();
        return;
    }
}

void SpeakerService::setEffectValue(const QString &key, qreal value)
{
    if (AudioInputListModel::changeEffectValue(state_.effects, key, value))
        edited();
}

void SpeakerService::setEqBand(int slot, qreal gainDb)
{
    if (AudioInputListModel::changeEqGain(state_.effects, slot, gainDb))
        edited();
}

QVariantMap SpeakerService::snapshot() const
{
    return {
        {QStringLiteral("device"), state_.device},
        {QStringLiteral("level"), state_.level},
        {QStringLiteral("delayMs"), state_.delayMs},
        {QStringLiteral("left"), channelGain(0)},
        {QStringLiteral("right"), channelGain(1)},
        {QStringLiteral("effects"), QString::fromStdString(EffectsToText(state_.effects))},
    };
}

void SpeakerService::restore(const QVariantMap &saved)
{
    if (saved.isEmpty() || saved == snapshot())
        return;
    state_.device = saved.value(QStringLiteral("device")).toString();
    state_.level = saved.value(QStringLiteral("level"), 100).toDouble();
    state_.delayMs = saved.value(QStringLiteral("delayMs")).toInt();
    state_.gains = {saved.value(QStringLiteral("left"), 1.0).toDouble(),
                    saved.value(QStringLiteral("right"), 1.0).toDouble()};
    state_.effects = startingEffects();
    ApplyEffectsText(saved.value(QStringLiteral("effects")).toString().toUtf8(), state_.effects);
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
    if (!loaded_)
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
    const State state = state_;
    vgr::EngineWorker::instance().runOffThread([state] {
        namespace prod = bps::production;
        auto &graph = prod::ProductionEngine::Instance().Graph();
        const std::string node = prod::kSpeakersOutputId;
        if (!graph.HasNode(node))
            return;
        const bool ownsEdit = graph.BeginEdit().ok();

        prod::VolumeControl volume;
        if (auto current = graph.Volume(node); current.ok())
            volume = current.value();
        volume.mute = state.level <= 0.0;
        volume.gainDb = volume.mute ? 0.0 : 20.0 * std::log10(state.level / 100.0);
        (void)graph.SetVolume(node, volume);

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
    vgr::EngineWorker::instance().runOffThread([this, asked] {
        namespace prod = bps::production;
        const auto node = prod::ProductionEngine::Instance().Graph().GetNode(prod::kSpeakersOutputId);
        if (!node.ok())
            return;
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

        vgr::EngineWorker::onInterfaceThread(this, [this, asked, state] {
            if (asked != edits_)
                return;
            state_ = state;
            loaded_ = true;
            ++revision_;
            emit changed();
        });
    });
}
