#include "modules/audio/SourceSound.hpp"

#include "core/logging/Logger.hpp"
#include "modules/broadcast/BroadcastEngine.hpp"
#include "platform/IAudio.hpp"
#include "platform/PlatformAccessor.hpp"

namespace bps::audio {
namespace {
constexpr const char *kModule = "SourceSound";
}

SourceSound &SourceSound::Instance()
{
    static SourceSound instance;
    return instance;
}

SourceSound::Hold SourceSound::Reserve(const std::string &kind, const std::string &source)
{
    Hold hold;
    if (!HasSound(kind) || source.empty())
        return hold;
    const std::string key = kind + '\n' + source;
    const std::lock_guard<std::mutex> lock(mutex_);
    if (const auto known = byKey_.find(key); known != byKey_.end()) {
        ++entries_[known->second].holders;
        hold.tapId = known->second;
        return hold;
    }
    const uint32_t id = platform::IAudio::kStreamTapBase + nextTap_++;
    Entry &entry = entries_[id];
    entry.kind = kind;
    entry.source = source;
    entry.holders = 1;
    byKey_[key] = id;
    hold.tapId = id;
    hold.mustOpen = true;
    return hold;
}

bool SourceSound::Open(uint32_t tapId, std::string *why)
{
    std::string kind, source;
    {
        const std::lock_guard<std::mutex> lock(mutex_);
        const auto it = entries_.find(tapId);
        if (it == entries_.end())
            return false;   // released before it was opened
        kind = it->second.kind;
        source = it->second.source;
    }
    const auto fail = [&](const std::string &reason) {
        if (why) *why = reason;
        const std::lock_guard<std::mutex> lock(mutex_);
        if (const auto it = entries_.find(tapId); it != entries_.end()) {
            byKey_.erase(it->second.kind + '\n' + it->second.source);
            entries_.erase(it);
        }
        return false;
    };
    if (!platform::PlatformAccessor::Installed())
        return fail("the platform is not running");
    auto &audio = platform::PlatformAccessor::Get().Audio();
    if (const auto started = audio.StartStreamTap(tapId, source, kind); !started.ok())
        return fail(started.error().message);

    // AN NDI FEED'S SOUND: the tap has no producer of its own (its samples are pushed). An audio-only receiver
    // on the source pushes every block it takes, at the source's own channel count (a mono phone camera stays
    // mono). The picture receiver takes no sound at all.
    if (kind == "ndi") {
        const auto sound = broadcast::BroadcastEngine::Instance().StartNdiAudioReceiver(
            source, [tapId](const float *interleaved, uint32_t channels, uint32_t frames, uint32_t rateHz) {
                if (platform::PlatformAccessor::Installed())
                    (void)platform::PlatformAccessor::Get().Audio().PushStreamTapAudio(
                        tapId, interleaved, channels, frames, rateHz);
            });
        if (!sound.ok()) {
            (void)audio.StopStreamTap(tapId);
            return fail("its sound could not be received: " + sound.error().message);
        }
        const std::lock_guard<std::mutex> lock(mutex_);
        if (const auto it = entries_.find(tapId); it != entries_.end())
            it->second.ndiReceiver = sound.value();
    }
    Logger::Instance().Info("sound open for " + kind + " '" + source + "' (tap " + std::to_string(tapId) + ")",
                            kModule);
    return true;
}

bool SourceSound::Release(uint32_t tapId)
{
    const std::lock_guard<std::mutex> lock(mutex_);
    const auto it = entries_.find(tapId);
    if (it == entries_.end())
        return false;   // never opened, or its open failed: nothing to close
    if (--it->second.holders > 0)
        return false;
    // The last holder: the entry stays (so Close finds the receiver) but no new holder can find it by its key.
    byKey_.erase(it->second.kind + '\n' + it->second.source);
    return true;
}

void SourceSound::Close(uint32_t tapId)
{
    std::string receiver, kind, source;
    {
        const std::lock_guard<std::mutex> lock(mutex_);
        const auto it = entries_.find(tapId);
        if (it == entries_.end())
            return;
        receiver = it->second.ndiReceiver;
        kind = it->second.kind;
        source = it->second.source;
        entries_.erase(it);
    }
    // The receiver first: it pushes into the tap until it is stopped.
    if (!receiver.empty())
        (void)broadcast::BroadcastEngine::Instance().StopNdiAudioReceiver(receiver);
    if (platform::PlatformAccessor::Installed())
        (void)platform::PlatformAccessor::Get().Audio().StopStreamTap(tapId);
    Logger::Instance().Info("sound closed for " + kind + " '" + source + "'", kModule);
}

} // namespace bps::audio
