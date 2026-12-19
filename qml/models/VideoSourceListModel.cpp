#include "VideoSourceListModel.h"

#include "BusListModel.h"
#include "ChannelTrim.h"
#include "EngineBridge.h"
#include "EngineWorker.h"
#include "SettingsService.h"
#include "modules/production/ProductionEngine.hpp"
#include "platform/PlatformAccessor.hpp"
#include "platform/qt/QtScreens.hpp"

#include <QFileInfo>
#include "core/common/WebAddress.hpp"
#include "modules/media/LinkSource.hpp"
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QJSEngine>
#include <QJsonObject>
#include <QSet>
#include <QTimer>

#include <algorithm>

// The one instance, for C++ AND QML — see the header for why this is eager.
VideoSourceListModel *VideoSourceListModel::Instance()
{
    // Whichever object the QML engine made (it builds its own; create() is not used): C++ must write and read the
    // one the screens show. Only before that exists is one made here.
    if (s_instance)
        return s_instance;
    static VideoSourceListModel s;
    return &s;
}

VideoSourceListModel *VideoSourceListModel::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    VideoSourceListModel *s = Instance();
    QJSEngine::setObjectOwnership(s, QJSEngine::CppOwnership);
    return s;
}

VideoSourceListModel::VideoSourceListModel(QObject *parent)
    : QAbstractListModel(parent)
{
    Q_ASSERT_X(!s_instance || s_instance == this, "VideoSourceListModel",
               "a second VideoSourceListModel was constructed — Instance() "
               "would silently rebind and every C++ reader would hold the "
               "wrong one");
    if (s_instance && s_instance != this)
        s_instance->deactivate();   // one made for C++ before the engine's: it stops writing
    s_instance = this;

    for (int attempt = 0; attempt < 20; ++attempt) {
        QTimer::singleShot(attempt == 0 ? 0 : 100, this, [this]() {
            if (m_sources.isEmpty())
                restoreRoster();
        });
    }
}

VideoSourceListModel::~VideoSourceListModel()
{
    // Flush any debounced save before dying — the last edit must not be
    // lost to the 400 ms window (writes are cheap; losing them isn't).
    if (saveTimer_ && saveTimer_->isActive()) {
        saveTimer_->stop();
        queueRosterWrite();
    }
    if (s_instance == this)
        s_instance = nullptr;
}

// ---- Roster persistence (session.videoRoster via the settings store) ------

void VideoSourceListModel::scheduleSave()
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

QString VideoSourceListModel::serializeRoster() const
{
    QJsonArray rows;
    for (const VideoSourceItem &it : m_sources) {
        QJsonArray gains;
        for (qreal g : it.channelGains)
            gains.append(g);
        // The trims each side was closed at, beside the gains they belong to, so
        // reopening a side gives the trim back in the next session too.
        QJsonArray trims;
        for (qreal t : it.channelTrims)
            trims.append(t);
        rows.append(QJsonObject{
            { "id", it.id },
            { "name", it.name },
            { "kind", it.kind },
            { "sublabel", it.sublabel },
            { "mode", it.mode },
            { "muted", it.muted },
            { "level", it.level },
            { "channelGains", gains },
            { "channelTrims", trims },
            { "channelMatrix", it.channelMatrix },
        });
    }
    return QString::fromUtf8(QJsonDocument(rows).toJson(QJsonDocument::Compact));
}

void VideoSourceListModel::queueRosterWrite()
{
    if (!m_active)
        return;
    SettingsService *settings = SettingsService::instancePtr();
    if (!settings || !EngineBridge::instance().booted())
        return;   // engine gone (shutdown) or settings not ready — nothing to write to
    settings->setValue(QStringLiteral("session.videoRoster"), serializeRoster());
}

void VideoSourceListModel::saveRosterNow()
{
    if (saveTimer_)
        saveTimer_->stop();
    queueRosterWrite();
}

bool VideoSourceListModel::restoreDone()
{
    return s_instance && s_instance->m_restoreDone;
}

int VideoSourceListModel::restoreRoster()
{
    SettingsService *settings = SettingsService::instancePtr();
    if (!settings || !EngineBridge::instance().booted())
        return 0;
    m_restoreDone = true;
    const QString blob = settings->value(QStringLiteral("session.videoRoster")).toString();
    if (blob.isEmpty())
        return 0;
    const QJsonDocument doc = QJsonDocument::fromJson(blob.toUtf8());
    if (!doc.isArray())
        return 0;

    const QJsonArray rows = doc.array();
    if (rows.isEmpty())
        return 0;
    beginResetModel();
    m_sources.clear();
    int nextId = 1;
    bool migrated = false;
    QSet<QString> assigned;
    for (const QJsonValue &rv : rows) {
        const QJsonObject o = rv.toObject();
        VideoSourceItem it;
        it.id = o.value(QStringLiteral("id")).toString();
        it.name = o.value(QStringLiteral("name")).toString();
        it.kind = o.value(QStringLiteral("kind")).toString(QStringLiteral("camera"));
        it.sublabel = o.value(QStringLiteral("sublabel")).toString();
        it.mode = o.value(QStringLiteral("mode")).toString();
        it.muted = o.value(QStringLiteral("muted")).toBool();
        it.level = std::clamp(o.value(QStringLiteral("level")).toDouble(0.0), 0.0, 100.0);
        for (const QJsonValue &gv : o.value(QStringLiteral("channelGains")).toArray())
            it.channelGains.append(std::clamp(gv.toDouble(1.0), 0.0, 1.0));
        for (const QJsonValue &tv : o.value(QStringLiteral("channelTrims")).toArray())
            it.channelTrims.append(std::clamp(tv.toDouble(0.0), 0.0, 1.0));
        it.channelMatrix = std::clamp(o.value(QStringLiteral("channelMatrix")).toInt(-1), -1, 15);
        // A display-capture row names its display by a label, and the label a saved row holds may be one the
        // current session no longer reports: the Windows device name of a row saved before the Qt display list
        // ("\\.\DISPLAY1"), or a Linux connector as /sys or the kernel wrote it ("card0-HDMI-A-1",
        // "HDMI-A-1") where the desktop now says "HDMI-1". Find() resolves every one of those, so the row is
        // rewritten once to the label this session offers. A display that is not plugged in keeps the old name
        // and is rewritten on a later launch, once it is there.
        if (it.kind == QLatin1String("screen")) {
            const QScreen *screen = bps::platform::qtscreens::Find(it.sublabel);
            if (!screen)
                screen = bps::platform::qtscreens::FindByWindowsDeviceName(it.sublabel);
            if (screen) {
                const QString label = bps::platform::qtscreens::DisplayLabel(screen);
                if (it.name == it.sublabel)
                    it.name = label;
                it.sublabel = label;
                migrated = true;
            }
        }
        if (it.id.isEmpty() || assigned.contains(it.id)) {
            while (assigned.contains(QStringLiteral("v%1").arg(nextId)))
                ++nextId;
            it.id = QStringLiteral("v%1").arg(nextId);
        }
        assigned.insert(it.id);
        bool okNum = false;
        const int num = it.id.mid(1).toInt(&okNum);
        if (okNum)
            nextId = std::max(nextId, num + 1);
        m_sources.append(it);
    }
    m_nextId = std::max(m_nextId, nextId);
    endResetModel();
    if (migrated)
        scheduleSave();   // the new display names are what the settings store keeps from now on

    // The buses' cached routes may reference restored rows by id — re-derive.
    if (BusListModel *buses = BusListModel::Instance())
        buses->refreshRoutes();
    for (int row = 0; row < m_sources.size(); ++row)
        pushAudioOffThread(row);
    return m_sources.size();
}

void VideoSourceListModel::adoptInstance(VideoSourceListModel *roster)
{
    if (!roster || roster == s_instance)
        return;
    if (s_instance)
        s_instance->deactivate();
    s_instance = roster;
}

void VideoSourceListModel::deactivate()
{
    m_active = false;
    if (saveTimer_) {
        saveTimer_->stop();
        delete saveTimer_;
        saveTimer_ = nullptr;
    }
}

QString VideoSourceListModel::stableIdForRow(int row)
{
    if (!s_instance || row < 0 || row >= s_instance->m_sources.size())
        return {};
    return s_instance->m_sources.at(row).id;
}

int VideoSourceListModel::rowForStableId(const QString &id)
{
    if (!s_instance || id.isEmpty())
        return -1;
    for (int i = 0; i < s_instance->m_sources.size(); ++i)
        if (s_instance->m_sources.at(i).id == id)
            return i;
    return -1;   // removed row — callers treat as "no such route"
}

QString VideoSourceListModel::idForRow(int row)
{
    VideoSourceListModel *self = s_instance ? s_instance : Instance();
    if (row < 0 || row >= self->m_sources.size())
        return {};
    QString &id = self->m_sources[row].id;
    if (id.isEmpty()) {
        id = QStringLiteral("v%1").arg(self->m_nextId++);
        self->scheduleSave();   // the healed id has to survive the session
    }
    return id;
}

int VideoSourceListModel::rowCount(const QModelIndex &parent) const
{
    if (parent.isValid())
        return 0;
    return m_sources.size();
}

QVariant VideoSourceListModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_sources.size())
        return {};

    const VideoSourceItem &item = m_sources.at(index.row());
    switch (role) {
    case NameRole: return item.name;
    case KindRole: return item.kind;
    case SublabelRole: return item.sublabel;
    case ModeRole: return item.mode;
    case MutedRole: return item.muted;
    case LevelRole: return item.level;
    case ChannelGainsRole: {
        QVariantList gains;
        for (qreal g : item.channelGains)
            gains.append(g);
        return gains;
    }
    default: return {};
    }
}

QHash<int, QByteArray> VideoSourceListModel::roleNames() const
{
    return {
        { NameRole, "name" },
        { KindRole, "kind" },
        { SublabelRole, "sublabel" },
        { ModeRole, "mode" },
        { MutedRole, "muted" },
        { LevelRole, "level" },
        { ChannelGainsRole, "channelGains" },
    };
}

namespace {
// A media source IS its file (or link): until somebody renames it, its name is the file's name (no extension).
QString fileTitleOf(const QString &path)
{
    if (bps::IsWebAddress(path.toStdString()))
        return QString::fromStdString(bps::media::LinkTitle(path.toStdString()));
    return QFileInfo(path).completeBaseName();
}
// "Not renamed": empty, the generated "New Source N", or still the previous file's own name.
bool nameIsAutomatic(const QString &name, const QString &previousSublabel)
{
    static const QRegularExpression generated(QStringLiteral("^New Source \\d+$"));
    return name.isEmpty() || generated.match(name).hasMatch()
           || (!previousSublabel.isEmpty() && name == fileTitleOf(previousSublabel));
}
} // namespace

void VideoSourceListModel::addSourceWith(const QString &name, const QString &kind,
                                         const QString &sublabel, qreal level, bool muted)
{
    const int row = m_sources.size();
    beginInsertRows(QModelIndex(), row, row);
    VideoSourceItem added;
    added.id = QStringLiteral("v%1").arg(m_nextId++);
    added.name = !name.isEmpty() ? name
               : (kind == QLatin1String("media") && !sublabel.isEmpty() ? fileTitleOf(sublabel)
                                                                      : QStringLiteral("New Source %1").arg(row + 1));
    added.kind = kind;
    added.sublabel = sublabel;
    added.mode = QString();
    added.muted = muted;
    added.level = level;
    m_sources.append(added);
    endInsertRows();
    scheduleSave();
}

int VideoSourceListModel::duplicateSource(int index)
{
    if (index < 0 || index >= m_sources.size())
        return -1;

    const int row = m_sources.size();
    beginInsertRows(QModelIndex(), row, row);
    VideoSourceItem copy = m_sources.at(index);
    copy.id = QStringLiteral("v%1").arg(m_nextId++);   // fresh identity — routing does NOT copy
    copy.name = QStringLiteral("%1 · copy").arg(copy.name);
    // Mute is a state, not a property of the source — a copy starts live
    // (same rule as OutputListModel's duplicates).
    copy.muted = false;
    m_sources.append(copy);
    endInsertRows();
    scheduleSave();
    return row;
}

void VideoSourceListModel::removeSource(int index)
{
    if (index < 0 || index >= m_sources.size())
        return;

    const QString id = idForRow(index);
    BusListModel *buses = BusListModel::Instance();
    if (buses)
        buses->cutVideoSourceEdges(id);

    beginRemoveRows(QModelIndex(), index, index);
    m_sources.removeAt(index);
    endRemoveRows();
    scheduleSave();

    // Rows after `index` just shifted up; the buses cache routes as ROWS, so
    // re-derive them (the graph edges themselves are untouched).
    if (buses)
        buses->refreshRoutes();
}

void VideoSourceListModel::renameSource(int index, const QString &name)
{
    if (index < 0 || index >= m_sources.size())
        return;
    const QString trimmed = name.trimmed();
    if (trimmed.isEmpty() || m_sources[index].name == trimmed)
        return;

    m_sources[index].name = trimmed;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { NameRole });
    scheduleSave();
}

void VideoSourceListModel::setKind(int index, const QString &kind)
{
    if (index < 0 || index >= m_sources.size())
        return;
    if (m_sources[index].kind == kind)
        return;

    m_sources[index].kind = kind;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { KindRole });
    scheduleSave();
    pushAudioOffThread(index);   // what the node plays (soundKind) moved with it
}

void VideoSourceListModel::setSublabel(int index, const QString &sublabel)
{
    if (index < 0 || index >= m_sources.size())
        return;
    if (m_sources[index].sublabel == sublabel)
        return;

    const QString previous = m_sources[index].sublabel;
    m_sources[index].sublabel = sublabel;
    QList<int> roles{ SublabelRole };
    // A media source follows its file's name until it has been renamed.
    if (m_sources[index].kind == QLatin1String("media") && !sublabel.isEmpty()
        && nameIsAutomatic(m_sources[index].name, previous)
        && m_sources[index].name != fileTitleOf(sublabel)) {
        m_sources[index].name = fileTitleOf(sublabel);
        roles << NameRole;
    }
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, roles);
    scheduleSave();
    pushAudioOffThread(index);   // what the node plays (soundSource) moved with it
}

QString VideoSourceListModel::pickVideoFile() const
{
    if (!EngineBridge::instance().booted())
        return {};
    auto r = bps::platform::PlatformAccessor::Get().Dialogs().OpenFileDialog(
        "Pick a video file",
        // Video containers only — the source is opened as a video and refuses
        // anything else, so the picker is where that decision belongs.
        { "Video files (*.mp4 *.mov *.mkv *.avi *.webm *.m4v)" });
    return r.ok() && r.value() ? QString::fromStdString(*r.value()) : QString();
}

void VideoSourceListModel::setMode(int index, const QString &mode)
{
    if (index < 0 || index >= m_sources.size())
        return;
    if (m_sources[index].mode == mode)
        return;

    m_sources[index].mode = mode;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { ModeRole });
    scheduleSave();
}

void VideoSourceListModel::setMuted(int index, bool muted)
{
    if (index < 0 || index >= m_sources.size())
        return;
    if (m_sources[index].muted == muted)
        return;

    m_sources[index].muted = muted;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { MutedRole });
    scheduleSave();
    pushAudioOffThread(index);   // mute IS the node's VolumeControl::mute
}

void VideoSourceListModel::setLevel(int index, qreal level)
{
    if (index < 0 || index >= m_sources.size())
        return;
    const qreal clamped = std::clamp(level, 0.0, 100.0);
    if (qFuzzyCompare(m_sources[index].level, clamped))
        return;

    m_sources[index].level = clamped;
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { LevelRole });
    scheduleSave();
    pushAudioOffThread(index);   // the fader IS the graph's gainDb
}

void VideoSourceListModel::setChannelGain(int index, int channel, qreal gain)
{
    if (index < 0 || index >= m_sources.size() || channel < 0 || channel >= 2)
        return;
    if (writeChannelGain(index, channel, gain))
        pushAudioOffThread(index);   // the per-side trim rides the node's meta
}

bool VideoSourceListModel::writeChannelGain(int index, int channel, qreal gain)
{
    if (index < 0 || index >= m_sources.size() || channel < 0 || channel >= 2)
        return false;
    const qreal clamped = std::clamp(gain, 0.0, 1.0);
    if (!channeltrim::setChannelValue(m_sources[index].channelGains, channel, clamped,
                                      channeltrim::unity()))
        return false;
    if (channeltrim::remembersTrim(clamped))
        writeChannelTrim(index, channel, clamped);
    const QModelIndex changed = this->index(index);
    emit dataChanged(changed, changed, { ChannelGainsRole });
    scheduleSave();
    return true;
}

void VideoSourceListModel::toggleChannelGain(int index, int channel)
{
    const qreal target = channeltrim::isOff(channelGain(index, channel))
        ? channelTrim(index, channel)
        : channeltrim::closed();
    if (writeChannelGain(index, channel, target))
        pushAudioOffThread(index);
}

qreal VideoSourceListModel::channelTrim(int index, int channel) const
{
    if (index < 0 || index >= m_sources.size() || channel < 0)
        return channeltrim::unity();
    const VideoSourceItem &item = m_sources.at(index);
    const qreal remembered = channel < item.channelTrims.size()
        ? item.channelTrims.at(channel) : channeltrim::closed();
    return channeltrim::reopenGain(remembered, channelGain(index, channel));
}

void VideoSourceListModel::setChannelTrim(int index, int channel, qreal trim)
{
    if (!writeChannelTrim(index, channel, std::clamp(trim, 0.0, 1.0)))
        return;
    scheduleSave();
}

bool VideoSourceListModel::writeChannelTrim(int index, int channel, qreal trim)
{
    if (index < 0 || index >= m_sources.size() || channel < 0 || channel >= 2)
        return false;
    return channeltrim::setChannelValue(m_sources[index].channelTrims, channel, trim,
                                        channeltrim::closed());
}

// ---------------------------------------------------------------------------
void VideoSourceListModel::pushAudioOffThread(int index)
{
    if (!m_active)
        return;   // never push a displaced roster's view onto the engine
    if (index < 0 || index >= m_sources.size())
        return;
    if (!EngineBridge::instance().booted())
        return;   // graph not up yet — the next write after boot pushes again

    const QString nodeQ = BusListModel::videoSourceNodeId(index);
    if (nodeQ.isEmpty())
        return;

    // The row's audio state, read HERE (the interface thread owns the roster)
    // and captured by value — the worker must never reach back into this model.
    const VideoSourceItem &item = m_sources.at(index);
    const QString node = nodeQ;
    const qreal level = item.level;
    const bool muted = item.muted;
    const QList<qreal> channelGains = item.channelGains;
    const int channelMatrix = item.channelMatrix;
    // WHAT THE SOURCE'S SOUND IS (the audio engine opens it through SourceSound when the source's bus plays,
    // exactly as it opens a microphone): a media file, an NDI feed, or nothing (a camera or a screen).
    const std::string soundKind = (item.kind == QLatin1String("media") || item.kind == QLatin1String("ndi"))
        ? item.kind.toStdString() : std::string();
    const std::string soundSource = soundKind.empty() ? std::string() : item.sublabel.trimmed().toStdString();

    vgr::EngineWorker::instance().runOffThread([node, level, muted, channelGains, channelMatrix, soundKind,
                                                soundSource] {
        const std::string nodeStd = node.toStdString();
        auto &graph = bps::production::ProductionEngine::Instance().Graph();
        // Unrouted row: its node is never created (nodes appear with the first
        // route — BusListModel::toggleVideoRoute) — nothing to push.
        if (!graph.HasNode(nodeStd))
            return;

        const bool ownsEdit = graph.BeginEdit().ok();

        // VolumeControl: the row's fader + mute, keeping anything else the node
        // already carries (the bus plane's own controls are separate nodes).
        bps::production::VolumeControl vol;
        if (auto cur = graph.Volume(nodeStd); cur.ok())
            vol = cur.value();
        // UI 0..100 → engine gain, the SAME mapping the audio roster and a bus
        // fader use (0 = silent, 100 = unity, evenly in dB from −60; Db.faderGain draws it).
        vol.gainDb = level > 0.0 ? -60.0 + (level / 100.0) * 60.0 : -120.0;
        vol.mute = muted;
        (void)graph.SetVolume(nodeStd, vol);

        // The per-side trims, on the same meta key the mixer's SumSource reads.
        for (int channel = 0; channel < 8; ++channel) {
            const qreal gain = channel < channelGains.size()
                ? channelGains.at(channel) : 1.0;
            (void)graph.SetMeta(nodeStd, "uiChannelGain" + std::to_string(channel),
                                std::to_string(gain));
        }
        // The Routing… matrix ("" = the default; the mixer's ChannelMatrixFor).
        (void)graph.SetMeta(nodeStd, "uiChannelMatrix",
                            channelMatrix < 0 ? std::string() : std::to_string(channelMatrix));
        (void)graph.SetMeta(nodeStd, "soundKind", soundKind);
        (void)graph.SetMeta(nodeStd, "soundSource", soundSource);
        if (ownsEdit)
            (void)graph.CommitEdit();
    });
}

int VideoSourceListModel::channelMatrix(int index) const
{
    if (index < 0 || index >= m_sources.size())
        return -1;
    return m_sources[index].channelMatrix;
}

void VideoSourceListModel::setChannelMatrix(int index, int matrix)
{
    if (index < 0 || index >= m_sources.size())
        return;
    const int value = std::clamp(matrix, -1, 15);
    if (m_sources[index].channelMatrix == value)
        return;
    m_sources[index].channelMatrix = value;
    scheduleSave();
    pushAudioOffThread(index);
}

qreal VideoSourceListModel::channelGain(int index, int channel) const
{
    if (index < 0 || index >= m_sources.size() || channel < 0)
        return 1.0;
    const QList<qreal> &gains = m_sources[index].channelGains;
    return channel < gains.size() ? gains.at(channel) : 1.0;
}

QVariantMap VideoSourceListModel::getSource(int index) const
{
    if (index < 0 || index >= m_sources.size())
        return {};

    const VideoSourceItem &item = m_sources.at(index);
    QVariantList gainList;
    for (qreal g : item.channelGains)
        gainList.append(g);
    QVariantList trimList;
    for (qreal t : item.channelTrims)
        trimList.append(t);
    return {
        { "name", item.name },
        { "kind", item.kind },
        { "sublabel", item.sublabel },
        { "mode", item.mode },
        { "muted", item.muted },
        { "level", item.level },
        { "channelGains", gainList },
        { "channelTrims", trimList },
        { "channelMatrix", item.channelMatrix },
    };
}