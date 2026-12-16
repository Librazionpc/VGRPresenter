#include "modules/production/AudioMixer.hpp"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>

namespace bps::production {
void AudioMixer::Attach(ProductionGraph *graph)
{
    graph_ = graph;
}

void AudioMixer::AttachTaps(bps::platform::IAudio *taps)
{
    taps_ = taps;
}

void AudioMixer::BindSourceDevice(const std::string &sourceNodeId, uint32_t waveinId)
{
    const std::lock_guard<std::mutex> lock(mutex_);
    if (waveinId == UINT32_MAX)
        deviceTable_.erase(sourceNodeId);
    else
        deviceTable_[sourceNodeId] = waveinId;
}

void AudioMixer::UnbindSource(const std::string &sourceNodeId)
{
    const std::lock_guard<std::mutex> lock(mutex_);
    deviceTable_.erase(sourceNodeId);
}

namespace {
float DbToLinear(float db)
{
    return std::pow(10.0f, db / 20.0f);
}

bool PlaysLocally(const NodeInfo &node)
{
    const auto it = node.meta.find("playsLocally");
    return it != node.meta.end() && it->second == "1";
}

void PanGains(const VolumeControl &busVol, float &left, float &right)
{
    const float p = std::clamp(static_cast<float>(busVol.pan), -1.0f, 1.0f);
    left = p <= 0.0f ? 1.0f : 1.0f - p;
    right = p >= 0.0f ? 1.0f : 1.0f + p;
}

unsigned RouteMaskFor(const NodeInfo &node, const std::string &busNodeId)
{
    const auto it = node.meta.find("uiRouteMask:" + busNodeId);
    if (it == node.meta.end())
        return 0u;
    try {
        return static_cast<unsigned>(std::stoul(it->second));
    } catch (const std::exception &) {
        return 0u;   // unreadable mask reads as "no mask" (the whole source)
    }
}

float SourceChannelGain(const NodeInfo &node, uint32_t channel)
{
    const std::string key = "uiChannelGain" + std::to_string(channel);
    const auto it = node.meta.find(key);
    if (it == node.meta.end())
        return 1.0f;  // older graphs default to unity
    char *end = nullptr;
    const float value = std::strtof(it->second.c_str(), &end);
    if (end == it->second.c_str() || !std::isfinite(value))
        return 1.0f;
    return std::clamp(value, 0.0f, 1.0f);
}

// THE SOURCE'S CHANNEL MATRIX (the Routing… dialog): which of its channels feed which side of the mix. Bits:
// 1 = channel 1 → L, 2 = channel 1 → R, 4 = channel 2 → L, 8 = channel 2 → R. Unset (or unreadable) is the
// default every source always had: a mono source in both ears (3), a stereo one straight through (9).
unsigned ChannelMatrixFor(const NodeInfo &node, uint32_t sourceChannels)
{
    const unsigned fallback = sourceChannels == 1 ? 0x3u : 0x9u;
    const auto it = node.meta.find("uiChannelMatrix");
    if (it == node.meta.end() || it->second.empty())
        return fallback;
    char *end = nullptr;
    const long v = std::strtol(it->second.c_str(), &end, 10);
    if (end == it->second.c_str() || v < 0 || v > 15)
        return fallback;
    // A mono source has no channel 2: its bits mean nothing.
    return sourceChannels == 1 ? static_cast<unsigned>(v) & 0x3u : static_cast<unsigned>(v);
}

int NodeDelayMs(const NodeInfo &node)
{
    const auto it = node.meta.find(kDelayMeta);
    if (it == node.meta.end())
        return 0;
    const long value = std::strtol(it->second.c_str(), nullptr, 10);
    return static_cast<int>(std::clamp(value, 0L, 1000L));
}

// Holds interleaved sound back by delayFrames; `line` is the sound still waiting.
void HoldBack(std::vector<float> &line, size_t &pos, float *samples, size_t frames,
              size_t channels, size_t delayFrames)
{
    if (line.size() != delayFrames * channels) {
        line.assign(delayFrames * channels, 0.0f);
        pos = 0;
    }
    if (delayFrames == 0)
        return;
    for (size_t f = 0; f < frames; ++f) {
        float *frame = samples + f * channels;
        float *held = line.data() + pos * channels;
        for (size_t c = 0; c < channels; ++c)
            std::swap(frame[c], held[c]);
        pos = (pos + 1) % delayFrames;
    }
}

// Follows a rise at once and a fall over releaseSeconds.
float PeakFollow(float held, float level, float releaseSeconds, uint32_t rateHz)
{
    if (level >= held || rateHz == 0)
        return level;
    const float coeff = std::exp(-1.0f / (releaseSeconds * static_cast<float>(rateHz)));
    return level + (held - level) * coeff;
}

std::vector<std::string> UpstreamOf(const GraphSnapshot &snap, const std::string &to)
{
    std::vector<std::string> out;
    for (const auto &[from, tos] : snap.edges)
        if (tos.count(to) != 0)
            out.push_back(from);
    return out;
}

std::vector<std::string> FeedsForBus(const GraphSnapshot &snap, const std::string &planeId)
{
    std::vector<std::string> out = UpstreamOf(snap, planeId);
    if (!planeId.ends_with("#a"))
        return out;
    const std::string twin = planeId.substr(0, planeId.size() - 2) + "#v";
    for (const std::string &up : UpstreamOf(snap, twin))
        if (std::find(out.begin(), out.end(), up) == out.end())
            out.push_back(up);
    return out;
}

float SmoothEnvelope(float current, float target, float timeSeconds, uint32_t outRateHz)
{
    if (timeSeconds <= 0.0 || outRateHz == 0)
        return target;
    const float coeff = std::exp(-1.0f / (static_cast<float>(timeSeconds) * static_cast<float>(outRateHz)));
    return target + (current - target) * coeff;
}
// True for an output that is switched on and carries media (see kMediaOutputMeta).
bool CarriesMedia(const GraphSnapshot &snap, std::string_view nodeId)
{
    const auto node = snap.nodes.find(std::string(nodeId));
    if (node == snap.nodes.end() || !node->second.enabled)
        return false;
    const auto flag = node->second.meta.find(kMediaOutputMeta);
    return flag != node->second.meta.end() && flag->second == "1";
}
// Does a played file's sound reach this output? Where the Media card's sound is wired (kMediaSoundNodeId), the
// same rule as a bus; a graph without that node keeps the old "carries media" rule.
bool MediaReaches(const GraphSnapshot &snap, std::string_view nodeId)
{
    if (snap.nodes.find(kMediaSoundNodeId) == snap.nodes.end())
        return CarriesMedia(snap, nodeId);
    const auto node = snap.nodes.find(std::string(nodeId));
    if (node == snap.nodes.end() || !node->second.enabled)
        return false;
    return SoundTargetsOf(snap, kMediaSoundNodeId).count(std::string(nodeId)) != 0;
}
} // namespace

bool OutputOnSpeakers(const NodeInfo &node)
{
    if (!node.enabled)
        return false;
    const auto link = node.meta.find(kOnSpeakersMeta);
    if (link != node.meta.end() && (link->second == "1" || link->second == "0"))
        return link->second == "1";
    return PlaysLocally(node);
}

void AudioMixer::ApplyProcessing(const std::vector<ProcessingStage> &stages, SourceDspState &state,
                                 float &l, float &r, uint32_t outRateHz)
{
    size_t eqBand = 0;      // index of this Eq stage among the chain's Eq stages
    size_t reverbStage = 0; // index of this reverb stage among the chain's reverb stages
    size_t denoiseStage = 0; // index of this denoise stage among the chain's denoise stages
    for (const ProcessingStage &stage : stages) {
        switch (stage.kind) {
        case ProcessKind::Gain: {
            // amount = dB directly (this stage's own UI convention).
            const float g = DbToLinear(static_cast<float>(stage.amount));
            l *= g; r *= g;
            break;
        }
        case ProcessKind::Gate: {
            const float thresholdLin = DbToLinear(static_cast<float>(stage.amount) * 80.0f - 80.0f);
            state.gateLevel = PeakFollow(state.gateLevel, std::max(std::abs(l), std::abs(r)),
                                         0.050f, outRateHz);
            const float target = state.gateLevel >= thresholdLin ? 1.0f : 0.0f;
            state.gateGain = SmoothEnvelope(state.gateGain, target,
                                            target > state.gateGain ? 0.005f : 0.08f, outRateHz);
            l *= state.gateGain; r *= state.gateGain;
            break;
        }
        case ProcessKind::Compressor: {
            const float ratio = 1.0f + static_cast<float>(stage.amount) * 9.0f;
            constexpr float thresholdDb = -18.0f;
            state.compLevel = PeakFollow(state.compLevel, std::max(std::abs(l), std::abs(r)),
                                         0.050f, outRateHz);
            const float level = state.compLevel;
            const float levelDb = level > 1e-6f ? 20.0f * std::log10(level) : -120.0f;
            const float targetGainDb = levelDb > thresholdDb
                ? (thresholdDb + (levelDb - thresholdDb) / ratio) - levelDb : 0.0f;
            const float targetGain = DbToLinear(targetGainDb);
            state.compEnvelope = SmoothEnvelope(state.compEnvelope, targetGain,
                                                targetGain < state.compEnvelope ? 0.010f : 0.150f,
                                                outRateHz);
            l *= state.compEnvelope; r *= state.compEnvelope;
            break;
        }
        case ProcessKind::Limiter: {
            const float ceilingLin = DbToLinear(static_cast<float>(stage.amount) * 24.0f - 24.0f);
            const float level = std::max(std::abs(l), std::abs(r));
            const float target = level > ceilingLin && level > 1e-6f ? ceilingLin / level : 1.0f;
            // Down at once — a ceiling a fast peak can slip over is no ceiling — and back gently.
            state.limiterEnvelope = target < state.limiterEnvelope
                ? target : SmoothEnvelope(state.limiterEnvelope, target, 0.050f, outRateHz);
            l *= state.limiterEnvelope; r *= state.limiterEnvelope;
            break;
        }
        case ProcessKind::Delay: {
            const double seconds = std::max(0.0, stage.amount);
            const size_t lineFrames = static_cast<size_t>(std::llround(seconds * outRateHz));
            if (state.delaySeconds != seconds || state.delayLine.size() != lineFrames * 2) {
                state.delayLine.assign(lineFrames * 2, 0.0f);
                state.delayPos = 0;
                state.delaySeconds = seconds;
            }
            if (!state.delayLine.empty()) {
                const size_t lineLen = state.delayLine.size() / 2;
                const float wetL = state.delayLine[state.delayPos * 2];
                const float wetR = state.delayLine[state.delayPos * 2 + 1];
                state.delayLine[state.delayPos * 2] = l;
                state.delayLine[state.delayPos * 2 + 1] = r;
                state.delayPos = (state.delayPos + 1) % lineLen;
                l = l * 0.5f + wetL * 0.5f;
                r = r * 0.5f + wetR * 0.5f;
            }
            break;
        }
        case ProcessKind::Eq: {
            // One parametric band per Eq stage (frequency, gain, Q), applied to each
            // channel with its own filter state.
            const size_t band = eqBand++;
            if (state.eq.size() <= band)
                state.eq.resize(band + 1);
            auto &bandState = state.eq[band];
            bandState.left.Configure(outRateHz, stage.freqHz, stage.gainDb, stage.q);
            bandState.right.Configure(outRateHz, stage.freqHz, stage.gainDb, stage.q);
            l = bandState.left.Process(l);
            r = bandState.right.Process(r);
            break;
        }
        case ProcessKind::Custom: {
            // "reverb": amount is the wet mix (0..1) of a stereo reverb. Any other
            // custom stage has no audio meaning here and passes through.
            if (stage.custom != "reverb")
                break;
            const size_t index = reverbStage++;
            if (state.reverb.size() <= index)
                state.reverb.resize(index + 1);
            auto &reverb = state.reverb[index];
            reverb.left.Configure(outRateHz);
            reverb.right.Configure(outRateHz);
            const float wet = std::clamp(static_cast<float>(stage.amount), 0.0f, 1.0f);
            const float wetL = reverb.left.Process(l);
            const float wetR = reverb.right.Process(r);
            l += wet * wetL;
            r += wet * wetR;
            break;
        }
        case ProcessKind::Denoise: {
            // amount = depth 0..1: how far the signal near the learned noise floor is
            // pulled down. Each denoise stage keeps its own floor and envelope.
            const size_t index = denoiseStage++;
            if (state.denoise.size() <= index)
                state.denoise.resize(index + 1);
            state.denoise[index].Process(l, r, stage.amount, outRateHz);
            break;
        }
        case ProcessKind::ColorCorrect:   // video-only stage kind; never reaches an audio chain
        default:
            break;
        }
    }
}

const AudioMixer::Listening &AudioMixer::PullDevice(uint32_t deviceId, const platform::IAudio::TapAudio &format,
                                                    uint32_t frames, uint32_t outRateHz)
{
    DeviceFeed &feed = deviceFeeds_[deviceId];
    if (feed.ring.empty() || feed.channels != format.channels || feed.rateHz != format.sampleRateHz) {
        feed.channels = format.channels;
        feed.rateHz = format.sampleRateHz;
        feed.head = 0;
        ++feed.epoch;
        feed.ring.assign(kFeedFrames * format.channels, 0.0f);
    }
    Listening &listening = listening_[{listener_, deviceId}];
    if (listening.serial == chunkSerial_ && listening.epoch == feed.epoch)
        return listening;
    listening.serial = chunkSerial_;
    listening.step = outRateHz == 0 ? 1.0
        : static_cast<double>(feed.rateHz) / static_cast<double>(outRateHz);
    // Someone new to this feed, or whose device has fallen behind the others', takes it from one chunk back: what
    // is happening now, with that much in hand so it is not left waiting on the capture's next delivery.
    if (listening.epoch != feed.epoch
        || static_cast<double>(feed.head) - listening.at > kMostBehindSeconds * static_cast<double>(feed.rateHz)) {
        listening.epoch = feed.epoch;
        listening.at = std::max(0.0, static_cast<double>(feed.head) - frames * listening.step);
    }
    listening.start = listening.at;

    // Read from the tap what this listener needs and nobody has read yet.
    const double last = listening.start + (frames == 0 ? 0.0 : (frames - 1) * listening.step);
    const auto need = static_cast<uint64_t>(std::ceil(last)) + (listening.step == 1.0 ? 1 : 2);
    while (feed.head < need) {
        const size_t at = static_cast<size_t>(feed.head % kFeedFrames);
        const size_t want = std::min<size_t>(static_cast<size_t>(need - feed.head), kFeedFrames - at);
        // Room for the widest tap: a device reopening (or a stream changing format) between TapFormat and
        // this read must not write past the buffer.
        readScratch_.resize(want * platform::IAudio::kMaxInputMeterChannels);
        const size_t got = std::min(want, taps_->ReadTapAudio(deviceId, readScratch_.data(), want));
        std::copy_n(readScratch_.data(), got * feed.channels, feed.ring.data() + at * feed.channels);
        feed.head += got;
        if (got < want)
            break;   // that is all there is: the rest of this chunk stays silent, never repeated
    }

    listening.frames = 0;
    for (uint32_t f = 0; f < frames; ++f, ++listening.frames) {
        const double position = listening.start + f * listening.step;
        const auto first = static_cast<uint64_t>(position);
        if (first >= feed.head || (position > static_cast<double>(first) && first + 1 >= feed.head))
            break;
    }
    listening.at = listening.start + static_cast<double>(listening.frames) * listening.step;
    return listening;
}

const AudioMixer::SourceChunk &AudioMixer::PullSource(const std::string &sourceNodeId,
                                                      const NodeInfo &node, uint32_t deviceId,
                                                      const platform::IAudio::TapAudio &format,
                                                      uint32_t frames, uint32_t outRateHz)
{
    SourceChunk &chunk = sourceChunks_[sourceNodeId];
    if (chunk.serial == chunkSerial_)
        return chunk;
    chunk.serial = chunkSerial_;
    chunk.frames = 0;
    chunk.stereo.assign(static_cast<size_t>(frames) * 2, 0.0f);

    const Listening &listening = PullDevice(deviceId, format, frames, outRateHz);
    const DeviceFeed &device = deviceFeeds_[deviceId];
    SourceFeed &feed = sourceFeeds_[sourceNodeId];
    if (feed.ring.empty() || feed.device != deviceId || feed.epoch != device.epoch
        || device.head > feed.done + kFeedFrames) {
        feed.device = deviceId;
        feed.epoch = device.epoch;
        feed.done = static_cast<uint64_t>(listening.start);
        feed.ring.assign(kFeedFrames * 2, 0.0f);
    }

    // The source's own effects and delay, once per sample however many listen (at the device's rate).
    if (device.head > feed.done) {
        const size_t count = static_cast<size_t>(device.head - feed.done);
        blockScratch_.resize(count * 2);
        SourceDspState &dsp = dspState_[sourceNodeId];   // creates on first use; fine, small and rare
        const size_t right = device.channels == 1 ? 0 : 1;
        for (size_t i = 0; i < count; ++i) {
            const size_t at = static_cast<size_t>((feed.done + i) % kFeedFrames) * device.channels;
            float l = device.ring[at];
            float r = device.ring[at + right];
            ApplyProcessing(node.processing, dsp, l, r, device.rateHz);
            blockScratch_[i * 2] = l;
            blockScratch_[i * 2 + 1] = r;
        }
        HoldBack(dsp.holdLine, dsp.holdPos, blockScratch_.data(), count, 2,
                 static_cast<size_t>(NodeDelayMs(node)) * device.rateHz / 1000);
        for (size_t i = 0; i < count; ++i) {
            const size_t at = static_cast<size_t>((feed.done + i) % kFeedFrames) * 2;
            feed.ring[at] = blockScratch_[i * 2];
            feed.ring[at + 1] = blockScratch_[i * 2 + 1];
        }
        feed.done = device.head;
    }

    for (size_t f = 0; f < listening.frames && f < frames; ++f) {
        const double position = listening.start + static_cast<double>(f) * listening.step;
        const auto first = static_cast<uint64_t>(position);
        const float t = static_cast<float>(position - static_cast<double>(first));
        if (first >= feed.done || (t > 0.0f && first + 1 >= feed.done))
            break;
        const size_t a = static_cast<size_t>(first % kFeedFrames) * 2;
        float l = feed.ring[a], r = feed.ring[a + 1];
        if (t > 0.0f) {
            const size_t b = static_cast<size_t>((first + 1) % kFeedFrames) * 2;
            l += (feed.ring[b] - l) * t;
            r += (feed.ring[b + 1] - r) * t;
        }
        chunk.stereo[f * 2] = l;
        chunk.stereo[f * 2 + 1] = r;
        ++chunk.frames;
    }
    return chunk;
}

bool AudioMixer::ApplySend(const SendSettings &send, const std::string &stateKey, float *stereo, size_t frames,
                           uint32_t rateHz)
{
    if (send.mute || (!send.left && !send.right))
        return false;
    SourceDspState &state = sendState_[stateKey];
    const float gain = DbToLinear(static_cast<float>(send.gainDb));
    for (size_t f = 0; f < frames; ++f) {
        float l = stereo[f * 2];
        float r = stereo[f * 2 + 1];
        ApplyProcessing(send.processing, state, l, r, rateHz);
        if (!send.right) {            // the whole source on the left
            l = (l + r) * 0.5f;
            r = 0.0f;
        } else if (!send.left) {      // ...or on the right
            r = (l + r) * 0.5f;
            l = 0.0f;
        }
        stereo[f * 2] = l * gain;
        stereo[f * 2 + 1] = r * gain;
    }
    HoldBack(state.holdLine, state.holdPos, stereo, frames, 2,
             static_cast<size_t>(std::clamp(send.delayMs, 0, 1000)) * rateHz / 1000);
    return true;
}

void AudioMixer::AddShaped(const NodeInfo &dest, const std::string &sourceId, const float *in, float *out,
                           uint32_t frames, uint32_t channels, uint32_t rateHz)
{
    const auto send = dest.sends.find(sourceId);
    if (send == dest.sends.end()) {
        for (size_t s = 0; s < static_cast<size_t>(frames) * channels; ++s)
            out[s] += in[s];
        return;
    }
    shapeScratch_.resize(static_cast<size_t>(frames) * 2);
    for (size_t f = 0; f < frames; ++f) {
        shapeScratch_[f * 2] = in[f * channels];
        shapeScratch_[f * 2 + 1] = in[f * channels + (channels > 1 ? 1 : 0)];
    }
    if (!ApplySend(send->second, listener_ + '|' + dest.id + '|' + sourceId, shapeScratch_.data(), frames, rateHz))
        return;
    for (size_t f = 0; f < frames; ++f) {
        if (channels == 1) {
            out[f] += (shapeScratch_[f * 2] + shapeScratch_[f * 2 + 1]) * 0.5f;
        } else {
            out[f * channels] += shapeScratch_[f * 2];
            out[f * channels + 1] += shapeScratch_[f * 2 + 1];
        }
    }
}

bool AudioMixer::AddMediaAt(const NodeInfo *dest, float *out, uint32_t frames, uint32_t channels,
                            uint32_t rateHz)
{
    const SendSettings *send = nullptr;
    if (dest != nullptr) {
        const auto it = dest->sends.find(kMediaSoundNodeId);
        if (it != dest->sends.end())
            send = &it->second;
    }
    if (send == nullptr)
        return AddMedia(out, channels);
    // A delayed file is still owed its last moments after it stops, so the line runs on silence too.
    if (mediaChunkFrames_ == 0 && send->delayMs == 0)
        return false;
    shapeScratch_.assign(static_cast<size_t>(frames) * 2, 0.0f);
    std::copy_n(mediaChunk_.data(), mediaChunkFrames_ * 2, shapeScratch_.data());
    if (!ApplySend(*send, listener_ + '|' + dest->id + '|' + kMediaSoundNodeId, shapeScratch_.data(), frames, rateHz))
        return false;
    for (size_t f = 0; f < frames; ++f) {
        if (channels == 1) {
            out[f] += (shapeScratch_[f * 2] + shapeScratch_[f * 2 + 1]) * 0.5f;
        } else {
            out[f * channels] += shapeScratch_[f * 2];
            out[f * channels + 1] += shapeScratch_[f * 2 + 1];
        }
    }
    return true;
}

bool AudioMixer::SumSource(const GraphSnapshot &snap,
                           const std::string &sourceNodeId, const std::string &busNodeId,
                           const VolumeControl &busVol,
                           float busGainL, float busGainR,
                           float *out, uint32_t frames, uint32_t channels, uint32_t outRateHz)
{
    if (!taps_)
        return false;

    auto devIt = deviceTable_.find(sourceNodeId);
    if (devIt == deviceTable_.end())
        return false;
    const uint32_t deviceId = devIt->second;

    const auto nodeIt = snap.nodes.find(sourceNodeId);
    if (nodeIt == snap.nodes.end())
        return false;   // the route's source row vanished; the edge is cut anyway
    const NodeInfo &node = nodeIt->second;

    if (busVol.mute || node.volume.mute)
        return false;
    const float gain = DbToLinear(busVol.gainDb) * DbToLinear(node.volume.gainDb);
    if (gain <= 0.0f)
        return false;

    const unsigned routeMask = RouteMaskFor(node, busNodeId);
    if (routeMask != 0u && (routeMask & 0x3u) == 0u)
        return false;   // nothing routed into this bus at all
    const float routeOpenL = (routeMask == 0u || (routeMask & 0x1u)) ? 1.0f : 0.0f;
    const float routeOpenR = (routeMask == 0u || (routeMask & 0x2u)) ? 1.0f : 0.0f;

    const auto fmt = taps_->TapFormat(deviceId);
    if (fmt.channels == 0 || fmt.sampleRateHz == 0)
        return false;   // no live tap behind this source
    const float sourceGainL = SourceChannelGain(node, 0);
    const float sourceGainR = fmt.channels == 1
        ? sourceGainL : SourceChannelGain(node, 1);
    if (sourceGainL <= 0.0f && sourceGainR <= 0.0f)
        return false;   // both source channels are explicitly closed

    float panL = 1.0f, panR = 1.0f;
    PanGains(busVol, panL, panR);
    const float sampleGainL = gain * panL * busGainL * routeOpenL;
    const float sampleGainR = gain * panR * busGainR * routeOpenR;

    // Channel 1 / 2 → L / R (ChannelMatrixFor). A mono source's chunk carries its one channel on both sides;
    // only the first is channel 1, so it has no channel 2 to route.
    const unsigned matrix = ChannelMatrixFor(node, fmt.channels);
    const bool mono = fmt.channels == 1;
    const float c1L = (matrix & 0x1u) ? 1.0f : 0.0f, c1R = (matrix & 0x2u) ? 1.0f : 0.0f;
    const float c2L = (matrix & 0x4u) ? 1.0f : 0.0f, c2R = (matrix & 0x8u) ? 1.0f : 0.0f;

    const SourceChunk &chunk = PullSource(sourceNodeId, node, deviceId, fmt, frames, outRateHz);
    sendScratch_.assign(static_cast<size_t>(frames) * 2, 0.0f);
    for (size_t f = 0; f < chunk.frames; ++f) {
        const float ch1 = chunk.stereo[f * 2] * sourceGainL;
        const float ch2 = mono ? 0.0f : chunk.stereo[f * 2 + 1] * sourceGainR;
        sendScratch_[f * 2] = ch1 * c1L + ch2 * c2L;
        sendScratch_[f * 2 + 1] = ch1 * c1R + ch2 * c2R;
    }
    size_t count = chunk.frames;
    const auto busNode = snap.nodes.find(busNodeId);
    if (busNode != snap.nodes.end()) {
        const auto send = busNode->second.sends.find(sourceNodeId);
        if (send != busNode->second.sends.end()) {
            if (send->second.delayMs > 0)
                count = frames;   // what the delay still holds comes out even when nothing new arrived
            if (!ApplySend(send->second, listener_ + '|' + busNodeId + '|' + sourceNodeId, sendScratch_.data(),
                           count, outRateHz))
                return false;
        }
    }
    for (size_t f = 0; f < count; ++f) {
        const float l = sendScratch_[f * 2];
        const float r = sendScratch_[f * 2 + 1];
        if (channels == 1)
            out[f] += (l * sampleGainL + r * sampleGainR) * 0.5f;
        else {
            out[f * channels] += l * sampleGainL;
            out[f * channels + 1] += r * sampleGainR;
        }
    }
    return count > 0;
}

void AudioMixer::PublishLevels(const float *out, uint32_t frames, uint32_t channels)
{
    const uint32_t n = std::min<uint32_t>(channels, 2);
    float peaks[2] = {0.0f, 0.0f};
    float sums[2] = {0.0f, 0.0f};
    for (uint32_t f = 0; f < frames; ++f) {
        for (uint32_t c = 0; c < n; ++c) {
            const float v = out[static_cast<size_t>(f) * channels + c];
            const float a = std::fabs(v);
            if (a > peaks[c]) peaks[c] = a;
            sums[c] += v * v;
        }
    }
    const std::lock_guard<std::mutex> lock(levelMutex_);
    for (uint32_t c = 0; c < 2; ++c) {
        const float held = programLevel_.peaks[c] * kPeakHold;
        if (c < n && peaks[c] > 0.0005f) {
            programLevel_.peaks[c] = std::max(peaks[c], held);
            programLevel_.rms[c] = frames > 0 ? std::sqrt(sums[c] / static_cast<float>(frames))
                                              : programLevel_.rms[c] * kPeakHold;
        } else {
            programLevel_.peaks[c] = 0.0f;
            programLevel_.rms[c] = 0.0f;
        }
    }
    programLevel_.channelCount = n;
    programLevel_.framesRendered += frames;
}

void AudioMixer::PublishSpeakerFeed(const float *out, uint32_t frames, uint32_t channels)
{
    float peaks[2] = {0.0f, 0.0f};
    for (uint32_t f = 0; f < frames; ++f) {
        const size_t base = static_cast<size_t>(f) * channels;
        peaks[0] = std::max(peaks[0], std::fabs(out[base]));
        peaks[1] = std::max(peaks[1], std::fabs(out[base + (channels > 1 ? 1 : 0)]));
    }
    for (int side = 0; side < 2; ++side) {
        const float held = feedPeak_[side].load(std::memory_order_relaxed) * kPeakHold;
        const float next = std::min(1.0f, std::max(peaks[side], held));
        feedPeak_[side].store(next > 0.0005f ? next : 0.0f, std::memory_order_relaxed);
    }
}

std::vector<std::string> AudioMixer::SourcesOnSpeakers(const GraphSnapshot &snap)
{
    constexpr float kSilentDb = -100.0f;
    const auto arrives = [](const NodeInfo &dest, const std::string &source) {
        const auto send = dest.sends.find(source);
        return send == dest.sends.end()
            || (!send->second.mute && (send->second.left || send->second.right)
                && send->second.gainDb > -100.0);
    };
    const auto silenced = [](const NodeInfo &node) {
        return !node.enabled || node.volume.mute || node.volume.gainDb <= kSilentDb;
    };
    std::vector<std::string> out;
    const auto speakers = snap.nodes.find(kSpeakersOutputId);
    if (speakers == snap.nodes.end() || silenced(speakers->second))
        return out;
    for (const auto &[id, bus] : snap.nodes) {
        if (bus.kind != NodeKind::Bus || bus.signalType != SignalType::Audio || silenced(bus))
            continue;
        const auto &targets = SoundTargetsOf(snap, id);   // by the bus's kind (see SoundTargetsOf)
        if (targets.empty())
            continue;
        const bool heard = std::any_of(targets.begin(), targets.end(),
            [&snap](const std::string &to) {
                if (to == kSpeakersOutputId)
                    return true;
                const auto target = snap.nodes.find(to);
                return target != snap.nodes.end() && target->second.kind == NodeKind::Output
                    && OutputOnSpeakers(target->second);
            });
        if (!heard || !arrives(speakers->second, id))
            continue;
        for (const std::string &up : FeedsForBus(snap, id)) {
            const auto source = snap.nodes.find(up);
            if (source != snap.nodes.end() && source->second.kind == NodeKind::Source
                && !silenced(source->second) && arrives(bus, up)
                && std::find(out.begin(), out.end(), up) == out.end())
                out.push_back(up);
        }
    }
    return out;
}

void AudioMixer::PushMedia(const float *stereo, size_t frames, uint32_t rateHz)
{
    if (stereo == nullptr || frames == 0 || rateHz == 0)
        return;
    const std::lock_guard<std::mutex> lock(media_.mutex);
    if (media_.rateHz != rateHz) {
        media_.stereo.clear();
        media_.base = 0;
        media_.rateHz = rateHz;
        ++media_.epoch;
    }
    media_.stereo.insert(media_.stereo.end(), stereo, stereo + frames * 2);
    const auto most = static_cast<size_t>(kMediaMostSeconds * rateHz);
    const size_t held = media_.stereo.size() / 2;
    if (held > most) {
        media_.stereo.erase(media_.stereo.begin(),
                            media_.stereo.begin() + static_cast<std::ptrdiff_t>((held - most) * 2));
        media_.base += held - most;
    }
}

void AudioMixer::PullMedia(uint32_t frames, uint32_t rateHz)
{
    mediaChunkFrames_ = 0;
    const std::lock_guard<std::mutex> lock(media_.mutex);
    if (rateHz == 0 || media_.rateHz == 0)
        return;
    // Every listener (the program, each output with sound) reads the same feed at its own place.
    const bool first = media_.listeners.empty();
    MediaFeed::Listener &listener = media_.listeners[listener_];
    const size_t held = media_.stereo.size() / 2;
    const double head = static_cast<double>(media_.base + held);
    const double headStart = kMediaHeadStartSeconds * media_.rateHz;
    if (listener.epoch != media_.epoch || listener.at < 0.0) {
        listener.epoch = media_.epoch;
        listener.started = false;
        // The first listener takes the file from what is held; one that joins later takes it from now.
        listener.at = first ? static_cast<double>(media_.base)
                            : std::max(static_cast<double>(media_.base), head - headStart);
    } else if (listener.at < static_cast<double>(media_.base)) {
        // Fallen too far behind: cut the backlog rather than let the sound trail the picture.
        listener.at = std::max(static_cast<double>(media_.base), head - 2.0 * headStart);
    }
    const double waiting = head - listener.at;
    if (waiting < 1.0) {
        listener.started = false;
        return;
    }
    if (!listener.started) {
        if (waiting < headStart)
            return;
        listener.started = true;
    }
    mediaChunk_.assign(static_cast<size_t>(frames) * 2, 0.0f);
    const double step = static_cast<double>(media_.rateHz) / static_cast<double>(rateHz);
    double position = listener.at - static_cast<double>(media_.base);
    uint32_t added = 0;
    for (; added < frames; ++added) {
        const auto at = static_cast<size_t>(position);
        const float t = static_cast<float>(position - static_cast<double>(at));
        if (at >= held || (t > 0.0f && at + 1 >= held))
            break;
        float side[2];
        for (size_t c = 0; c < 2; ++c) {
            side[c] = media_.stereo[at * 2 + c];
            if (t > 0.0f)
                side[c] += (media_.stereo[(at + 1) * 2 + c] - side[c]) * t;
        }
        mediaChunk_[static_cast<size_t>(added) * 2] = side[0];
        mediaChunk_[static_cast<size_t>(added) * 2 + 1] = side[1];
        position += step;
    }
    listener.at = static_cast<double>(media_.base) + position;
    if (added < frames)
        listener.started = false;   // ran dry: gather the head start again
    mediaChunkFrames_ = added;
}

bool AudioMixer::AddMedia(float *out, uint32_t channels) const
{
    for (size_t f = 0; f < mediaChunkFrames_; ++f) {
        const float l = mediaChunk_[f * 2];
        const float r = mediaChunk_[f * 2 + 1];
        float *frame = out + f * channels;
        if (channels == 1) {
            frame[0] += (l + r) * 0.5f;
        } else {
            frame[0] += l;
            frame[1] += r;
        }
    }
    return mediaChunkFrames_ > 0;
}

void AudioMixer::ApplySpeakerStage(const NodeInfo &speakers, const std::string &stateKey, float *out,
                                   uint32_t frames, uint32_t channels, uint32_t rateHz)
{
    const float volume = speakers.volume.mute
        ? 0.0f : DbToLinear(static_cast<float>(speakers.volume.gainDb));
    const float left = volume * SourceChannelGain(speakers, 0);
    const float right = volume * SourceChannelGain(speakers, 1);

    SourceDspState &state = dspState_[stateKey];
    for (uint32_t f = 0; f < frames; ++f) {
        float *frame = out + static_cast<size_t>(f) * channels;
        float l = frame[0];
        float r = channels > 1 ? frame[1] : frame[0];
        ApplyProcessing(speakers.processing, state, l, r, rateHz);
        frame[0] = l * left;
        if (channels > 1)
            frame[1] = r * right;
        for (uint32_t c = 2; c < channels; ++c)
            frame[c] *= volume;
    }
    HoldBack(state.holdLine, state.holdPos, out, frames, channels,
             static_cast<size_t>(NodeDelayMs(speakers)) * rateHz / 1000);
}

void AudioMixer::PublishSilence()
{
    const std::lock_guard<std::mutex> lock(levelMutex_);
    for (uint32_t c = 0; c < 2; ++c) {
        programLevel_.peaks[c] = 0.0f;
        programLevel_.rms[c] = 0.0f;
    }
}

AudioMixer::ProgramLevels AudioMixer::ProgramLevel() const
{
    const std::lock_guard<std::mutex> lock(levelMutex_);
    return programLevel_;
}

bool AudioMixer::Render(float *out, uint32_t frameCount, uint32_t channelCount, uint32_t sampleRateHz)
{
    if (out == nullptr || frameCount == 0 || channelCount == 0)
        return false;
    // One snapshot for the whole chunk: the speakers and every tap see the same graph.
    const std::shared_ptr<const GraphSnapshot> snap =
        graph_ ? graph_->PublishedSnapshot() : nullptr;
    const uint64_t startFrame = framesRendered_.fetch_add(frameCount, std::memory_order_relaxed);
    bool mixed = false;
    {
        const std::lock_guard<std::mutex> lock(mutex_);
        listener_.clear();
        PullMedia(frameCount, sampleRateHz);
        if (snap) {
            mixed = MixInto(*snap, out, frameCount, channelCount, sampleRateHz);
        } else {
            PublishSilence();   // no graph attached: the meter follows the real thing to zero
        }
        if (!mixed)
            std::memset(out, 0, sizeof(float) * static_cast<size_t>(frameCount) * channelCount);
        formatRate_.store(sampleRateHz, std::memory_order_relaxed);
        formatChannels_.store(channelCount, std::memory_order_relaxed);
        NotifyTaps(snap.get(), frameCount, channelCount, sampleRateHz, startFrame);
    }
    return mixed;
}

bool AudioMixer::RenderOutput(std::string_view outputNodeId, float *out, uint32_t frameCount,
                              uint32_t channelCount, uint32_t sampleRateHz)
{
    if (out == nullptr || frameCount == 0 || channelCount == 0 || outputNodeId.empty())
        return false;
    const size_t total = static_cast<size_t>(frameCount) * channelCount;
    const std::lock_guard<std::mutex> lock(mutex_);
    const std::shared_ptr<const GraphSnapshot> snap =
        graph_ ? graph_->PublishedSnapshot() : nullptr;
    if (!snap) {
        std::memset(out, 0, sizeof(float) * total);
        return false;
    }
    listener_.assign(outputNodeId);
    BuildPlanes(*snap, frameCount, channelCount, sampleRateHz);
    const auto target = snap->nodes.find(std::string(outputNodeId));
    const NodeInfo *shape = target == snap->nodes.end() ? nullptr : &target->second;
    bool any = MixSelected(*snap, outputNodeId, out, frameCount, channelCount, shape, sampleRateHz);
    // A played file whose sound is wired here plays on this output's device too.
    if (shape != nullptr && shape->enabled && MediaReaches(*snap, outputNodeId)) {
        PullMedia(frameCount, sampleRateHz);
        any |= AddMediaAt(shape, out, frameCount, channelCount, sampleRateHz);
    }

    // AN EXTRA SPEAKER OUTPUT is shaped like the Speakers card: its own volume, sides, effects and delay.
    if (target != snap->nodes.end() && target->second.enabled) {
        const auto flag = target->second.meta.find(kSpeakerOutputMeta);
        if (flag != target->second.meta.end() && flag->second == "1") {
            const std::string key(outputNodeId);
            const bool tail = NodeDelayMs(target->second) > 0 || !target->second.processing.empty();
            if (any || tail) {
                ApplySpeakerStage(target->second, key, out, frameCount, channelCount, sampleRateHz);
                any = true;
            } else {
                dspState_[key].holdLine.clear();   // silence stays silence; the delay line starts empty next time
            }
        }
    }
    const float master = masterGain_.load(std::memory_order_relaxed);
    for (size_t i = 0; i < total; ++i) {
        float s = any ? out[i] * master : 0.0f;
        if (s > 1.0f) s = 1.0f;
        if (s < -1.0f) s = -1.0f;
        out[i] = s;
    }
    return any;
}

AudioMixer::MixFormat AudioMixer::Format() const
{
    return MixFormat{formatRate_.load(std::memory_order_relaxed),
                     formatChannels_.load(std::memory_order_relaxed)};
}

uint64_t AudioMixer::AddMixTap(std::string outputNodeId, MixTap tap)
{
    std::lock_guard<std::mutex> lock(tapMutex_);
    const uint64_t id = nextTapId_++;
    mixTaps_.push_back(MixTapEntry{id, std::move(outputNodeId), std::move(tap)});
    return id;
}

void AudioMixer::RemoveMixTap(uint64_t id)
{
    std::lock_guard<std::mutex> lock(tapMutex_);
    mixTaps_.erase(std::remove_if(mixTaps_.begin(), mixTaps_.end(),
                                  [id](const MixTapEntry &entry) { return entry.id == id; }),
                   mixTaps_.end());
}

std::set<std::string> AudioMixer::TapTargets() const
{
    std::lock_guard<std::mutex> lock(tapMutex_);
    std::set<std::string> targets;
    for (const auto &entry : mixTaps_)
        targets.insert(entry.nodeId.empty() ? std::string(kSpeakersOutputId) : entry.nodeId);
    return targets;
}

void AudioMixer::NotifyTaps(const GraphSnapshot *snap, uint32_t frames, uint32_t channels,
                            uint32_t rateHz, uint64_t startFrame)
{
    std::lock_guard<std::mutex> lock(tapMutex_);
    const size_t samples = static_cast<size_t>(frames) * channels;
    if (tapScratch_.size() < samples)
        tapScratch_.resize(samples);
    for (const auto &entry : mixTaps_) {
        const std::string_view target = entry.nodeId.empty() ? std::string_view(kSpeakersOutputId)
                                                              : std::string_view(entry.nodeId);
        if (snap == nullptr || !MixSelected(*snap, target, tapScratch_.data(), frames, channels))
            std::memset(tapScratch_.data(), 0, sizeof(float) * samples);
        if (snap != nullptr && MediaReaches(*snap, target) && AddMedia(tapScratch_.data(), channels))
            for (size_t s = 0; s < samples; ++s)
                tapScratch_[s] = std::clamp(tapScratch_[s], -1.0f, 1.0f);
        entry.tap(tapScratch_.data(), frames, channels, rateHz, startFrame);
    }
}

bool AudioMixer::BusIsHeard(const GraphSnapshot &snap, const std::string &busId)
{
    if (!SoundTargetsOf(snap, busId).empty())
        return true;
    // The caller holds mutex_; tapMutex_ is taken inside it, the one order the mixer uses.
    const std::lock_guard<std::mutex> lock(tapMutex_);
    for (const auto &entry : mixTaps_)
        if (entry.nodeId == busId)
            return true;
    return false;
}

void AudioMixer::BuildPlanes(const GraphSnapshot &snap, uint32_t frameCount,
                             uint32_t channelCount, uint32_t sampleRateHz)
{
    const size_t total = static_cast<size_t>(frameCount) * channelCount;
    planeCount_ = 0;
    ++chunkSerial_;
    for (const auto &[id, node] : snap.nodes) {
        if (node.kind != NodeKind::Bus || node.signalType != SignalType::Audio)
            continue;
        if (!node.enabled)
            continue;
        if (!BusIsHeard(snap, id))
            continue;
        const float busGainL = SourceChannelGain(node, 0);
        const float busGainR = SourceChannelGain(node, 1);
        if (busGainL <= 0.0f && busGainR <= 0.0f)
            continue;
        if (planeCount_ == planes_.size())
            planes_.emplace_back();
        PlaneBuffer &plane = planes_[planeCount_];
        plane.id = id;
        plane.samples.assign(total, 0.0f);
        plane.any = false;
        const auto feeds = FeedsForBus(snap, id);
        for (const auto &upstream : feeds)
            plane.any |= SumSource(snap, upstream, id, node.volume, busGainL, busGainR,
                                   plane.samples.data(), frameCount, channelCount, sampleRateHz);
        // THE BUS'S OWN EFFECTS AND DELAY, over everything on it (and on through silence, for what they still hold).
        const int busDelayMs = NodeDelayMs(node);
        if ((busDelayMs > 0 || !node.processing.empty()) && !feeds.empty()) {
            SourceDspState &state = sendState_[listener_ + '|' + id];
            for (uint32_t f = 0; f < frameCount; ++f) {
                float *frame = plane.samples.data() + static_cast<size_t>(f) * channelCount;
                float l = frame[0];
                float r = channelCount > 1 ? frame[1] : frame[0];
                ApplyProcessing(node.processing, state, l, r, sampleRateHz);
                frame[0] = l;
                if (channelCount > 1)
                    frame[1] = r;
            }
            HoldBack(state.holdLine, state.holdPos, plane.samples.data(), frameCount, channelCount,
                     static_cast<size_t>(busDelayMs) * sampleRateHz / 1000);
            plane.any = true;
        }
        if (plane.any)
            ++planeCount_;
    }
}

bool AudioMixer::MixInto(const GraphSnapshot &snap, float *out, uint32_t frameCount,
                         uint32_t channelCount, uint32_t sampleRateHz)
{
    if (frameCount == 0 || channelCount == 0 || out == nullptr) {
        PublishSilence();      // the meter follows the real thing down to zero
        return false;
    }

    const size_t total = static_cast<size_t>(frameCount) * channelCount;
    BuildPlanes(snap, frameCount, channelCount, sampleRateHz);

    const auto speakerNode = snap.nodes.find(kSpeakersOutputId);
    const NodeInfo *speakers = speakerNode == snap.nodes.end() ? nullptr : &speakerNode->second;

    // The speaker endpoint is the sum of the planes wired to it, each as the speakers are set to take it.
    bool any = MixSelected(snap, kSpeakersOutputId, out, frameCount, channelCount, speakers, sampleRateHz);

    for (size_t p = 0; p < planeCount_; ++p) {
        const PlaneBuffer &plane = planes_[p];
        if (!plane.any)
            continue;
        const auto &targets = SoundTargetsOf(snap, plane.id);   // by the bus's kind
        if (targets.empty())
            continue;
        bool onSpeakers = false;
        bool onLocalOutput = false;
        for (const std::string &to : targets) {
            if (to == kSpeakersOutputId) {
                onSpeakers = true;
                break;
            }
            const auto target = snap.nodes.find(to);
            if (target != snap.nodes.end() && target->second.kind == NodeKind::Output &&
                OutputOnSpeakers(target->second))
                onLocalOutput = true;
        }
        if (onSpeakers || !onLocalOutput)
            continue;
        any = true;
        if (speakers) {
            AddShaped(*speakers, plane.id, plane.samples.data(), out, frameCount, channelCount, sampleRateHz);
        } else {
            for (size_t s = 0; s < total; ++s)
                out[s] += plane.samples[s];
        }
    }

    if (speakers && speakers->enabled && mediaOnSpeakers_.load(std::memory_order_relaxed))
        any |= AddMediaAt(speakers, out, frameCount, channelCount, sampleRateHz);
    PublishSpeakerFeed(out, frameCount, channelCount);

    // A delay or a reverb on the speakers still has sound to give when nothing new
    // arrives, so with either in place silence is run through it too.
    const bool tail = speakers
        && (NodeDelayMs(*speakers) > 0 || !speakers->processing.empty());
    if (!any && !tail) {
        // A muted/empty graph IS silence — the platform emits it, and the
        // program meter has to say so rather than freeze at the last peak.
        dspState_[kSpeakersOutputId].holdLine.clear();
        PublishSilence();
        return false;
    }
    if (speakers)
        ApplySpeakerStage(*speakers, kSpeakersOutputId, out, frameCount, channelCount, sampleRateHz);

    // Master scale + safety ceiling: never let a pathological stack clip.
    const float master = masterGain_.load(std::memory_order_relaxed);
    for (size_t i = 0; i < total; ++i) {
        float s = out[i] * master;
        if (s > 1.0f) s = 1.0f;
        if (s < -1.0f) s = -1.0f;
        out[i] = s;
    }
    // Publish AFTER the master scale and the ceiling: the meter shows what is
    // actually going out, clipped, not the pre-limiter sum.
    PublishLevels(out, frameCount, channelCount);
    return true;
}

bool AudioMixer::MixSelected(const GraphSnapshot &snap, std::string_view nodeId, float *dst,
                             uint32_t frameCount, uint32_t channelCount, const NodeInfo *shape,
                             uint32_t rateHz)
{
    const size_t total = static_cast<size_t>(frameCount) * channelCount;
    std::memset(dst, 0, sizeof(float) * total);
    const auto target = snap.nodes.find(std::string(nodeId));
    if (target != snap.nodes.end() && !target->second.enabled)
        return false;
    bool any = false;
    // Render thread only: planes_ and planeCount_ belong to the current chunk's MixInto.
    // Compared in place: this runs once per tap per chunk, so it builds no string.
    for (size_t i = 0; i < planeCount_; ++i) {
        const PlaneBuffer &plane = planes_[i];
        // A bus target means that bus alone; any other target means the buses wired to it.
        bool heard = std::string_view(plane.id) == nodeId;
        if (!heard) {
            for (const std::string &to : SoundTargetsOf(snap, plane.id))   // by the bus's kind
                    if (std::string_view(to) == nodeId) {
                        heard = true;
                        break;
                    }
        }
        if (!heard)
            continue;
        if (shape != nullptr && std::string_view(plane.id) != nodeId) {
            AddShaped(*shape, plane.id, plane.samples.data(), dst, frameCount, channelCount, rateHz);
        } else {
            for (size_t s = 0; s < total; ++s)
                dst[s] += plane.samples[s];
        }
        any = true;
    }
    return any;
}
} // namespace bps::production