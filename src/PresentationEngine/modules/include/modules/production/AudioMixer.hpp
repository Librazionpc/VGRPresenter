#pragma once

#include "modules/production/AudioDsp.hpp"
#include "modules/production/ProductionGraph.hpp"
#include "modules/production/ProductionTypes.hpp"
#include "platform/IAudio.hpp"

#include <atomic>
#include <cstdint>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace bps::production {
// The graph output node the speaker endpoint is. Only audio buses with an edge to it
// are mixed into the endpoint.
inline constexpr const char kSpeakersOutputId[] = "out:speakers";
// The speaker node's own settings, kept as node meta beside its volume, channel gains
// ("uiChannelGain0/1") and processing chain. The device is a roster NAME ("" = the
// system default, read by AudioEngine).
inline constexpr const char kSpeakerDeviceMeta[] = "device";
// Node meta of a source, or of the speakers: hold its sound back by this many
// milliseconds (read by the mixer).
inline constexpr const char kDelayMeta[] = "delayMs";
// Node meta of an output: "1" while that output carries media (Routing's media layer), so
// a played file's sound is part of its mix — what its recording, stream or NDI feed hears.
inline constexpr const char kMediaOutputMeta[] = "playsMedia";
// Node meta of an output: "1" = the sound that output carries (its audio buses, and a played file
// when it carries media) is also heard on the speakers, "0" = it is not. Missing = the default: a
// screen with no audio device of its own is heard there (as it always was), anything else is not.
// The Routing screen's wire from an output to the Speakers writes this.
inline constexpr const char kOnSpeakersMeta[] = "onSpeakers";
// Node meta of an output: "1" = one of the extra SPEAKER outputs (Routing · "+" · Speaker). Its own stream — which
// plays on the device the output names — gets the node's volume, sides, effects and delay, as the Speakers card does.
inline constexpr const char kSpeakerOutputMeta[] = "speakerOutput";

// Is this output's sound heard on the speakers? An output that is switched off is not.
bool OutputOnSpeakers(const NodeInfo &node);

class AudioMixer final {
public:
    AudioMixer() = default;

    // Binds the mixer to a graph. Retargeting mid-render is fine (the next
    // callback sees the new graph); a null graph renders silence.
    void Attach(ProductionGraph *graph);

    void AttachTaps(bps::platform::IAudio *taps);

    bool Render(float *out, uint32_t frameCount, uint32_t channelCount, uint32_t sampleRateHz);

    bool RenderOutput(std::string_view outputNodeId, float *out, uint32_t frameCount,
                      uint32_t channelCount, uint32_t sampleRateHz);

    // Sound that comes from no capture device — a played file's. A tap hears it when its
    // output carries media (kMediaOutputMeta), whatever the speakers are set to. The
    // speakers hear it from here only while SetMediaOnSpeakers is on (ahead of their own
    // settings); otherwise the file's player is playing to the device itself.
    // Interleaved stereo at any rate. Both are safe from any thread.
    void PushMedia(const float *stereo, size_t frames, uint32_t rateHz);
    void SetMediaOnSpeakers(bool on) { mediaOnSpeakers_.store(on, std::memory_order_relaxed); }

    // The format the mix is rendered at; zero until the first chunk.
    struct MixFormat {
        uint32_t rateHz = 0;
        uint32_t channels = 0;
    };
    MixFormat Format() const;

    using MixTap = std::function<void(const float *samples, uint32_t frames,
                                      uint32_t channels, uint32_t rateHz,
                                      uint64_t startFrame)>;
    // Frames rendered since the mixer was built, silence included: the sample clock.
    uint64_t FramesRendered() const { return framesRendered_.load(std::memory_order_relaxed); }
    uint64_t AddMixTap(std::string outputNodeId, MixTap tap);
    void RemoveMixTap(uint64_t id);
    // The graph output nodes somebody is listening to through a tap right now (the speaker
    // node for a tap with no node of its own): what a recording or an NDI feed is asking for.
    std::set<std::string> TapTargets() const;

    // The routing pump maps a graph source node to its capture device.
    // `waveinId` UINT32_MAX = unmapped (contributes nothing).
    void BindSourceDevice(const std::string &sourceNodeId, uint32_t waveinId);
    void UnbindSource(const std::string &sourceNodeId);

    // ---- program-mix metering ---------------------------------------------
    struct ProgramLevels {
        uint32_t channelCount = 0;          // 0 = nothing rendered yet
        float peaks[2] = {0.0f, 0.0f};      // peak-held across chunks, decaying
        float rms[2] = {0.0f, 0.0f};
        uint64_t framesRendered = 0;        // since construction
    };
    ProgramLevels ProgramLevel() const;

    // What arrives AT the speakers, before the speaker node's own volume and effects
    // (side 0 = left, 1 = right, 0..1, peak-held): the Speakers settings meters.
    // Lock-free, safe from any thread.
    float SpeakerFeedPeak(int side) const
    {
        return feedPeak_[side == 1 ? 1 : 0].load(std::memory_order_relaxed);
    }

    // The source nodes whose sound reaches the speakers in this graph: neither they, a
    // bus on the way, nor the speakers muted or switched off.
    static std::vector<std::string> SourcesOnSpeakers(const GraphSnapshot &snap);

    // Diagnostics for the settings screen.
    bool Attached() const { return graph_ != nullptr; }

private:
    void BuildPlanes(const GraphSnapshot &snap, uint32_t frameCount, uint32_t channelCount,
                     uint32_t sampleRateHz);
    // The mix itself: fills `out` and returns false when nothing was produced.
    // Caller holds mutex_.
    bool MixInto(const GraphSnapshot &snap, float *out, uint32_t frameCount,
                 uint32_t channelCount, uint32_t sampleRateHz);
    bool BusIsHeard(const GraphSnapshot &snap, const std::string &busId);
    bool MixSelected(const GraphSnapshot &snap, std::string_view nodeId, float *dst,
                     uint32_t frameCount, uint32_t channelCount);
    void NotifyTaps(const GraphSnapshot *snap, uint32_t frames, uint32_t channels,
                    uint32_t rateHz, uint64_t startFrame);

    bool SumSource(const GraphSnapshot &snap,
                   const std::string &sourceNodeId, const std::string &busNodeId,
                   const VolumeControl &busVol,
                   float busGainL, float busGainR,
                   float *out, uint32_t frames, uint32_t channels, uint32_t outRateHz);

    struct SourceDspState {
        float compEnvelope = 1.0f;
        float limiterEnvelope = 1.0f;
        // Gate: smoothed linear gain (0..1), not a hard on/off — an instant
        // gate clicks every time it opens/closes.
        float gateGain = 1.0f;
        // The level the gate and the compressor listen to: follows a peak at once and
        // lets go slowly, so a wave passing through zero does not read as quiet.
        float gateLevel = 0.0f;
        float compLevel = 0.0f;
        std::vector<float> delayLine;   // the echo effect, interleaved L/R
        size_t delayPos = 0;
        double delaySeconds = -1.0;     // what delayLine is currently sized for
        std::vector<float> holdLine;    // the node's own delay (kDelayMeta), interleaved
        size_t holdPos = 0;             // in frames
        // EQ: one entry per Eq stage in the chain, in chain order (a band's filter
        // state survives across callbacks, like the envelopes above).
        struct EqBandState {
            dsp::PeakingBand left, right;
        };
        std::vector<EqBandState> eq;
        // Reverb: one entry per reverb stage in the chain, in chain order.
        struct ReverbState {
            dsp::Reverb left, right;
        };
        std::vector<ReverbState> reverb;
        // Denoise: one entry per denoise stage in the chain, in chain order.
        std::vector<dsp::NoiseReducer> denoise;
    };
    void ApplyProcessing(const NodeInfo &node, SourceDspState &state,
                        float &l, float &r, uint32_t outRateHz);
    // A tap is drained by reading it, so each device is read once per chunk and each
    // source processed once, however many buses (or rows on one device) use it.
    struct DeviceChunk {
        uint64_t serial = 0;
        std::vector<float> samples;   // interleaved at the tap's own channel count
        size_t frames = 0;
    };
    struct SourceChunk {
        uint64_t serial = 0;
        std::vector<float> stereo;    // after the effects and the delay, at the mix rate
        size_t frames = 0;
    };
    const DeviceChunk &PullDevice(uint32_t deviceId, size_t frames);
    const SourceChunk &PullSource(const std::string &sourceNodeId, const NodeInfo &node,
                                  uint32_t deviceId, const platform::IAudio::TapAudio &format,
                                  uint32_t frames, uint32_t outRateHz);
    // The speaker node's effects, channel gains, volume and delay, applied to the
    // finished speaker mix only (taps — recordings, NDI — are not touched). Caller
    // holds mutex_.
    // `stateKey` names the node whose filter state and delay line it runs on (the speaker node, or an extra
    // speaker output's id).
    void ApplySpeakerStage(const NodeInfo &speakers, const std::string &stateKey, float *out, uint32_t frames,
                           uint32_t channels, uint32_t rateHz);
    void PublishSpeakerFeed(const float *out, uint32_t frames, uint32_t channels);
    // Takes this chunk's worth of what PushMedia left waiting into mediaChunk_, at the mix
    // rate: once per chunk, so the speakers and every tap hear the same sound. Caller
    // holds mutex_.
    void PullMedia(uint32_t frames, uint32_t rateHz);
    // Adds mediaChunk_ to `out`; false when there is nothing in it.
    bool AddMedia(float *out, uint32_t channels) const;

    // Publishes the program levels of one rendered chunk (see ProgramLevels).
    // `out` is interleaved at `channels`; only the first two channels are kept.
    void PublishLevels(const float *out, uint32_t frames, uint32_t channels);
    // A chunk that rendered nothing: decay the held peaks toward zero instead of
    // leaving the meter frozen at the last thing it happened to catch.
    void PublishSilence();

    ProductionGraph *graph_ = nullptr;   // not owned
    bps::platform::IAudio *taps_ = nullptr;   // not owned; the sample source
    std::mutex mutex_;                   // guards deviceTable_ and dspState_
    mutable std::mutex tapMutex_;        // guards mixTaps_
    struct MixTapEntry {
        uint64_t id = 0;
        std::string nodeId;
        MixTap tap;
    };
    std::vector<MixTapEntry> mixTaps_;

    // One audio bus plane's sound for the current chunk. Render thread only.
    struct PlaneBuffer {
        std::string id;
        std::vector<float> samples;
        bool any = false;
    };
    std::vector<PlaneBuffer> planes_;   // reused between chunks; the first planeCount_ are live
    size_t planeCount_ = 0;
    std::vector<float> tapScratch_;     // one tap's mix, reused between taps
    uint64_t nextTapId_ = 1;
    std::atomic<uint32_t> formatRate_{0};
    std::atomic<uint32_t> formatChannels_{0};
    std::atomic<uint64_t> framesRendered_{0};
    // sourceNodeId → capture device (UINT32_MAX = unmapped). Set by the
    // routing pump (EngineBridge::feedMixerLevels), read by the render thread.
    std::map<std::string, uint32_t> deviceTable_;
    std::map<std::string, SourceDspState> dspState_;
    std::atomic<float> feedPeak_[2] = {};
    // This chunk's reads and processed sources (see PullSource). Guarded by mutex_;
    // the buffers are reused between chunks.
    uint64_t chunkSerial_ = 0;
    std::map<uint32_t, DeviceChunk> deviceChunks_;
    std::map<std::string, SourceChunk> sourceChunks_;
    // The played file's sound waiting to be mixed (see PushMedia). The file's player
    // and the mix keep separate clocks, so a little is held in hand before it starts,
    // and a backlog is cut rather than let the sound fall behind the picture.
    struct MediaFeed {
        std::mutex mutex;
        std::deque<float> stereo;
        uint32_t rateHz = 0;
        double offset = 0.0;       // fraction of a frame already used (rate conversion)
        bool started = false;
    };
    static constexpr double kMediaHeadStartSeconds = 0.06;
    static constexpr double kMediaMostSeconds = 0.6;
    MediaFeed media_;
    std::atomic<bool> mediaOnSpeakers_{false};
    std::vector<float> mediaChunk_;   // this chunk's file sound, stereo; guarded by mutex_
    size_t mediaChunkFrames_ = 0;
    std::atomic<float> masterGain_{1.0f};
    mutable std::mutex levelMutex_;
    ProgramLevels programLevel_;
    // How much of the held peak survives one chunk — a readable fall-off for a
    // meter, not an instant drop to zero the moment a source goes quiet.
    static constexpr float kPeakHold = 0.85f;
};
} // namespace bps::production