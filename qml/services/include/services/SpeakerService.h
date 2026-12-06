#pragma once

#include "models/AudioInputListModel.h"

#include <QList>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QQmlEngine;
class QJSEngine;

// The Speakers' own settings (Routing · the Speakers card · Edit speakers): which device
// the program plays on, how loud, each side, a delay and the effect rack. They live on the
// engine's speaker node, so they are saved with the production graph. They change what is
// HEARD in the room only: recordings and NDI feeds are mixed before them.
class SpeakerService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    // True once the saved settings have been read; nothing can be changed before.
    Q_PROPERTY(bool loaded READ loaded NOTIFY changed)
    // The chosen device's name; "" = the system default.
    Q_PROPERTY(QString device READ device NOTIFY changed)
    // 0..100, a linear gain: 100 = as mixed, 50 = -6 dB, 0 = silent.
    Q_PROPERTY(qreal level READ level NOTIFY changed)
    Q_PROPERTY(int delayMs READ delayMs NOTIFY changed)
    Q_PROPERTY(QVariantList effects READ effects NOTIFY changed)
    // Moves on every change, for bindings that read the per-channel invokables.
    Q_PROPERTY(int revision READ revision NOTIFY changed)

public:
    static SpeakerService *instance();
    static SpeakerService *create(QQmlEngine *engine, QJSEngine *jsEngine);
    ~SpeakerService() override;

    bool loaded() const { return loaded_; }
    QString device() const { return state_.device; }
    qreal level() const { return state_.level; }
    int delayMs() const { return state_.delayMs; }
    QVariantList effects() const;
    int revision() const { return revision_; }
    // True when something here changes the sound beyond its device and volume (an effect,
    // the delay, a side turned down): a played file then has to go through the mixer.
    bool shapesSound() const;

    Q_INVOKABLE void setDevice(const QString &name);
    Q_INVOKABLE void setLevel(qreal level);
    Q_INVOKABLE void setDelayMs(int delayMs);
    // Side 0 = left, 1 = right; 1.0 = open, 0 = closed.
    Q_INVOKABLE qreal channelGain(int channel) const;
    Q_INVOKABLE void setChannelGain(int channel, qreal gain);
    // The gain a closed side comes back at.
    Q_INVOKABLE qreal channelTrim(int channel) const;
    Q_INVOKABLE void setEffectEnabled(const QString &key, bool enabled);
    Q_INVOKABLE void setEffectValue(const QString &key, qreal value);
    Q_INVOKABLE void setEqBand(int slot, qreal gainDb);

    // Everything as one value, so a cancelled dialog can put it back.
    Q_INVOKABLE QVariantMap snapshot() const;
    Q_INVOKABLE void restore(const QVariantMap &saved);

    // [left, right], 0..1: what is arriving at the speakers, before these settings.
    Q_INVOKABLE QVariantList meterLevels() const;

    // Reads the saved settings back from the engine (answers with changed()).
    Q_INVOKABLE void reload();

    // Starts looking, every couple of seconds, for a computer's own microphone playing
    // through its own speakers, and says so once each time that starts.
    Q_INVOKABLE void watchForFeedback();

signals:
    void changed();

private:
    struct State
    {
        QString device;
        qreal level = 100;
        int delayMs = 0;
        QList<qreal> gains{1.0, 1.0};
        QList<qreal> trims{1.0, 1.0};
        QList<AudioEffect> effects;
    };

    explicit SpeakerService(QObject *parent = nullptr);
    static QList<AudioEffect> startingEffects();
    void edited();
    void write();

    State state_;
    QTimer writeTimer_;     // one write for a whole slider drag
    QTimer feedbackTimer_;
    void checkFeedback();
    QString feedbackWarned_;   // the microphone already warned about, until it stops
    int revision_ = 0;
    int edits_ = 0;         // a read that started before the last edit is stale
    bool loaded_ = false;

    static QPointer<SpeakerService> s_instance;
};
