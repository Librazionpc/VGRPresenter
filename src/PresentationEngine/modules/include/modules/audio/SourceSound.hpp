#pragma once

#include <cstdint>
#include <map>
#include <mutex>
#include <string>

namespace bps::audio {

// THE ONE PLACE A SOURCE'S SOUND IS OPENED — media files and NDI feeds alike (capture devices keep their own
// meter taps). Before this, the interface opened a tap per row for its meters and the mixer had no way to hear
// a video source at all; now both ask here and share ONE tap per source, so what the meter shows is what the
// mix plays.
//
// A source is (kind, source): kind "media" (the tap decodes the file) or "ndi" (an audio-only NDI receiver
// pushes the feed's sound into the tap). The tap id is an IAudio stream tap id, so the mixer binds it with
// AudioMixer::BindSourceDevice exactly like a microphone's device id.
//
// THREADS: Reserve / Release only touch the table (any thread, under a lock that never covers a device call).
// Open / Close make the device calls and must run off the interface thread (they start a decoder or a network
// receiver, and join it on close).
class SourceSound {
public:
    static SourceSound &Instance();

    struct Hold {
        uint32_t tapId = 0;     // 0 = refused (a kind that has no sound, an empty source)
        bool mustOpen = false;  // the first holder opens it (Open), everyone else just reads it
    };
    // Count one more holder of (kind, source). The first one gets mustOpen and calls Open.
    Hold Reserve(const std::string &kind, const std::string &source);
    // Start the tap (and, for NDI, its sound receiver). On failure the entry is dropped: holders read silence
    // and the next Reserve tries again.
    bool Open(uint32_t tapId, std::string *why = nullptr);
    // One holder fewer. True when that was the last: the caller then calls Close (off the interface thread).
    bool Release(uint32_t tapId);
    void Close(uint32_t tapId);

    static bool HasSound(const std::string &kind) { return kind == "media" || kind == "ndi"; }

private:
    SourceSound() = default;
    struct Entry {
        std::string kind;
        std::string source;
        int holders = 0;
        std::string ndiReceiver;   // the NDI sound receiver pushing into the tap ("" until Open)
    };
    std::mutex mutex_;
    std::map<uint32_t, Entry> entries_;
    std::map<std::string, uint32_t> byKey_;   // kind + '\n' + source → tap id
    uint32_t nextTap_ = 0;
};

} // namespace bps::audio
