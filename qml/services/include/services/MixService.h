#pragma once

#include "models/AudioInputListModel.h"

#include <QHash>
#include <QList>
#include <QObject>
#include <QSet>
#include <QString>
#include <QTimer>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

class QQmlEngine;
class QJSEngine;

// WHAT FEEDS A BUS OR THE SPEAKERS, AND HOW EACH OF THEM ARRIVES THERE (the Edit bus and Edit Speakers cards): every
// source's own volume, delay, effects and sides at that destination. They are kept on the destination's engine node
// (production::SendSettings), so the same microphone can be loud on one bus and left-only on the speakers.
//
// A bus also has settings over everything on it (delay, effects); they are addressed with the source id "".
// The speakers' own overall settings are SpeakerService's.
class MixService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    // [{ id, name, kind: "audio"|"video"|"bus"|"media", left, right, level, delayMs, shaped }]
    Q_PROPERTY(QVariantList sources READ sources NOTIFY changed)
    Q_PROPERTY(bool loaded READ loaded NOTIFY changed)
    Q_PROPERTY(int overallDelayMs READ overallDelayMs NOTIFY changed)
    // Moves on every change, for bindings that read the invokables.
    Q_PROPERTY(int revision READ revision NOTIFY changed)

public:
    static MixService *instance();
    static MixService *create(QQmlEngine *engine, QJSEngine *jsEngine);

    QVariantList sources() const;
    bool loaded() const { return loaded_; }
    int overallDelayMs() const;
    int revision() const { return revision_; }

    // `destination` is an engine node: a bus's sound plane ("bus:N#a"), "out:speakers" or an extra speaker output.
    Q_INVOKABLE void open(const QString &destination);
    // Keeps what was set; revert() puts everything back as it was at open().
    Q_INVOKABLE void close();
    Q_INVOKABLE void revert();

    // The source's row in the audio input / video source list it comes from (-1 = it is not from one).
    Q_INVOKABLE int rosterRow(const QString &source) const;
    // The source was taken off the destination while the card is open: it leaves the list.
    Q_INVOKABLE void forget(const QString &source);

    Q_INVOKABLE void setSide(const QString &source, int side, bool on);   // side 0 = left, 1 = right
    Q_INVOKABLE void setLevel(const QString &source, qreal level);        // 0..100, linear: 100 = as it comes
    Q_INVOKABLE void setDelayMs(const QString &source, int delayMs);
    Q_INVOKABLE QVariantList effects(const QString &source) const;
    Q_INVOKABLE void setEffectEnabled(const QString &source, const QString &key, bool enabled);
    Q_INVOKABLE void setEffectValue(const QString &source, const QString &key, qreal value);
    Q_INVOKABLE void setEqBand(const QString &source, int slot, qreal gainDb);

    // THE SOURCE'S OWN CHANNELS, the same ones its own card sets: these are not per destination, a change here is a
    // change to the source everywhere. revert() puts them back too.
    Q_INVOKABLE qreal channelGain(const QString &source, int channel) const;
    Q_INVOKABLE qreal channelTrim(const QString &source, int channel) const;
    Q_INVOKABLE int channelMatrix(const QString &source) const;
    Q_INVOKABLE void setChannelGain(const QString &source, int channel, qreal gain);
    Q_INVOKABLE void setChannelMatrix(const QString &source, int matrix);

signals:
    void changed();

private:
    struct Entry
    {
        QString id;
        QString name;
        QString kind;
        qreal level = 100;
        int delayMs = 0;
        bool left = true;
        bool right = true;
        QList<AudioEffect> effects;
    };

    explicit MixService(QObject *parent = nullptr);
    Entry *find(const QString &source);
    const Entry *find(const QString &source) const;
    QString nameOf(const QString &nodeId, const QString &kind) const;
    void edited(const QString &source);
    void write();
    bool isVideo(const QString &source) const;
    void restoreChannels();

    QString destination_;
    QList<Entry> entries_;
    Entry overall_;            // a bus's own delay and effects (id "")
    QList<Entry> before_;      // as read at open(), for revert()
    Entry overallBefore_;
    QSet<QString> dirty_;      // source ids waiting to be written
    QHash<QString, QHash<int, qreal>> gainsBefore_;   // a source's channel levels as they were before this card moved them
    QHash<QString, int> matrixBefore_;
    QTimer writeTimer_;        // one write for a whole slider drag
    int revision_ = 0;
    int opened_ = 0;           // a read for an earlier open() is stale
    bool loaded_ = false;
    bool touched_ = false;     // something was set since open(): only then has revert() anything to put back
};
