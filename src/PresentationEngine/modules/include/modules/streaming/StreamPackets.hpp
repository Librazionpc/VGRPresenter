#pragma once

// The byte formats between the encoder and the server, with no I/O: reading the encoder's output as it grows
// (H.264 out of an AVI, AAC out of ADTS), putting those pictures and sounds into FLV tags, and keeping the sound's
// timeline honest.

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace bps::streaming {

using Bytes = std::vector<uint8_t>;

// One encoded picture (an H.264 access unit, Annex B) and when it is shown, from the stream's start.
struct VideoUnit {
    Bytes data;
    double ptsMs = 0.0;
};

// Reads the video-only AVI a media encoder is writing, as it writes it: every picture chunk is handed on the moment
// it is complete. AVI is used because it carries H.264 on every platform's Qt backend and needs no index to be read
// front to back. The sizes the writer meant to patch in later are unknown here, and are never relied on.
class AviH264Reader {
public:
    void Append(const uint8_t* data, size_t size, std::vector<VideoUnit>& out);

private:
    bool ReadHeader();
    bool Resync();
    Bytes buffer_;
    bool inMovi_ = false;
    bool lost_ = false;              // skipping an index whose length was never written
    uint32_t scale_ = 1;
    uint32_t rate_ = 30;
    uint64_t chunkIndex_ = 0;        // every picture chunk counts, empty ones too: they are the clock
};

// One AAC frame without its ADTS header. Every frame is 1024 samples long.
struct AudioUnit {
    Bytes data;
    uint64_t index = 0;
};

class AdtsReader {
public:
    void Append(const uint8_t* data, size_t size, std::vector<AudioUnit>& out);
    // The two-byte AudioSpecificConfig a decoder needs, empty until the first frame was seen.
    const Bytes& Config() const { return config_; }
    int SampleRate() const { return sampleRate_; }

private:
    Bytes buffer_;
    Bytes config_;
    int sampleRate_ = 48'000;
    uint64_t frames_ = 0;
};

// The NAL units of an Annex B access unit (start codes removed).
std::vector<std::pair<const uint8_t*, size_t>> SplitAnnexB(const uint8_t* data, size_t size);

// What FLV needs from an access unit: its pictures length-prefixed (AVCC), the parameter sets if it carries them,
// and whether a decoder can start here.
struct AvcAccessUnit {
    Bytes avcc;
    Bytes sps;
    Bytes pps;
    bool keyframe = false;
};
AvcAccessUnit ToAvcc(const uint8_t* annexB, size_t size);

// FLV video / audio tag bodies (what an RTMP video / audio message carries).
Bytes AvcSequenceHeaderTag(const Bytes& sps, const Bytes& pps);
Bytes AvcFrameTag(const Bytes& avcc, bool keyframe);
Bytes AacSequenceHeaderTag(const Bytes& audioSpecificConfig);
Bytes AacFrameTag(const Bytes& aac);

// Interleaved float sound laid onto one unbroken sample line starting at time 0. AAC out of the encoder carries no
// timestamps — its position IS its time — so a gap in what arrives is filled with silence and an overlap is cut,
// instead of letting sound slide against the picture.
class AudioLine {
public:
    explicit AudioLine(uint32_t channels = 2, uint32_t rateHz = 48'000) : channels_(channels), rate_(rateHz) {}
    // `samples` (interleaved, already at this line's rate and channel count) heard at `atMs`. Returns what goes to
    // the encoder next.
    std::vector<float> Place(const float* samples, size_t frames, double atMs);
    // Silence up to `ms` when nothing at all has arrived for a while.
    std::vector<float> FillTo(double ms);
    uint64_t Frames() const { return frames_; }
    double EndMs() const { return static_cast<double>(frames_) * 1000.0 / rate_; }

private:
    uint32_t channels_;
    uint32_t rate_;
    uint64_t frames_ = 0;
};

} // namespace bps::streaming
