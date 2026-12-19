#include "services/RecordingService.h"

#include "models/OutputListModel.h"
#include "models/PresetListModel.h"
#include "services/EngineBridge.h"
#include "services/EngineWorker.h"
#include "services/EventBus.h"
#include "services/SettingsService.h"

#include "modules/production/ProductionEngine.hpp"
#include "modules/production/ProductionGraph.hpp"
#include "modules/recording/QtRecordingContainer.hpp"
#include "modules/recording/RecordingEngine.hpp"
#include "modules/recording/RecordingTypes.hpp"
#include "platform/PlatformAccessor.hpp"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QScopeGuard>
#include <QTemporaryFile>
#include <QThreadPool>
#include <QTimer>

namespace rr = bps::recording;
namespace bpr = bps::production;

namespace {
void toast(const QString &message, const QString &level = QStringLiteral("error"))
{
    // In the log too: a take that did not start must be explainable afterwards, not only while its notice was up.
    qWarning("RecordingService: %s", qUtf8Printable(message));
    EventBus::instance().notify(message, level, QStringLiteral("Recording"),
                                QStringLiteral("recording.transport"));
}

QVariantMap storageToVariant(const rr::StorageInfo &info)
{
    return QVariantMap{
        { QStringLiteral("freeBytes"), qint64(info.freeBytes) },
        { QStringLiteral("totalBytes"), qint64(info.totalBytes) },
        { QStringLiteral("freePercent"), info.freePercent },
        { QStringLiteral("freeGb"), qreal(info.freeBytes) / (1024.0 * 1024.0 * 1024.0) },
        { QStringLiteral("estimatedBytesPerHour"), qint64(info.estimatedBytesPerHour) },
        { QStringLiteral("capacityHours"), info.capacityHours },
        { QStringLiteral("healthy"), info.healthy },
    };
}

// The takes live in the app's own folder: <app>/recordings. Where the app cannot write there (a read-only install,
// or inside a macOS app bundle, which a signed app must not change) they go with the user's data instead.
// Touches the disk the first time: worker threads only.
const std::string &appRecordingsRoot()
{
    static const std::string root = [] {
        auto &paths = bps::platform::PlatformAccessor::Get().Paths();
        const QString app = QDir::fromNativeSeparators(QString::fromStdString(paths.ExecutableDir()));
        const QString beside = QDir::cleanPath(app + QStringLiteral("/recordings"));
        if (!app.contains(QStringLiteral(".app/Contents/")) && QDir().mkpath(beside)) {
            QTemporaryFile probe(beside + QStringLiteral("/.writable-XXXXXX"));
            if (probe.open())
                return beside.toStdString();
        }
        return paths.UserDataDir() + "/recordings";
    }();
    return root;
}

// Where a take goes when its preset names no folder: the folder chosen on Settings · Recording & Streaming, else the app's own
// recordings/video (picture) or recordings/audio (sound only). Worker threads only (see above).
std::string takesFolder(const QString &chosen, bool audioOnly)
{
    if (!chosen.isEmpty())
        return chosen.toStdString();
    return appRecordingsRoot() + (audioOnly ? "/audio" : "/video");
}

QString chosenFolder(bool audioOnly)
{
    return SettingsService::instance()
        .value(audioOnly ? QStringLiteral("recording.audioFolder") : QStringLiteral("recording.videoFolder"))
        .toString().trimmed();
}

// Settings-map → engine profile. The screen's free-text fields (resolution,
// frame rate) are parsed defensively — a malformed value keeps the default.
rr::RecordingProfile profileFromSettings(const QVariantMap &settings)
{
    rr::RecordingProfile p;
    p.name = QStringLiteral("service").toStdString();

    // AN AUDIO PRESET carries a "format" instead of a container + picture settings: sound
    // only, to a WAV, M4A (AAC) or MP3 file.
    const QString audioFormat = settings.value(QStringLiteral("format")).toString().toUpper();
    if (!audioFormat.isEmpty()) {
        p.container = audioFormat == QLatin1String("WAV")   ? rr::ContainerKind::WAV
                      : audioFormat == QLatin1String("MP3") ? rr::ContainerKind::MP3
                                                            : rr::ContainerKind::M4A;
        p.videoCodec = rr::VideoCodec::None;
        p.audioCodec = p.container == rr::ContainerKind::WAV ? rr::AudioCodec::PCM
                       : p.container == rr::ContainerKind::MP3 ? rr::AudioCodec::MP3
                                                               : rr::AudioCodec::AAC;
        const int bitrate = settings.value(QStringLiteral("audioBitrate")).toInt();
        p.audioBitrateKbps = bitrate > 0 ? bitrate : 192;
        p.audioChannels = 2;
        p.encoderPreference = rr::EncoderKind::Software;   // no picture, so no picture encoder to pick
        p.priority = rr::RecordingPriority::Critical;
        // Empty = the preset names no folder: filled in by takesFolder() as the take starts.
        p.directory = settings.value(QStringLiteral("outputFolder")).toString().trimmed().toStdString();
        return p;
    }

    const QString container = settings.value(QStringLiteral("container")).toString().toUpper();
    p.container = container == QLatin1String("MP4") ? rr::ContainerKind::MP4
                                                    : rr::ContainerKind::MKV;
    p.videoCodec = rr::VideoCodec::H264;
    p.audioCodec = rr::AudioCodec::AAC;

    const QString res = settings.value(QStringLiteral("resolution")).toString();
    if (res == QLatin1String("720p")) {
        p.width = 1280;
        p.height = 720;
    } else if (res == QLatin1String("4K")) {
        p.width = 3840;
        p.height = 2160;
    } else {   // "1080p" and anything unrecognized
        p.width = 1920;
        p.height = 1080;
    }

    bool ok = false;
    const double fps = settings.value(QStringLiteral("frameRate")).toString()
                           .split(QLatin1Char(' ')).first().toDouble(&ok);
    p.fps = ok && fps > 0 ? fps : 60.0;

    const int vKbps = settings.value(QStringLiteral("videoBitrate")).toInt();
    p.videoBitrateKbps = vKbps > 0 ? vKbps : 12000;
    // The preset's audio bitrate is real: the AAC encoder gets it (rounded to 96/128/160/192).
    const int aKbps = settings.value(QStringLiteral("audioBitrate")).toInt();
    p.audioBitrateKbps = aKbps > 0 ? aKbps : 192;
    p.audioChannels = 2;

    // The media library picks the video encoder itself, so there is nothing to choose. A preset saved when the
    // screen still offered encoder names carries one in "encoder"; asking the engine for it would refuse the take.
    p.encoderPreference = rr::EncoderKind::Auto;

    p.multitrack = false;
    p.quality = rr::QualityPreset::Broadcast;

    p.segmentDurationMs = 0;       // single file per session (MKV recommended)
    p.priority = rr::RecordingPriority::Critical;   // protect the service

    p.directory = settings.value(QStringLiteral("outputFolder")).toString().trimmed().toStdString();   // as above

    return p;
}
} // namespace

RecordingService *RecordingService::s_instance = nullptr;

RecordingService::RecordingService(QObject *parent)
    : QObject(parent)
{
    s_instance = this;

    connect(&SettingsService::instance(), &SettingsService::changed,
            this, [this] {
                // (this fires for every setting: the folders are only looked up again when one of the two moved)
                if (chosenFolder(false) != chosenVideo_ || chosenFolder(true) != chosenAudio_)
                    refreshCapabilities();
                else
                    refreshStorage();
            });
    // The engine registers its encoders / containers while it boots, which is after
    // this singleton exists: ask now, and again when boot completes.
    connect(&EngineBridge::instance(), &EngineBridge::bootedChanged, this,
            [this] { refreshCapabilities(); });
    refreshCapabilities();
}

void RecordingService::refreshCapabilities()
{
    QPointer<RecordingService> guard(this);
    chosenVideo_ = chosenFolder(false);
    chosenAudio_ = chosenFolder(true);
    const QString video = chosenVideo_, audio = chosenAudio_;
    const int ask = ++capabilityAsk_;   // two of these can finish out of order: only the latest one's answer counts
    QThreadPool::globalInstance()->start([this, guard, video, audio, ask] {
        auto &rec = rr::RecordingEngine::Instance();
        QStringList containers;
        for (const std::string &name : rec.ContainerNames())
            containers << QString::fromStdString(name).toUpper();
        // Said under the preset's file type: here an MKV file may not be able to hold H.264.
        QStringList withoutH264;
        if (containers.contains(QStringLiteral("MKV")) && !rr::QtContainerTakesH264(rr::ContainerKind::MKV))
            withoutH264 << QStringLiteral("MKV");
        const QString folder = QDir::toNativeSeparators(
            QDir::cleanPath(QString::fromStdString(takesFolder(video, false))));
        const QString audioFolder = QDir::toNativeSeparators(
            QDir::cleanPath(QString::fromStdString(takesFolder(audio, true))));
        // Both exist from the start, so the operator can find where takes will land.
        QDir().mkpath(folder);
        QDir().mkpath(audioFolder);
        if (!guard)
            return;
        vgr::EngineWorker::onInterfaceThread(guard.data(), [this, ask, containers, withoutH264, folder, audioFolder] {
            if (ask != capabilityAsk_)
                return;
            if (containers != availableContainers_ || withoutH264 != containersWithoutH264_
                || folder != defaultFolder_ || audioFolder != defaultAudioFolder_) {
                availableContainers_ = containers;
                containersWithoutH264_ = withoutH264;
                defaultFolder_ = folder;
                defaultAudioFolder_ = audioFolder;
                qInfo("RecordingService: this machine records containers [%s], without H.264 [%s]",
                      qUtf8Printable(containers.join(QStringLiteral(", "))),
                      qUtf8Printable(withoutH264.join(QStringLiteral(", "))));
                qInfo("RecordingService: video takes go to %s, sound takes to %s",
                      qUtf8Printable(folder), qUtf8Printable(audioFolder));
                emit capabilitiesChanged();
            }
            refreshStorage();
        });
    });
}

RecordingService &RecordingService::instance()
{
    static RecordingService inst;
    return inst;
}

RecordingService *RecordingService::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    QJSEngine::setObjectOwnership(&instance(), QJSEngine::CppOwnership);
    return &instance();
}

RecordingService::~RecordingService()
{
    shutdown();
}

// ---------------------------------------------------------------------------
// Transport
// ---------------------------------------------------------------------------

bool RecordingService::startPrimaryRecording()
{
    auto *outputs = OutputListModel::instance();
    QString unpicked;   // the first Recording output that still has no preset
    QString pausedNode;   // the first one that could record but is paused
    QVariantMap pausedSettings;
    for (int r = 0; outputs && r < outputs->rowCount(); ++r) {
        const QModelIndex index = outputs->index(r);
        if (outputs->data(index, OutputListModel::KindRole).toString().toUpper()
            != QLatin1String("REC"))
            continue;
        const QString name = outputs->data(index, OutputListModel::NameRole).toString();
        const QVariantMap preset = PresetListModel::lookup(
            outputs->data(index, OutputListModel::PresetIdRole).toString());
        const QString presetKind = preset.value(QStringLiteral("kind")).toString();
        if (presetKind != QLatin1String("recording") && presetKind != QLatin1String("audio")) {
            if (unpicked.isEmpty())
                unpicked = name;
            continue;
        }
        const QString node =
            QStringLiteral("out:%1").arg(outputs->data(index, OutputListModel::IdRole).toString());
        const QVariantMap settings = preset.value(QStringLiteral("config")).toMap();
        if (outputs->data(index, OutputListModel::EnabledRole).toBool())
            return startRecordingOn(node, settings);
        if (pausedNode.isEmpty()) {
            pausedNode = node;
            pausedSettings = settings;
        }
    }
    if (!pausedNode.isEmpty())
        return startRecordingOn(pausedNode, pausedSettings);   // which says why it cannot
    toast(unpicked.isEmpty()
              ? QStringLiteral("There is no Recording output yet — add one in Settings · Routing "
                               "(Outputs +), picking a recording preset made in Settings · Recording & Streaming.")
              : QStringLiteral("The Recording output “%1” has no preset — pick one in "
                               "Settings · Routing (Configure output).").arg(unpicked),
          QStringLiteral("warning"));
    return false;
}

bool RecordingService::startRecordingOn(const QString &nodeId, const QVariantMap &settings)
{
    const QString node = nodeId.trimmed();
    if (node.isEmpty())
        return false;
    // A paused Recording output draws no picture of its own, so a take started on it
    // would film the main screen instead of what its tile shows.
    auto *outputs = OutputListModel::instance();
    for (int r = 0; outputs && r < outputs->rowCount(); ++r) {
        const QModelIndex index = outputs->index(r);
        if (node != QStringLiteral("out:%1").arg(outputs->data(index, OutputListModel::IdRole).toString()))
            continue;
        if (outputs->data(index, OutputListModel::KindRole).toString().toUpper() == QLatin1String("REC")
            && !outputs->data(index, OutputListModel::EnabledRole).toBool()) {
            toast(QStringLiteral("“%1” is paused. Press play on its tile, then start recording.")
                      .arg(outputs->data(index, OutputListModel::NameRole).toString()),
                  QStringLiteral("warning"));
            return false;
        }
    }
    return beginRecording(settings, node);
}

bool RecordingService::beginRecording(const QVariantMap &settings, const QString &nodeId)
{
    // ONE TAKE AT A TIME, whoever asks (a tile, a Routing card, the menu, a flow). A second start would replace the
    // profile under the running take and leave it with no Stop button.
    if (starting_)
        return false;
    if (recording_) {
        toast(QStringLiteral("A recording is already running — stop that one first."), QStringLiteral("warning"));
        return false;
    }
    starting_ = true;
    rr::RecordingProfile profile = profileFromSettings(settings);
    const QString pid = QStringLiteral("ui-program");
    // THE PROFILE IS FILED UNDER THE ID IT IS STARTED BY. Without it the engine named it "profile_N" and the start
    // looked for "ui-program": every recording started from the app ended in "profile not found".
    profile.id = pid.toStdString();
    const QString stamp = QDateTime::currentDateTime().toString(Qt::ISODate);
    if (!pump_) {
        // A QTimer belongs to the thread that made it: created here, started on
        // the worker's answer (and by the pump itself from then on).
        pump_ = new QTimer(this);
        pump_->setInterval(1000);
        connect(pump_, &QTimer::timeout, this, &RecordingService::pumpTick);
    }
    const QString chosen = chosenFolder(profile.videoCodec == rr::VideoCodec::None);
    vgr::EngineWorker::instance().runOffThread(
        [this, settings, wanted = profile, chosen, pid, stamp, nodeId] {
        auto &rec = rr::RecordingEngine::Instance();
        // However this ends (refused or started), the next press is listened to again. Posted last, so a started
        // take has its id in place before the guard lets go.
        const auto answered = qScopeGuard([this] {
            vgr::EngineWorker::onInterfaceThread(this, [this] { starting_ = false; });
        });
        rr::RecordingProfile profile = wanted;
        if (profile.directory.empty())
            profile.directory = takesFolder(chosen, profile.videoCodec == rr::VideoCodec::None);
        const auto refuse = [this](const QString &message) {
            vgr::EngineWorker::onInterfaceThread(this, [message] {
                toast(QStringLiteral("Recording refused: %1").arg(message));
            });
        };
        const auto capabilities = bps::platform::PlatformAccessor::Get().Capabilities();
        const bool audioOnly = profile.videoCodec == rr::VideoCodec::None;
        if (audioOnly ? !capabilities.audioRecording : !capabilities.videoRecording) {
            refuse(audioOnly
                ? QStringLiteral("this platform does not have a configured audio recording provider")
                : QStringLiteral("this platform does not have a configured video recording provider"));
            return;
        }
        // The engine boots after the kernel; the UI can reach this before a
        // Start() has run (e.g. a boot failure) — refuse honestly.
        const bool existed = rec.GetProfile(pid.toStdString()).ok();
        if (existed)
            (void)rec.RemoveProfile(pid.toStdString());   // changed settings take effect next take
        if (auto r = rec.CreateProfile(profile); !r.ok()) {
            refuse(QString::fromStdString(r.error().message));
            return;
        }

        const QString directory = QString::fromStdString(profile.directory);
        // (the capability refresh may be making this very folder on another thread: what counts is that it is there)
        if (!QDir().mkpath(directory) && !QDir(directory).exists()) {
            refuse(QStringLiteral("the folder %1 cannot be used. Choose another one in Settings · Recording & Streaming")
                       .arg(QDir::toNativeSeparators(directory)));
            return;
        }

        QString bus;
        {
            auto &graph = bpr::ProductionEngine::Instance().Graph();
            if (!graph.HasNode(nodeId.toStdString())) {
                vgr::EngineWorker::onInterfaceThread(this, [] {
                    toast(QStringLiteral("That output has no engine node yet — press Refresh on Routing, then start again."));
                });
                return;
            }
            bool wired = false;
            for (const std::string &upstream : graph.Upstream(nodeId.toStdString())) {
                const auto node = graph.GetNode(upstream);
                if (!node.ok() || node.value().kind != bpr::NodeKind::Bus ||
                    node.value().signalType != bpr::SignalType::Audio)
                    continue;
                wired = true;
                break;
            }
            if (!wired) {
                vgr::EngineWorker::onInterfaceThread(this, [] {
                    toast(QStringLiteral("Wire an audio bus to this output first — a recording with nothing wired would be silence."));
                });
                return;
            }
            bus = nodeId;
        }

        auto started = rec.StartRecording(pid.toStdString(), bus.toStdString(),
                                          rr::TapPoint::PostProcessing);
        if (!started.ok()) {
            refuse(QString::fromStdString(started.error().message));
            return;
        }
        const QString sessionId = QString::fromStdString(started.value());

        // Semantic metadata for the searchable recording later (docs/specs/28 §23).
        (void)rec.SetMetadata(sessionId.toStdString(), "event", "service");
        (void)rec.SetMetadata(sessionId.toStdString(), "date", stamp.left(10).toStdString());
        (void)rec.SetMetadata(sessionId.toStdString(), "time", stamp.mid(11, 8).toStdString());

        const QString busLabel = bus;
        vgr::EngineWorker::onInterfaceThread(this, [this, sessionId, busLabel, settings, nodeId] {
            recordingId_ = sessionId;
            recordingNode_ = nodeId;
            recording_ = true;   // the engine said it started; refreshStatus confirms
            profileId_ = QStringLiteral("ui-program");
            if (pump_ && !pump_->isActive())
                pump_->start();
            refreshStatus();
            refreshStorage();
            qInfo("RecordingService: recording '%s' from %s (%s/%s, %dkbps)",
                  qUtf8Printable(recordingId_), qUtf8Printable(busLabel),
                  settings.value(QStringLiteral("container")).toString().toUtf8().constData(),
                  settings.value(QStringLiteral("resolution")).toString().toUtf8().constData(),
                  settings.value(QStringLiteral("videoBitrate")).toInt());
            emit recordingChanged();
        });
    });
    return true;
}

void RecordingService::stopRecording()
{
    if (!recording_)
        return;
    const QString id = recordingId_;
    const QString file = status_.value(QStringLiteral("filePath")).toString();
    recordingId_.clear();
    recordingNode_.clear();
    // Stopped as far as the operator is concerned: the file is finished on the worker, behind this.
    recording_ = false;
    paused_ = false;
    if (pump_)
        pump_->stop();
    emit recordingChanged();
    vgr::EngineWorker::instance().runOffThread([this, id, file] {
        auto &rec = rr::RecordingEngine::Instance();
        auto r = rec.StopRecording(id.toStdString(), QStringLiteral("operator").toStdString());
        vgr::EngineWorker::onInterfaceThread(this, [this, r, file] {
            if (!r.ok())
                toast(QStringLiteral("Stop failed: %1")
                          .arg(QString::fromStdString(r.error().message)));
            else if (!file.isEmpty())   // WHERE IT WENT: the file the operator will go looking for
                EventBus::instance().notify(tr("Saved “%1” in %2")
                                                .arg(QFileInfo(file).fileName(),
                                                     QDir::toNativeSeparators(QFileInfo(file).absolutePath())),
                                            QStringLiteral("info"), tr("Recording"),
                                            QStringLiteral("recording.saved"));
            refreshStatus();
            refreshStorage();
            emit recordingChanged();
        });
    });
}

void RecordingService::pauseRecording()
{
    setPausedOffThread(true);
}

void RecordingService::resumeRecording()
{
    setPausedOffThread(false);
}

void RecordingService::setPausedOffThread(bool pause)
{
    if (!recording_ || paused_ == pause)
        return;
    const QString id = recordingId_;
    // Shown at once: the engine's answer (refreshStatus) confirms or corrects it.
    paused_ = pause;
    emit recordingChanged();
    vgr::EngineWorker::instance().runOffThread([this, id, pause] {
        auto &rec = rr::RecordingEngine::Instance();
        auto r = pause ? rec.PauseRecording(id.toStdString()) : rec.ResumeRecording(id.toStdString());
        vgr::EngineWorker::onInterfaceThread(this, [this, r, pause] {
            if (!r.ok())
                toast(QStringLiteral("%1 failed: %2")
                          .arg(pause ? QStringLiteral("Pause") : QStringLiteral("Resume"),
                               QString::fromStdString(r.error().message)));
            refreshStatus();
        });
    });
}

void RecordingService::addMarker(const QString &label)
{
    if (!recording_)
        return;
    const QString id = recordingId_;
    vgr::EngineWorker::instance().runOffThread([this, id, label] {
        auto &rec = rr::RecordingEngine::Instance();
        auto r = rec.AddMarker(id.toStdString(), label.toStdString());
        vgr::EngineWorker::onInterfaceThread(this, [this, r] {
            if (!r.ok())
                toast(QStringLiteral("Marker failed: %1")
                          .arg(QString::fromStdString(r.error().message)));
            else
                refreshStatus();
        });
    });
}

QString RecordingService::pickFolder(const QString &title)
{
    auto picked = bps::platform::PlatformAccessor::Get().Dialogs().SelectFolderDialog(
        title.toStdString());
    if (!picked.ok() || !picked.value())
        return {};
    return QString::fromStdString(*picked.value());
}

// ---------------------------------------------------------------------------
// Storage
// ---------------------------------------------------------------------------

void RecordingService::refreshStorage()
{
    // The disk the takes land on: the running one's, else where the next video take would go.
    const QString take = recording_ ? status_.value(QStringLiteral("filePath")).toString() : QString();
    const QString folder = defaultFolder_;
    vgr::EngineWorker::instance().runOffThread([this, take, folder] {
        const QString where = take.isEmpty() ? folder : QFileInfo(take).absolutePath();
        auto info = rr::RecordingEngine::Instance().GetStorageInfo(where.toStdString());
        if (!info.ok())
            return;
        const QVariantMap next = storageToVariant(info.value());
        vgr::EngineWorker::onInterfaceThread(this, [this, next] {
            if (next != storage_) {
                storage_ = next;
                emit storageChanged();
            }
        });
    });
}

// ---------------------------------------------------------------------------
// Status + the 1 Hz pump
// ---------------------------------------------------------------------------

void RecordingService::refreshStatus()
{
    const QString id = recordingId_;
    vgr::EngineWorker::instance().runOffThread([this, id] {
        auto &rec = rr::RecordingEngine::Instance();
        bool active = false;
        bool paused = false;
        bool gone = false;
        QVariantMap next;

        if (!id.isEmpty()) {
            auto view = rec.GetStatus(id.toStdString());
            if (view.ok()) {
                const rr::RecordingStateView &v = view.value();
                active = v.state == rr::RecordingState::Recording
                         || v.state == rr::RecordingState::Paused;
                paused = v.state == rr::RecordingState::Paused;
                next.insert(QStringLiteral("state"),
                            QString::fromLatin1(rr::ToString(v.state)));
                next.insert(QStringLiteral("durationMs"), qint64(v.durationMs));
                next.insert(QStringLiteral("sizeMb"),
                            qreal(v.sizeBytes) / (1024.0 * 1024.0));
                next.insert(QStringLiteral("droppedFrames"), int(v.droppedFrames));
                next.insert(QStringLiteral("encoder"),
                            QString::fromStdString(v.encoder));
                next.insert(QStringLiteral("filePath"),
                            QString::fromStdString(v.filePath));
                next.insert(QStringLiteral("diskHealthy"), v.diskHealthy);
                QVariantList markers;
                for (const rr::RecordingMarker &m : v.markers)
                    markers.append(QVariantMap{
                        { QStringLiteral("timeMs"), qint64(m.timeMs) },
                        { QStringLiteral("label"), QString::fromStdString(m.label) },
                    });
                next.insert(QStringLiteral("markers"), markers);
            } else {
                gone = true;   // the session is gone (engine restart, policy stop)
            }
        }

        vgr::EngineWorker::onInterfaceThread(this, [this, id, active, paused, gone, next] {
            // The answer belongs to the session it was asked about: a stop whose
            // status was still in flight must not resurrect it.
            if (id != recordingId_)
                return;
            recording_ = active;
            paused_ = paused;
            if (gone) {
                recordingId_.clear();
                recordingNode_.clear();   // the session ended engine-side
            }
            status_ = next;
            // Said HERE, when the answer is in: a caller that announced the change before it left the screens showing
            // "recording" after a stop, until something else changed.
            emit recordingChanged();
        });
    });
}

void RecordingService::pumpTick()
{
    vgr::EngineWorker::instance().runOffThread([this] {
        (void)rr::RecordingEngine::Instance().Tick(1000);
        vgr::EngineWorker::onInterfaceThread(this, [this] {
            refreshStatus();
            refreshStorage();
            // Recording can end engine-side (disk policy StopAll, a failed
            // segment) — the pump stops itself when the session is gone.
            if (!recording_ && pump_)
                pump_->stop();
            emit recordingChanged();
        });
    });
}

void RecordingService::shutdown()
{
    if (pump_)
        pump_->stop();
    if (recording_) {
        (void)rr::RecordingEngine::Instance().StopRecording(recordingId_.toStdString(),
                                                        std::string_view("shutdown"));
        recording_ = false;
    }
}
