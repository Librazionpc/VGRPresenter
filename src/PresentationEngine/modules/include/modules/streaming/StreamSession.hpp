#pragma once

// One output's stream, from its picture and sound to a sender: the same feed a recording of that output takes (its
// own render buffer, so its style, and its mix), at a steady frame rate — and a new connection when one drops.

#include "modules/streaming/StreamTypes.hpp"

#include <atomic>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <vector>

namespace bps::streaming {

struct StreamSessionStatus {
    StreamStatus stream;              // the current attempt (state Reconnecting between attempts)
    bool everLive = false;            // it was on air at least once: a drop is retried
    int drops = 0;                    // how many times a live connection has been lost
    int64_t liveMs = 0;               // time spent on air, all attempts together
    StreamFailure lastDrop = StreamFailure::None;
};

class StreamSession {
public:
    // `nodeId` is the production node of the output being streamed. Returns at once; the connection is made behind.
    StreamSession(StreamConfig config, std::string nodeId, StreamBackend backend);
    ~StreamSession();
    StreamSession(const StreamSession&) = delete;
    StreamSession& operator=(const StreamSession&) = delete;

    StreamSessionStatus Status() const;
    // Ends the stream. Blocks while the connection and the encoders close.
    void Stop();

private:
    struct AudioBlock {
        std::vector<float> samples;
        uint32_t channels = 0;
        uint32_t rateHz = 0;
        double timestampMs = 0.0;
    };

    void Run();
    std::string BufferName() const;

    const StreamConfig config_;
    const std::string nodeId_;
    const StreamBackend backend_;
    uint64_t audioTap_ = 0;
    uint64_t audioOrigin_ = 0;            // the mix's sample position when the stream was started
    std::function<void()> join_;          // waits for the feed thread; empty once it has been waited for
    std::atomic<bool> stop_{false};
    std::mutex wakeMutex_;
    std::condition_variable wake_;
    std::mutex audioMutex_;               // audio_
    std::deque<AudioBlock> audio_;
    mutable std::mutex statusMutex_;      // status_
    StreamSessionStatus status_;
};

} // namespace bps::streaming
