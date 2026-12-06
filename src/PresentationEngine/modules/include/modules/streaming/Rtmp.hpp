#pragma once

// RTMP publishing as a state machine over bytes: whoever owns the socket feeds it what arrived and sends what it
// hands back. No I/O, no threads.

#include "modules/streaming/StreamPackets.hpp"

#include <cstdint>
#include <map>
#include <string>
#include <string_view>

namespace bps::streaming {

struct RtmpAddress {
    std::string host;
    uint16_t port = 1935;
    bool secure = false;      // rtmps
    std::string app;          // the path: "live2", "app", "rtmp"
    std::string tcUrl;        // scheme://host[:port]/app, as the server is told it
};
// False when `url` is not rtmp://host/... or rtmps://host/...
bool ParseRtmpUrl(std::string_view url, RtmpAddress& out);

struct StreamMetadata {
    bool video = true;
    int width = 0;
    int height = 0;
    double fps = 0.0;
    int videoBitrateKbps = 0;
    int audioBitrateKbps = 0;
};

class RtmpPublisher {
public:
    enum class State { Handshake, Connecting, Publishing, Failed };

    RtmpPublisher(RtmpAddress address, std::string streamKey);

    void Start();                                          // queues the opening bytes
    void Receive(const uint8_t* data, size_t size);
    // What has to be sent now (cleared by the call).
    Bytes TakeOutput();

    State GetState() const { return state_; }
    bool Published() const { return state_ == State::Publishing; }
    // Set when State::Failed. `refused` = the server said no (rather than talking nonsense).
    const std::string& Error() const { return error_; }
    bool Refused() const { return refused_; }

    // Media, only once published. Timestamps are milliseconds from the stream's start.
    void SendMetadata(const StreamMetadata& metadata);
    void SendVideo(uint32_t timestampMs, const Bytes& tag);
    void SendAudio(uint32_t timestampMs, const Bytes& tag);
    // The polite goodbye.
    void Close();

private:
    struct Incoming {
        uint32_t timestamp = 0;
        uint32_t length = 0;
        uint32_t streamId = 0;
        uint8_t type = 0;
        bool extended = false;
        Bytes body;
    };

    void SendMessage(uint32_t chunkStream, uint8_t type, uint32_t streamId, uint32_t timestamp, const Bytes& body);
    bool ReadChunk(size_t& at);
    void OnMessage(uint8_t type, const Bytes& body);
    void OnCommand(const uint8_t* data, size_t size);
    void SendConnect();
    void Fail(std::string why, bool refused);
    std::string Redacted(std::string text) const;

    RtmpAddress address_;
    std::string key_;
    State state_ = State::Handshake;
    std::string error_;
    bool refused_ = false;
    Bytes in_;
    Bytes out_;
    int handshakeStep_ = 0;                  // 0: waiting for S0+S1, 1: waiting for S2, 2: done
    uint32_t sendChunkSize_ = 128;
    uint32_t receiveChunkSize_ = 128;
    uint32_t window_ = 2'500'000;            // acknowledge every this many bytes received
    uint64_t received_ = 0;
    uint64_t acknowledged_ = 0;
    uint32_t mediaStreamId_ = 0;
    std::map<uint32_t, Incoming> incoming_;
};

} // namespace bps::streaming
