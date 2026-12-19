#pragma once

#include <QObject>
#include <QString>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

#include <map>
#include <memory>
#include <string>

namespace bps::streaming {
class StreamSession;
}

class QTimer;
class QQmlEngine;
class QJSEngine;

// The Streaming outputs' transport: start / stop per output, and what each one is doing right now. Several
// outputs may stream at once, each with its own picture, sound and preset.
class StreamingService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    // Output node ("out:<id>") -> { state, sending, seconds, kbps, soundOnly }. `state` is "connecting",
    // "live", "stalled" (on air but nothing is getting out), "reconnecting" or "failed"; no entry = not streaming.
    // `sending` is true only while data is really leaving: the tile light blinks for nothing else.
    Q_PROPERTY(QVariantMap streams READ streams NOTIFY streamsChanged)
    // One plain sentence on what encodes the video on THIS computer, from the hardware view.
    Q_PROPERTY(QString encoderNote READ encoderNote NOTIFY encoderNoteChanged)

public:
    static StreamingService &instance();
    static StreamingService *create(QQmlEngine *engine, QJSEngine *jsEngine);
    ~StreamingService() override;

    QVariantMap streams() const { return streams_; }
    QString encoderNote() const { return encoderNote_; }

    // Starts / stops the stream of one output, as its streaming preset says. Refusals are notices.
    Q_INVOKABLE void start(const QString &nodeId);
    Q_INVOKABLE void stop(const QString &nodeId);

    // Streams one output where the APP was told to (YouTube's answer for a broadcast), with that output's own
    // picture and sound settings. The address and key are used, never saved. False = refused (a notice says why).
    bool startTo(const QString &nodeId, const std::string &serverUrl, const std::string &streamKey);

    // Ends every stream, before the engine is torn down.
    void shutdown();

signals:
    void streamsChanged();
    void encoderNoteChanged();

private:
    explicit StreamingService(QObject *parent = nullptr);

    struct Entry {
        std::shared_ptr<bps::streaming::StreamSession> session;   // empty while starting, or once failed
        quint64 serial = 0;
        QString name;
        QString state;
        QByteArray destination;   // a hash of server + stream key, to refuse sending the same channel twice
        bool soundOnly = false;
        bool sending = false;
        bool announced = false;      // "on air" has been said
        bool wasSending = false;
        int drops = 0;
        int seconds = 0;
        int kbps = 0;
    };

    bool startWith(const QString &nodeId, const std::string &serverUrl, const std::string &streamKey);
    void poll();
    void publish();
    void release(std::shared_ptr<bps::streaming::StreamSession> session);

    std::map<QString, Entry> entries_;
    QVariantMap streams_;
    QString encoderNote_;
    QTimer *poll_ = nullptr;
    quint64 serial_ = 0;
};
