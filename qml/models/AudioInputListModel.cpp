#include "AudioInputListModel.h"

#include "BusListModel.h"
#include "ChannelTrim.h"
#include "services/EngineBridge.h"
#include "services/EngineWorker.h"
#include "services/SettingsService.h"
#include "platform/PlatformAccessor.hpp"
#include "modules/audio/AudioEngine.hpp"
#include "modules/production/AudioMixer.hpp"
#include "modules/production/EffectRack.hpp"
#include "modules/production/ProductionEngine.hpp"
#include "modules/production/ProductionTypes.hpp"

#include <QJsonArray>
#include <QJSEngine>
#include <QSet>
#include <QJsonDocument>
#include <QJsonObject>

#include <algorithm>
#include <QFileInfo>
#include "core/common/WebAddress.hpp"

#include <cmath>
#include <cstring>
#include <string>
#include <vector>

// The engine plays and captures a source by its GRAPH NODE id, so each row's chosen device
// name goes to the engine whenever it changes (empty removes the binding). Filed under the bare
// row id ("a1") the engine never found it ("asrc:a1"): no microphone was ever opened, and the
// speakers and recordings it was wired to got silence. Only a device row names a capture device.
static void publishDeviceName(const AudioInputItem &item)
{
    const bool device = item.kind == QLatin1String("device");
    bps::audio::AudioEngine::Instance().SetSourceDevice(
        BusListModel::audioSourceNodeIdFor(item.id).toStdString(),
        device ? item.sublabel.trimmed().toStdString() : std::string());
}

// The one instance, for C++ AND QML — see the header for why this is eager.
AudioInputListModel *AudioInputListModel::Instance()
{
    // Whichever object the QML engine made (it builds its own; create() is not used): C++ must write and read the
    // one the screens show. Only before that exists is one made here.
    if (s_instance)
        return s_instance;
    static AudioInputListModel s;
    return &s;
}

AudioInputListModel *AudioInputListModel::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    AudioInputListModel *s = Instance();
    QJSEngine::setObjectOwnership(s, QJSEngine::CppOwnership);
    return s;
}

static int busNumberFromPlaneNode(const std::string &nodeId)
{
    constexpr const char *prefix = "bus:";
    if (!nodeId.starts_with(prefix))
        return -1;
    const size_t hash = nodeId.find('#');
    const size_t from = std::strlen(prefix);
    if (hash == std::string::npos || hash <= from)
        return -1;
    try {
        return std::stoi(nodeId.substr(from, hash - from));
    } catch (const std::exception &) {
        return -1;
    }
}

static QVariantList routingVariant(const QList<QList<int>> &routes)
{
    QVariantList perChannel;
    for (const QList<int> &route : routes) {
        QVariantList cell;
        for (int bus : route) cell.append(bus);
        perChannel.append(cell);
    }
    return perChannel;
}

QList<AudioEffect> AudioInputListModel::defaultEffects()
{
    const QList<qreal> flat(bps::production::rack::kEqBands, 0.0);
    return {
        // A new microphone is heard as it is: every effect starts off, and its value is
        // what it begins at once the operator switches it on.
        { QStringLiteral("gain"), QStringLiteral("Gain"), false, 6, -24, 24, QStringLiteral(" dB"),
          QStringLiteral("Level"), QStringLiteral("Makes this sound louder or quieter."), {} },
        { QStringLiteral("eq"), QStringLiteral("Equalizer"), false, 3, 1, 5, QStringLiteral("-band"),
          QStringLiteral("Bands"), QStringLiteral("Turns the low, middle and high parts of the sound up or down."), flat },
        { QStringLiteral("compressor"), QStringLiteral("Compressor"), false, 3, 1, 10, QStringLiteral(":1"),
          QStringLiteral("Ratio"), QStringLiteral("Evens out loud and quiet moments by holding down the loud ones."), {} },
        { QStringLiteral("reverb"), QStringLiteral("Reverb"), false, 24, 0, 100, QStringLiteral("%"),
          QStringLiteral("Amount"), QStringLiteral("Adds the sound of a room."), {} },
        { QStringLiteral("limiter"), QStringLiteral("Limiter"), false, -1, -24, 0, QStringLiteral(" dB"),
          QStringLiteral("Ceiling"), QStringLiteral("Never lets the sound go above this level."), {} },
        { QStringLiteral("noiseGate"), QStringLiteral("Noise Gate"), false, -50, -80, 0, QStringLiteral(" dB"),
          QStringLiteral("Threshold"), QStringLiteral("Silences hiss and hum that is quieter than this level."), {} },
        // The key stays "delay" (saved settings use it); on screen it is an echo, so it
        // is not mistaken for the Delay that holds a source back.
        { QStringLiteral("delay"), QStringLiteral("Echo"), false, 120, 0, 500, QStringLiteral(" ms"),
          QStringLiteral("Time"), QStringLiteral("Repeats the sound once, this long after."), {} },
    };
}

QVariantMap AudioInputListModel::effectToVariant(const AudioEffect &effect)
{
    namespace rack = bps::production::rack;
    QVariantMap map {
        { "key", effect.key },
        { "label", effect.label },
        { "enabled", effect.enabled },
        { "value", effect.value },
        { "minValue", effect.minValue },
        { "maxValue", effect.maxValue },
        { "suffix", effect.suffix },
        { "paramLabel", effect.paramLabel },
        { "hint", effect.hint },
    };
    if (effect.eqGains.isEmpty())
        return map;

    QVariantList gains, labels, slotsPerCount;
    for (qreal gain : effect.eqGains)
        gains.append(gain);
    for (double hz : rack::kEqFrequenciesHz)
        labels.append(hz >= 1000.0 ? QStringLiteral("%1 kHz").arg(hz / 1000.0)
                                   : QStringLiteral("%1 Hz").arg(hz));
    for (int count = 1; count <= rack::kEqBands; ++count) {
        QVariantList used;
        for (int slot : rack::EqSlots(count))
            used.append(slot);
        slotsPerCount.append(QVariant(used));
    }
    map.insert(QStringLiteral("gains"), gains);
    map.insert(QStringLiteral("bandLabels"), labels);
    map.insert(QStringLiteral("bandSlots"), slotsPerCount);
    return map;
}

QJsonArray AudioInputListModel::effectsToJson(const QList<AudioEffect> &effects)
{
    QJsonArray list;
    for (const AudioEffect &e : effects) {
        QJsonObject row { { "key", e.key }, { "enabled", e.enabled }, { "value", e.value } };
        if (!e.eqGains.isEmpty()) {
            QJsonArray gains;
            for (qreal gain : e.eqGains)
                gains.append(gain);
            row.insert(QStringLiteral("gains"), gains);
        }
        list.append(row);
    }
    return list;
}

// Restored over the DEFAULT template, so an effect added in code later keeps its
// range and words, and one the save does not mention keeps its starting state.
void AudioInputListModel::applyEffectsJson(const QJsonValue &saved, QList<AudioEffect> &effects)
{
    const QJsonArray list = saved.toArray();
    for (const QJsonValue &entry : list) {
        const QJsonObject row = entry.toObject();
        for (AudioEffect &e : effects) {
            if (e.key != row.value(QStringLiteral("key")).toString())
                continue;
            e.enabled = row.value(QStringLiteral("enabled")).toBool(e.enabled);
            e.value = std::clamp(row.value(QStringLiteral("value")).toDouble(e.value),
                                 e.minValue, e.maxValue);
            const QJsonArray gains = row.value(QStringLiteral("gains")).toArray();
            for (int slot = 0; slot < e.eqGains.size() && slot < gains.size(); ++slot)
                e.eqGains[slot] = std::clamp(gains.at(slot).toDouble(),
                                             -bps::production::rack::kEqMaxGainDb,
                                             bps::production::rack::kEqMaxGainDb);
        }
    }
}

bool AudioInputListModel::changeEffectValue(QList<AudioEffect> &effects, const QString &key,
                                            qreal value)
{
    for (AudioEffect &e : effects) {
        if (e.key != key)
            continue;
        const qreal next = std::clamp(std::round(value), e.minValue, e.maxValue);
        if (e.value == next)
            return false;
        e.value = next;
        return true;
    }
    return false;
}

bool AudioInputListModel::changeEqGain(QList<AudioEffect> &effects, int slot, qreal gainDb)
{
    for (AudioEffect &e : effects) {
        if (slot < 0 || slot >= e.eqGains.size())
            continue;
        const qreal next = std::clamp(std::round(gainDb), -bps::production::rack::kEqMaxGainDb,
                                      bps::production::rack::kEqMaxGainDb);
        if (e.eqGains[slot] == next)
            return false;
        e.eqGains[slot] = next;
        return true;
    }
    return false;
}

AudioInputListModel::AudioInputListModel(QObject *parent)
    : QAbstractListModel(parent)
{
    Q_ASSERT_X(!s_instance || s_instance == this, "AudioInputListModel",
               "a second AudioInputListModel was constructed — Instance() "
               "would silently rebind and every C++ reader would hold the "
               "wrong one");
    if (s_instance && s_instance != this)
        s_instance->deactivate();   // one made for C++ before the engine's: it stops writing
    s_instance = this;
    for (int attempt = 0; attempt < 20; ++attempt) {
        QTimer::singleShot(attempt == 0 ? 0 : 100, this, [this]() {
            if (m_inputs.isEmpty())
                restoreRoster();
        });
    }
}

AudioInputListModel::~AudioInputListModel()
{
    // Flush any debounced save before dying — the last fader move must not
    // be lost to the 400 ms window (writes are cheap; losing them isn't).
    if (saveTimer_ && saveTimer_->isActive()) {
        saveTimer_->stop();
        queueRosterWrite();
    }
    if (s_instance == this)
        s_instance = nullptr;
}

void AudioInputListModel::adoptInstance(AudioInputListModel *roster)
{
    if (!roster || roster == s_instance)
        return;
    if (s_instance)
        s_instance->deactivate();
    s_instance = roster;
}

void AudioInputListModel::deactivate()
{
    m_active = false;
    if (saveTimer_) {
        saveTimer_->stop();
        delete saveTimer_;
        saveTimer_ = nullptr;
    }
}

QString AudioInputListModel::stableIdForRow(int row)
{
    if (!s_instance || row < 0 || row >= s_instance->m_inputs.size())
        return {};
    return s_instance->m_inputs.at(row).id;
}

int AudioInputListModel::rowForStableId(const QString &id)
{
    if (!s_instance || id.isEmpty())
        return -1;
    for (int i = 0; i < s_instance->m_inputs.size(); ++i)
        if (s_instance->m_inputs.at(i).id == id)
            return i;
    return -1;   // removed row — callers treat as "no such route"
}

QString AudioInputListModel::idForRow(int row)
{
    AudioInputListModel *self = s_instance ? s_instance : Instance();
    if (row < 0 || row >= self->m_inputs.size())
        return {};
    QString &id = self->m_inputs[row].id;
    if (id.isEmpty()) {
        id = QStringLiteral("a%1").arg(self->m_nextId++);
        self->scheduleSave();   // the healed id has to survive the session
    }
    return id;
}

int AudioInputListModel::rowCount(const QModelIndex &parent) const
{
    if (parent.isValid())
        return 0;
    return m_inputs.size();
}

QVariant AudioInputListModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_inputs.size())
        return {};

    const AudioInputItem &item = m_inputs.at(index.row());
    switch (role) {
    case NameRole: return item.name;
    case KindRole: return item.kind;
    case SublabelRole: return item.sublabel;
    case LevelRole: return item.level;
    case MutedRole: return item.muted;
    case DelayMsRole: return item.delayMs;
    case ChannelsRole: return item.channels;
    case ChannelGainsRole: {
        QVariantList gains;
        for (qreal g : item.channelGains) gains.append(g);
        return gains;
    }
    case RoutingAutoRole: return item.routingAuto;
    case RoutingRole: {
        QVariantList perChannel;
        for (const QList<int> &route : item.channelRoutes) {
            QVariantList cell;
            for (int bus : route) cell.append(bus);
            perChannel.append(cell);
        }
        return perChannel;
    }
    case EffectsRole: {
        QVariantList list;
        for (const AudioEffect &effect : item.effects)
            list.append(effectToVariant(effect));
        return list;
    }
    default: return {};
    }
}

QHash<int, QByteArray> AudioInputListModel::roleNames() const
{
    return {
        { NameRole, "name" },
        { KindRole, "kind" },
        { SublabelRole, "sublabel" },
        { LevelRole, "level" },
        { MutedRole, "muted" },
        { DelayMsRole, "delayMs" },
        { ChannelsRole, "channels" },
        { ChannelGainsRole, "channelGains" },
        { RoutingAutoRole, "routingAuto" },
        { RoutingRole, "routing" },
        { EffectsRole, "effects" },
    };
}

void AudioInputListModel::addInput()
{
    const int row = m_inputs.size();
    beginInsertRows(QModelIndex(), row, row);
    AudioInputItem added;
    added.id = QStringLiteral("a%1").arg(m_nextId++);
    added.name = QStringLiteral("New Input %1").arg(row + 1);
    added.effects = defaultEffects();
    m_inputs.append(added);
    endInsertRows();
    scheduleSave();
}

void AudioInputListModel::removeInput(int index)
{
    if (index < 0 || index >= m_inputs.size())
        return;

    const QString id = idForRow(index);
    BusListModel *buses = BusListModel::Instance();
    if (buses)
        buses->cutAudioSourceEdges(id);

    beginRemoveRows(QModelIndex(), index, index);
    AudioInputItem removed = m_inputs.at(index);
    removed.sublabel.clear();
    publishDeviceName(removed);
    m_inputs.removeAt(index);
    endRemoveRows();
    scheduleSave();

    // Rows after `index` just shifted up; the buses cache routes as ROWS, so
    // re-derive them (the graph edges themselves are untouched).
    if (buses)
        buses->refreshRoutes();
}

int AudioInputListModel::duplicateInput(int index)
{
    if (index < 0 || index >= m_inputs.size())
        return -1;

    const int row = m_inputs.size();
    beginInsertRows(QModelIndex(), row, row);
    AudioInputItem copy = m_inputs.at(index);
    copy.id = QStringLiteral("a%1").arg(m_nextId++);   // fresh identity — routing does NOT copy
    copy.name = QStringLiteral("%1 · copy").arg(copy.name);
    // Mute is a state, not a property of the source — a copy starts live
    // (same rule as OutputListModel's duplicates).
    copy.muted = false;
    // Per-channel bus routing is NOT copied either — the copy's graph routes start
    // empty, so a copied matrix would claim routes the board doesn't have.
    copy.channelRoutes.clear();
    m_inputs.append(copy);
    publishDeviceName(copy);
    endInsertRows();
    scheduleSave();
    return row;
}

void AudioInputListModel::renameInput(int index, const QString &name)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    const QString trimmed = name.trimmed();
    if (trimmed.isEmpty() || m_inputs[index].name == trimmed)
        return;

    m_inputs[index].name = trimmed;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { NameRole });
    scheduleSave();
}

void AudioInputListModel::setKind(int index, const QString &kind)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    if (m_inputs[index].kind == kind)
        return;

    m_inputs[index].kind = kind;
    publishDeviceName(m_inputs[index]);
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { KindRole });
    scheduleSave();
    pushEffectsOffThread(index);   // what the node plays (soundKind / soundSource) moved with it
}

void AudioInputListModel::setSublabel(int index, const QString &sublabel)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    if (m_inputs[index].sublabel == sublabel)
        return;

    m_inputs[index].sublabel = sublabel;
    publishDeviceName(m_inputs[index]);
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { SublabelRole });
    scheduleSave();
    pushEffectsOffThread(index);   // the feed / file it plays moved with it
}

QString AudioInputListModel::pickAudioFile() const
{
    if (!EngineBridge::instance().booted())
        return {};
    auto r = bps::platform::PlatformAccessor::Get().Dialogs().OpenFileDialog(
        "Pick an audio file",
        // Audio containers only — the input is opened as audio and refuses
        // anything else, so the picker is where that decision belongs.
        { "Audio files (*.mp3 *.wav *.flac *.m4a *.aac *.ogg)" });
    return r.ok() && r.value() ? QString::fromStdString(*r.value()) : QString();
}

void AudioInputListModel::setLevel(int index, qreal level)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    const qreal clamped = std::clamp(level, 0.0, 100.0);
    if (qFuzzyCompare(m_inputs[index].level, clamped))
        return;

    m_inputs[index].level = clamped;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { LevelRole });
    scheduleSave();
    pushEffectsOffThread(index);   // the fader IS the graph's gainDb
}

void AudioInputListModel::setMuted(int index, bool muted)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    if (m_inputs[index].muted == muted)
        return;

    m_inputs[index].muted = muted;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { MutedRole });
    scheduleSave();
    pushEffectsOffThread(index);   // mute is graph VolumeControl::mute
}

// ---------------------------------------------------------------------------
// 0..1 amount, delay ms into seconds.
void AudioInputListModel::pushEffectsOffThread(int index)
{
    if (!m_active)
        return;   // never push a displaced roster's view onto the engine
    if (index < 0 || index >= m_inputs.size())
        return;
    if (!EngineBridge::instance().booted())
        return;   // graph not up yet — the next write after boot pushes again

    const QString nodeQ = BusListModel::audioSourceNodeId(index);
    if (nodeQ.isEmpty())
        return;
    const QString node = nodeQ;
    const AudioInputItem &item = m_inputs.at(index);
    const qreal level = item.level;
    const bool muted = item.muted;
    const int delayMs = item.delayMs;
    const QList<qreal> channelGains = item.channelGains;
    const QList<AudioEffect> effects = item.effects;
    const int channelMatrix = item.channelMatrix;
    // THE SHARED SOUND PATH: what the source's sound is when it is not a capture device — an NDI feed or a media
    // file. The audio engine opens it through SourceSound when the source's bus plays, exactly as for an NDI /
    // media VIDEO source (VideoSourceListModel); a device row leaves both empty and is captured by device name.
    const std::string soundKind = (item.kind == QLatin1String("media") || item.kind == QLatin1String("ndi"))
        ? item.kind.toStdString() : std::string();
    const QString soundSourceQ = soundKind.empty() ? QString() : item.sublabel.trimmed();

    vgr::EngineWorker::instance().runOffThread([node, level, muted, delayMs, channelGains, effects,
                                                channelMatrix, soundKind, soundSourceQ] {
        const std::string nodeStd = node.toStdString();
        auto &graph = bps::production::ProductionEngine::Instance().Graph();
        // Unrouted source: its node is never created (nodes appear with the
        // first route, BusListModel::toggleAudioRoute) — nothing to push.
        if (!graph.HasNode(nodeStd))
            return;

        const bool ownsEdit = graph.BeginEdit().ok();

        // ---- VolumeControl: the row's fader + mute -------------------------
        bps::production::VolumeControl vol;
        if (auto cur = graph.Volume(nodeStd); cur.ok())
            vol = cur.value();      // keep solo/pan; this model owns gain/mute
        // UI 0..100 → engine gain, the SAME mapping BusListModel's fader uses
        // (0 = silent, 100 = unity, evenly in dB from −60; Db.faderGain draws it).
        vol.gainDb = level > 0.0 ? -60.0 + (level / 100.0) * 60.0 : -120.0;
        vol.mute = muted;
        (void)graph.SetVolume(nodeStd, vol);

        for (int channel = 0; channel < 8; ++channel) {
            const qreal gain = channel < channelGains.size() ? channelGains.at(channel) : 1.0;
            (void)graph.SetMeta(nodeStd, "uiChannelGain" + std::to_string(channel),
                                std::to_string(gain));
        }

        (void)graph.SetMeta(nodeStd, bps::production::kDelayMeta, std::to_string(delayMs));
        // The Routing… matrix ("" = the default; the mixer's ChannelMatrixFor).
        (void)graph.SetMeta(nodeStd, "uiChannelMatrix",
                            channelMatrix < 0 ? std::string() : std::to_string(channelMatrix));
        // (a media row whose pick is not a file yet — "Select Playlist…" — names nothing to open)
        const bool named = soundKind == "ndi" ? !soundSourceQ.isEmpty()
                         : soundKind == "media" && (bps::IsWebAddress(soundSourceQ.toStdString())
                                                    || QFileInfo(soundSourceQ).isFile());
        (void)graph.SetMeta(nodeStd, "soundKind", named ? soundKind : std::string());
        (void)graph.SetMeta(nodeStd, "soundSource", named ? soundSourceQ.toStdString() : std::string());

        // ---- Processing chain: rebuilt from the rack on every write ---------
        writeProcessing(graph, nodeStd, effects);
        if (ownsEdit)
            (void)graph.CommitEdit();
    });
}

void AudioInputListModel::writeProcessing(bps::production::ProductionGraph &graph,
                                          const std::string &node,
                                          const QList<AudioEffect> &effects)
{
    namespace rack = bps::production::rack;
    std::vector<rack::EffectSetting> settings;
    for (const AudioEffect &e : effects) {
        rack::EffectSetting setting { e.key.toStdString(), e.enabled, e.value, {} };
        for (int slot = 0; slot < e.eqGains.size() && slot < rack::kEqBands; ++slot)
            setting.eqGainsDb[slot] = e.eqGains.at(slot);
        settings.push_back(setting);
    }
    (void)graph.ClearProcessing(node);
    for (const bps::production::ProcessingStage &stage : rack::Chain(settings))
        (void)graph.AddProcessing(node, stage);
}

void AudioInputListModel::setDelayMs(int index, int delayMs)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    const int clamped = std::clamp(delayMs, 0, 1000);
    if (m_inputs[index].delayMs == clamped)
        return;

    m_inputs[index].delayMs = clamped;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { DelayMsRole });
    scheduleSave();
    pushEffectsOffThread(index);   // the mixer holds the source back by this
}

void AudioInputListModel::setChannels(int index, int channels)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    const int clamped = std::clamp(channels, 1, 8);
    if (m_inputs[index].channels == clamped)
        return;

    m_inputs[index].channels = clamped;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { ChannelsRole });
    scheduleSave();
}

void AudioInputListModel::setChannelGain(int index, int channel, qreal gain)
{
    if (index < 0 || index >= m_inputs.size() || channel < 0 || channel >= 8)
        return;
    if (writeChannelGain(index, channel, gain))
        pushEffectsOffThread(index);   // per-channel trim rides the node volume
}

void AudioInputListModel::toggleChannelGain(int index, int channel)
{
    const qreal target = channeltrim::isOff(channelGain(index, channel))
        ? channelTrim(index, channel)
        : channeltrim::closed();
    if (writeChannelGain(index, channel, target))
        pushEffectsOffThread(index);
}

bool AudioInputListModel::writeChannelGain(int index, int channel, qreal gain)
{
    if (index < 0 || index >= m_inputs.size() || channel < 0 || channel >= 8)
        return false;
    const qreal clamped = std::clamp(gain, 0.0, 1.0);
    if (!channeltrim::setChannelValue(m_inputs[index].channelGains, channel, clamped,
                                      channeltrim::unity()))
        return false;
    if (channeltrim::remembersTrim(clamped))
        writeChannelTrim(index, channel, clamped);
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { ChannelGainsRole });
    scheduleSave();   // debounced — a dragged knob coalesces into one write
    return true;
}

qreal AudioInputListModel::channelTrim(int index, int channel) const
{
    if (index < 0 || index >= m_inputs.size() || channel < 0)
        return channeltrim::unity();
    const AudioInputItem &item = m_inputs.at(index);
    const qreal remembered = channel < item.channelTrims.size()
        ? item.channelTrims.at(channel) : channeltrim::closed();
    return channeltrim::reopenGain(remembered, channelGain(index, channel));
}

void AudioInputListModel::setChannelTrim(int index, int channel, qreal trim)
{
    if (index < 0 || index >= m_inputs.size() || channel < 0 || channel >= 8)
        return;
    if (!writeChannelTrim(index, channel, std::clamp(trim, 0.0, 1.0)))
        return;
    scheduleSave();
}

bool AudioInputListModel::writeChannelTrim(int index, int channel, qreal trim)
{
    if (index < 0 || index >= m_inputs.size() || channel < 0 || channel >= 8)
        return false;
    return channeltrim::setChannelValue(m_inputs[index].channelTrims, channel, trim,
                                        channeltrim::closed());
}

int AudioInputListModel::channelMatrix(int index) const
{
    if (index < 0 || index >= m_inputs.size())
        return -1;
    return m_inputs[index].channelMatrix;
}

void AudioInputListModel::setChannelMatrix(int index, int matrix)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    const int value = std::clamp(matrix, -1, 15);
    if (m_inputs[index].channelMatrix == value)
        return;
    m_inputs[index].channelMatrix = value;
    scheduleSave();
    pushEffectsOffThread(index);   // the node's meta (gains, delay, matrix) is written there
}

qreal AudioInputListModel::channelGain(int index, int channel) const
{
    if (index < 0 || index >= m_inputs.size() || channel < 0)
        return 1.0;
    const QList<qreal> &gains = m_inputs[index].channelGains;
    return channel < gains.size() ? gains.at(channel) : 1.0;
}

// ---- Roster persistence (session.audioRoster via the settings store) ------

void AudioInputListModel::scheduleSave()
{
    if (!m_active)
        return;   // a displaced instance is not the roster anyone is editing
    if (!saveTimer_) {
        saveTimer_ = new QTimer(this);
        saveTimer_->setSingleShot(true);
        saveTimer_->setInterval(400);
        connect(saveTimer_, &QTimer::timeout, this, [this]() { queueRosterWrite(); });
    }
    saveTimer_->start();
}

QString AudioInputListModel::serializeRoster() const
{
    QJsonArray rows;
    for (const AudioInputItem &it : m_inputs) {
        QJsonArray gains;
        for (qreal g : it.channelGains) gains.append(g);
        QJsonArray trims;
        for (qreal t : it.channelTrims) trims.append(t);
        QJsonArray routes;
        for (const QList<int> &cell : it.channelRoutes) {
            QJsonArray buses;
            for (int b : cell) buses.append(b);
            routes.append(buses);
        }
        rows.append(QJsonObject{
            { "id", it.id },
            { "name", it.name },
            { "kind", it.kind },
            { "sublabel", it.sublabel },
            { "level", it.level },
            { "muted", it.muted },
            { "delayMs", it.delayMs },
            { "channels", it.channels },
            { "gains", gains },
            { "trims", trims },
            { "routingAuto", it.routingAuto },
            { "routes", routes },
            { "channelMatrix", it.channelMatrix },
            { "effects", effectsToJson(it.effects) },
        });
    }
    return QString::fromUtf8(QJsonDocument(rows).toJson(QJsonDocument::Compact));
}

void AudioInputListModel::queueRosterWrite()
{
    if (!m_active)
        return;
    SettingsService *settings = SettingsService::instancePtr();
    if (!settings || !EngineBridge::instance().booted())
        return;   // engine gone (shutdown) or settings not ready — nothing to write to
    settings->setValue(QStringLiteral("session.audioRoster"), serializeRoster());
}

void AudioInputListModel::saveRoster()
{
    if (saveTimer_)
        saveTimer_->stop();
    queueRosterWrite();
}

bool AudioInputListModel::restoreDone()
{
    return s_instance && s_instance->m_restoreDone;
}

int AudioInputListModel::restoreRoster()
{
    SettingsService *settings = SettingsService::instancePtr();
    if (!settings || !EngineBridge::instance().booted())
        return 0;
    m_restoreDone = true;
    const QString blob = settings->value(QStringLiteral("session.audioRoster")).toString();
    if (blob.isEmpty())
        return 0;
    const QJsonDocument doc = QJsonDocument::fromJson(blob.toUtf8());
    if (!doc.isArray())
        return 0;

    const QJsonArray rows = doc.array();
    if (rows.isEmpty())
        return 0;
    beginResetModel();
    m_inputs.clear();
    int nextId = 1;
    QSet<QString> assigned;
    QList<int> migratedSilentDefaults;
    for (const QJsonValue &rv : rows) {
        const QJsonObject o = rv.toObject();
        AudioInputItem it;
        it.id = o.value(QStringLiteral("id")).toString();
        it.name = o.value(QStringLiteral("name")).toString();
        it.kind = o.value(QStringLiteral("kind")).toString(QStringLiteral("device"));
        it.sublabel = o.value(QStringLiteral("sublabel")).toString();
        it.level = std::clamp(o.value(QStringLiteral("level")).toDouble(75.0), 0.0, 100.0);
        it.muted = o.value(QStringLiteral("muted")).toBool();
        if (it.level <= 0.0001 && !it.muted && !it.sublabel.trimmed().isEmpty()) {
            it.level = 75.0;
            migratedSilentDefaults.append(m_inputs.size());
        }
        it.delayMs = std::clamp(o.value(QStringLiteral("delayMs")).toInt(), 0, 1000);
        it.channels = std::clamp(o.value(QStringLiteral("channels")).toInt(2), 1, 8);
        for (const QJsonValue &g : o.value(QStringLiteral("gains")).toArray())
            it.channelGains.append(std::clamp(g.toDouble(1.0), 0.0, 1.0));
        for (const QJsonValue &t : o.value(QStringLiteral("trims")).toArray())
            it.channelTrims.append(std::clamp(t.toDouble(0.0), 0.0, 1.0));
        it.routingAuto = o.value(QStringLiteral("routingAuto")).toBool();
        it.channelMatrix = std::clamp(o.value(QStringLiteral("channelMatrix")).toInt(-1), -1, 15);
        for (const QJsonValue &cell : o.value(QStringLiteral("routes")).toArray()) {
            QList<int> buses;
            for (const QJsonValue &b : cell.toArray()) buses.append(b.toInt());
            it.channelRoutes.append(buses);
        }
        it.effects = defaultEffects();
        applyEffectsJson(o.value(QStringLiteral("effects")), it.effects);
        if (it.id.isEmpty() || assigned.contains(it.id)) {
            while (assigned.contains(QStringLiteral("a%1").arg(nextId)))
                ++nextId;
            it.id = QStringLiteral("a%1").arg(nextId);
        }
        assigned.insert(it.id);
        bool okNum = false;
        const int num = it.id.mid(1).toInt(&okNum);
        if (okNum)
            nextId = std::max(nextId, num + 1);
        m_inputs.append(it);
        publishDeviceName(it);
    }
    m_nextId = std::max(m_nextId, nextId);
    endResetModel();

    for (int row = 0; row < m_inputs.size(); ++row) {
        pushEffectsOffThread(row);
        pushRoutingOffThread(row);
    }

    if (!migratedSilentDefaults.isEmpty())
        scheduleSave();

    // The buses' cached routes may reference restored rows by id — re-derive.
    if (BusListModel *buses = BusListModel::Instance())
        buses->refreshRoutes();
    return m_inputs.size();
}

QVariantMap AudioInputListModel::getRouting(int index) const
{
    if (index < 0 || index >= m_inputs.size())
        return {};

    const AudioInputItem &item = m_inputs.at(index);
    QVariantList perChannel;
    for (const QList<int> &route : item.channelRoutes) {
        QVariantList cell;
        // Stored values are stable BUS NUMBERS; QML consumes rows —
        // translate here. A number whose bus row is gone drops out.
        for (int busNo : route) {
            const int busRow = BusListModel::rowForBusNumber(busNo);
            if (busRow >= 0)
                cell.append(busRow);
        }
        perChannel.append(cell);
    }
    return {
        { "auto", item.routingAuto },
        { "channels", item.channels },
        { "routes", perChannel },
    };
}

void AudioInputListModel::setRoutingAuto(int index, bool auto_)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    if (m_inputs[index].routingAuto == auto_)
        return;

    m_inputs[index].routingAuto = auto_;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { RoutingAutoRole });
    scheduleSave();
}

// ---------------------------------------------------------------------------
void AudioInputListModel::pushRoutingOffThread(int index)
{
    if (!m_active)
        return;   // a displaced roster must not re-add an edge the board removed
    if (index < 0 || index >= m_inputs.size())
        return;
    if (!EngineBridge::instance().booted())
        return;   // graph not up yet — the next write after boot pushes again

    const QString nodeQ = BusListModel::audioSourceNodeId(index);
    if (nodeQ.isEmpty())
        return;

    QMap<int, unsigned> masks;
    const AudioInputItem &item = m_inputs.at(index);
    for (int c = 0; c < item.channelRoutes.size() && c < 8; ++c) {
        for (const int busNo : item.channelRoutes.at(c)) {
            if (busNo < 0)
                continue;
            masks[busNo] = masks.value(busNo, 0u) | (1u << c);
        }
    }

    vgr::EngineWorker::instance().runOffThread([nodeQ, masks] {
        const std::string node = nodeQ.toStdString();
        auto &graph = bps::production::ProductionEngine::Instance().Graph();
        const bool ownsEdit = graph.BeginEdit().ok();
        for (auto it = masks.constBegin(); it != masks.constEnd(); ++it) {
            const std::string busNode = "bus:" + std::to_string(it.key()) + "#a";
            if (!graph.HasNode(busNode))
                continue;   // that bus row is gone; the matrix entry is stale
            if (!graph.HasNode(node)) {
                if (!graph.AddSource(node, "Audio Source",
                                     bps::production::SignalType::Audio).ok())
                    continue;
            }
            bool connected = false;
            for (const auto &up : graph.Upstream(busNode))
                if (up == node) { connected = true; break; }
            if (!connected
                && !graph.Connect(node, busNode, bps::production::SignalType::Audio).ok()) {
                qWarning() << "AudioInputListModel: routing-matrix Connect failed for"
                           << QString::fromStdString(busNode);
                continue;
            }
            (void)graph.SetMeta(node, "uiRouteMask:" + busNode, std::to_string(it.value()));
        }
        if (graph.HasNode(node)) {
            const auto meta = graph.GetNode(node);
            if (meta.ok()) {
                for (const std::string &busNode : graph.Downstream(node)) {
                    const QString key = QStringLiteral("uiRouteMask:") + QString::fromStdString(busNode);
                    if (!meta.value().meta.count(key.toStdString()))
                        continue;   // not this matrix's edge
                    const int busNo = busNumberFromPlaneNode(busNode);
                    if (busNo < 0 || masks.contains(busNo))
                        continue;   // still routed there (or not one of ours)
                    if (graph.Disconnect(node, busNode).ok()) {
                        qInfo() << "AudioInputListModel: routing-matrix unrouted" << nodeQ
                                << "from" << QString::fromStdString(busNode);
                    } else {
                        qWarning() << "AudioInputListModel: routing-matrix Disconnect failed for"
                                   << nodeQ << "->" << QString::fromStdString(busNode);
                    }
                }
            }
        }
        if (ownsEdit)
            (void)graph.CommitEdit();
    });
}

void AudioInputListModel::setChannelRoutes(int index, const QVariantList &perChannel)
{
    if (index < 0 || index >= m_inputs.size())
        return;

    AudioInputItem &item = m_inputs[index];
    QList<QList<int>> parsed;
    if (BusListModel *buses = BusListModel::Instance(); !buses)
        return;
    for (const QVariant &entry : perChannel) {
        QList<int> route;
        const QVariantList cell = entry.toList();
        for (const QVariant &v : cell) {
            bool ok = false;
            const int busRow = v.toInt(&ok);
            // QML passes rows — store stable bus numbers.
            const int busNo = ok ? BusListModel::busNumberAt(busRow) : -1;
            if (busNo >= 0)
                route.append(busNo);
        }
        parsed.append(route);
    }

    if (parsed == item.channelRoutes)
        return;
    item.channelRoutes = parsed;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { RoutingRole });
    scheduleSave();
    pushRoutingOffThread(index);   // the whole matrix, in one push
}

static AudioEffect *findEffect(QList<AudioEffect> &effects, const QString &key)
{
    for (AudioEffect &effect : effects) {
        if (effect.key == key)
            return &effect;
    }
    return nullptr;
}

void AudioInputListModel::setEffectEnabled(int index, const QString &key, bool enabled)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    AudioEffect *effect = findEffect(m_inputs[index].effects, key);
    if (!effect || effect->enabled == enabled)
        return;

    effect->enabled = enabled;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { EffectsRole });
    scheduleSave();
    pushEffectsOffThread(index);   // the rack IS the graph's processing chain
}

void AudioInputListModel::setEffectValue(int index, const QString &key, qreal value)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    if (!changeEffectValue(m_inputs[index].effects, key, value))
        return;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { EffectsRole });
    scheduleSave();
    pushEffectsOffThread(index);   // re-translate the whole chain (cheap)
}

void AudioInputListModel::setEqBand(int index, int slot, qreal gainDb)
{
    if (index < 0 || index >= m_inputs.size())
        return;
    if (!changeEqGain(m_inputs[index].effects, slot, gainDb))
        return;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { EffectsRole });
    scheduleSave();
    pushEffectsOffThread(index);
}

QVariantList AudioInputListModel::defaultEffectsTemplate() const
{
    QVariantList list;
    for (const AudioEffect &effect : defaultEffects())
        list.append(effectToVariant(effect));
    return list;
}

QVariantMap AudioInputListModel::getInput(int index) const
{
    if (index < 0 || index >= m_inputs.size())
        return {};

    const AudioInputItem &item = m_inputs.at(index);
    QVariantList effects;
    for (const AudioEffect &effect : item.effects)
        effects.append(effectToVariant(effect));
    QVariantList gains;
    for (qreal g : item.channelGains) gains.append(g);
    QVariantList trims;
    for (qreal t : item.channelTrims) trims.append(t);

    return {
        { "name", item.name },
        { "kind", item.kind },
        { "sublabel", item.sublabel },
        { "level", item.level },
        { "muted", item.muted },
        { "delayMs", item.delayMs },
        { "channels", item.channels },
        { "channelGains", gains },
        { "channelTrims", trims },
        { "routingAuto", item.routingAuto },
        { "routing", routingVariant(item.channelRoutes) },
        { "channelMatrix", item.channelMatrix },
        { "effects", effects },
    };
}