#include "services/StreamingService.h"

#include "models/OutputListModel.h"
#include "models/PresetListModel.h"
#include "services/EngineWorker.h"
#include "services/EventBus.h"

#include "modules/adaptive/AdaptiveRuntime.hpp"
#include "modules/production/ProductionEngine.hpp"
#include "modules/production/ProductionGraph.hpp"
#include "modules/streaming/QtStreamSender.hpp"
#include "modules/streaming/Rtmp.hpp"
#include "modules/streaming/StreamSession.hpp"

#include <QCryptographicHash>
#include <QJSEngine>
#include <QTimer>

namespace bst = bps::streaming;
namespace bpr = bps::production;

namespace {

void notice(const QString &message, const QString &level)
{
    if (level == QLatin1String("info"))
        qInfo("StreamingService: %s", qUtf8Printable(message));
    else
        qWarning("StreamingService: %s", qUtf8Printable(message));
    EventBus::instance().notify(message, level, QStringLiteral("Streaming"), QStringLiteral("streaming.transport"));
}

// What went wrong, as the operator needs to hear it. Never the server address or the key.
QString plainly(bst::StreamFailure failure, const QString &name)
{
    switch (failure) {
    case bst::StreamFailure::BadAddress:
        return StreamingService::tr("“%1” could not start: the server address in its preset is not a stream "
                                    "address. It should begin with rtmp:// or rtmps://.").arg(name);
    case bst::StreamFailure::Unreachable:
        return StreamingService::tr("“%1” could not reach the streaming server. Check the internet connection "
                                    "and the server address in its preset.").arg(name);
    case bst::StreamFailure::Secure:
        return StreamingService::tr("“%1” could not make a secure connection to the streaming server.").arg(name);
    case bst::StreamFailure::Refused:
        return StreamingService::tr("The streaming server did not accept “%1”. Check the stream key and the "
                                    "server address in its preset.").arg(name);
    case bst::StreamFailure::Encoder:
        return StreamingService::tr("“%1” could not stream: this computer could not encode it. Try a lower "
                                    "resolution, or a preset that streams sound only.").arg(name);
    case bst::StreamFailure::Dropped:
    case bst::StreamFailure::None:
        break;
    }
    return StreamingService::tr("The stream from “%1” stopped.").arg(name);
}

bst::StreamConfig configFrom(const QVariantMap &cfg)
{
    bst::StreamConfig out;
    out.serverUrl = cfg.value(QStringLiteral("serverUrl")).toString().trimmed().toStdString();
    out.streamKey = cfg.value(QStringLiteral("streamKey")).toString().trimmed().toStdString();
    out.video = cfg.value(QStringLiteral("feed")).toString() != QLatin1String("audio");
    const QString res = cfg.value(QStringLiteral("resolution")).toString();
    if (res == QLatin1String("720p")) {
        out.width = 1280;
        out.height = 720;
    } else if (res == QLatin1String("4K")) {
        out.width = 3840;
        out.height = 2160;
    } else {
        out.width = 1920;
        out.height = 1080;
    }
    bool ok = false;
    const double fps = cfg.value(QStringLiteral("frameRate")).toString().split(QLatin1Char(' ')).first().toDouble(&ok);
    out.fps = ok && fps > 0 ? fps : 30.0;
    const int video = cfg.value(QStringLiteral("videoBitrate")).toInt();
    out.videoBitrateKbps = video > 0 ? video : 6000;
    const int audio = cfg.value(QStringLiteral("audioBitrate")).toInt();
    out.audioBitrateKbps = audio > 0 ? audio : 160;
    return out;
}

} // namespace

StreamingService::StreamingService(QObject *parent)
    : QObject(parent)
{
    poll_ = new QTimer(this);
    poll_->setInterval(400);
    connect(poll_, &QTimer::timeout, this, &StreamingService::poll);

    vgr::EngineWorker::instance().runPooledOffThread([this] {
        const bps::adaptive::VideoEncoders video = bps::adaptive::AdaptiveRuntime::Instance().Hardware().video;
        qInfo("StreamingService: video encoders - %s", video.Summary().c_str());
        vgr::EngineWorker::onInterfaceThread(this, [this, video] {
            const bps::adaptive::VideoEncoder *card = video.OnGraphicsCard();
            encoderNote_ = !video.known ? tr("The video encoder is chosen automatically.")
                : card ? tr("The video encoder is chosen automatically. This computer can use its graphics card "
                            "(%1), and falls back to the processor.").arg(QString::fromStdString(card->label))
                       : tr("The video encoder is chosen automatically. On this computer the video is made by "
                            "the processor.");
            emit encoderNoteChanged();
        });
    });
}

StreamingService &StreamingService::instance()
{
    static StreamingService inst;
    return inst;
}

StreamingService *StreamingService::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    QJSEngine::setObjectOwnership(&instance(), QJSEngine::CppOwnership);
    return &instance();
}

StreamingService::~StreamingService()
{
    shutdown();
}

void StreamingService::start(const QString &nodeId) { startWith(nodeId, {}, {}); }

bool StreamingService::startTo(const QString &nodeId, const std::string &serverUrl, const std::string &streamKey)
{
    const auto it = entries_.find(nodeId.trimmed());
    if (it != entries_.end() && it->second.state != QLatin1String("failed")) {
        notice(tr("“%1” is already streaming. Stop it first.").arg(it->second.name), QStringLiteral("warning"));
        return false;
    }
    return !serverUrl.empty() && !streamKey.empty() && startWith(nodeId, serverUrl, streamKey);
}

bool StreamingService::startWith(const QString &nodeId, const std::string &serverUrl, const std::string &streamKey)
{
    const QString node = nodeId.trimmed();
    if (const auto it = entries_.find(node); it != entries_.end() && it->second.state != QLatin1String("failed"))
        return false;   // already on its way
    auto *outputs = OutputListModel::instance();
    int row = -1;
    for (int r = 0; outputs && r < outputs->rowCount(); ++r)
        if (node == QStringLiteral("out:%1").arg(outputs->data(outputs->index(r), OutputListModel::IdRole).toString()))
            row = r;
    if (row < 0)
        return false;
    const QModelIndex index = outputs->index(row);
    const QString name = outputs->data(index, OutputListModel::NameRole).toString();
    if (!outputs->data(index, OutputListModel::EnabledRole).toBool()) {
        notice(outputs->data(index, OutputListModel::PausedRole).toBool()
                   ? tr("“%1” is paused. Press play on its tile, then start streaming.").arg(name)
                   : tr("“%1” is switched off. Switch it on in Routing, then start streaming.").arg(name),
               QStringLiteral("warning"));
        return false;
    }
    const QVariantMap preset = PresetListModel::lookup(outputs->data(index, OutputListModel::PresetIdRole).toString());
    if (preset.value(QStringLiteral("kind")).toString() != QLatin1String("streaming")) {
        notice(tr("“%1” has no streaming preset — pick one in Settings · Routing (Configure output).").arg(name),
               QStringLiteral("warning"));
        return false;
    }
    bst::StreamConfig config = configFrom(preset.value(QStringLiteral("config")).toMap());
    if (!serverUrl.empty()) {   // the app was told where (YouTube): the preset gives only the picture and sound
        config.serverUrl = serverUrl;
        config.streamKey = streamKey;
    }
    if (serverUrl.empty() && PresetListModel::usesAccount(preset.value(QStringLiteral("config")).toMap())) {
        notice(tr("“%1” streams through your YouTube account. Go live from its preset (Settings · Recording & Streaming).").arg(name),
               QStringLiteral("warning"));
        return false;
    }
    if (config.serverUrl.empty() || config.streamKey.empty()) {
        notice(tr("The streaming preset of “%1” needs a server address and a stream key — fill them in at "
                  "Settings · Recording & Streaming.").arg(name),
               QStringLiteral("warning"));
        return false;
    }
    bst::RtmpAddress address;
    if (!bst::ParseRtmpUrl(config.serverUrl, address)) {
        notice(plainly(bst::StreamFailure::BadAddress, name), QStringLiteral("error"));
        return false;
    }
    // ONE SENDER PER CHANNEL: a second connection with the same stream key gets the first one dropped (or itself
    // refused) by the service. Compared by host, path and key, so the plain and secure addresses count as one.
    const QByteArray destination = QCryptographicHash::hash(
        QByteArray::fromStdString(address.host).toLower() + '/' + QByteArray::fromStdString(address.app) + '\n'
            + QByteArray::fromStdString(config.streamKey),
        QCryptographicHash::Sha256);
    for (const auto &[otherNode, other] : entries_) {
        if (otherNode != node && other.state != QLatin1String("failed") && other.destination == destination) {
            notice(tr("“%1” is already streaming to that channel (same server and stream key). Stop it first, or "
                      "give “%2” its own streaming preset.").arg(other.name, name),
                   QStringLiteral("warning"));
            return false;
        }
    }
    // The host only: the path can carry a token, and the key is a secret.
    qInfo("StreamingService: '%s' starting a %s stream to %s%s", qUtf8Printable(name),
          config.video ? qUtf8Printable(QStringLiteral("%1x%2 @ %3, %4+%5 kbps").arg(config.width).arg(config.height)
                                            .arg(config.fps).arg(config.videoBitrateKbps).arg(config.audioBitrateKbps))
                       : "sound-only",
          address.host.c_str(), address.secure ? " (secure)" : "");

    Entry entry;
    entry.serial = ++serial_;
    entry.name = name;
    entry.state = QStringLiteral("connecting");
    entry.soundOnly = !config.video;
    entry.destination = destination;
    const quint64 serial = entry.serial;
    entries_[node] = std::move(entry);
    publish();
    if (!poll_->isActive())
        poll_->start();

    vgr::EngineWorker::instance().runOffThread([this, node, name, config, serial] {
        const auto refuse = [this, node, serial](const QString &message) {
            vgr::EngineWorker::onInterfaceThread(this, [this, node, serial, message] {
                const auto it = entries_.find(node);
                if (it == entries_.end() || it->second.serial != serial)
                    return;
                entries_.erase(it);
                publish();
                notice(message, QStringLiteral("warning"));
            });
        };
        {
            auto &graph = bpr::ProductionEngine::Instance().Graph();
            if (!graph.HasNode(node.toStdString())) {
                refuse(tr("That output has no engine node yet — press Refresh on Routing, then start again."));
                return;
            }
            bool wired = false;
            for (const std::string &upstream : graph.Upstream(node.toStdString())) {
                const auto source = graph.GetNode(upstream);
                if (source.ok() && source.value().kind == bpr::NodeKind::Bus
                    && source.value().signalType == bpr::SignalType::Audio) {
                    wired = true;
                    break;
                }
            }
            if (!wired) {
                refuse(tr("Wire an audio bus to “%1” first — a stream with nothing wired would be silent.").arg(name));
                return;
            }
        }
        auto session = std::make_shared<bst::StreamSession>(config, node.toStdString(), bst::QtStreamBackend());
        vgr::EngineWorker::onInterfaceThread(this, [this, node, serial, session] {
            const auto it = entries_.find(node);
            if (it == entries_.end() || it->second.serial != serial) {
                release(session);   // stopped while it was being made
                return;
            }
            it->second.session = session;
        });
    });
    return true;
}

void StreamingService::stop(const QString &nodeId)
{
    const auto it = entries_.find(nodeId.trimmed());
    if (it == entries_.end())
        return;
    auto session = std::move(it->second.session);
    const QString name = it->second.name;
    entries_.erase(it);
    publish();
    if (session) {
        qInfo("StreamingService: '%s' stopped by the operator", qUtf8Printable(name));
        release(std::move(session));
    }
}

// Closing a connection and its encoders takes a moment: never on the interface thread.
void StreamingService::release(std::shared_ptr<bst::StreamSession> session)
{
    if (!session)
        return;
    vgr::EngineWorker::instance().runPooledOffThread([session = std::move(session)] { session->Stop(); });
}

void StreamingService::poll()
{
    QStringList rosterNodes;
    if (auto *outputs = OutputListModel::instance()) {
        for (int r = 0; r < outputs->rowCount(); ++r)
            if (outputs->data(outputs->index(r), OutputListModel::KindRole).toString().toUpper()
                == QLatin1String("STREAM"))
                rosterNodes << QStringLiteral("out:%1")
                                   .arg(outputs->data(outputs->index(r), OutputListModel::IdRole).toString());
    }
    bool changed = false;
    bool busy = false;
    for (auto it = entries_.begin(); it != entries_.end();) {
        Entry &e = it->second;
        if (!rosterNodes.contains(it->first)) {   // the output was removed: its stream ends with it
            release(std::move(e.session));
            it = entries_.erase(it);
            changed = true;
            continue;
        }
        // Switched off (not just paused): an output that is off sends nothing.
        bool off = false;
        if (auto *outputs = OutputListModel::instance()) {
            for (int r = 0; r < outputs->rowCount(); ++r) {
                const QModelIndex i = outputs->index(r);
                if (it->first == QStringLiteral("out:%1").arg(outputs->data(i, OutputListModel::IdRole).toString()))
                    off = !outputs->data(i, OutputListModel::EnabledRole).toBool()
                        && !outputs->data(i, OutputListModel::PausedRole).toBool();
            }
        }
        if (off) {
            if (e.state != QLatin1String("failed"))   // a failed one has already said so
                notice(tr("The stream from “%1” was stopped because the output was switched off.").arg(e.name),
                       QStringLiteral("warning"));
            release(std::move(e.session));
            it = entries_.erase(it);
            changed = true;
            continue;
        }
        if (!e.session) {
            busy = busy || e.state != QLatin1String("failed");
            ++it;
            continue;
        }
        busy = true;
        const bst::StreamSessionStatus s = e.session->Status();
        QString state = QStringLiteral("connecting");
        const bool sending = s.stream.state == bst::StreamState::Live && s.stream.sending;
        switch (s.stream.state) {
        case bst::StreamState::Live:
            e.wasSending = e.wasSending || sending;
            state = sending ? QStringLiteral("live")
                    : e.wasSending ? QStringLiteral("stalled") : QStringLiteral("connecting");
            break;
        case bst::StreamState::Reconnecting: state = QStringLiteral("reconnecting"); break;
        case bst::StreamState::Failed: state = QStringLiteral("failed"); break;
        case bst::StreamState::Connecting:
        case bst::StreamState::Stopped: break;
        }
        if (s.drops > e.drops) {
            e.drops = s.drops;
            e.announced = false;
            e.wasSending = false;
            if (state != QLatin1String("failed"))
                notice(tr("The stream from “%1” dropped. Trying to reconnect…").arg(e.name), QStringLiteral("warning"));
        }
        if (state == QLatin1String("live") && !e.announced) {
            e.announced = true;
            notice(e.drops > 0 ? tr("“%1” is streaming again.").arg(e.name) : tr("“%1” is streaming.").arg(e.name),
                   QStringLiteral("info"));
        }
        const int seconds = int(s.liveMs / 1000);
        const int kbps = sending ? s.stream.kbps : 0;
        if (state != e.state || sending != e.sending || seconds != e.seconds || kbps != e.kbps) {
            if (state != e.state)
                qInfo("StreamingService: '%s' is %s (%llu bytes sent, %d pictures left out)", qUtf8Printable(e.name),
                      qUtf8Printable(state), static_cast<unsigned long long>(s.stream.bytesSent),
                      s.stream.droppedFrames);
            e.state = state;
            e.sending = sending;
            e.seconds = seconds;
            e.kbps = kbps;
            changed = true;
        }
        if (state == QLatin1String("failed")) {
            notice(plainly(s.stream.failure, e.name), QStringLiteral("error"));
            release(std::move(e.session));
            e.session.reset();
        }
        ++it;
    }
    if (changed)
        publish();
    if (!busy)
        poll_->stop();
}

void StreamingService::publish()
{
    QVariantMap next;
    for (const auto &[node, e] : entries_)
        next.insert(node, QVariantMap{
            { QStringLiteral("state"), e.state },
            { QStringLiteral("sending"), e.sending },
            { QStringLiteral("seconds"), e.seconds },
            { QStringLiteral("kbps"), e.kbps },
            { QStringLiteral("soundOnly"), e.soundOnly },
        });
    if (next == streams_)
        return;
    streams_ = next;
    emit streamsChanged();
}

void StreamingService::shutdown()
{
    if (poll_)
        poll_->stop();
    for (auto &[node, e] : entries_)
        if (e.session)
            e.session->Stop();
    entries_.clear();
}
