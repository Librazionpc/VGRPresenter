// QtStreamSender — RTMP / RTMPS publishing with Qt alone, on every OS.
//
// ENCODING. Qt Multimedia's recorder writes into a device of ours instead of a file, and the device hands each
// piece on as it is written. Two recorders run side by side, each in a format that can be read front to back while
// it is still being written:
//
//   picture   H.264 in AVI            (a chunk per picture; Qt's Matroska writer refuses H.264 on some platforms,
//                                      and MP4 is unreadable until it is finished)
//   sound     AAC in ADTS             (each frame carries its own length)
//
// A sound-only stream runs just the second one.
//
// SENDING. RtmpPublisher (modules/streaming) speaks the protocol; this file moves its bytes over a QSslSocket
// (plain for rtmp://, TLS for rtmps://), interleaves picture and sound by time, drops pictures up to the next
// keyframe when the connection cannot keep up, and reports "sending" only while bytes are really leaving.
//
// THREADS. Every Qt object lives on a private QThread. The feed thread converts pictures and sound and queues them
// there; the recorders' own writer threads queue the encoded bytes there. Start() and Stop() make and unmake that
// QThread, so the feed thread must be a Qt thread too (QtStreamBackend gives one): a std::thread that has made a
// Qt object crashes as it ends.
//
// The stream key is in StreamConfig and in the publisher only. Nothing here logs it or the full target.
//
// No Q_OBJECT here (this file is not run through moc): functor connections and queued calls on a context object.

#include "modules/streaming/QtStreamSender.hpp"

#include "modules/recording/QtRecordingContainer.hpp"   // ConvertAudio: the engine's sound as the encoders take it
#include "modules/streaming/Rtmp.hpp"
#include "modules/streaming/StreamPackets.hpp"

#include <QAudioBuffer>
#include <QAudioBufferInput>
#include <QAudioFormat>
#include <QByteArray>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QImage>
#include <QMediaCaptureSession>
#include <QMediaFormat>
#include <QMediaRecorder>
#include <QMetaObject>
#include <QPainter>
#include <QSslSocket>
#include <QThread>
#include <QTimer>
#include <QVideoFrame>
#include <QVideoFrameInput>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <functional>
#include <mutex>

namespace bps::streaming {
namespace {

constexpr uint32_t kRate = 48'000;
constexpr uint32_t kChannels = 2;
constexpr qint64 kConnectTimeoutMs = 15'000;
constexpr qint64 kStallTimeoutMs = 10'000;      // nothing could be written for this long: the connection is gone
constexpr qint64 kSendingWindowMs = 1'500;      // "sending" = media and socket both moved within this
constexpr qint64 kInterleaveWaitMs = 1'500;     // how long one kind waits for the other before going out alone
constexpr int kStopTimeoutMs = 5'000;
constexpr int kMaxPicturesWaiting = 8;
constexpr int kMaxSoundWaiting = 600;

QMediaFormat PictureFormat() {
    QMediaFormat format(QMediaFormat::AVI);
    format.setVideoCodec(QMediaFormat::VideoCodec::H264);
    format.setAudioCodec(QMediaFormat::AudioCodec::AAC);
    return format;
}

QMediaFormat SoundFormat() {
    QMediaFormat format(QMediaFormat::AAC);
    format.setAudioCodec(QMediaFormat::AudioCodec::AAC);
    return format;
}

// Where a recorder writes. Seekable only so that the writer's going back to patch a size is harmless: what was
// already handed on stays as it is, and only bytes past the end are new.
class EncoderSink final : public QIODevice {
public:
    explicit EncoderSink(std::function<void(QByteArray)> forward) : forward_(std::move(forward)) {
        (void)open(QIODevice::WriteOnly | QIODevice::Unbuffered);
    }
    qint64 size() const override { return end_; }

protected:
    qint64 readData(char*, qint64) override { return -1; }
    qint64 writeData(const char* data, qint64 length) override {
        const qint64 at = pos();
        if (at + length > end_) {
            const qint64 skip = std::max<qint64>(0, end_ - at);
            forward_(QByteArray(data + skip, length - skip));
            end_ = at + length;
        }
        return length;
    }

private:
    std::function<void(QByteArray)> forward_;
    qint64 end_ = 0;
};

class QtStreamSender final : public IStreamSender {
public:
    ~QtStreamSender() override { Stop(); }

    void Start(const StreamConfig& config) override {
        if (thread_) return;
        config_ = config;
        width_ = std::max(2, config_.width & ~1);        // encoders want even dimensions
        height_ = std::max(2, config_.height & ~1);
        fps_ = config_.fps > 0.0 ? config_.fps : 30.0;
        SetState(StreamState::Connecting);
        if (!QCoreApplication::instance()) {
            Report(StreamFailure::Encoder, "no Qt application is running to host the media encoder");
            return;
        }
        thread_ = std::make_unique<QThread>();
        context_ = new QObject;
        context_->moveToThread(thread_.get());
        QObject::connect(thread_.get(), &QThread::finished, context_, &QObject::deleteLater);
        thread_->start();
        (void)QMetaObject::invokeMethod(context_, [this] { Open(); }, Qt::QueuedConnection);
    }

    void WriteVideo(const recording::VideoFrameIn& in, uint64_t pictureId) override {
        if (!live_.load() || !config_.video || !in.pixels || in.width <= 0 || in.height <= 0) return;
        if (originMs_ < 0.0) originMs_ = in.timestampMs;           // the stream's time 0 is its first picture
        if (picturesWaiting_.load() >= kMaxPicturesWaiting) {      // the encoder is behind: skip this one
            dropped_.fetch_add(1);
            return;
        }
        if (picture_.isNull() || pictureId != pictureId_) {
            picture_ = MakePicture(in);
            pictureId_ = pictureId;
        }
        const qint64 startUs = static_cast<qint64>(std::max(0.0, in.timestampMs - originMs_) * 1000.0);
        QVideoFrame frame(picture_);                               // shares the pixels; only the times differ
        if (!frame.isValid()) return;
        frame.setStartTime(startUs);
        frame.setEndTime(startUs + static_cast<qint64>(1'000'000.0 / fps_));
        picturesWaiting_.fetch_add(1);
        (void)QMetaObject::invokeMethod(context_, [this, frame = std::move(frame)]() mutable {
            if (!net_) return;
            net_->pictures.push_back(std::move(frame));
            PumpPictures();
        }, Qt::QueuedConnection);
    }

    void WriteAudio(const recording::AudioBlockIn& in) override {
        if (!live_.load()) return;
        if (originMs_ < 0.0) {
            if (config_.video) return;                             // wait for the first picture
            originMs_ = in.timestampMs;
        }
        if (soundWaiting_.load() >= kMaxSoundWaiting) return;      // the gap is filled with silence later
        const uint64_t before = line_.Frames();
        std::vector<float> samples;
        if (in.frames == 0) {                                      // "the time is now": silence if sound stopped
            samples = line_.FillTo(in.timestampMs - originMs_ - 500.0);
        } else {
            const double at = in.timestampMs - originMs_;
            if (in.rateHz == 0 || at + static_cast<double>(in.frames) * 1000.0 / in.rateHz <= 0.0) return;
            const std::vector<float> converted = recording::ConvertAudio(in, kRate, kChannels);
            if (converted.empty()) return;
            samples = line_.Place(converted.data(), converted.size() / kChannels, at);
        }
        if (samples.empty()) return;
        QAudioFormat format;
        format.setSampleRate(static_cast<int>(kRate));
        format.setChannelCount(static_cast<int>(kChannels));
        format.setSampleFormat(QAudioFormat::Float);
        const QByteArray bytes(reinterpret_cast<const char*>(samples.data()),
                               static_cast<qsizetype>(samples.size() * sizeof(float)));
        QAudioBuffer buffer(bytes, format, static_cast<qint64>(before * 1'000'000 / kRate));
        soundWaiting_.fetch_add(1);
        (void)QMetaObject::invokeMethod(context_, [this, buffer = std::move(buffer)]() mutable {
            if (!net_) return;
            net_->sound.push_back(std::move(buffer));
            PumpSound();
        }, Qt::QueuedConnection);
    }

    StreamStatus Status() const override {
        const std::lock_guard<std::mutex> lock(mutex_);
        StreamStatus out = status_;
        out.droppedFrames = dropped_.load();
        return out;
    }

    void Stop() override {
        if (!thread_) return;
        live_.store(false);
        (void)QMetaObject::invokeMethod(context_, [this] { BeginStop(); }, Qt::BlockingQueuedConnection);
        bool finished = false;
        {
            std::unique_lock<std::mutex> lock(mutex_);
            finished = stoppedCv_.wait_for(lock, std::chrono::milliseconds(kStopTimeoutMs),
                                           [this] { return pictureStopped_ && soundStopped_; });
        }
        (void)QMetaObject::invokeMethod(context_, [this, finished] {
            // An encoder that never finished still owns its device: leaving it is the safe thing.
            if (finished) net_.reset();
            else (void)net_.release();
        }, Qt::BlockingQueuedConnection);
        thread_->quit();
        thread_->wait();
        thread_.reset();                  // context_ deleted itself when the thread finished
        context_ = nullptr;
        SetState(StreamState::Stopped);
    }

private:
    struct Outgoing {
        double timestampMs = 0.0;
        Bytes tag;
        qint64 queuedAt = 0;
    };

    // The Qt objects: created, used and destroyed ONLY on the sender's thread. (Declared so that the recorders go
    // before the devices they write into.)
    struct Net {
        QSslSocket socket;
        QTimer watchdog;
        QElapsedTimer clock;
        std::unique_ptr<RtmpPublisher> publisher;
        std::unique_ptr<EncoderSink> pictureSink;
        std::unique_ptr<EncoderSink> soundSink;
        QMediaCaptureSession pictureSession;
        QMediaCaptureSession soundSession;
        std::unique_ptr<QVideoFrameInput> pictureIn;
        std::unique_ptr<QAudioBufferInput> soundIn;
        std::unique_ptr<QMediaRecorder> pictureRecorder;
        std::unique_ptr<QMediaRecorder> soundRecorder;
        std::deque<QVideoFrame> pictures;
        std::deque<QAudioBuffer> sound;
        AviH264Reader avi;
        AdtsReader adts;
        std::deque<Outgoing> pictureOut;
        std::deque<Outgoing> soundOut;
        bool secure = false;
        bool connected = false;
        bool publishing = false;
        bool stopping = false;
        bool failed = false;
        bool pictureHeaderSent = false;
        bool soundHeaderSent = false;
        bool skippingToKeyframe = false;
        qint64 liveSince = 0;
        qint64 lastProgress = -1;
        qint64 lastMedia = -1;
        qint64 lastReport = 0;
        quint64 bytesWritten = 0;
        std::deque<std::pair<qint64, quint64>> rate;     // (time, bytes written so far)
    };

    // ---- on the sender's thread -------------------------------------------------------------------

    void Open() {
        net_ = std::make_unique<Net>();
        Net& n = *net_;
        n.clock.start();
        RtmpAddress address;
        if (!ParseRtmpUrl(config_.serverUrl, address)) {
            Fail(StreamFailure::BadAddress, "the server URL is not an rtmp:// or rtmps:// address");
            return;
        }
        if (config_.video && !QtCanStreamVideo()) {
            Fail(StreamFailure::Encoder, "the Qt media backend on this machine cannot encode H.264");
            return;
        }
        if (address.secure && !QSslSocket::supportsSsl()) {
            Fail(StreamFailure::Secure, "this build of Qt has no TLS backend");
            return;
        }
        n.secure = address.secure;
        n.publisher = std::make_unique<RtmpPublisher>(address, config_.streamKey);

        QSslSocket* socket = &n.socket;
        const auto opened = [this] {
            if (!net_ || net_->failed) return;
            net_->connected = true;
            net_->socket.setSocketOption(QAbstractSocket::LowDelayOption, 1);
            net_->socket.setSocketOption(QAbstractSocket::KeepAliveOption, 1);
            net_->publisher->Start();
            Send();
        };
        if (n.secure) QObject::connect(socket, &QSslSocket::encrypted, context_, opened);
        else QObject::connect(socket, &QSslSocket::connected, context_, opened);
        QObject::connect(socket, &QSslSocket::readyRead, context_, [this] { Read(); });
        const auto wrote = [this](qint64 bytes) {
            if (!net_ || bytes <= 0) return;
            net_->bytesWritten += static_cast<quint64>(bytes);
            net_->lastProgress = net_->clock.elapsed();
        };
        if (n.secure) QObject::connect(socket, &QSslSocket::encryptedBytesWritten, context_, wrote);
        else QObject::connect(socket, &QSslSocket::bytesWritten, context_, wrote);
        QObject::connect(socket, &QSslSocket::errorOccurred, context_, [this](QAbstractSocket::SocketError error) {
            if (net_) Lost(error, net_->socket.errorString().toStdString());
        });
        QObject::connect(socket, &QSslSocket::disconnected, context_, [this] {
            if (net_) Lost(QAbstractSocket::RemoteHostClosedError, "the server closed the connection");
        });
        QObject::connect(&n.watchdog, &QTimer::timeout, context_, [this] { Watch(); });
        n.watchdog.start(200);

        const QString host = QString::fromStdString(address.host);
        if (n.secure) socket->connectToHostEncrypted(host, address.port);
        else socket->connectToHost(host, address.port);
    }

    void Lost(QAbstractSocket::SocketError error, const std::string& what) {
        Net& n = *net_;
        if (n.failed || n.stopping) return;
        if (n.publisher && n.publisher->GetState() == RtmpPublisher::State::Failed) {
            Fail(n.publishing ? StreamFailure::Dropped : StreamFailure::Refused, n.publisher->Error());
        } else if (n.publishing) {
            Fail(StreamFailure::Dropped, what);
        } else if (error == QAbstractSocket::SslHandshakeFailedError) {
            Fail(StreamFailure::Secure, what);
        } else if (n.connected && error == QAbstractSocket::RemoteHostClosedError) {
            // Reached, spoken to, and hung up on before the publish was accepted: the usual answer to a wrong key.
            Fail(StreamFailure::Refused, "the server hung up before accepting the stream");
        } else {
            Fail(StreamFailure::Unreachable, what);
        }
    }

    void Read() {
        if (!net_ || net_->failed || net_->stopping) return;
        Net& n = *net_;
        const QByteArray bytes = n.socket.readAll();
        n.publisher->Receive(reinterpret_cast<const uint8_t*>(bytes.constData()), static_cast<size_t>(bytes.size()));
        Send();
        if (n.publisher->GetState() == RtmpPublisher::State::Failed) {
            Fail(n.publishing ? StreamFailure::Dropped
                              : n.publisher->Refused() ? StreamFailure::Refused : StreamFailure::Unreachable,
                 n.publisher->Error());
        } else if (n.publisher->Published() && !n.publishing) {
            StartEncoders();
        }
    }

    void Send() {
        const Bytes out = net_->publisher->TakeOutput();
        if (!out.empty() && net_->socket.state() == QAbstractSocket::ConnectedState)
            (void)net_->socket.write(reinterpret_cast<const char*>(out.data()), static_cast<qint64>(out.size()));
    }

    void StartEncoders() {
        Net& n = *net_;
        n.publishing = true;
        n.liveSince = n.clock.elapsed();
        StreamMetadata metadata;
        metadata.video = config_.video;
        metadata.width = width_;
        metadata.height = height_;
        metadata.fps = fps_;
        metadata.videoBitrateKbps = config_.videoBitrateKbps;
        metadata.audioBitrateKbps = config_.audioBitrateKbps;
        n.publisher->SendMetadata(metadata);
        Send();

        n.soundSink = std::make_unique<EncoderSink>([this, context = context_](QByteArray bytes) {
            (void)QMetaObject::invokeMethod(context, [this, bytes] { SoundEncoded(bytes); }, Qt::QueuedConnection);
        });
        n.soundRecorder = std::make_unique<QMediaRecorder>();
        n.soundSession.setRecorder(n.soundRecorder.get());
        // (no format hint on either input: the encoder is set up from the first buffer — see QtRecordingContainer)
        n.soundIn = std::make_unique<QAudioBufferInput>();
        n.soundSession.setAudioBufferInput(n.soundIn.get());
        QObject::connect(n.soundIn.get(), &QAudioBufferInput::readyToSendAudioBuffer, context_,
                         [this] { PumpSound(); });
        Configure(*n.soundRecorder, SoundFormat(), n.soundSink.get(), &QtStreamSender::soundStopped_);

        if (config_.video) {
            n.pictureSink = std::make_unique<EncoderSink>([this, context = context_](QByteArray bytes) {
                (void)QMetaObject::invokeMethod(context, [this, bytes] { PictureEncoded(bytes); },
                                                Qt::QueuedConnection);
            });
            n.pictureRecorder = std::make_unique<QMediaRecorder>();
            n.pictureSession.setRecorder(n.pictureRecorder.get());
            n.pictureIn = std::make_unique<QVideoFrameInput>();
            n.pictureSession.setVideoFrameInput(n.pictureIn.get());
            QObject::connect(n.pictureIn.get(), &QVideoFrameInput::readyToSendVideoFrame, context_,
                             [this] { PumpPictures(); });
            n.pictureRecorder->setVideoResolution(QSize(width_, height_));
            n.pictureRecorder->setVideoFrameRate(fps_);
            n.pictureRecorder->setVideoBitRate(std::max(100, config_.videoBitrateKbps) * 1000);
            Configure(*n.pictureRecorder, PictureFormat(), n.pictureSink.get(), &QtStreamSender::pictureStopped_);
        }
        {
            const std::lock_guard<std::mutex> lock(mutex_);
            status_.state = StreamState::Live;
        }
        live_.store(true);
        n.soundRecorder->record();
        if (n.pictureRecorder) n.pictureRecorder->record();
    }

    void Configure(QMediaRecorder& recorder, const QMediaFormat& format, QIODevice* device,
                   bool QtStreamSender::*stopped) {
        {
            const std::lock_guard<std::mutex> lock(mutex_);
            this->*stopped = false;
        }
        recorder.setMediaFormat(format);
        recorder.setEncodingMode(QMediaRecorder::AverageBitRateEncoding);
        recorder.setAudioChannelCount(static_cast<int>(kChannels));
        recorder.setAudioSampleRate(static_cast<int>(kRate));
        recorder.setAudioBitRate(std::clamp(config_.audioBitrateKbps, 32, 320) * 1000);
        recorder.setOutputDevice(device);
        QObject::connect(&recorder, &QMediaRecorder::errorOccurred, context_,
                         [this](QMediaRecorder::Error, const QString& text) {
                             if (net_ && !net_->stopping)
                                 Fail(StreamFailure::Encoder, text.isEmpty() ? "the media encoder reported an error"
                                                                             : text.toStdString());
                         });
        QObject::connect(&recorder, &QMediaRecorder::recorderStateChanged, context_,
                         [this, stopped](QMediaRecorder::RecorderState state) {
                             if (state != QMediaRecorder::StoppedState) return;
                             const std::lock_guard<std::mutex> lock(mutex_);
                             this->*stopped = true;
                             stoppedCv_.notify_all();
                         });
    }

    void PumpPictures() {
        if (!net_ || !net_->pictureIn || net_->stopping || net_->failed) return;
        while (!net_->pictures.empty() && net_->pictureIn->sendVideoFrame(net_->pictures.front())) {
            net_->pictures.pop_front();
            picturesWaiting_.fetch_sub(1);
        }
    }

    void PumpSound() {
        if (!net_ || !net_->soundIn || net_->stopping || net_->failed) return;
        while (!net_->sound.empty() && net_->soundIn->sendAudioBuffer(net_->sound.front())) {
            net_->sound.pop_front();
            soundWaiting_.fetch_sub(1);
        }
    }

    qint64 Backlog() const { return net_->socket.bytesToWrite() + net_->socket.encryptedBytesToWrite(); }
    qint64 BacklogLimit() const {                                  // three seconds of the stream
        return std::max<qint64>(512 * 1024, (config_.video ? config_.videoBitrateKbps : 0) * 375LL
                                                + config_.audioBitrateKbps * 375LL);
    }

    void PictureEncoded(const QByteArray& bytes) {
        if (!net_ || net_->failed || net_->stopping) return;
        Net& n = *net_;
        std::vector<VideoUnit> units;
        n.avi.Append(reinterpret_cast<const uint8_t*>(bytes.constData()), static_cast<size_t>(bytes.size()), units);
        for (const VideoUnit& unit : units) {
            AvcAccessUnit au = ToAvcc(unit.data.data(), unit.data.size());
            if (!n.pictureHeaderSent) {
                if (!au.keyframe || au.sps.empty() || au.pps.empty()) continue;
                n.publisher->SendVideo(static_cast<uint32_t>(unit.ptsMs), AvcSequenceHeaderTag(au.sps, au.pps));
                n.pictureHeaderSent = true;
            }
            if (au.avcc.empty()) continue;
            const qint64 backlog = Backlog();
            if (backlog > BacklogLimit()) n.skippingToKeyframe = true;
            if (n.skippingToKeyframe) {
                if (!au.keyframe || backlog > BacklogLimit() / 2) {
                    dropped_.fetch_add(1);
                    continue;
                }
                n.skippingToKeyframe = false;
            }
            n.pictureOut.push_back({unit.ptsMs, AvcFrameTag(au.avcc, au.keyframe), n.clock.elapsed()});
        }
        Interleave();
    }

    void SoundEncoded(const QByteArray& bytes) {
        if (!net_ || net_->failed || net_->stopping) return;
        Net& n = *net_;
        std::vector<AudioUnit> units;
        n.adts.Append(reinterpret_cast<const uint8_t*>(bytes.constData()), static_cast<size_t>(bytes.size()), units);
        for (const AudioUnit& unit : units) {
            if (!n.soundHeaderSent) {
                n.publisher->SendAudio(0, AacSequenceHeaderTag(n.adts.Config()));
                n.soundHeaderSent = true;
            }
            // The encoder's first frame is its run-in, so frame n carries the sound from (n - 1) * 1024 on.
            const double samples = unit.index > 0 ? static_cast<double>(unit.index - 1) * 1024.0 : 0.0;
            n.soundOut.push_back({samples * 1000.0 / n.adts.SampleRate(), AacFrameTag(unit.data), n.clock.elapsed()});
        }
        Interleave();
    }

    // Picture and sound leave in time order. The picture encoder runs behind the sound one, so sound waits for it —
    // but never for long: a stream goes on with whichever is still coming.
    void Interleave() {
        Net& n = *net_;
        const qint64 now = n.clock.elapsed();
        while (!n.pictureOut.empty() || !n.soundOut.empty()) {
            bool picture = false;
            if (!n.pictureOut.empty() && !n.soundOut.empty()) {
                picture = n.pictureOut.front().timestampMs <= n.soundOut.front().timestampMs;
            } else {
                picture = !n.pictureOut.empty();
                const Outgoing& only = picture ? n.pictureOut.front() : n.soundOut.front();
                if (config_.video && now - only.queuedAt < kInterleaveWaitMs) break;
            }
            std::deque<Outgoing>& queue = picture ? n.pictureOut : n.soundOut;
            const Outgoing& next = queue.front();
            const auto at = static_cast<uint32_t>(std::max(0.0, next.timestampMs));
            if (picture) n.publisher->SendVideo(at, next.tag);
            else n.publisher->SendAudio(at, next.tag);
            queue.pop_front();
            n.lastMedia = now;
        }
        Send();
    }

    void Watch() {
        if (!net_ || net_->failed || net_->stopping) return;
        Net& n = *net_;
        const qint64 now = n.clock.elapsed();
        if (!n.publishing) {
            if (now > kConnectTimeoutMs)
                Fail(StreamFailure::Unreachable, n.connected ? "the server did not accept the stream within 15 s"
                                                             : "no connection within 15 s");
            return;
        }
        Interleave();
        if (n.lastMedia < 0) {
            if (now - n.liveSince > kStallTimeoutMs) Fail(StreamFailure::Encoder, "the encoder produced nothing");
        } else if (now - std::max(n.lastProgress, n.liveSince) > kStallTimeoutMs) {
            Fail(StreamFailure::Dropped, "nothing could be sent for 10 s");
        }
        if (n.failed) return;
        n.rate.emplace_back(now, n.bytesWritten);
        while (n.rate.size() > 1 && now - n.rate.front().first > 2000) n.rate.pop_front();
        const qint64 span = now - n.rate.front().first;
        const std::lock_guard<std::mutex> lock(mutex_);
        status_.bytesSent = n.bytesWritten;
        status_.kbps = span > 0 ? static_cast<int>((n.bytesWritten - n.rate.front().second) * 8 / span) : 0;
        status_.sending = n.lastMedia >= 0 && now - n.lastMedia < kSendingWindowMs
                          && n.lastProgress >= 0 && now - n.lastProgress < kSendingWindowMs;
    }

    void StopEncoders() {
        Net& n = *net_;
        n.pictures.clear();
        n.sound.clear();
        for (auto [recorder, stopped] : {std::pair{n.pictureRecorder.get(), &QtStreamSender::pictureStopped_},
                                         std::pair{n.soundRecorder.get(), &QtStreamSender::soundStopped_}}) {
            if (recorder && recorder->recorderState() != QMediaRecorder::StoppedState) {
                recorder->stop();
                continue;
            }
            const std::lock_guard<std::mutex> lock(mutex_);
            this->*stopped = true;
            stoppedCv_.notify_all();
        }
    }

    void Fail(StreamFailure failure, const std::string& detail) {
        Net& n = *net_;
        if (n.failed || n.stopping) return;
        n.failed = true;
        live_.store(false);
        n.watchdog.stop();
        Report(failure, detail);
        StopEncoders();
        n.socket.abort();
    }

    void BeginStop() {
        if (!net_) {
            const std::lock_guard<std::mutex> lock(mutex_);
            pictureStopped_ = soundStopped_ = true;
            return;
        }
        Net& n = *net_;
        n.stopping = true;
        n.watchdog.stop();
        if (!n.failed && n.publisher) {
            n.publisher->Close();
            Send();
            n.socket.flush();
            if (n.socket.bytesToWrite() > 0) n.socket.waitForBytesWritten(1000);
            n.socket.disconnectFromHost();
        }
        StopEncoders();
    }

    // ---- shared -----------------------------------------------------------------------------------

    void SetState(StreamState state) {
        const std::lock_guard<std::mutex> lock(mutex_);
        status_.state = state;
        if (state != StreamState::Live) status_.sending = false;
    }

    void Report(StreamFailure failure, const std::string& detail) {
        const std::lock_guard<std::mutex> lock(mutex_);
        status_.state = StreamState::Failed;
        status_.failure = failure;
        status_.sending = false;
        status_.kbps = 0;
        status_.detail = detail;
    }

    // One picture for the encoder: the stream's size (scaled to fit with black bars if the output differs).
    QImage MakePicture(const recording::VideoFrameIn& in) const {
        QImage target(width_, height_, QImage::Format_RGBX8888);
        if (in.width == width_ && in.height == height_) {
            for (int y = 0; y < height_; ++y)
                std::memcpy(target.scanLine(y), in.pixels + static_cast<size_t>(y) * static_cast<size_t>(in.width),
                            static_cast<size_t>(width_) * 4);
        } else {
            const QImage source(reinterpret_cast<const uchar*>(in.pixels), in.width, in.height, in.width * 4,
                                QImage::Format_RGBA8888);
            target.fill(Qt::black);
            const QSize fitted = QSize(in.width, in.height).scaled(width_, height_, Qt::KeepAspectRatio);
            QPainter painter(&target);
            painter.setRenderHint(QPainter::SmoothPixmapTransform, true);
            painter.drawImage(QRect((width_ - fitted.width()) / 2, (height_ - fitted.height()) / 2,
                                    fitted.width(), fitted.height()), source);
        }
        return target;
    }

    StreamConfig config_;
    int width_ = 1920;
    int height_ = 1080;
    double fps_ = 30.0;
    std::unique_ptr<QThread> thread_;
    QObject* context_ = nullptr;
    std::unique_ptr<Net> net_;                // the sender's thread only

    // Feed thread only.
    double originMs_ = -1.0;
    AudioLine line_{kChannels, kRate};
    QImage picture_;
    uint64_t pictureId_ = 0;

    std::atomic<bool> live_{false};
    std::atomic<int> picturesWaiting_{0};
    std::atomic<int> soundWaiting_{0};
    std::atomic<int> dropped_{0};
    mutable std::mutex mutex_;                // status_, the two "stopped" flags
    std::condition_variable stoppedCv_;
    StreamStatus status_;
    bool pictureStopped_ = true;
    bool soundStopped_ = true;
};

} // namespace

bool QtCanStreamVideo() {
    if (!QCoreApplication::instance()) return false;
    QMediaFormat format(QMediaFormat::AVI);
    return format.supportedVideoCodecs(QMediaFormat::Encode).contains(QMediaFormat::VideoCodec::H264);
}

StreamBackend QtStreamBackend() {
    StreamBackend backend;
    backend.makeSender = []() -> std::unique_ptr<IStreamSender> { return std::make_unique<QtStreamSender>(); };
    backend.startThread = [](std::function<void()> body) -> std::function<void()> {
        std::shared_ptr<QThread> thread(QThread::create(std::move(body)));
        thread->setObjectName(QStringLiteral("StreamFeed"));
        thread->start();
        return [thread] { thread->wait(); };
    };
    return backend;
}

} // namespace bps::streaming
