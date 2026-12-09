#pragma once

#include <QObject>
#include <QStringList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

#include <memory>

namespace bps::recording {
class RecordingEngine;
}

class QTimer;
class QQmlEngine;
class QJSEngine;

class RecordingService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    // Is a recording session active right now (Recording or Paused)?
    Q_PROPERTY(bool recording READ recording NOTIFY recordingChanged)
    // True while PAUSED (Recording() above stays true — one source of truth).
    Q_PROPERTY(bool paused READ paused NOTIFY recordingChanged)
    // Live session state ("" when idle): elapsed time, size, dropped frames,
    // the engine-selected encoder, the current file path and disk health.
    Q_PROPERTY(QVariantMap status READ status NOTIFY recordingChanged)
    // REAL free-disk snapshot from the engine (free GB / percent / estimated
    // hours of headroom at the current bitrate) — the meter reads this.
    Q_PROPERTY(QVariantMap storage READ storage NOTIFY storageChanged)
    Q_PROPERTY(QStringList availableContainers READ availableContainers NOTIFY capabilitiesChanged)
    // Those of them that cannot hold H.264 video on this machine (the preset screen says so).
    Q_PROPERTY(QStringList containersWithoutH264 READ containersWithoutH264 NOTIFY capabilitiesChanged)
    // Where a picture recording is written when its preset names no folder: the folder chosen on Settings ·
    // Recording, else <app>/recordings/video.
    Q_PROPERTY(QString defaultFolder READ defaultFolder NOTIFY capabilitiesChanged)
    // ...and for an audio-only preset: the chosen sound folder, else <app>/recordings/audio.
    Q_PROPERTY(QString defaultAudioFolder READ defaultAudioFolder NOTIFY capabilitiesChanged)
    Q_PROPERTY(QString recordingNode READ recordingNode NOTIFY recordingChanged)

public:
    static RecordingService &instance();
    static RecordingService *create(QQmlEngine *engine, QJSEngine *jsEngine);
    ~RecordingService() override;

    bool recording() const { return recording_; }
    bool paused() const { return paused_; }
    QVariantMap status() const { return status_; }
    QVariantMap storage() const { return storage_; }
    QString recordingNode() const { return recordingNode_; }
    QStringList availableContainers() const { return availableContainers_; }
    QStringList containersWithoutH264() const { return containersWithoutH264_; }
    QString defaultFolder() const { return defaultFolder_; }
    QString defaultAudioFolder() const { return defaultAudioFolder_; }

    // ---- Transport -------------------------------------------------------
    Q_INVOKABLE bool startPrimaryRecording();
    Q_INVOKABLE bool startRecordingOn(const QString &nodeId, const QVariantMap &settings);
    Q_INVOKABLE void stopRecording();
    // Pause / resume the running take: the file stays open and carries on where it left off.
    Q_INVOKABLE void pauseRecording();
    Q_INVOKABLE void resumeRecording();
    // A named marker at the current position (the service notes it).
    Q_INVOKABLE void addMarker(const QString &label);

    // A native folder picker for a preset's output folder: the picked path, or "" when
    // cancelled.
    Q_INVOKABLE QString pickFolder(const QString &title);   // gui-ok: a modal native picker parks the interface thread on PURPOSE — the user is looking at the dialog, and its own event loop keeps the window painting; nothing runs after the pick but a string assignment

    // ---- Storage ---------------------------------------------------------
    // Re-reads the free-disk snapshot (also refreshed by the 1 Hz pump while
    // recording — the disk monitor's cadence).
    Q_INVOKABLE void refreshStorage();
    // Re-reads the engine's registered containers (boot, and once at start).
    Q_INVOKABLE void refreshCapabilities();

    // Waits out the pump before engine shutdown.
    void shutdown();

signals:
    void recordingChanged();
    void storageChanged();
    void capabilitiesChanged();

private:
    explicit RecordingService(QObject *parent = nullptr);

    // The one body behind startPrimaryRecording / startRecordingOn: `nodeId` is the
    // output node the canvas wired.
    bool beginRecording(const QVariantMap &settings, const QString &nodeId);
    void setPausedOffThread(bool pause);
    static RecordingService *s_instance;

    // Re-reads status_/recording_/paused_ from the engine session.
    void refreshStatus();
    // The 1 Hz pump: engine Tick(1000) + status/storage refresh. Runs while
    // recording; self-stops otherwise.
    void pumpTick();

    bool recording_ = false;
    // A start is on the worker and has not answered yet: a second press must not start a second take.
    bool starting_ = false;
    bool paused_ = false;
    // Which node the live take listens to (see the property); cleared with the
    // session it belongs to.
    QString recordingNode_;
    QVariantMap status_;
    QVariantMap storage_;
    QStringList availableContainers_;
    QStringList containersWithoutH264_;
    QString defaultFolder_;
    QString defaultAudioFolder_;
    // The chosen folders those were worked out from ("" = the app's own), and which lookup is the latest.
    QString chosenVideo_;
    QString chosenAudio_;
    int capabilityAsk_ = 0;
    QTimer *pump_ = nullptr;
    // The active engine session id + the profile it rides.
    QString recordingId_;
    QString profileId_;
};