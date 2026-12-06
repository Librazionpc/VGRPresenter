#include "modules/streaming/StreamPackets.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace bps::streaming {
namespace {

constexpr uint32_t kUnwritten = 0xFFFFFFFFu;          // a size the writer meant to come back and fill in
constexpr uint32_t kMaxChunk = 32u * 1024 * 1024;

uint32_t Le32(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) | static_cast<uint32_t>(p[1]) << 8 | static_cast<uint32_t>(p[2]) << 16
           | static_cast<uint32_t>(p[3]) << 24;
}
bool Is(const uint8_t* p, const char* fourcc) { return std::memcmp(p, fourcc, 4) == 0; }

size_t Find(const Bytes& data, const char* fourcc, size_t from = 0) {
    for (size_t i = from; i + 4 <= data.size(); ++i)
        if (Is(data.data() + i, fourcc)) return i;
    return std::string::npos;
}

constexpr int kAdtsRates[16] = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050,
                                16000, 12000, 11025, 8000,  7350,  0,     0,     0};
} // namespace

// --- AVI ------------------------------------------------------------------------------------------

bool AviH264Reader::ReadHeader() {
    // The stream header of the (only) stream names the picture clock; "movi" starts the pictures.
    size_t movi = std::string::npos;
    for (size_t at = Find(buffer_, "movi"); at != std::string::npos; at = Find(buffer_, "movi", at + 1))
        if (at >= 8 && Is(buffer_.data() + at - 8, "LIST")) { movi = at; break; }
    if (movi == std::string::npos) return false;
    for (size_t at = Find(buffer_, "strh"); at != std::string::npos && at < movi; at = Find(buffer_, "strh", at + 1)) {
        if (at + 36 > buffer_.size() || !Is(buffer_.data() + at + 8, "vids")) continue;
        const uint32_t scale = Le32(buffer_.data() + at + 28);
        const uint32_t rate = Le32(buffer_.data() + at + 32);
        if (scale > 0 && rate > 0) { scale_ = scale; rate_ = rate; }
        break;
    }
    buffer_.erase(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(movi + 4));
    inMovi_ = true;
    return true;
}

// Past an index of unknown length: the file goes on at its next "RIFF....AVIX" block.
bool AviH264Reader::Resync() {
    for (size_t at = Find(buffer_, "AVIX"); at != std::string::npos; at = Find(buffer_, "AVIX", at + 1)) {
        if (at < 8 || !Is(buffer_.data() + at - 8, "RIFF")) continue;
        buffer_.erase(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(at - 8));
        lost_ = false;
        return true;
    }
    if (buffer_.size() > 16)
        buffer_.erase(buffer_.begin(), buffer_.end() - 16);
    return false;
}

void AviH264Reader::Append(const uint8_t* data, size_t size, std::vector<VideoUnit>& out) {
    buffer_.insert(buffer_.end(), data, data + size);
    if (!inMovi_ && !ReadHeader()) return;
    size_t at = 0;
    while (true) {
        if (lost_) {
            buffer_.erase(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(at));
            at = 0;
            if (!Resync()) return;
        }
        if (buffer_.size() - at < 8) break;
        const uint8_t* head = buffer_.data() + at;
        if (Is(head, "RIFF") || Is(head, "LIST")) {          // a container: step inside it
            if (buffer_.size() - at < 12) break;
            at += 12;
            continue;
        }
        const uint32_t length = Le32(head + 4);
        if (length == kUnwritten || length > kMaxChunk) {
            at += 4;
            lost_ = true;
            continue;
        }
        const size_t whole = 8 + static_cast<size_t>(length) + (length & 1u);
        if (buffer_.size() - at < whole) break;
        if (head[2] == 'd' && (head[3] == 'c' || head[3] == 'b') && head[0] >= '0' && head[0] <= '9') {
            if (length > 0) {
                VideoUnit unit;
                unit.data.assign(head + 8, head + 8 + length);
                unit.ptsMs = static_cast<double>(chunkIndex_) * 1000.0 * scale_ / rate_;
                out.push_back(std::move(unit));
            }
            ++chunkIndex_;
        }
        at += whole;
    }
    buffer_.erase(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(at));
}

// --- ADTS -----------------------------------------------------------------------------------------

void AdtsReader::Append(const uint8_t* data, size_t size, std::vector<AudioUnit>& out) {
    buffer_.insert(buffer_.end(), data, data + size);
    size_t at = 0;
    while (buffer_.size() - at >= 7) {
        const uint8_t* h = buffer_.data() + at;
        if (h[0] != 0xFF || (h[1] & 0xF6) != 0xF0) { ++at; continue; }
        const size_t header = (h[1] & 1) ? 7 : 9;
        const size_t length = (static_cast<size_t>(h[3] & 3) << 11) | (static_cast<size_t>(h[4]) << 3) | (h[5] >> 5);
        const int rateIndex = (h[2] >> 2) & 0x0F;
        if (length <= header || kAdtsRates[rateIndex] == 0) { ++at; continue; }
        if (buffer_.size() - at < length) break;
        if (config_.empty()) {
            const int objectType = (h[2] >> 6) + 1;
            const int channels = ((h[2] & 1) << 2) | (h[3] >> 6);
            const int config = (objectType << 11) | (rateIndex << 7) | (channels << 3);
            config_ = {static_cast<uint8_t>(config >> 8), static_cast<uint8_t>(config & 0xFF)};
            sampleRate_ = kAdtsRates[rateIndex];
        }
        AudioUnit unit;
        unit.data.assign(h + header, h + length);
        unit.index = frames_++;
        out.push_back(std::move(unit));
        at += length;
    }
    buffer_.erase(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(at));
}

// --- H.264 ----------------------------------------------------------------------------------------

std::vector<std::pair<const uint8_t*, size_t>> SplitAnnexB(const uint8_t* data, size_t size) {
    std::vector<std::pair<const uint8_t*, size_t>> units;
    size_t begin = 0;
    bool open = false;
    const auto close = [&](size_t end) {
        while (end > begin && data[end - 1] == 0) --end;     // the zeros that lead the next start code
        if (open && end > begin) units.emplace_back(data + begin, end - begin);
    };
    for (size_t i = 0; i + 3 <= size;) {
        if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1) {
            close(i);
            begin = i + 3;
            open = true;
            i += 3;
        } else {
            ++i;
        }
    }
    close(size);
    return units;
}

AvcAccessUnit ToAvcc(const uint8_t* annexB, size_t size) {
    AvcAccessUnit au;
    for (const auto& [nal, length] : SplitAnnexB(annexB, size)) {
        const int type = nal[0] & 0x1F;
        if (type == 9) continue;                                        // access unit delimiter: FLV has its own framing
        if (type == 7) { au.sps.assign(nal, nal + length); continue; }
        if (type == 8) { au.pps.assign(nal, nal + length); continue; }
        if (type == 5) au.keyframe = true;
        for (int shift = 24; shift >= 0; shift -= 8)
            au.avcc.push_back(static_cast<uint8_t>(length >> shift));
        au.avcc.insert(au.avcc.end(), nal, nal + length);
    }
    return au;
}

// --- FLV tags -------------------------------------------------------------------------------------

Bytes AvcSequenceHeaderTag(const Bytes& sps, const Bytes& pps) {
    if (sps.size() < 4 || pps.empty()) return {};
    Bytes tag{0x17, 0x00, 0x00, 0x00, 0x00,                             // keyframe, AVC, sequence header
              0x01, sps[1], sps[2], sps[3], 0xFF, 0xE1};               // 4-byte lengths, one SPS
    tag.push_back(static_cast<uint8_t>(sps.size() >> 8));
    tag.push_back(static_cast<uint8_t>(sps.size()));
    tag.insert(tag.end(), sps.begin(), sps.end());
    tag.push_back(0x01);
    tag.push_back(static_cast<uint8_t>(pps.size() >> 8));
    tag.push_back(static_cast<uint8_t>(pps.size()));
    tag.insert(tag.end(), pps.begin(), pps.end());
    return tag;
}

Bytes AvcFrameTag(const Bytes& avcc, bool keyframe) {
    Bytes tag{static_cast<uint8_t>(keyframe ? 0x17 : 0x27), 0x01, 0x00, 0x00, 0x00};
    tag.insert(tag.end(), avcc.begin(), avcc.end());
    return tag;
}

Bytes AacSequenceHeaderTag(const Bytes& config) {
    Bytes tag{0xAF, 0x00};
    tag.insert(tag.end(), config.begin(), config.end());
    return tag;
}

Bytes AacFrameTag(const Bytes& aac) {
    Bytes tag{0xAF, 0x01};
    tag.insert(tag.end(), aac.begin(), aac.end());
    return tag;
}

// --- the sound's timeline -------------------------------------------------------------------------

std::vector<float> AudioLine::Place(const float* samples, size_t frames, double atMs) {
    // Small differences are the ordinary jitter of block timestamps; only a real gap or overlap is corrected.
    const int64_t slack = static_cast<int64_t>(rate_ / 20);              // 50 ms
    const int64_t wanted = std::llround(std::max(0.0, atMs) * rate_ / 1000.0);
    const int64_t offset = wanted - static_cast<int64_t>(frames_);
    std::vector<float> out;
    size_t skip = 0;
    if (offset > slack) {
        const size_t gap = static_cast<size_t>(std::min<int64_t>(offset, static_cast<int64_t>(rate_) * 5));
        out.assign(gap * channels_, 0.0f);
    } else if (offset < -slack) {
        skip = static_cast<size_t>(std::min<int64_t>(-offset, static_cast<int64_t>(frames)));
    }
    if (samples && skip < frames)
        out.insert(out.end(), samples + skip * channels_, samples + frames * channels_);
    frames_ += out.size() / channels_;
    return out;
}

std::vector<float> AudioLine::FillTo(double ms) {
    const int64_t wanted = std::llround(std::max(0.0, ms) * rate_ / 1000.0);
    if (wanted <= static_cast<int64_t>(frames_)) return {};
    const size_t gap = static_cast<size_t>(std::min<int64_t>(wanted - static_cast<int64_t>(frames_),
                                                             static_cast<int64_t>(rate_) * 5));
    frames_ += gap;
    return std::vector<float>(gap * channels_, 0.0f);
}

} // namespace bps::streaming
