#include "modules/streaming/StreamSession.hpp"

#include "core/logging/Logger.hpp"
#include "modules/audio/AudioEngine.hpp"
#include "modules/production/ProductionEngine.hpp"
#include "modules/rendering/RenderEngine.hpp"
#include "modules/rendering/RenderOutputs.hpp"

#include <algorithm>
#include <chrono>

namespace bps::streaming {
namespace {

constexpr auto kFeedInterval = std::chrono::milliseconds(5);
constexpr size_t kMaxQueuedAudioBlocks = 512;
constexpr double kBufferLookMs = 1000.0;        // how often the output's buffer name is read again (a rename)
constexpr double kSoundTickMs = 200.0;          // how often the sender is told the time, so silence is sent too
constexpr double kDriftStepMs = 60.0;
constexpr int64_t kShortLiveMs = 5'000;         // a connection that dies this soon was not really accepted
constexpr int kShortLivesToGiveUp = 3;
constexpr int64_t kSteadyLiveMs = 30'000;       // after this long on air the retry waits start small again

} // namespace

StreamSession::StreamSession(StreamConfig config, std::string nodeId, StreamBackend backend)
    : config_(std::move(config)), nodeId_(std::move(nodeId)), backend_(std::move(backend)) {
    status_.stream.state = StreamState::Connecting;
    audioOrigin_ = audio::AudioEngine::Instance().FramesRendered();
    audioTap_ = audio::AudioEngine::Instance().AddMixTap(
        nodeId_, [this](const float* samples, uint32_t frames, uint32_t channels, uint32_t rateHz, uint64_t startFrame) {
            AudioBlock block;
            block.samples.assign(samples, samples + static_cast<size_t>(frames) * channels);
            block.channels = channels;
            block.rateHz = rateHz;
            const uint64_t fromOrigin = startFrame > audioOrigin_ ? startFrame - audioOrigin_ : 0;
            block.timestampMs = rateHz > 0 ? static_cast<double>(fromOrigin) * 1000.0 / rateHz : 0.0;
            const std::lock_guard<std::mutex> lock(audioMutex_);
            if (audio_.size() >= kMaxQueuedAudioBlocks) audio_.pop_front();
            audio_.push_back(std::move(block));
        });
    join_ = backend_.startThread([this] { Run(); });
}

StreamSession::~StreamSession() { Stop(); }

void StreamSession::Stop() {
    stop_.store(true);
    wake_.notify_all();
    if (join_) {
        join_();
        join_ = nullptr;
    }
    if (audioTap_ != 0) {
        audio::AudioEngine::Instance().RemoveMixTap(audioTap_);
        audioTap_ = 0;
    }
}

StreamSessionStatus StreamSession::Status() const {
    const std::lock_guard<std::mutex> lock(statusMutex_);
    return status_;
}

// The buffer the output draws its own picture into (its style, its wiring), as Routing names it on the node.
// Empty while the output is paused: the feed then holds on to the last name, never falling back to another picture.
std::string StreamSession::BufferName() const {
    const auto node = production::ProductionEngine::Instance().Graph().GetNode(nodeId_);
    if (!node.ok()) return {};
    const auto meta = node.value().meta.find("recordBuffer");
    return meta == node.value().meta.end() ? std::string() : meta->second;
}

void StreamSession::Run() {
    const auto start = std::chrono::steady_clock::now();
    const auto now = [start] {
        return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    };
    const auto sleep = [this](std::chrono::milliseconds time) {
        std::unique_lock<std::mutex> lock(wakeMutex_);
        wake_.wait_for(lock, time, [this] { return stop_.load(); });
    };

    const double fps = config_.fps > 0.0 ? config_.fps : 30.0;
    const double slotMs = 1000.0 / fps;
    std::string bufferName;
    double lookedAt = -kBufferLookMs;
    std::shared_ptr<const rendering::Frame> held;
    uint64_t seen = 0;
    uint64_t pictureId = 1;
    const std::vector<uint32_t> black(
        config_.video ? static_cast<size_t>(config_.width) * static_cast<size_t>(config_.height) : 0, 0xFF000000u);
    // The mix runs on the sound card's clock and the picture on the computer's: over a long stream the two part.
    bool driftKnown = false;
    double drift = 0.0, driftBase = 0.0, shift = 0.0;
    int driftSamples = 0;

    int shortLives = 0;
    int retry = 0;
    int64_t liveBefore = 0;
    while (!stop_.load()) {
        auto sender = backend_.makeSender();
        sender->Start(config_);
        bool live = false;
        double liveSince = 0.0, nextSlot = 0.0, nextTick = 0.0;
        StreamStatus status;
        while (!stop_.load()) {
            status = sender->Status();
            if (status.state == StreamState::Failed) break;
            std::deque<AudioBlock> blocks;
            {
                const std::lock_guard<std::mutex> lock(audioMutex_);
                blocks.swap(audio_);
            }
            if (status.state == StreamState::Live) {
                const double t = now();
                if (!live) {
                    live = true;
                    liveSince = nextSlot = nextTick = t;
                    blocks.clear();                       // heard before the stream was accepted
                    seen = 0;                             // start with whatever is on the output now
                    Logger::Instance().Info("on air (" + nodeId_ + ")", "Streaming");
                }
                if (config_.video) {
                    if (t - lookedAt >= kBufferLookMs) {
                        lookedAt = t;
                        if (std::string name = BufferName(); !name.empty() && name != bufferName) {
                            bufferName = std::move(name);
                            seen = 0;
                        }
                    }
                    if (t - nextSlot > 500.0) nextSlot = t;          // fell far behind: do not send a burst
                    while (nextSlot <= t) {
                        if (!bufferName.empty()) {
                            auto output = rendering::RenderEngine::Instance().GetOutput(bufferName);
                            auto* buffer = output.ok() ? dynamic_cast<rendering::FrameBufferOutput*>(output.value().get())
                                                       : nullptr;
                            if (buffer && buffer->FramesReceived() != seen) {
                                seen = buffer->FramesReceived();
                                if (auto frame = buffer->LastFrameSnapshot(); frame && !frame->empty()) {
                                    held = std::move(frame);
                                    ++pictureId;
                                }
                            }
                        }
                        recording::VideoFrameIn in;
                        in.pixels = held ? held->pixels.data() : black.data();
                        in.width = held ? held->width : config_.width;
                        in.height = held ? held->height : config_.height;
                        in.timestampMs = nextSlot;
                        sender->WriteVideo(in, held ? pictureId : 0);
                        nextSlot += slotMs;
                    }
                }
                for (const AudioBlock& block : blocks) {
                    if (block.channels == 0 || block.rateHz == 0) continue;
                    const size_t frames = block.samples.size() / block.channels;
                    const double late = t - (block.timestampMs + static_cast<double>(frames) * 1000.0 / block.rateHz);
                    drift = driftKnown ? drift + (late - drift) * 0.01 : late;
                    driftKnown = true;
                    if (++driftSamples == 300) driftBase = drift;
                    if (driftSamples > 300) {
                        if (drift - driftBase - shift > kDriftStepMs) shift += kDriftStepMs;
                        else if (drift - driftBase - shift < -kDriftStepMs) shift -= kDriftStepMs;
                    }
                    recording::AudioBlockIn in;
                    in.samples = block.samples.data();
                    in.frames = frames;
                    in.channels = block.channels;
                    in.rateHz = block.rateHz;
                    in.timestampMs = block.timestampMs + shift;
                    sender->WriteAudio(in);
                }
                if (t >= nextTick) {
                    nextTick = t + kSoundTickMs;
                    recording::AudioBlockIn tick;                // no samples: only the time
                    tick.timestampMs = t;
                    sender->WriteAudio(tick);
                }
            }
            {
                const std::lock_guard<std::mutex> lock(statusMutex_);
                // Between a drop and the next acceptance the stream is still "reconnecting", whatever this try says.
                if (status_.drops == 0 || status.state == StreamState::Live) status_.stream = status;
                if (live) {
                    status_.everLive = true;
                    status_.liveMs = liveBefore + static_cast<int64_t>(now() - liveSince);
                }
            }
            sleep(kFeedInterval);
        }
        sender->Stop();
        if (stop_.load()) break;

        const int64_t lived = live ? static_cast<int64_t>(now() - liveSince) : 0;
        liveBefore += lived;
        if (live) shortLives = lived < kShortLiveMs ? shortLives + 1 : 0;
        if (lived >= kSteadyLiveMs) retry = 0;
        bool everLive = false;
        {
            const std::lock_guard<std::mutex> lock(statusMutex_);
            everLive = status_.everLive;
        }
        const bool hopeless = status.failure == StreamFailure::Encoder || status.failure == StreamFailure::BadAddress
                              || shortLives >= kShortLivesToGiveUp;
        Logger::Instance().Warning(nodeId_ + (live ? " lost its connection: " : " could not connect: ") + status.detail,
                                   "Streaming");
        if (!everLive || hopeless) {
            // A first try that fails is told to the operator, not repeated: it is a wrong address, key or network.
            const std::lock_guard<std::mutex> lock(statusMutex_);
            status_.stream = status;
            status_.stream.state = StreamState::Failed;
            status_.stream.sending = false;
            if (shortLives >= kShortLivesToGiveUp) status_.stream.failure = StreamFailure::Refused;
            return;
        }
        {
            const std::lock_guard<std::mutex> lock(statusMutex_);
            if (live) {
                ++status_.drops;
                status_.lastDrop = status.failure;
            }
            status_.stream.state = StreamState::Reconnecting;
            status_.stream.sending = false;
            status_.stream.kbps = 0;
        }
        const int waitMs = std::min(15'000, 2'000 << std::min(retry++, 3));
        sleep(std::chrono::milliseconds(waitMs));
    }
    const std::lock_guard<std::mutex> lock(statusMutex_);
    status_.stream.state = StreamState::Stopped;
    status_.stream.sending = false;
}

} // namespace bps::streaming
