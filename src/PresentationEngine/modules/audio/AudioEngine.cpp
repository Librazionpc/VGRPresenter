#include "modules/audio/AudioEngine.hpp"

#include "core/logging/Logger.hpp"
#include "modules/audio/SourceSound.hpp"
#include "modules/production/ProductionEngine.hpp"
#include "platform/PlatformAccessor.hpp"

#include <algorithm>
#include <cctype>
#include <exception>
#include <optional>
#include <string>

namespace bps::audio {
namespace {
constexpr const char *kModule = "AudioEngine";
// How often the control thread looks at the graph for source/device changes.
constexpr auto kReconcileInterval = std::chrono::milliseconds(250);
// How long an unresolved device name waits before the roster is read again.
constexpr auto kRosterRetry = std::chrono::seconds(2);

std::string Normalize(std::string_view text)
{
    size_t first = 0;
    size_t last = text.size();
    while (first < last && std::isspace(static_cast<unsigned char>(text[first])))
        ++first;
    while (last > first && std::isspace(static_cast<unsigned char>(text[last - 1])))
        --last;
    std::string out(text.substr(first, last - first));
    std::transform(out.begin(), out.end(), out.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return out;
}

std::optional<uint32_t> ResolveDevice(const std::vector<platform::AudioDeviceInfo> &roster,
                                      std::string_view name, bool input)
{
    const std::string want = Normalize(name);
    if (want.empty())
        return std::nullopt;
    for (const auto &dev : roster) {
        if (dev.isInput != input || Normalize(dev.name) != want)
            continue;
        uint32_t number = 0;
        const std::string_view prefix = input ? "wavein:" : "waveout:";
        if (dev.id.rfind(prefix, 0) == 0) {
            try {
                number = static_cast<uint32_t>(std::stoul(dev.id.substr(prefix.size())));
            } catch (const std::exception &) {
                return std::nullopt;
            }
        } else {
            number = platform::IAudio::StableDeviceNumber(dev.id);
            for (const auto &other : roster) {
                if (other.isInput != input || other.id == dev.id) continue;
                if (platform::IAudio::StableDeviceNumber(other.id) == number)
                    return std::nullopt;
            }
        }
        return number;
    }
    return std::nullopt;
}

bool BusPlaysOnAnEndpoint(const production::GraphSnapshot &snap, const std::string &busId,
                          const std::set<std::string> &endpoints)
{
    if (endpoints.empty())
        return false;
    // Where the bus is routed BY ITS KIND (an audio bus by its sound wires, a video bus by its picture wires) —
    // the mixer's own rule, so a source is opened exactly when the mix would play it.
    for (const std::string &to : production::SoundTargetsOf(snap, busId))
        if (endpoints.count(to) != 0)
            return true;
    return false;
}
} // namespace

AudioEngine &AudioEngine::Instance()
{
    static AudioEngine instance;
    return instance;
}

Result<void> AudioEngine::Initialize()
{
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    initialized_ = true;
    return Ok();
}

Result<void> AudioEngine::Start()
{
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        if (!initialized_)
            return Error::Make(Err::InvalidState, kModule, "Initialize() first");
        if (programPlaying_.load())
            return Ok();
        if (starting_ || stopping_)
            return Error::Make(Err::InvalidState, kModule, "lifecycle operation already in progress");
        starting_ = true;
    }

    auto &audio = platform::PlatformAccessor::Get().Audio();
    EnsureSpeakersOutput();
    mixer_.Attach(&production::ProductionEngine::Instance().Graph());
    mixer_.AttachTaps(&audio);
    bool deviceOpen = false;
    const bool speakersOn = SpeakersAudible();
    // The device the Speakers settings name, if it is connected; otherwise the default
    // (the control thread says so, and moves over when the device comes back).
    uint32_t chosen = UINT32_MAX;
    const std::string chosenName = speakersOn ? SpeakerDeviceName() : std::string();
    if (!chosenName.empty())
        chosen = ResolveDevice(audio.Enumerate(), chosenName, false).value_or(UINT32_MAX);
    {
        const std::lock_guard<std::mutex> device(deviceMutex_);
        if (speakersOn) {
            auto started = OpenSpeakerDevice(chosen);   // lock-ok: deviceMutex_ only orders this open/close against the software clock; taken by the engine's own threads (control, Start/Stop), never the interface thread
            if (started.ok()) {
                speakerOpen_ = chosen;
                Logger::Instance().Info(chosen == UINT32_MAX
                    ? std::string("playout started on the default output device")
                    : "playout started on '" + chosenName + "'", kModule);
                deviceOpen = true;
            } else {
                // No output device: the mix still runs, on a software clock that keeps real
                // time, so a recording of the program still gets its audio. The reason is logged.
                Logger::Instance().Warning("no output device (" + started.error().message +
                                               "); the mix runs on a software clock", kModule);
            }
        } else {
            Logger::Instance().Info("the Speakers output is off: no playback device is opened; "
                                    "the mix runs on a software clock", kModule);
        }
        running_.store(true);
        programPlaying_.store(true);
        if (!deviceOpen) {
            softClockOn_.store(true);
            softClockStop_.store(false);
            softClock_ = QtThread([this] { SoftClockLoop(); });
        }
    }
    {
        const std::lock_guard<std::mutex> lock(lifecycleMutex_);
        if (!control_.joinable()) {
            control_ = QtThread([this] { ControlLoop(); });   // (it records controlId_ itself, first thing)
        }
    }
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        starting_ = false;
    }
    return Ok();
}

Result<void> AudioEngine::Stop()
{
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        if (!running_.load())
            return starting_ ? Result<void>(Error::Make(
                                   Err::InvalidState, kModule,
                                   "cannot stop while start is in progress")) : Ok();
        if (stopping_)
            return Error::Make(Err::InvalidState, kModule, "stop already in progress");
        stopping_ = true;
        programPlaying_.store(false);
    }
    wake_.notify_all();

    // 1. THE PROGRAM COMES OFF THE AIR. Its render thread joins inside
    {
        const std::lock_guard<std::mutex> device(deviceMutex_);
        if (softClock_.joinable())
            softClock_.join();
        (void)platform::PlatformAccessor::Get().Audio().StopRender();   // lock-ok: deviceMutex_ only orders this close against the control thread's open/close (engine threads only)
    }

    // 2. IS ANYTHING ELSE STILL PLAYING? An output with an endpoint of its own is
    bool outputsPlaying = false;
    {
        const std::lock_guard<std::mutex> lock(outputAudioMutex_);
        outputsPlaying = !outputStreams_.empty();
    }
    if (outputsPlaying) {
        Logger::Instance().Info(
            "playout stopped; the outputs on their own endpoints keep playing", kModule);
        {
            std::lock_guard<std::mutex> lock(lifecycleMutex_);
            stopping_ = false;
        }
        return Ok();
    }

    // 3. NOTHING LEFT TO HEAR: the whole engine comes down. Every render thread is
    //    stopped before the mixer is released, so nothing reads the mixer (or a
    //    tap) while the graph is let go.
    running_.store(false);
    wake_.notify_all();
    if (control_.joinable())
        control_.join();
    StopAllOutputAudio();
    ReleaseAll();
    mixer_.Attach(nullptr);
    Logger::Instance().Info("playout stopped", kModule);
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        controlId_ = std::thread::id{};
        stopping_ = false;
    }
    return Ok();
}

void AudioEngine::EnsureSpeakersOutput()
{
    auto &graph = production::ProductionEngine::Instance().Graph();
    if (graph.HasNode(production::kSpeakersOutputId))
        return;   // an existing speaker output keeps whatever wiring the user made

    production::OutputConfig config;
    config.caps.supportsVideo = false;
    config.caps.supportsAudio = true;
    auto added = graph.AddOutput(production::kSpeakersOutputId, "Speakers",
                                 production::SignalType::Audio, config);
    if (!added.ok()) {
        Logger::Instance().Warning("could not create the speaker output: " + added.error().message,
                                   kModule);
        return;
    }
    // Created UNWIRED. It used to patch every existing audio bus into the speakers, so a mic
    // bus the user had only made was already playing (and capturing) the moment the app
    // started. A bus reaches the speakers only when the user connects it in Routing.
}

void AudioEngine::SetSourceDevice(const std::string &sourceId, const std::string &deviceName)
{
    std::lock_guard<std::mutex> lock(namesMutex_);
    if (deviceName.empty())
        deviceNames_.erase(sourceId);
    else
        deviceNames_[sourceId] = deviceName;
}

void AudioEngine::SoftClockLoop()
{
    // 10 ms of stereo 48 kHz per chunk. The mix is rendered up to the wall-clock time,
    // so the sample clock keeps real time even though no device paces it.
    constexpr uint32_t kRate = 48000;
    constexpr uint32_t kChannels = 2;
    constexpr uint32_t kChunk = 480;
    std::vector<float> chunk(static_cast<size_t>(kChunk) * kChannels);
    const auto origin = std::chrono::steady_clock::now();
    uint64_t rendered = 0;
    // No device listens to this clock, so audio it fell behind on is never owed: at most this much is caught up
    // (a starved CPU, a paused PC), the rest is skipped. Without the cap, a mix slower than real time on a busy
    // machine grew its backlog faster than it drained it, and the catch-up loop below — which did not look at
    // the stop flag — held Stop()'s join for as long as the backlog lasted: quit took 4.9 s, then 13 s, then
    // never ended (the quit self-test: `AudioEngine.Shutdown() ...` and nothing after it).
    constexpr uint64_t kMaxCatchUp = kRate / 5;   // 200 ms
    const auto stopRequested = [this] { return !programPlaying_.load() || softClockStop_.load(); };
    while (!stopRequested()) {
        const double elapsed = std::chrono::duration<double>(std::chrono::steady_clock::now() - origin).count();
        const auto due = static_cast<uint64_t>(elapsed * kRate);
        if (due > rendered + kMaxCatchUp)
            rendered = due - kMaxCatchUp;
        while (rendered + kChunk <= due && !stopRequested()) {
            mixer_.Render(chunk.data(), kChunk, kChannels, kRate);
            rendered += kChunk;
        }
        std::unique_lock<std::mutex> lock(wakeMutex_);
        wake_.wait_for(lock, std::chrono::milliseconds(5),
                       [this] { return !programPlaying_.load() || softClockStop_.load(); });
    }
    softClockOn_.store(false);
}

bool AudioEngine::SpeakersAudible() const
{
    const auto snap = production::ProductionEngine::Instance().Graph().PublishedSnapshot();
    if (!snap)
        return false;
    const auto speakers = snap->nodes.find(production::kSpeakersOutputId);
    return speakers != snap->nodes.end() && speakers->second.enabled;
}

std::optional<uint32_t> AudioEngine::SpeakerEndpoint() const
{
    if (!SpeakersAudible() || !platform::PlatformAccessor::Installed())
        return std::nullopt;
    const auto roster = platform::PlatformAccessor::Get().Audio().Enumerate();
    if (const std::string name = SpeakerDeviceName(); !name.empty())
        if (const auto chosen = ResolveDevice(roster, name, false))
            return chosen;
    // Nothing chosen, or the chosen one is unplugged: the Speakers play on the system's default.
    for (const auto &device : roster)
        if (!device.isInput && device.isDefault)
            return ResolveDevice(roster, device.name, false);
    return std::nullopt;
}

Result<void> AudioEngine::OpenSpeakerDevice(uint32_t device)
{
    return platform::PlatformAccessor::Get().Audio().StartRender(
        [this](float *frames, uint32_t count, uint32_t channels, uint32_t rateHz) {
            return mixer_.Render(frames, count, channels, rateHz);
        }, device);
}

std::string AudioEngine::SpeakerDeviceName() const
{
    const auto snap = production::ProductionEngine::Instance().Graph().PublishedSnapshot();
    if (!snap)
        return {};
    const auto speakers = snap->nodes.find(production::kSpeakersOutputId);
    if (speakers == snap->nodes.end())
        return {};
    const auto device = speakers->second.meta.find(production::kSpeakerDeviceMeta);
    return device == speakers->second.meta.end() ? std::string() : device->second;
}

uint32_t AudioEngine::FollowSpeakerChoice()
{
    const std::string name = SpeakerDeviceName();
    const bool changed = name != speakerName_;
    const auto now = std::chrono::steady_clock::now();
    if (name.empty()) {
        speakerName_.clear();
        speakerChosen_ = UINT32_MAX;
        return speakerChosen_;
    }
    if (!changed && now < nextSpeakerCheck_)
        return speakerChosen_;
    nextSpeakerCheck_ = now + kRosterRetry;
    auto &audio = platform::PlatformAccessor::Get().Audio();
    const std::string fingerprint = audio.Fingerprint();
    if (!changed && fingerprint == speakerFingerprint_)
        return speakerChosen_;
    speakerFingerprint_ = fingerprint;
    speakerName_ = name;
    const auto found = ResolveDevice(audio.Enumerate(), name, false);
    if (!found && (changed || speakerChosen_ != UINT32_MAX))
        Logger::Instance().Warning("the speaker device '" + name
                                       + "' is not connected; playing on the default output", kModule);
    speakerChosen_ = found.value_or(UINT32_MAX);
    return speakerChosen_;
}

void AudioEngine::SyncSpeakerDevice()
{
    if (!programPlaying_.load())
        return;
    const bool want = SpeakersAudible();
    const uint32_t target = want ? FollowSpeakerChoice() : UINT32_MAX;
    const std::string targetName = target == UINT32_MAX
        ? std::string("the default output device") : "'" + speakerName_ + "'";
    const std::lock_guard<std::mutex> device(deviceMutex_);
    if (!programPlaying_.load())
        return;                          // Stop() took the program off the air first
    const bool haveDevice = !softClockOn_.load();
    const bool move = want && haveDevice && target != speakerOpen_;
    if (want == haveDevice && !move)
        return;
    if (want) {
        if (move) {
            // Another device was picked: close the one that is playing first.
            (void)platform::PlatformAccessor::Get().Audio().StopRender();   // lock-ok: deviceMutex_ only orders this close against Stop()'s (engine threads only)
        } else {
            // Speakers switched on: the software clock hands over to the playback device.
            softClockStop_.store(true);
            wake_.notify_all();
            if (softClock_.joinable())
                softClock_.join();
            softClockStop_.store(false);
        }
        if (OpenSpeakerDevice(target).ok()) {   // lock-ok: deviceMutex_ only orders this open against Stop()'s close and the software clock (engine threads only)
            speakerOpen_ = target;
            Logger::Instance().Info("the Speakers output is on: playout moved to " + targetName,
                                    kModule);
            return;
        }
        Logger::Instance().Warning("the Speakers output is on but no output device opened; "
                                   "the mix stays on its software clock", kModule);
        softClockOn_.store(true);
        softClock_ = QtThread([this] { SoftClockLoop(); });
        return;
    }
    // Speakers switched off: give the playback device back and keep the mix on its own clock.
    (void)platform::PlatformAccessor::Get().Audio().StopRender();   // lock-ok: deviceMutex_ only orders this close against Stop()'s (engine threads only)
    softClockOn_.store(true);
    softClockStop_.store(false);
    softClock_ = QtThread([this] { SoftClockLoop(); });
    Logger::Instance().Info("the Speakers output is off: the playback device was released; "
                            "the mix runs on a software clock", kModule);
}

Result<void> AudioEngine::Shutdown()
{
    auto stopped = Stop();
    if (!stopped.ok()) return stopped;
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        if (starting_ || stopping_)
            return Error::Make(Err::InvalidState, kModule, "lifecycle operation already in progress");
        stopping_ = true;
        programPlaying_.store(false);
    }
    running_.store(false);
    wake_.notify_all();
    if (control_.joinable())
        control_.join();
    {
        const std::lock_guard<std::mutex> device(deviceMutex_);
        if (softClock_.joinable())
            softClock_.join();
    }
    if (platform::PlatformAccessor::Installed())
        (void)platform::PlatformAccessor::Get().Audio().StopRender();
    StopAllOutputAudio();
    ReleaseAll();
    mixer_.Attach(nullptr);
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        controlId_ = std::thread::id{};
        stopping_ = false;
        initialized_ = false;
    }
    return stopped;
}

bool AudioEngine::Playing() const
{
    return platform::PlatformAccessor::Get().Audio().Rendering();
}

Result<void> AudioEngine::StartOutputAudio(const std::string &outputNodeId, uint32_t deviceId)
{
    if (outputNodeId.empty())
        return Error::Make(Err::InvalidArgument, kModule,
                           "an output node id is required to play an output's audio");

    uint64_t streamId = 0;
    {
        const std::lock_guard<std::mutex> lock(outputAudioMutex_);
        const auto it = outputStreams_.find(outputNodeId);
        if (it != outputStreams_.end()) {
            // Already playing there: the routing re-ran, not a new stream.
            if (outputDevices_[outputNodeId] == deviceId)
                return Ok();
            // A different device: the SAME stream id replaces the old client in the
            // PAL, which joins the previous thread before reopening.
            streamId = it->second;
        } else {
            streamId = nextOutputStreamId_++;
            outputStreams_[outputNodeId] = streamId;
        }
        outputDevices_[outputNodeId] = deviceId;
    }

    // The callback runs on that device's own WASAPI thread; the mixer serialises it
    // against the program render, and renders at THIS device's rate.
    const std::string node = outputNodeId;
    auto started = platform::PlatformAccessor::Get().Audio().StartRenderStream(
        streamId,
        [this, node](float *frames, uint32_t count, uint32_t channels, uint32_t rateHz) {
            return mixer_.RenderOutput(node, frames, count, channels, rateHz);
        },
        deviceId);
    if (!started.ok()) {
        const std::lock_guard<std::mutex> lock(outputAudioMutex_);
        outputStreams_.erase(outputNodeId);
        outputDevices_.erase(outputNodeId);
        Logger::Instance().Warning("output '" + outputNodeId +
                                       "' cannot play on its audio endpoint: " +
                                       started.error().message,
                                   kModule);
        return started;
    }
    Logger::Instance().Info("output '" + outputNodeId +
                                "' plays on its own audio endpoint (stream " +
                                std::to_string(streamId) + ")",
                            kModule);
    return Ok();
}

void AudioEngine::StopOutputAudio(const std::string &outputNodeId)
{
    uint64_t streamId = 0;
    {
        const std::lock_guard<std::mutex> lock(outputAudioMutex_);
        const auto it = outputStreams_.find(outputNodeId);
        if (it == outputStreams_.end())
            return;
        streamId = it->second;
        outputStreams_.erase(it);
        outputDevices_.erase(outputNodeId);
    }
    (void)platform::PlatformAccessor::Get().Audio().StopRenderStream(streamId);
    Logger::Instance().Info("output '" + outputNodeId + "' no longer plays on its own endpoint",
                            kModule);
    // It may have been the last thing keeping the engine up with the program off
    // the air (see Stop): the capture behind it has nobody left to play for.
    MaybeFinishStop();
}

void AudioEngine::StopAllOutputAudio()
{
    std::vector<uint64_t> ids;
    {
        const std::lock_guard<std::mutex> lock(outputAudioMutex_);
        for (const auto &entry : outputStreams_)
            ids.push_back(entry.second);
        outputStreams_.clear();
        outputDevices_.clear();
    }
    auto &audio = platform::PlatformAccessor::Get().Audio();
    for (const uint64_t id : ids)
        (void)audio.StopRenderStream(id);
}

void AudioEngine::MaybeFinishStop()
{
    {
        const std::lock_guard<std::mutex> lock(outputAudioMutex_);
        if (!outputStreams_.empty())
            return;   // another output still plays out of this engine
    }
    if (programPlaying_.load())
        return;       // the program is playing: this is not the stopped state at all
    {
        const std::lock_guard<std::mutex> lock(lifecycleMutex_);
        if (!running_.load() || starting_ || stopping_)
            return;   // a Stop()/Start() owns the teardown, or it already ran
        if (controlId_ == std::this_thread::get_id())
            return;   // defensive: the control thread never closes a stream here
        stopping_ = true;
    }
    running_.store(false);
    wake_.notify_all();
    if (control_.joinable())
        control_.join();
    const bool hadBindings = !boundDevice_.empty();   // the control thread is joined
    ReleaseAll();
    mixer_.Attach(nullptr);
    if (hadBindings)
        Logger::Instance().Info("no output is playing; capture released", kModule);
    {
        const std::lock_guard<std::mutex> lock(lifecycleMutex_);
        controlId_ = std::thread::id{};
        stopping_ = false;
    }
}

bool AudioEngine::OutputAudioRunning(const std::string &outputNodeId) const
{
    const std::lock_guard<std::mutex> lock(outputAudioMutex_);
    return outputStreams_.find(outputNodeId) != outputStreams_.end();
}

production::AudioMixer::ProgramLevels AudioEngine::ProgramLevels() const
{
    return mixer_.ProgramLevel();
}

bool AudioEngine::CanFeedBack(std::string_view microphone, std::string_view speaker)
{
    const auto lower = [](std::string_view text) {
        std::string out(text);
        std::transform(out.begin(), out.end(), out.begin(),
                       [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
        return out;
    };
    const std::string mic = lower(microphone);
    const std::string out = lower(speaker);
    const auto has = [](const std::string &text, const char *part) {
        return text.find(part) != std::string::npos;
    };
    // (a combined "Speakers / Headphones" jack counts: it may well be the speakers)
    if (!has(out, "speaker") || has(out, "headset") || has(out, "earphone"))
        return false;
    // A laptop's built-in microphone, whatever it is built on.
    if (has(mic, "microphone array") || has(mic, "built-in") || has(mic, "internal mic")
        || has(mic, "macbook"))
        return true;
    // A microphone on the same on-board sound chip as the speakers. The chip is named in
    // brackets, and some device lists cut the end off.
    const auto chip = [](const std::string &name) {
        const size_t open = name.find('(');
        std::string inside = open == std::string::npos ? std::string() : name.substr(open + 1);
        while (!inside.empty() && inside.back() == ')')
            inside.pop_back();
        return inside;
    };
    const std::string a = chip(mic), b = chip(out);
    const size_t shared = std::min(a.size(), b.size());
    return has(mic, "mic") && shared >= 6 && a.compare(0, shared, b, 0, shared) == 0
        && (has(a, "realtek") || has(a, "high definition") || has(a, "conexant") || has(a, "cirrus"));
}

std::vector<std::string> AudioEngine::DevicesOnSpeakers()
{
    std::vector<std::string> out;
    const auto snap = production::ProductionEngine::Instance().Graph().PublishedSnapshot();
    if (!snap || !programPlaying_.load())
        return out;
    for (const std::string &id : production::AudioMixer::SourcesOnSpeakers(*snap)) {
        std::string label;
        {
            const std::lock_guard<std::mutex> lock(namesMutex_);
            if (const auto named = deviceNames_.find(id); named != deviceNames_.end())
                label = named->second;
        }
        if (label.empty()) {
            const auto node = snap->nodes.find(id);
            if (const auto device = node->second.meta.find("device"); device != node->second.meta.end())
                label = device->second;
        }
        if (!label.empty())
            out.push_back(label);
    }
    return out;
}

void AudioEngine::ControlLoop()
{
    {
        // Who the control thread is, for Shutdown()'s "called from the control thread itself" check. Recorded here
        // rather than by the starter: a QtThread has no std::thread::id to hand back.
        const std::lock_guard<std::mutex> lock(lifecycleMutex_);
        controlId_ = std::this_thread::get_id();
    }
    while (running_.load()) {
        Reconcile();
        std::unique_lock<std::mutex> lock(wakeMutex_);
        wake_.wait_for(lock, kReconcileInterval, [this] { return !running_.load(); });
    }
}

void AudioEngine::Reconcile()
{
    const auto snap = production::ProductionEngine::Instance().Graph().PublishedSnapshot();
    if (!snap)
        return;

    SyncSpeakerDevice();

    // A SOURCE IS CAPTURED ONLY FOR A BUS THAT REACHES SOMETHING THAT IS ACTUALLY PLAYING OR
    // LISTENED TO: an output on its own endpoint, a recording / NDI tap, or the Speakers while
    // the program plays and the Speakers output is on. "The program is playing" used to open every
    // routed source on its own, so the mic opened at launch and on GO LIVE with nothing audible.
    const bool programOn = programPlaying_.load();
    std::set<std::string> endpoints = mixer_.TapTargets();
    {
        const std::lock_guard<std::mutex> lock(outputAudioMutex_);
        for (const auto &entry : outputStreams_)
            endpoints.insert(entry.first);
    }
    if (programOn) {
        const auto speakers = snap->nodes.find(production::kSpeakersOutputId);
        if (speakers != snap->nodes.end() && speakers->second.enabled)
            endpoints.insert(production::kSpeakersOutputId);
    }

    // The sources that reach a bus somebody is playing, each with the device name
    // it asks for.
    std::map<std::string, std::string> wanted;
    // ...and, BY THE SAME RULE, the sources whose sound is a file or a feed (a media / NDI video source): its
    // bus — audio or video — reaches something playing, so its sound is opened and mixed like a microphone's.
    std::map<std::string, std::pair<std::string, std::string>> wantedStreams;   // id → (kind, source)
    for (const auto &[from, tos] : snap->edges) {
        const auto src = snap->nodes.find(from);
        if (src == snap->nodes.end() || src->second.kind != production::NodeKind::Source)
            continue;
        if (const auto soundKind = src->second.meta.find("soundKind");
            soundKind != src->second.meta.end() && SourceSound::HasSound(soundKind->second)) {
            const auto soundSource = src->second.meta.find("soundSource");
            if (soundSource == src->second.meta.end() || soundSource->second.empty())
                continue;
            // A video source is wired to its bus's PICTURE plane ("bus:N#v"); its sound rides that bus's SOUND
            // plane ("bus:N#a", which the mixer sums it into — AudioMixer FeedsForBus). So the test is the
            // microphone's own: is that sound plane switched on and playing somewhere?
            for (const auto &to : tos) {
                const std::string plane = to.ends_with("#v") ? to.substr(0, to.size() - 2) + "#a" : to;
                const auto bus = snap->nodes.find(plane);
                if (bus != snap->nodes.end() && bus->second.kind == production::NodeKind::Bus
                    && bus->second.signalType == production::SignalType::Audio
                    && bus->second.enabled && BusPlaysOnAnEndpoint(*snap, plane, endpoints)) {
                    wantedStreams[from] = { soundKind->second, soundSource->second };
                    break;
                }
            }
            continue;
        }
        if (src->second.signalType != production::SignalType::Audio)
            continue;

        bool reachesBus = false;
        for (const auto &to : tos) {
            const auto bus = snap->nodes.find(to);
            if (bus != snap->nodes.end()
                && bus->second.kind == production::NodeKind::Bus
                && bus->second.signalType == production::SignalType::Audio
                && bus->second.enabled
                && BusPlaysOnAnEndpoint(*snap, to, endpoints)) {
                reachesBus = true;
                break;
            }
        }
        if (!reachesBus)
            continue;

        std::string label;
        {
            std::lock_guard<std::mutex> lock(namesMutex_);
            const auto named = deviceNames_.find(from);
            if (named != deviceNames_.end())
                label = named->second;
        }
        if (label.empty()) {
            const auto device = src->second.meta.find("device");
            if (device != src->second.meta.end())
                label = device->second;
        }
        if (Normalize(label).empty())
            continue;
        wanted[from] = label;
    }

    ReconcileStreams(wantedStreams);

    const auto now = std::chrono::steady_clock::now();
    auto& audio = platform::PlatformAccessor::Get().Audio();
    const std::vector<uint32_t> activeTaps = audio.ActiveInputMeters();

    // Release sources that stopped qualifying, changed device, or lost their
    // capture session. A UI meter and the mixer can share one device tap; if
    // either owner closes it, the next reconciliation reopens it for survivors.
    for (auto it = boundLabel_.begin(); it != boundLabel_.end();) {
        const auto keep = wanted.find(it->first);
        if (keep != wanted.end() && keep->second == it->second) {
            const auto device = boundDevice_.find(it->first);
            if (device != boundDevice_.end()
                && std::find(activeTaps.begin(), activeTaps.end(), device->second) != activeTaps.end()) {
                ++it;
                continue;
            }
        }
        const std::string id = it->first;
        it = boundLabel_.erase(it);
        Unbind(id);
        nextRetry_ = now; // an existing source lost its tap; retry its roster resolution now
    }

    // New sources: resolve the device name and open its capture.
    std::vector<platform::AudioDeviceInfo> roster;
    bool rosterRead = false;
    for (const auto &[id, label] : wanted) {
        if (boundLabel_.count(id) != 0)
            continue;
        if (!rosterRead) {
            if (now < nextRetry_)
                break;
            roster = audio.Enumerate();
            rosterRead = true;
            nextRetry_ = now + kRosterRetry;
        }
        const auto dev = ResolveDevice(roster, label, true);
        if (!dev) {
            Logger::Instance().Warning("no capture device named '" + label
                                           + "' for source " + id, kModule);
            continue;
        }
        auto tap = audio.StartInputMeter(*dev, label);
        if (!tap.ok()) {
            Logger::Instance().Warning("could not open '" + label + "' for source " + id
                                           + ": " + tap.error().message, kModule);
            continue;
        }
        mixer_.BindSourceDevice(id, *dev);
        Logger::Instance().Info("capturing '" + label + "' for source " + id, kModule);
        boundLabel_[id] = label;
        boundDevice_[id] = *dev;
        tapUsers_[*dev].insert(id);
    }
}

void AudioEngine::Unbind(const std::string &sourceId){
    mixer_.UnbindSource(sourceId);
    const auto dev = boundDevice_.find(sourceId);
    if (dev == boundDevice_.end())
        return;
    const uint32_t device = dev->second;
    boundDevice_.erase(dev);

    const auto users = tapUsers_.find(device);
    if (users == tapUsers_.end())
        return;
    users->second.erase(sourceId);
    if (users->second.empty()) {
        tapUsers_.erase(users);
        (void)platform::PlatformAccessor::Get().Audio().StopInputMeter(device);
    }
}

void AudioEngine::ReconcileStreams(const std::map<std::string, std::pair<std::string, std::string>> &wanted)
{
    // Release what stopped qualifying, or now plays something else.
    for (auto it = boundStream_.begin(); it != boundStream_.end();) {
        const auto keep = wanted.find(it->first);
        if (keep != wanted.end() && keep->second.first + '\n' + keep->second.second == it->second.key) {
            ++it;
            continue;
        }
        const std::string id = (it++)->first;
        UnbindStream(id);
    }
    // Open the new ones — through SourceSound, so a row already metered shares the same tap.
    const auto now = std::chrono::steady_clock::now();
    for (const auto &[id, what] : wanted) {
        if (boundStream_.count(id) != 0)
            continue;
        if (const auto retry = streamRetry_.find(id); retry != streamRetry_.end() && now < retry->second)
            continue;
        auto &sound = SourceSound::Instance();
        const auto hold = sound.Reserve(what.first, what.second);
        if (hold.tapId == 0)
            continue;
        std::string why;
        if (hold.mustOpen && !sound.Open(hold.tapId, &why)) {
            Logger::Instance().Warning("could not open the sound of " + what.first + " '" + what.second
                                           + "' for source " + id + ": " + why + " (tried again in 10 s)",
                                       kModule);
            streamRetry_[id] = now + std::chrono::seconds(10);
            continue;
        }
        streamRetry_.erase(id);
        mixer_.BindSourceDevice(id, hold.tapId);
        boundStream_[id] = { what.first + '\n' + what.second, hold.tapId };
        Logger::Instance().Info("mixing the sound of " + what.first + " '" + what.second + "' for source " + id,
                                kModule);
    }
}

void AudioEngine::UnbindStream(const std::string &sourceId)
{
    const auto it = boundStream_.find(sourceId);
    if (it == boundStream_.end())
        return;
    const uint32_t tapId = it->second.tapId;
    boundStream_.erase(it);
    mixer_.UnbindSource(sourceId);
    if (SourceSound::Instance().Release(tapId))
        SourceSound::Instance().Close(tapId);
}

void AudioEngine::ReleaseAll()
{
    std::vector<std::string> ids;
    ids.reserve(boundDevice_.size());
    for (const auto &[id, device] : boundDevice_)
        ids.push_back(id);
    for (const auto &id : ids)
        Unbind(id);
    boundLabel_.clear();
    tapUsers_.clear();
    boundDevice_.clear();
    std::vector<std::string> streams;
    for (const auto &[id, binding] : boundStream_)
        streams.push_back(id);
    for (const auto &id : streams)
        UnbindStream(id);
}
} // namespace bps::audio
