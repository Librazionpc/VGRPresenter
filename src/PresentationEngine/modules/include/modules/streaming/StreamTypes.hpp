#pragma once

#include "modules/recording/RecordingPlugin.hpp"   // VideoFrameIn / AudioBlockIn: the shapes the output's feed has

#include <cstdint>
#include <functional>
#include <memory>
#include <string>

namespace bps::streaming {

// Where a stream goes and what it carries. `streamKey` is a secret: it is never logged, never put in an
// error detail, and never part of anything that is written to disk by the streaming code.
struct StreamConfig {
    std::string serverUrl;            // rtmp://host[:port]/app or rtmps://...
    std::string streamKey;
    bool video = true;                // false = sound only
    int width = 1920;
    int height = 1080;
    double fps = 30.0;
    int videoBitrateKbps = 6000;
    int audioBitrateKbps = 160;
};

enum class StreamState {
    Connecting,      // reaching the server, not yet accepted
    Live,            // accepted: media is being sent (see StreamStatus::sending)
    Reconnecting,    // the connection dropped; waiting to try again
    Failed,          // given up: see StreamStatus::failure
    Stopped
};

enum class StreamFailure {
    None,
    BadAddress,      // the server URL is not an rtmp(s) address
    Unreachable,     // could not connect at all
    Secure,          // the TLS connection could not be made
    Refused,         // the server turned the stream down (usually the key)
    Encoder,         // this machine could not encode what was asked for
    Dropped          // it was connected, and is not any more
};

struct StreamStatus {
    StreamState state = StreamState::Stopped;
    StreamFailure failure = StreamFailure::None;
    bool sending = false;             // data is REALLY leaving right now (what a tile light may blink for)
    uint64_t bytesSent = 0;
    int kbps = 0;                     // over the last second or two
    int droppedFrames = 0;            // pictures left out because the connection could not take them
    std::string detail;               // technical, for the log only (never holds the key)
};

// One connection's worth of sending: encodes what it is given and puts it on the wire. Start() returns at once;
// progress is read with Status(). A sender is used once — after it fails, a new one is made.
class IStreamSender {
public:
    virtual ~IStreamSender() = default;
    virtual void Start(const StreamConfig& config) = 0;
    // Called from the feed thread. `pictureId` changes only when the pixels do, so a still screen that is sent
    // again and again is converted once.
    virtual void WriteVideo(const recording::VideoFrameIn& frame, uint64_t pictureId) = 0;
    virtual void WriteAudio(const recording::AudioBlockIn& block) = 0;
    virtual StreamStatus Status() const = 0;
    // Says goodbye to the server and releases the encoders. Blocks for a few seconds at most.
    virtual void Stop() = 0;
};

using StreamSenderFactory = std::function<std::unique_ptr<IStreamSender>()>;

// Starts `body` on a new thread and returns what waits for that thread to end. The sender's toolkit supplies it,
// because a sender may only be run on threads its toolkit can clean up after: a plain std::thread that has made a
// Qt object crashes as it ends (seen on Windows with MinGW).
using StreamThreadStarter = std::function<std::function<void()>(std::function<void()> body)>;

// What a stream session needs from a platform: both are required.
struct StreamBackend {
    StreamSenderFactory makeSender;
    StreamThreadStarter startThread;
};

} // namespace bps::streaming
