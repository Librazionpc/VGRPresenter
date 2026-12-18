// Unit tests: Extended Production Engine (docs/specs/27).
// Split so a single phase can run alone:  ./bps_unit_tests production
#include "TestHarness.hpp"

#include "modules/audio/AudioEngine.hpp"
#include "modules/production/ProductionEngine.hpp"
#include "modules/production/ProductionGraph.hpp"
#include "modules/production/AudioDsp.hpp"
#include "modules/production/AudioMixer.hpp"
#include "modules/production/EffectRack.hpp"

#include <algorithm>
#include <cmath>
#include <functional>

namespace pr = bps::production;

namespace {
// Event counters shared by the engine suite.
struct ProdEvents {
    int outputs = 0;
    int scenes = 0;
    int controls = 0;
    int sources = 0;
    int virtuals = 0;
    int emergencies = 0;
    std::vector<Subscription> subs;

    void Wire() {
        subs.push_back(EventBus::Instance().Subscribe<events::OutputChanged>(
            [&](const events::OutputChanged&) { ++outputs; }, 0));
        subs.push_back(EventBus::Instance().Subscribe<events::SceneStateChanged>(
            [&](const events::SceneStateChanged&) { ++scenes; }, 0));
        subs.push_back(EventBus::Instance().Subscribe<events::ControlSignalReceived>(
            [&](const events::ControlSignalReceived&) { ++controls; }, 0));
        subs.push_back(EventBus::Instance().Subscribe<events::SourceFailed>(
            [&](const events::SourceFailed&) { ++sources; }, 0));
        subs.push_back(EventBus::Instance().Subscribe<events::VirtualSourceCreated>(
            [&](const events::VirtualSourceCreated&) { ++virtuals; }, 0));
        subs.push_back(EventBus::Instance().Subscribe<events::ProductionEmergency>(
            [&](const events::ProductionEmergency&) { ++emergencies; }, 0));
    }
    void Unwire() {
        for (auto& s : subs) (void)EventBus::Instance().Unsubscribe(s);
        subs.clear();
    }
};

class StubTapAudio : public bps::platform::IAudio {
public:
    std::vector<bps::platform::AudioDeviceInfo> Enumerate() const override { return {}; }
    Result<bps::platform::AudioDeviceInfo> DefaultOutput() const override
    {
        return Error::Make(Err::NotFound, "Audio", "the stub has no output device");
    }
    Result<bps::platform::AudioDeviceInfo> DefaultInput() const override
    {
        return Error::Make(Err::NotFound, "Audio", "the stub has no input device");
    }
    std::string Fingerprint() const override { return "stub"; }

    // Full-scale on BOTH channels: a hot stereo source.
    bps::platform::IAudio::TapAudio TapFormat(uint32_t) override
    {
        return bps::platform::IAudio::TapAudio{2, 48000};
    }
    size_t ReadTapAudio(uint32_t, float *dst, size_t frames) override
    {
        for (size_t f = 0; f < frames; ++f) {
            dst[f * 2] = 1.0f;
            dst[f * 2 + 1] = 1.0f;
        }
        return frames;
    }
};

constexpr uint32_t kRate = 48000;

// A tap that plays a known signal, the same on both channels, and is drained by reading
// it, like a real one.
class SignalTapAudio final : public StubTapAudio {
public:
    explicit SignalTapAudio(std::function<float(size_t)> signal) : signal_(std::move(signal)) {}
    size_t ReadTapAudio(uint32_t, float *dst, size_t frames) override
    {
        for (size_t f = 0; f < frames; ++f, ++at_)
            dst[f * 2] = dst[f * 2 + 1] = signal_(at_);
        return frames;
    }

private:
    std::function<float(size_t)> signal_;
    size_t at_ = 0;
};

std::function<float(size_t)> Sine(float amplitude, double hz = 1000.0)
{
    return [amplitude, hz](size_t i) {
        return static_cast<float>(amplitude * std::sin(2.0 * 3.14159265358979323846 * hz * i / kRate));
    };
}

std::function<float(size_t)> Impulse(float amplitude)
{
    return [amplitude](size_t i) { return i == 0 ? amplitude : 0.0f; };
}

// One source ("fx") on one bus to the speakers.
void WireFx(pr::ProductionGraph &graph)
{
    CHECK(graph.AddBus("fxbus", "Main", pr::BusRole::Program, pr::SignalType::Audio).ok());
    CHECK(graph.AddSource("fx", "Mic", pr::SignalType::Audio).ok());
    CHECK(graph.Connect("fx", "fxbus", pr::SignalType::Audio).ok());
    pr::OutputConfig speakers;
    speakers.caps.supportsVideo = false;
    CHECK(graph.AddOutput(pr::kSpeakersOutputId, "Speakers", pr::SignalType::Audio, speakers).ok());
    CHECK(graph.Connect("fxbus", pr::kSpeakersOutputId, pr::SignalType::Audio).ok());
    (void)graph.SetVolume("fxbus", pr::VolumeControl{});
}

void SetRack(pr::ProductionGraph &graph, const std::string &node,
             const std::vector<pr::rack::EffectSetting> &settings)
{
    (void)graph.ClearProcessing(node);
    for (const auto &stage : pr::rack::Chain(settings))
        CHECK(graph.AddProcessing(node, stage).ok());
}

// The left channel of `frames` frames of speaker mix, rendered 10 ms at a time.
std::vector<float> Play(pr::ProductionGraph &graph, bps::platform::IAudio &taps, size_t frames)
{
    pr::AudioMixer mixer;
    mixer.Attach(&graph);
    mixer.AttachTaps(&taps);
    mixer.BindSourceDevice("fx", 7);
    mixer.BindSourceDevice("fx2", 7);
    std::vector<float> left;
    std::vector<float> chunk(480 * 2);
    while (left.size() < frames) {
        (void)mixer.Render(chunk.data(), 480, 2, kRate);
        for (size_t f = 0; f < 480; ++f)
            left.push_back(chunk[f * 2]);
    }
    left.resize(frames);
    return left;
}

// Plays `signal` through the rack on an input.
std::vector<float> Rack(const std::vector<pr::rack::EffectSetting> &settings,
                        std::function<float(size_t)> signal, size_t frames = kRate)
{
    pr::ProductionGraph graph;
    WireFx(graph);
    SetRack(graph, "fx", settings);
    SignalTapAudio taps(std::move(signal));
    return Play(graph, taps, frames);
}

float Peak(const std::vector<float> &samples, size_t from = 0, size_t to = SIZE_MAX)
{
    float peak = 0.0f;
    for (size_t i = from; i < std::min(to, samples.size()); ++i)
        peak = std::max(peak, std::fabs(samples[i]));
    return peak;
}

bool Near(float got, float want, float tolerance) { return std::fabs(got - want) <= tolerance; }

float Db(float db) { return std::pow(10.0f, db / 20.0f); }
} // namespace

// ---------------------------------------------------------------------------
// Every tile of the effect rack, from its on-screen value to the sound the mixer makes.
void TestProductionAudioEffects() {
    using S = pr::rack::EffectSetting;
    constexpr size_t kSettled = kRate / 2;

    // Switched off, an effect changes nothing.
    {
        const auto out = Rack({S{"gain", false, 24}, S{"reverb", false, 100}, S{"limiter", false, -24}},
                              Sine(0.25f));
        for (size_t i = 0; i < out.size(); i += 997)
            CHECK(Near(out[i], Sine(0.25f)(i), 1e-5f));
    }

    // Gain: the tile's dB.
    CHECK(Near(Peak(Rack({S{"gain", true, 6}}, Sine(0.25f))), 0.25f * Db(6), 0.002f));
    CHECK(Near(Peak(Rack({S{"gain", true, -24}}, Sine(0.25f))), 0.25f * Db(-24), 0.0005f));

    // Noise gate at -40 dB: hiss below it goes silent, a voice above it passes whole.
    CHECK(Peak(Rack({S{"noiseGate", true, -40}}, Sine(0.002f)), kSettled) < 0.0001f);
    CHECK(Near(Peak(Rack({S{"noiseGate", true, -40}}, Sine(0.25f)), kSettled), 0.25f, 0.002f));

    // Compressor 10:1 over -18 dB: a -6 dB tone comes out at -16.8 dB; a quiet one is left alone;
    // 1:1 does nothing.
    CHECK(Near(Peak(Rack({S{"compressor", true, 10}}, Sine(0.5f)), kSettled),
               Db(-18.0f + 11.98f / 10.0f), 0.006f));
    CHECK(Near(Peak(Rack({S{"compressor", true, 10}}, Sine(0.05f)), kSettled), 0.05f, 0.001f));
    CHECK(Near(Peak(Rack({S{"compressor", true, 1}}, Sine(0.5f)), kSettled), 0.5f, 0.002f));

    // Limiter at -12 dB: not one sample over the ceiling, from the very first.
    {
        const auto out = Rack({S{"limiter", true, -12}}, Sine(0.9f));
        CHECK(Peak(out) <= Db(-12) + 1e-4f);
        CHECK(Peak(out, kSettled) > Db(-12) - 0.01f);
        CHECK(Near(Peak(Rack({S{"limiter", true, -12}}, Sine(0.1f))), 0.1f, 0.001f));
    }

    // Equalizer: flat changes nothing; a band's gain applies at its frequency; a frequency the
    // band count does not use changes nothing.
    {
        const auto eq = [](int bands, int slot, double gain) {
            S setting{"eq", true, static_cast<double>(bands)};
            setting.eqGainsDb[slot] = gain;
            return setting;
        };
        CHECK(Near(Peak(Rack({eq(3, 2, 0)}, Sine(0.1f)), kSettled), 0.1f, 0.001f));
        CHECK(Near(Peak(Rack({eq(3, 2, 12)}, Sine(0.1f)), kSettled), 0.1f * Db(12), 0.004f));
        CHECK(Near(Peak(Rack({eq(3, 2, -12)}, Sine(0.1f)), kSettled), 0.1f * Db(-12), 0.001f));
        CHECK(Near(Peak(Rack({eq(1, 2, 12)}, Sine(0.1f)), kSettled), 0.1f * Db(12), 0.004f));
        CHECK(Near(Peak(Rack({eq(3, 0, 12)}, Sine(0.1f, 80)), kSettled), 0.1f, 0.001f));
        CHECK(Near(Peak(Rack({eq(5, 0, 12)}, Sine(0.1f, 80)), kSettled), 0.1f * Db(12), 0.006f));
        CHECK(Near(Peak(Rack({eq(5, 4, 12)}, Sine(0.1f, 12000)), kSettled), 0.1f * Db(12), 0.02f));
    }

    // Echo 10 ms: the sound, then the same again 480 frames later.
    {
        const auto out = Rack({S{"delay", true, 10}}, Impulse(0.8f), 2000);
        CHECK(Near(out[0], 0.4f, 1e-4f));
        CHECK(Peak(out, 1, 480) == 0.0f);
        CHECK(Near(out[480], 0.4f, 1e-4f));
        CHECK(Peak(out, 481) == 0.0f);
    }

    // Reverb: a tail after the sound has stopped, bigger with more of it, none at 0 %.
    {
        const auto some = Rack({S{"reverb", true, 25}}, Impulse(0.8f), kRate / 4);
        const auto lots = Rack({S{"reverb", true, 100}}, Impulse(0.8f), kRate / 4);
        CHECK(Peak(some, 2000) > 0.0001f);
        CHECK(Peak(lots, 2000) > 3.0f * Peak(some, 2000));
        CHECK(Peak(Rack({S{"reverb", true, 0}}, Impulse(0.8f), kRate / 4), 1) == 0.0f);
    }

    // The limiter is last: nothing the other effects add can get over it.
    {
        const auto out = Rack({S{"limiter", true, -12}, S{"gain", true, 24}, S{"delay", true, 100},
                               S{"reverb", true, 100}}, Sine(0.9f));
        CHECK(Peak(out) <= Db(-12) + 1e-4f);
        const auto chain = pr::rack::Chain({S{"limiter", true, -12}, S{"gain", true, 3},
                                            S{"noiseGate", true, -50}});
        CHECK(chain.size() == 3);
        CHECK(chain.front().kind == pr::ProcessKind::Gate);
        CHECK(chain.back().kind == pr::ProcessKind::Limiter);
    }

    // EVERY LISTENER HEARS ALL OF IT. The program and an extra speaker output play on their own devices and each
    // reads the mic: the tap is drained once, into a feed both read.
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        pr::OutputConfig extra;
        extra.caps.supportsVideo = false;
        CHECK(graph.AddOutput("out:spk2", "Speaker 2", pr::SignalType::Audio, extra).ok());
        CHECK(graph.Connect("fxbus", "out:spk2", pr::SignalType::Audio).ok());
        SignalTapAudio taps(Sine(0.2f, 437));
        pr::AudioMixer mixer;
        mixer.Attach(&graph);
        mixer.AttachTaps(&taps);
        mixer.BindSourceDevice("fx", 7);
        std::vector<float> program(480 * 2), second(480 * 2);
        for (int chunk = 0; chunk < 40; ++chunk) {
            CHECK(mixer.Render(program.data(), 480, 2, kRate));
            CHECK(mixer.RenderOutput("out:spk2", second.data(), 480, 2, kRate));
            const size_t at = static_cast<size_t>(chunk) * 480 + 100;
            CHECK(Near(program[200], Sine(0.2f, 437)(at), 1e-4f));
            CHECK(Near(second[200], Sine(0.2f, 437)(at), 1e-4f));
        }
    }

    // EACH SOURCE ARRIVES AS ITS DESTINATION SETS IT: one on the left, the other on the right and 6 dB down.
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        CHECK(graph.AddSource("fx2", "Second mic", pr::SignalType::Audio).ok());
        CHECK(graph.Connect("fx2", "fxbus", pr::SignalType::Audio).ok());
        pr::SendSettings left, right;
        left.right = false;
        right.left = false;
        right.gainDb = -6.0;
        CHECK(graph.SetSend("fxbus", "fx", left).ok());
        CHECK(graph.SetSend("fxbus", "fx2", right).ok());
        StubTapAudio taps;
        pr::AudioMixer mixer;
        mixer.Attach(&graph);
        mixer.AttachTaps(&taps);
        mixer.BindSourceDevice("fx", 7);
        mixer.BindSourceDevice("fx2", 8);
        std::vector<float> out(480 * 2);
        CHECK(mixer.Render(out.data(), 480, 2, kRate));
        CHECK(Near(out[0], 1.0f, 1e-4f));          // only the first mic on the left
        CHECK(Near(out[1], Db(-6), 1e-4f));        // only the second on the right

        // Its own delay holds one source back and not the other; muted, it is gone.
        left.delayMs = 10;
        right.mute = true;
        CHECK(graph.SetSend("fxbus", "fx", left).ok());
        CHECK(graph.SetSend("fxbus", "fx2", right).ok());
        CHECK(mixer.Render(out.data(), 480, 2, kRate));
        CHECK(out[0] == 0.0f && out[1] == 0.0f);   // 480 frames of delay
        CHECK(mixer.Render(out.data(), 480, 2, kRate));
        CHECK(Near(out[0], 1.0f, 1e-4f) && out[1] == 0.0f);

        // They are saved with the graph.
        const auto saved = graph.Serialize();
        CHECK(saved.ok());
        pr::ProductionGraph reopened;
        CHECK(saved.ok() && reopened.Restore(saved.value()).ok());
        const auto bus = reopened.GetNode("fxbus");
        CHECK(bus.ok() && bus.value().sends.size() == 2);
        if (bus.ok() && bus.value().sends.size() == 2) {
            const pr::SendSettings &first = bus.value().sends.at("fx");
            const pr::SendSettings &second = bus.value().sends.at("fx2");
            CHECK(first.left && !first.right && first.delayMs == 10 && !first.mute);
            CHECK(!second.left && second.right && second.mute && std::abs(second.gainDb + 6.0) < 1e-9);
        }
    }

    // THE SPEAKERS SET EACH BUS THEIR OWN WAY, as it is played: the recording of them is not touched.
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        pr::SendSettings rightOnly;
        rightOnly.left = false;
        CHECK(graph.SetSend(pr::kSpeakersOutputId, "fxbus", rightOnly).ok());
        StubTapAudio taps;
        pr::AudioMixer mixer;
        mixer.Attach(&graph);
        mixer.AttachTaps(&taps);
        mixer.BindSourceDevice("fx", 7);
        float tappedLeft = 0.0f;
        (void)mixer.AddMixTap(pr::kSpeakersOutputId,
            [&tappedLeft](const float *samples, uint32_t, uint32_t, uint32_t, uint64_t) { tappedLeft = samples[0]; });
        std::vector<float> out(480 * 2);
        CHECK(mixer.Render(out.data(), 480, 2, kRate));
        CHECK(out[0] == 0.0f && Near(out[1], 1.0f, 1e-4f));
        CHECK(Near(tappedLeft, 1.0f, 1e-4f));
    }

    // A file wired to a screen with sound plays on that screen's own device, as well as on the speakers.
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        pr::OutputConfig screen;
        CHECK(graph.AddOutput("out:hdmi2", "Hall screen", pr::SignalType::Video, screen).ok());
        CHECK(graph.SetMeta("out:hdmi2", pr::kMediaOutputMeta, "1").ok());
        pr::AudioMixer mixer;
        mixer.Attach(&graph);
        const std::vector<float> file(9600 * 2, 0.5f);
        mixer.PushMedia(file.data(), 9600, kRate);
        std::vector<float> out(480 * 2);
        CHECK(mixer.RenderOutput("out:hdmi2", out.data(), 480, 2, kRate));
        CHECK(Near(out[0], 0.5f, 1e-4f));
        CHECK(mixer.Render(out.data(), 480, 2, kRate) == false);   // and the speakers were not told to take it
    }

    // An input's Delay holds it back by that long.
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        (void)graph.SetMeta("fx", pr::kDelayMeta, "10");
        SignalTapAudio taps(Impulse(0.5f));
        const auto out = Play(graph, taps, 2000);
        CHECK(Peak(out, 0, 480) == 0.0f);
        CHECK(Near(out[480], 0.5f, 1e-4f));
        CHECK(Peak(out, 481) == 0.0f);
    }

    // One source on two buses is read once and both get all of it (a tap is drained by reading).
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        CHECK(graph.AddBus("fxbus2", "Second", pr::BusRole::Custom, pr::SignalType::Audio).ok());
        (void)graph.SetVolume("fxbus2", pr::VolumeControl{});
        CHECK(graph.Connect("fx", "fxbus2", pr::SignalType::Audio).ok());
        CHECK(graph.Connect("fxbus2", pr::kSpeakersOutputId, pr::SignalType::Audio).ok());
        SetRack(graph, "fx", {S{"gain", true, -6}});
        SignalTapAudio taps(Sine(0.2f, 437));
        const auto out = Play(graph, taps, 4800);
        for (size_t i = 0; i < out.size(); i += 101)
            CHECK(Near(out[i], 2.0f * Db(-6) * Sine(0.2f, 437)(i), 1e-4f));
    }

    // Two inputs on one device, each with its own effects, both hear all of it.
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        CHECK(graph.AddSource("fx2", "Mic again", pr::SignalType::Audio).ok());
        CHECK(graph.Connect("fx2", "fxbus", pr::SignalType::Audio).ok());
        SetRack(graph, "fx2", {S{"gain", true, -6}});
        SignalTapAudio taps(Sine(0.2f, 437));
        const auto out = Play(graph, taps, 4800);
        for (size_t i = 0; i < out.size(); i += 101)
            CHECK(Near(out[i], (1.0f + Db(-6)) * Sine(0.2f, 437)(i), 1e-4f));
    }

    // The same rack on the speakers, with their volume and delay.
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        SetRack(graph, pr::kSpeakersOutputId, {S{"gain", true, -6}});
        pr::VolumeControl half;
        half.gainDb = -6.0;
        (void)graph.SetVolume(pr::kSpeakersOutputId, half);
        (void)graph.SetMeta(pr::kSpeakersOutputId, pr::kDelayMeta, "10");
        SignalTapAudio taps(Impulse(0.8f));
        const auto out = Play(graph, taps, 2000);
        CHECK(Peak(out, 0, 480) == 0.0f);
        CHECK(Near(out[480], 0.8f * Db(-12), 1e-4f));
    }

    // An EXTRA SPEAKER OUTPUT plays on its own device and is shaped like the Speakers card: its own volume and
    // delay. An ordinary output with the same wiring is left as mixed.
    {
        const auto playOutput = [](bool speaker) {
            pr::ProductionGraph graph;
            WireFx(graph);
            pr::OutputConfig extra;
            extra.caps.supportsVideo = false;
            CHECK(graph.AddOutput("out:spk2", "Speaker 2", pr::SignalType::Audio, extra).ok());
            CHECK(graph.Connect("fxbus", "out:spk2", pr::SignalType::Audio).ok());
            if (speaker) {
                pr::VolumeControl half;
                half.gainDb = -6.0;
                (void)graph.SetVolume("out:spk2", half);
                (void)graph.SetMeta("out:spk2", pr::kDelayMeta, "10");
                (void)graph.SetMeta("out:spk2", pr::kSpeakerOutputMeta, "1");
            }
            SignalTapAudio taps(Impulse(0.8f));
            pr::AudioMixer mixer;
            mixer.Attach(&graph);
            mixer.AttachTaps(&taps);
            mixer.BindSourceDevice("fx", 7);
            std::vector<float> left;
            std::vector<float> chunk(480 * 2);
            while (left.size() < 2000) {
                (void)mixer.RenderOutput("out:spk2", chunk.data(), 480, 2, kRate);
                for (size_t f = 0; f < 480; ++f)
                    left.push_back(chunk[f * 2]);
            }
            left.resize(2000);
            return left;
        };
        const auto shaped = playOutput(true);
        CHECK(Peak(shaped, 0, 480) == 0.0f);
        CHECK(Near(shaped[480], 0.8f * Db(-6), 1e-4f));
        const auto plain = playOutput(false);
        CHECK(Near(plain[0], 0.8f, 1e-4f));
    }

    // A played file's sound goes through the speakers' settings when they take it from the
    // mix, and untouched into the taps of outputs that carry media. A little is gathered
    // first, and a different rate comes out at the same pitch.
    {
        pr::ProductionGraph graph;
        pr::OutputConfig speakers;
        speakers.caps.supportsVideo = false;
        CHECK(graph.AddOutput(pr::kSpeakersOutputId, "Speakers", pr::SignalType::Audio, speakers).ok());
        SetRack(graph, pr::kSpeakersOutputId, {S{"gain", true, -6}});
        pr::AudioMixer mixer;
        mixer.Attach(&graph);
        float tapped = 0.0f;
        (void)mixer.AddMixTap(pr::kSpeakersOutputId,
            [&tapped](const float *samples, uint32_t frames, uint32_t channels, uint32_t, uint64_t) {
                for (size_t i = 0; i < size_t(frames) * channels; ++i)
                    tapped = std::max(tapped, std::fabs(samples[i]));
            });
        pr::OutputConfig recorded;
        CHECK(graph.AddOutput("out:rec", "Recording", pr::SignalType::Video, recorded).ok());
        CHECK(graph.AddOutput("out:plain", "No media", pr::SignalType::Video, recorded).ok());
        CHECK(graph.SetMeta("out:rec", pr::kMediaOutputMeta, "1").ok());
        CHECK(graph.SetMeta("out:plain", pr::kMediaOutputMeta, "0").ok());
        float inFile = 0.0f, inPlain = 0.0f;
        const auto listen = [](float &peak) {
            return [&peak](const float *samples, uint32_t frames, uint32_t channels, uint32_t, uint64_t) {
                for (size_t i = 0; i < size_t(frames) * channels; ++i)
                    peak = std::max(peak, std::fabs(samples[i]));
            };
        };
        (void)mixer.AddMixTap("out:rec", listen(inFile));
        (void)mixer.AddMixTap("out:plain", listen(inPlain));
        mixer.SetMediaOnSpeakers(true);
        std::vector<float> chunk(480 * 2);
        const std::vector<float> little(960 * 2, 0.5f);   // 20 ms: not yet enough to start on
        mixer.PushMedia(little.data(), 960, kRate);
        (void)mixer.Render(chunk.data(), 480, 2, kRate);
        CHECK(Peak(chunk) == 0.0f);
        CHECK(inFile == 0.0f);
        const std::vector<float> more(4800 * 2, 0.5f);
        mixer.PushMedia(more.data(), 4800, kRate);
        CHECK(mixer.Render(chunk.data(), 480, 2, kRate));
        CHECK(Near(chunk[0], 0.5f * Db(-6), 1e-4f));
        CHECK(Near(chunk[959], 0.5f * Db(-6), 1e-4f));
        CHECK(tapped == 0.0f);                   // the speakers' own tap carries no media
        CHECK(Near(inFile, 0.5f, 1e-4f));        // the recording: untouched by the speakers
        CHECK(inPlain == 0.0f);

        // The player has the speakers to itself: nothing from the mix, the recording still hears.
        mixer.SetMediaOnSpeakers(false);
        inFile = 0.0f;
        (void)mixer.Render(chunk.data(), 480, 2, kRate);
        CHECK(Peak(chunk) == 0.0f);
        CHECK(Near(inFile, 0.5f, 1e-4f));

        // 44.1 kHz in, 48 kHz out: a 441 Hz tone still turns over 441 times a second.
        std::vector<float> tone(22050 * 2);
        for (size_t f = 0; f < 22050; ++f)
            tone[f * 2] = tone[f * 2 + 1] =
                static_cast<float>(0.25 * std::sin(2.0 * 3.14159265358979323846 * 441.0 * f / 44100.0));
        pr::AudioMixer other;
        other.Attach(&graph);
        other.SetMediaOnSpeakers(true);
        other.PushMedia(tone.data(), 22050, 44100);
        std::vector<float> heard;
        for (int i = 0; i < 40; ++i) {
            (void)other.Render(chunk.data(), 480, 2, kRate);
            for (size_t f = 0; f < 480; ++f)
                heard.push_back(chunk[f * 2]);
        }
        int rises = 0;
        for (size_t i = 1; i < heard.size(); ++i)
            rises += heard[i - 1] < 0.0f && heard[i] >= 0.0f;
        CHECK(rises >= 175 && rises <= 177);   // 0.4 s of it
        CHECK(Near(Peak(heard), 0.25f * Db(-6), 0.002f));
    }

    // Which inputs are heard on the speakers, for the whistle warning.
    {
        pr::ProductionGraph graph;
        WireFx(graph);
        const auto heard = [&graph] {
            return pr::AudioMixer::SourcesOnSpeakers(*graph.PublishedSnapshot());
        };
        CHECK(heard() == std::vector<std::string>{"fx"});
        pr::VolumeControl muted;
        muted.mute = true;
        (void)graph.SetVolume("fx", muted);
        CHECK(heard().empty());
        (void)graph.SetVolume("fx", pr::VolumeControl{});
        (void)graph.SetVolume(pr::kSpeakersOutputId, muted);
        CHECK(heard().empty());
    }
    {
        using A = bps::audio::AudioEngine;
        CHECK(A::CanFeedBack("Microphone Array (Realtek(R) Audio)", "Speakers (Realtek(R) Audio)"));
        CHECK(A::CanFeedBack("Microphone (Realtek High Definit", "Speakers (Realtek High Definiti"));
        CHECK(A::CanFeedBack("MacBook Pro Microphone", "MacBook Pro Speakers"));
        CHECK(A::CanFeedBack("Microphone (Realtek(R) Audio)", "Speakers / Headphones (Realtek("));
        CHECK(!A::CanFeedBack("Microphone Array (Realtek(R) Audio)", "Headphones (Realtek(R) Audio)"));
        CHECK(!A::CanFeedBack("Microphone (USB Audio Codec)", "Speakers (USB Audio Codec)"));
        CHECK(!A::CanFeedBack("Microphone (Blue Yeti)", "Speakers (Realtek(R) Audio)"));
    }
}

void TestProductionRoutingPolicy() {
    pr::ProductionGraph g;
    CHECK(g.AddBus("bus:1#a", "Program", pr::BusRole::Custom, pr::SignalType::Audio).ok());
    CHECK(g.AddBus("bus:1#v", "Program", pr::BusRole::Custom, pr::SignalType::Video).ok());
    CHECK(g.SetMeta("bus:1#a", "uiBusType", "both").ok());
    CHECK(g.SetMeta("bus:1#v", "uiBusType", "both").ok());
    CHECK(g.AddBus("bus:2#a", "Audio only", pr::BusRole::Custom, pr::SignalType::Audio).ok());
    CHECK(g.AddBus("bus:2#v", "Audio only", pr::BusRole::Custom, pr::SignalType::Video).ok());
    CHECK(g.SetMeta("bus:2#a", "uiBusType", "audio").ok());
    CHECK(g.SetMeta("bus:2#v", "uiBusType", "audio").ok());
    CHECK(g.AddBus("bus:3#v", "Preview", pr::BusRole::Custom, pr::SignalType::Video).ok());
    CHECK(g.AddSource("vsrc:v1", "Camera", pr::SignalType::Video).ok());
    CHECK(g.AddSource("vsrc:v2", "Media", pr::SignalType::Video).ok());
    CHECK(g.AddSource("asrc:a1", "Mic", pr::SignalType::Audio).ok());

    // TWO video sources into ONE video bus — the reported refusal. The board's
    // drop gate asks CanConnect() first, so both halves have to agree.
    CHECK(g.CanConnect("vsrc:v1", "bus:1#v", pr::SignalType::Video));
    CHECK(g.Connect("vsrc:v1", "bus:1#v", pr::SignalType::Video).ok());
    CHECK(g.CanConnect("vsrc:v2", "bus:1#v", pr::SignalType::Video));
    CHECK(g.Connect("vsrc:v2", "bus:1#v", pr::SignalType::Video).ok());
    CHECK(g.Upstream("bus:1#v").size() == 2);

    // ...and ONE source feeding TWO buses (the fan-out that always worked).
    CHECK(g.CanConnect("vsrc:v1", "bus:3#v", pr::SignalType::Video));
    CHECK(g.Connect("vsrc:v1", "bus:3#v", pr::SignalType::Video).ok());
    CHECK(g.Upstream("bus:3#v").size() == 1);

    // Audio into a bus is untouched by any of this.
    CHECK(g.Connect("asrc:a1", "bus:1#a", pr::SignalType::Audio).ok());
    CHECK(g.Upstream("bus:1#a").size() == 1);

    // The audio-only bus still refuses video, both in the preview answer and
    // in the mutation itself (the UI's promise and the engine's rule agree).
    CHECK(!g.CanConnect("vsrc:v2", "bus:2#v", pr::SignalType::Video));
    CHECK(!g.Connect("vsrc:v2", "bus:2#v", pr::SignalType::Video).ok());
    CHECK(g.Upstream("bus:2#v").empty());

    // A cycle is still refused, and disconnecting one video source leaves the
    // bus's other provider in place.
    CHECK(!g.Connect("bus:1#v", "vsrc:v1", pr::SignalType::Video).ok());
    CHECK(g.Disconnect("vsrc:v1", "bus:1#v").ok());
    CHECK(g.Upstream("bus:1#v").size() == 1);
}

void TestProductionPersistence() {
    pr::ProductionGraph g;

    // Build a representative graph: sources, bus pair, edge, volume, meta.
    CHECK(g.AddSource("cam1", "Camera 1", pr::SignalType::Video).ok());
    CHECK(g.AddSource("ain:0", "Audio Input 1", pr::SignalType::Audio).ok());
    CHECK(g.AddBus("bus:1#a", "Master", pr::BusRole::Custom, pr::SignalType::Audio).ok());
    CHECK(g.AddBus("bus:1#v", "Master", pr::BusRole::Custom, pr::SignalType::Video).ok());
    CHECK(g.Connect("ain:0", "bus:1#a", pr::SignalType::Audio).ok());
    CHECK(g.Connect("cam1", "bus:1#v", pr::SignalType::Video).ok());
    const pr::VolumeControl vol{-12.5, true, false, 0.25, 0.0};
    CHECK(g.SetVolume("bus:1#a", vol).ok());
    CHECK(g.SetMeta("bus:1#a", "uiBusType", "both").ok());
    CHECK(g.SetMeta("bus:1#v", "uiBusType", "both").ok());

    auto doc = g.Serialize();
    CHECK(doc.ok());
    const std::string blob = doc.value().ToString();
    CHECK(blob.find("bus:1#a") != std::string::npos);

    // Round-trip: a fresh graph restores to the same serialized form.
    pr::ProductionGraph g2;
    auto parsed = bps::json::Parse(blob);
    CHECK(parsed.ok());
    CHECK(g2.Restore(parsed.value()).ok());
    auto doc2 = g2.Serialize();
    CHECK(doc2.ok());
    CHECK(doc2.value().ToString() == blob);   // stable round-trip

    // Restored state behaves like the original.
    CHECK(g2.HasNode("bus:1#a") && g2.HasNode("bus:1#v"));
    auto v = g2.Volume("bus:1#a");
    CHECK(v.ok() && v.value().gainDb == vol.gainDb && v.value().mute);
    CHECK(g2.Upstream("bus:1#a").size() == 1);
    CHECK(g2.Upstream("bus:1#v").size() == 1);
    auto node = g2.GetNode("bus:1#a");
    CHECK(node.ok() && node.value().meta.at("uiBusType") == "both");

    // Auto-save: mutations invoke the installed saver.
    int saves = 0;
    g2.InstallSaver([&](bps::json::Value) { ++saves; });
    CHECK(g2.RenameNode("bus:1#a", "Master Rename").ok());
    CHECK(saves == 1);
    CHECK(g2.RemoveNode("bus:1#v").ok());
    CHECK(saves == 2);
}

void TestProductionGraphSavedToDisk() {
    auto& fs = bps::platform::PlatformAccessor::Get().Filesystem();
    const std::string dir = "/tmp/bps_production_durable";
    (void)fs.RemoveAll(dir);

    auto& db = DatabaseManager::Instance();
    CHECK(db.Open(dir + "/kernel.json").ok());

    auto& prod = pr::ProductionEngine::Instance();
    CHECK(prod.Initialize().ok());   // installs the saver on the graph

    // Exactly what BusListModel::createBusRow does: graph primitives, no gate,
    // no facade call — the path that used to leave nothing on disk.
    auto& g = prod.Graph();
    CHECK(g.AddBus("bus:7#a", "Durable", pr::BusRole::Custom, pr::SignalType::Audio).ok());
    CHECK(g.AddBus("bus:7#v", "Durable", pr::BusRole::Custom, pr::SignalType::Video).ok());
    CHECK(g.SetMeta("bus:7#a", "uiBusType", "audio").ok());

    // Deliberately NO Shutdown() and no flush: the deferred write (one task per
    // burst of edits) has to land by itself. Bounded wait, then the assertion.
    const std::string path = dir + "/kernel.json";
    bool onDisk = false;
    for (int i = 0; i < 60 && !onDisk; ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
        auto text = fs.ReadText(path);
        onDisk = text.ok() && text.value().find("bus:7#a") != std::string::npos;
    }
    CHECK(onDisk);
    CHECK(fs.Exists(path));
    // The document is a real database file, not a stray fragment: it carries the
    // collection the engine asked for.
    auto raw = fs.ReadText(path);
    CHECK(raw.ok() && raw.value().find("\"production\"") != std::string::npos);
    CHECK(raw.value().find("bus:7#v") != std::string::npos);

    const size_t idle = TaskScheduler::Instance().ScheduledCount();
    for (int i = 0; i < 20; ++i)
        CHECK(g.SetVolume("bus:7#a", pr::VolumeControl{-3.0, false, false, 0.0, 0.0}).ok());
    std::this_thread::sleep_for(std::chrono::milliseconds(1200));
    auto finalDoc = fs.ReadText(path);
    CHECK(finalDoc.ok() && finalDoc.value().find("-3") != std::string::npos);   // the burst saved
    CHECK(TaskScheduler::Instance().ScheduledCount() <= idle);                  // and drained

    (void)prod.Shutdown();
    (void)db.Open(std::string{});   // detach the test file from the shared store
    (void)fs.RemoveAll(dir);
}

// The app writes this graph from two threads at once: the interface thread connects a source to a bus while the
// engine worker pushes that source's sound settings, each inside its own BeginEdit / CommitEdit. Unguarded, one
// thread's BeginEdit copied into the edit base while the other's CommitEdit was clearing it, and the app died with a
// corrupt heap (0xc0000374) as an NDI input was connected to a bus.
void TestProductionGraphTwoWriters() {
    pr::ProductionGraph g;
    CHECK(g.AddBus("camera", "Camera", pr::BusRole::Program, pr::SignalType::Video).ok());
    CHECK(g.AddSource("ndi", "NDI", pr::SignalType::Video).ok());
    for (int i = 0; i < 48; ++i) {
        const std::string id = "src" + std::to_string(i);
        CHECK(g.AddSource(id, id, pr::SignalType::Video).ok());
        CHECK(g.SetMeta(id, "soundSource", "a value long enough to live on the heap, not inline").ok());
    }

    constexpr int kRounds = 1500;   // unguarded, this dies in about a second
    std::thread settings([&g] {
        for (int i = 0; i < kRounds; ++i) {
            const bool ownsEdit = g.BeginEdit().ok();
            (void)g.SetVolume("ndi", {-3.0, false, false, 0.0, 0.0});
            (void)g.SetMeta("ndi", "soundKind", "ndi");
            (void)g.SetMeta("ndi", "soundSource", "LIBRAZIONPC (DistroAV NDI Output (Main Cam))");
            if (ownsEdit)
                (void)g.CommitEdit();
        }
    });
    for (int i = 0; i < kRounds; ++i) {
        const bool ownsEdit = g.BeginEdit().ok();
        (void)g.Connect("ndi", "camera", pr::SignalType::Video);
        (void)g.Upstream("camera");
        (void)g.Disconnect("ndi", "camera");
        if (ownsEdit)
            (void)g.CommitEdit();
    }
    settings.join();

    CHECK(!g.InEdit());
    CHECK(g.NodeCount() == 50);
    CHECK(g.EdgeCount() == 0);
    CHECK(g.GetNode("ndi").value().meta.at("soundKind") == "ndi");
    CHECK(g.GetNode("src7").value().meta.at("soundSource").size() > 20);
}

void TestProductionGraph() {
    pr::ProductionGraph g;

    // Node creation + auto-generated ids.
    auto s1 = g.AddSource("cam1", "Camera 1", pr::SignalType::Video, {60, 15, 2048, 512});
    CHECK(s1.ok() && s1.value() == "cam1");
    auto s2 = g.AddSource("", "Mic", pr::SignalType::Audio);
    CHECK(s2.ok() && s2.value() == "src1");
    auto b1 = g.AddBus("worship", "Worship", pr::BusRole::Group, pr::SignalType::Audio);
    auto b2 = g.AddBus("pvb", "Program Video", pr::BusRole::Program, pr::SignalType::Video);
    CHECK(b1.ok() && b2.ok());
    CHECK(g.AddBus("worship", "X", pr::BusRole::Group, pr::SignalType::Audio)
              .error().code == Err::Production_AlreadyExists);

    // Routing + cycle rejection + signal mismatch.
    CHECK(g.Connect("cam1", "pvb", pr::SignalType::Video).ok());
    CHECK(g.Connect("src1", "worship", pr::SignalType::Audio).ok());
    CHECK(g.Connect("src1", "pvb", pr::SignalType::Audio).error().code ==
          Err::Production_SignalMismatch);
    auto b3 = g.AddBus("group", "Group", pr::BusRole::Group, pr::SignalType::Audio);
    CHECK(g.Connect("worship", "group", pr::SignalType::Audio).ok());
    CHECK(!g.Connect("group", "src1", pr::SignalType::Audio).ok());
    CHECK(g.Connect("group", "src1", pr::SignalType::Audio).error().code ==
          Err::Production_CircularRoute);
    CHECK(g.WouldCreateCycle("group", "src1"));
    CHECK(!g.WouldCreateCycle("cam1", "pvb"));

    // Topological order respects dependencies (src1 -> worship -> group).
    auto order = g.TopologicalOrder();
    auto pos = [&](const std::string& id) {
        auto it = std::find(order.begin(), order.end(), id);
        return static_cast<size_t>(it - order.begin());
    };
    CHECK(pos("src1") < pos("worship") && pos("worship") < pos("group"));

    // Volume + processing.
    CHECK(g.SetVolume("src1", {-3.0, false, false, 0.0, 0.0}).ok());
    CHECK(g.Volume("src1").value().gainDb == -3.0);
    CHECK(g.AddProcessing("src1", {pr::ProcessKind::Gate, 1.0, {}}).ok());
    CHECK(g.GetNode("src1").value().processing.size() == 1);
    CHECK(g.SetEnabled("src1", false).ok());
    CHECK(!g.GetNode("src1").value().enabled);

    // Outputs are complete signal destinations (video bus + audio bus).
    pr::OutputConfig cfg;
    cfg.priority = pr::OutputPriority::Critical;
    auto out = g.AddOutput("tv", "TV", pr::SignalType::Video, cfg);
    CHECK(out.ok());
    CHECK(!g.AssignOutputBuses("tv", "pvb", "pvb").ok());  // audio must be an audio bus
    CHECK(g.AssignOutputBuses("tv", "pvb", "worship").ok());
    CHECK(g.GetOutputConfig("tv").value().audioBusId == "worship");
    CHECK(g.SetOutputPriority("tv", pr::OutputPriority::High).ok());
    CHECK(g.GetOutputConfig("tv").value().priority == pr::OutputPriority::High);
    CHECK(g.SetOutputFailover("tv", {"nope"}).error().code == Err::Production_OutputNotFound);

    // Bus scenes: apply restores the saved input enablement.
    CHECK(g.SetEnabled("src1", true).ok());
    CHECK(g.SaveBusScene("worship", "sunday").ok());
    CHECK(g.BusSceneNames("worship").size() == 1);
    CHECK(g.SetEnabled("src1", false).ok());
    CHECK(g.ApplyBusScene("worship", "sunday").ok());
    CHECK(g.GetNode("src1").value().enabled);

    // Production snapshot round-trip.
    CHECK(g.AssignOutputBuses("tv", "pvb", "group").ok());
    CHECK(g.SaveSnapshot("pre").ok());
    CHECK(g.SnapshotNames().size() == 1);
    CHECK(g.AssignOutputBuses("tv", "pvb", "worship").ok());
    CHECK(g.RestoreSnapshot("pre").ok());
    CHECK(g.GetOutputConfig("tv").value().audioBusId == "group");

    // Atomic edit: a commit that breaks validation is rejected and rolled back.
    CHECK(g.BeginEdit().ok());
    CHECK(g.RemoveNode("pvb").ok());  // tv references pvb -> broken
    CHECK(!g.CommitEdit().ok());
    // Rollback restores nodes AND edges (regression: edges were lost before).
    CHECK(g.HasNode("pvb"));
    CHECK(g.Downstream("cam1") == (std::vector<std::string>{"pvb"}));
    CHECK(g.BeginEdit().ok());
    CHECK(g.SetOutputGroup("tv", "broadcast").ok());
    CHECK(g.CommitEdit().ok());
    CHECK(g.GetOutputConfig("tv").value().group == "broadcast");
    CHECK(g.BeginEdit().ok());
    g.RollbackEdit();
    CHECK(g.GetOutputConfig("tv").value().group == "broadcast");

    // Inspector + validation.
    CHECK(!g.Inspect().empty());
    CHECK(g.NodeCount() >= 5);
    size_t errs = 0;
    for (const auto& i : g.Validate())
        if (i.severity == pr::ValidationIssue::Severity::Error) ++errs;
    CHECK(errs == 0);
    // Remove the output's audio bus reference by removing the bus node.
    CHECK(g.RemoveNode("group").ok());
    for (const auto& i : g.Validate())
        if (i.code == "output_no_bus") errs++;
    CHECK(errs > 0);
}

void TestProductionEngine() {
    auto& eng = pr::ProductionEngine::Instance();
    auto& g = eng.Graph();
    CHECK(eng.Initialize().ok());
    CHECK(eng.Start().ok());

    ProdEvents ev;
    ev.Wire();

    // Sources + bus hierarchy (mic/music -> worship -> program).
    auto mic1 = g.AddSource("mic1", "Mic 1", pr::SignalType::Audio, {5, 3, 0, 0});
    auto mic2 = g.AddSource("mic2", "Mic 2", pr::SignalType::Audio, {5, 3, 0, 0});
    auto music = g.AddSource("music", "Music", pr::SignalType::Audio, {10, 5, 0, 64});
    auto cam = g.AddSource("cam1", "Camera 1", pr::SignalType::Video, {60, 15, 2048, 512});
    auto worship = eng.CreateBus("worship", "Worship", pr::BusRole::Group, pr::SignalType::Audio);
    auto program = eng.CreateBus("program", "Program", pr::BusRole::Program, pr::SignalType::Audio);
    auto pvb = eng.CreateBus("pvb", "Program Video", pr::BusRole::Program, pr::SignalType::Video);
    CHECK(mic1.ok() && mic2.ok() && music.ok() && cam.ok());
    CHECK(worship.ok() && program.ok() && pvb.ok());
    (void)g.Connect("mic1", "worship", pr::SignalType::Audio);
    (void)g.Connect("mic2", "worship", pr::SignalType::Audio);
    (void)g.Connect("music", "worship", pr::SignalType::Audio);
    (void)g.Connect("worship", "program", pr::SignalType::Audio);
    (void)g.Connect("cam1", "pvb", pr::SignalType::Video);

    // Virtual source: a bus becomes a routable source.
    auto vs = eng.CreateVirtualSource("worship");
    CHECK(vs.ok());
    CHECK(g.HasNode(vs.value()));
    CHECK(g.Downstream("worship").size() >= 1);
    CHECK(ev.virtuals == 1);

    // Output with independent audio + video buses.
    pr::OutputConfig cfg;
    auto tv = g.AddOutput("tv", "TV", pr::SignalType::Video, cfg);
    CHECK(tv.ok());
    CHECK(eng.AssignOutputBuses("tv", "pvb", "program").ok());
    CHECK(ev.outputs == 1);
    CHECK(g.GetOutputConfig("tv").value().audioBusId == "program");

    // Mixing: gain/mute/solo/pan.
    CHECK(eng.SetGain("mic1", -6.0).ok());
    CHECK(eng.SetMute("music", true).ok());
    CHECK(eng.SetSolo("mic2", true).ok());
    CHECK(eng.SetPan("mic1", 0.5).ok());
    CHECK(g.Volume("mic1").value().gainDb == -6.0);
    CHECK(g.Volume("mic1").value().pan == 0.5);
    CHECK(g.Volume("music").value().mute);
    CHECK(g.Volume("mic2").value().solo);

    // Processing per source.
    CHECK(eng.AddProcessing("mic1", {pr::ProcessKind::Gate, 1.0, {}}).ok());
    CHECK(g.GetNode("mic1").value().processing.size() == 1);

    // Meters.
    pr::MeterLevels m;
    m.peak = -3.0; m.rms = -12.0; m.lufs = -18.0; m.headroom = 9.0; m.clipping = false;
    m.channels = {-3.0, -3.0};
    CHECK(eng.UpdateMeters("mic1", m).ok());
    CHECK(eng.GetMeters("mic1").value().peak == -3.0);
    CHECK(eng.GetMeters("nope").error().code == Err::Production_NodeNotFound);

    // Ducking.
    CHECK(eng.Duck("program", "mic1", 6.0).ok());
    CHECK(eng.DuckDepth("program") == 6.0);
    CHECK(eng.ReleaseDuck("program", "mic1").ok());
    CHECK(eng.DuckDepth("program") == 0.0);

    // Fallback.
    CHECK(eng.SetSourceFallback("mic1", "mic2").ok());
    CHECK(eng.TriggerFallback("mic1", "signal lost").ok());
    CHECK(g.GetNode("mic1").value().sourceState == pr::SourceState::Failed);
    CHECK(!g.GetNode("mic1").value().enabled);
    CHECK(g.GetNode("mic2").value().enabled);
    CHECK(ev.sources == 1);

    // Scene states.
    auto sc = g.AddScene("sermon", "Sermon", pr::SignalType::Video);
    CHECK(sc.ok());
    CHECK(eng.SetSceneState("sermon", pr::SceneState::Program).ok());
    CHECK(ev.scenes == 1);
    CHECK(g.GetNode("sermon").value().sceneState == pr::SceneState::Program);

    // Clock + sync.
    eng.TickClock(1000);
    CHECK(eng.Clock().masterMs == 1000);
    CHECK(eng.SetClockOffset("audio", -20).ok());
    CHECK(eng.Clock().audioMs == 980);
    // Offsets persist across ticks (regression: they were reset to master).
    eng.TickClock(100);
    CHECK(eng.Clock().masterMs == 1100);
    CHECK(eng.Clock().audioMs == 1080);
    CHECK(eng.SetClockSync(false).ok());
    CHECK(!eng.Clock().synced);

    // Control signals are first-class.
    CHECK(eng.SendControl("midi", "note-on C3").ok());
    CHECK(ev.controls == 1);
    CHECK(eng.ControlSignalCount() == 1);

    // Macro recording.
    CHECK(eng.StartMacroRecording("start_worship").ok());
    CHECK(eng.SetGain("mic1", -9.0).ok());
    CHECK(eng.SetMute("music", false).ok());
    auto rec = eng.StopMacroRecording();
    CHECK(rec.ok() && rec.value().size() == 2);
    CHECK(eng.MacroNames() == (std::vector<std::string>{"start_worship"}));

    // Planning.
    auto plan = eng.PlanProduction({100, 100, 8192, 16384});
    CHECK(plan.feasible);
    CHECK(plan.bottleneck == "gpu");   // camera dominates
    CHECK(plan.encoder == "hardware");
    auto tight = eng.PlanProduction({10, 10, 64, 32});
    CHECK(!tight.feasible);
    CHECK(!tight.bottleneck.empty());

    // Validation + health.
    size_t errs = 0;
    for (const auto& i : eng.ValidateProduction())
        if (i.severity == pr::ValidationIssue::Severity::Error) ++errs;
    CHECK(errs == 0);
    auto health = eng.CheckProduction();
    CHECK(health.score > 0);

    // Simulation (dry run) + frame-accurate cues.
    CHECK(eng.Simulate().ok());
    CHECK(eng.ScheduleCue(5000, "control", "osc /mix/fader 0.5").ok());
    CHECK(eng.CueCount() == 1);
    eng.TickClock(1000);                     // master 2000 — cue not due
    CHECK(eng.ControlSignalCount() == 1);
    eng.TickClock(4000);                     // master 6000 — cue fires
    CHECK(eng.ControlSignalCount() == 2);
    CHECK(eng.CueCount() == 1);

    // Emergency mode.
    CHECK(eng.EmergencyMode("fire alarm drill").ok());
    CHECK(ev.emergencies == 1);
    CHECK(g.GetNode("sermon").value().sceneState == pr::SceneState::Emergency);
    CHECK(g.GetNode("mic2").value().volume.mute);   // non-critical sources muted

    // AI-ready validated commands.
    CHECK(eng.ApplyCommand("set_scene sermon standby").ok());
    CHECK(g.GetNode("sermon").value().sceneState == pr::SceneState::Standby);
    CHECK(eng.ApplyCommand("gain music -12").ok());
    CHECK(g.Volume("music").value().gainDb == -12.0);
    CHECK(eng.ApplyCommand("mute music 1").ok());
    CHECK(g.Volume("music").value().mute);
    CHECK(eng.ApplyCommand("duck program mic1 4").ok());
    CHECK(eng.DuckDepth("program") == 4.0);
    CHECK(eng.ApplyCommand("release_duck program mic1").ok());
    CHECK(eng.ApplyCommand("send_control api sync").ok());
    CHECK(!eng.ApplyCommand("frobnicate x").ok());              // unknown verb
    CHECK(!eng.ApplyCommand("set_scene missing program").ok()); // missing scene
    // Malformed numbers must error, never throw (00 §1 no-exceptions rule).
    CHECK(!eng.ApplyCommand("gain music abc").ok());
    CHECK(!eng.ApplyCommand("duck program mic1 xyz").ok());

    // Atomic live changes through the engine.
    CHECK(eng.BeginEdit().ok());
    CHECK(eng.AssignOutputBuses("tv", "", "worship").ok());
    CHECK(eng.CommitEdit().ok());
    CHECK(g.GetOutputConfig("tv").value().audioBusId == "worship");
    CHECK(eng.BeginEdit().ok());
    CHECK(g.RemoveNode("worship").ok());   // tv references worship -> broken
    CHECK(!eng.CommitEdit().ok());
    CHECK(g.HasNode("worship"));

    // Snapshots.
    CHECK(eng.SaveProductionSnapshot("sunday").ok());
    CHECK(eng.AssignOutputBuses("tv", "", "program").ok());
    CHECK(eng.RestoreProductionSnapshot("sunday").ok());
    CHECK(g.GetOutputConfig("tv").value().audioBusId == "worship");

    // Display hot-plug events feed output health.
    (void)EventBus::Instance().Publish(events::DisplayDeviceConnected{"d1", "Stage"});
    CHECK(eng.DisplaysConnected() == 1);
    (void)EventBus::Instance().Publish(events::DisplayDeviceDisconnected{"d1"});
    CHECK(eng.DisplaysConnected() == 0);

    ev.Unwire();
    CHECK(eng.Stop().ok());
    CHECK(eng.Shutdown().ok());
}

// ---------------------------------------------------------------------------
void TestProductionAudioMixer() {
    // ---- the Speakers' DELAY holds back a file on air too -------------------
    {
        pr::ProductionGraph room;
        pr::OutputConfig out;
        out.caps.supportsVideo = false;
        CHECK(room.AddOutput(pr::kSpeakersOutputId, "Speakers", pr::SignalType::Audio, out).ok());
        CHECK(room.SetMeta(pr::kSpeakersOutputId, pr::kDelayMeta, "10").ok());   // 480 frames at 48 kHz
        pr::AudioMixer mixer;
        mixer.Attach(&room);
        mixer.SetMediaOnSpeakers(true);
        const std::vector<float> file(9600 * 2, 0.5f);
        mixer.PushMedia(file.data(), 9600, 48000);
        std::vector<float> heard(960 * 2, -1.0f);
        CHECK(mixer.Render(heard.data(), 960, 2, 48000));
        CHECK(heard[0] == 0.0f && heard[479 * 2] == 0.0f);   // held back for the delay
        CHECK(heard[480 * 2] > 0.4f && heard[959 * 2 + 1] > 0.4f);   // then the file
    }

    pr::ProductionGraph graph;
    CHECK(graph.AddBus("bus1", "Main", pr::BusRole::Program, pr::SignalType::Audio).ok());
    CHECK(graph.AddSource("src1", "Mic", pr::SignalType::Audio).ok());
    CHECK(graph.Connect("src1", "bus1", pr::SignalType::Audio).ok());
    // Only buses wired to the speaker output reach the endpoint.
    pr::OutputConfig speakers;
    speakers.caps.supportsVideo = false;
    CHECK(graph.AddOutput(pr::kSpeakersOutputId, "Speakers", pr::SignalType::Audio, speakers).ok());
    CHECK(graph.Connect("bus1", pr::kSpeakersOutputId, pr::SignalType::Audio).ok());

    pr::AudioMixer mixer;
    mixer.Attach(&graph);

    float buf[8] = {};

    // No tap source bound: nothing renders (there is no fake carrier).
    CHECK(!mixer.Render(buf, 2, 2, 48000));
    for (float s : buf) CHECK(s == 0.0f);

    // Bus mute silences the branch — and honestly reports "nothing to
    // render" (a muted graph IS silence; the platform emits it).
    pr::VolumeControl muted;
    muted.mute = true;
    (void)graph.SetVolume("bus1", muted);
    CHECK(!mixer.Render(buf, 2, 2, 48000));
    CHECK(buf[0] == 0.0f && buf[1] == 0.0f);

    // A detached mixer answers "nothing to render".
    pr::AudioMixer bare;
    CHECK(!bare.Render(buf, 2, 2, 48000));

    // ---- the L/R channel trim must REACH THE ENGINE'S OUTPUT -------------
    (void)graph.SetVolume("bus1", pr::VolumeControl{});   // un-mute the bus above
    StubTapAudio taps;
    pr::AudioMixer live;
    live.Attach(&graph);
    live.AttachTaps(&taps);
    live.BindSourceDevice("src1", 7);

    (void)graph.SetMeta("src1", "uiChannelGain0", "1");
    (void)graph.SetMeta("src1", "uiChannelGain1", "0");   // the card's R button
    float rightShut[8] = {};
    CHECK(live.Render(rightShut, 4, 2, 48000));
    CHECK(rightShut[0] > 0.5f);          // the open side passes
    CHECK(rightShut[1] == 0.0f);         // the closed side is silent
    const auto rightLevel = live.ProgramLevel();
    CHECK(rightLevel.channelCount == 2);
    CHECK(rightLevel.peaks[0] > 0.5f);   // the output meter shows the live side
    CHECK(rightLevel.peaks[1] == 0.0f);  // ...and its closed side stays dark

    // The mirror: close the LEFT instead.
    (void)graph.SetMeta("src1", "uiChannelGain0", "0");
    (void)graph.SetMeta("src1", "uiChannelGain1", "1");
    float leftShut[8] = {};
    CHECK(live.Render(leftShut, 4, 2, 48000));
    CHECK(leftShut[0] == 0.0f);
    CHECK(leftShut[1] > 0.5f);

    // Both sides closed: nothing to hear, and the meter goes dark with it
    // rather than freezing on the last peak.
    (void)graph.SetMeta("src1", "uiChannelGain1", "0");
    float allShut[8] = {};
    CHECK(!live.Render(allShut, 4, 2, 48000));
    CHECK(allShut[0] == 0.0f && allShut[1] == 0.0f);
    const auto darkLevel = live.ProgramLevel();
    CHECK(darkLevel.peaks[0] == 0.0f && darkLevel.peaks[1] == 0.0f);

    // ---- the BUS's own L/R trim must reach the output too -----------------
    (void)graph.SetMeta("src1", "uiChannelGain0", "1");   // source wide open again
    (void)graph.SetMeta("src1", "uiChannelGain1", "1");

    (void)graph.SetMeta("bus1", "uiChannelGain0", "1");
    (void)graph.SetMeta("bus1", "uiChannelGain1", "0");   // the bus card's R pill
    float busRightShut[8] = {};
    CHECK(live.Render(busRightShut, 4, 2, 48000));
    CHECK(busRightShut[0] > 0.5f);        // the bus's open side still passes
    CHECK(busRightShut[1] == 0.0f);       // the bus's closed side is silent
    const auto busLevel = live.ProgramLevel();
    CHECK(busLevel.channelCount == 2);
    CHECK(busLevel.peaks[0] > 0.5f);      // the program meter agrees
    CHECK(busLevel.peaks[1] == 0.0f);

    // The mirror: the bus card's L pill instead.
    (void)graph.SetMeta("bus1", "uiChannelGain0", "0");
    (void)graph.SetMeta("bus1", "uiChannelGain1", "1");
    float busLeftShut[8] = {};
    CHECK(live.Render(busLeftShut, 4, 2, 48000));
    CHECK(busLeftShut[0] == 0.0f);
    CHECK(busLeftShut[1] > 0.5f);

    // Both sides of the bus closed: it contributes nothing at all (the same
    // early-out a fully-closed source takes).
    (void)graph.SetMeta("bus1", "uiChannelGain0", "0");
    (void)graph.SetMeta("bus1", "uiChannelGain1", "0");
    float busDark[8] = {};
    CHECK(!live.Render(busDark, 4, 2, 48000));
    CHECK(busDark[0] == 0.0f && busDark[1] == 0.0f);

    // ---- the ROUTING MATRIX's per-channel mask --------------------------
    {
        (void)graph.SetMeta("src1", "uiChannelGain0", "1");
        (void)graph.SetMeta("src1", "uiChannelGain1", "1");
        (void)graph.SetMeta("bus1", "uiChannelGain0", "1");
        (void)graph.SetMeta("bus1", "uiChannelGain1", "1");

        (void)graph.SetMeta("src1", "uiRouteMask:bus1", "1");   // L only
        float maskL[8] = {};
        CHECK(live.Render(maskL, 4, 2, 48000));
        CHECK(maskL[0] > 0.5f);        // the routed channel passes
        CHECK(maskL[1] == 0.0f);       // the unrouted one is silent

        (void)graph.SetMeta("src1", "uiRouteMask:bus1", "2");   // R only
        float maskR[8] = {};
        CHECK(live.Render(maskR, 4, 2, 48000));
        CHECK(maskR[0] == 0.0f);
        CHECK(maskR[1] > 0.5f);

        // No channel routed into this bus: the row contributes nothing here...
        (void)graph.SetMeta("src1", "uiRouteMask:bus1", "0");   // == no mask
        float noMask[8] = {};
        CHECK(live.Render(noMask, 4, 2, 48000));
        CHECK(noMask[0] > 0.5f && noMask[1] > 0.5f);   // 0 means WHOLE SOURCE

        // ...while a mask with an unrouted BUS id leaves THIS bus untouched (the
        // mask is per bus, not per source).
        (void)graph.SetMeta("src1", "uiRouteMask:bus9#a", "0");
        float otherBus[8] = {};
        CHECK(live.Render(otherBus, 4, 2, 48000));
        CHECK(otherBus[0] > 0.5f && otherBus[1] > 0.5f);

        // A mask that routes NEITHER side into this bus is real silence for it.
        (void)graph.SetMeta("src1", "uiRouteMask:bus1", "4");   // a channel bus1 has not
        float routedElsewhere[8] = {};
        CHECK(!live.Render(routedElsewhere, 4, 2, 48000));
        CHECK(routedElsewhere[0] == 0.0f && routedElsewhere[1] == 0.0f);
        (void)graph.SetMeta("src1", "uiRouteMask:bus1", "0");   // back to whole-source
    }

    // ---- a VIDEO row's own audio reaches the mix -------------------------
    {
        // The ids are the real ones BusListModel builds for a bus: one number,
        // two plane suffixes ("bus:1#a" audio / "bus:1#v" video).
        pr::ProductionGraph paired;
        CHECK(paired.AddBus("bus:1#a", "Both", pr::BusRole::Custom, pr::SignalType::Audio).ok());
        CHECK(paired.AddBus("bus:1#v", "Both", pr::BusRole::Custom, pr::SignalType::Video).ok());
        // A fresh bus node starts muted (the UI's own default); open both so the
        // check reads the FEED rule, not the mute default.
        (void)paired.SetVolume("bus:1#a", pr::VolumeControl{});
        (void)paired.SetVolume("bus:1#v", pr::VolumeControl{});
        CHECK(paired.AddSource("vsrc:1", "Media", pr::SignalType::Video).ok());
        CHECK(paired.Connect("vsrc:1", "bus:1#v", pr::SignalType::Video).ok());

        pr::OutputConfig spk;
        spk.caps.supportsVideo = false;
        spk.caps.supportsAudio = true;
        CHECK(paired.AddOutput(pr::kSpeakersOutputId, "Speakers", pr::SignalType::Audio, spk).ok());
        CHECK(paired.Connect("bus:1#a", pr::kSpeakersOutputId, pr::SignalType::Audio).ok());

        StubTapAudio vtaps;
        pr::AudioMixer vmix;
        vmix.Attach(&paired);
        vmix.AttachTaps(&vtaps);

        // Unbound (the bridge has no tap for the row yet): silence — never a
        // synthetic carrier.
        float none[8] = {};
        CHECK(!vmix.Render(none, 4, 2, 48000));
        CHECK(none[0] == 0.0f && none[1] == 0.0f);

        // Bound (the bridge's stream tap for the media/NDI row): the bus's audio
        // plane sums it, exactly as it sums a device-fed audio source.
        vmix.BindSourceDevice("vsrc:1", bps::platform::IAudio::kStreamTapBase);
        float mixed[8] = {};
        CHECK(vmix.Render(mixed, 4, 2, 48000));
        CHECK(mixed[0] > 0.5f);
        CHECK(mixed[1] > 0.5f);
        const auto vlevel = vmix.ProgramLevel();
        CHECK(vlevel.channelCount == 2);
        CHECK(vlevel.peaks[0] > 0.5f);   // the bus's own meters read it too

        // ...and the paired rule must not resurrect a source the route dropped:
        // with the video edge cut the same binding contributes nothing.
        CHECK(paired.Disconnect("vsrc:1", "bus:1#v").ok());
        float afterCut[8] = {};
        CHECK(!vmix.Render(afterCut, 4, 2, 48000));
        CHECK(afterCut[0] == 0.0f && afterCut[1] == 0.0f);
    }
}

// ---------------------------------------------------------------------------
void TestProductionOutputSignalEdges() {
    pr::ProductionGraph g;
    CHECK(g.AddBus("bus:9#a", "Program", pr::BusRole::Custom, pr::SignalType::Audio).ok());
    CHECK(g.AddBus("bus:9#v", "Program", pr::BusRole::Custom, pr::SignalType::Video).ok());
    (void)g.SetVolume("bus:9#a", pr::VolumeControl{});   // a bus starts muted

    pr::OutputConfig ndi;
    ndi.caps.supportsVideo = true;
    ndi.caps.supportsAudio = true;
    CHECK(g.AddOutput("out:ndi", "NDI 1", pr::SignalType::Video, ndi).ok());

    // Both halves of the bus reach the one node, and the optimistic gate agrees
    // with Connect() — the canvas asks CanConnect before it promises a wire.
    CHECK(g.CanConnect("bus:9#v", "out:ndi", pr::SignalType::Video));
    CHECK(g.CanConnect("bus:9#a", "out:ndi", pr::SignalType::Audio));
    CHECK(g.Connect("bus:9#v", "out:ndi", pr::SignalType::Video).ok());
    CHECK(g.Connect("bus:9#a", "out:ndi", pr::SignalType::Audio).ok());
    CHECK(g.Upstream("out:ndi").size() == 2);

    // The graph's own validation agrees: a sink taking both signals is not a
    // "signal_mismatch" (a restored document is judged by this).
    for (const auto& issue : g.Validate())
        CHECK(issue.code != "signal_mismatch");

    pr::OutputConfig screen;
    screen.caps.supportsVideo = true;
    screen.caps.supportsAudio = false;
    CHECK(g.AddOutput("out:hdmi", "Congregation", pr::SignalType::Video, screen).ok());
    CHECK(g.AssignOutputBuses("out:hdmi", "bus:9#v", "bus:9#a").ok());

    // The caps gate that REMAINS is the video side: the speaker endpoint has no
    // picture to show, so a video bus assigned to it is still refused.
    pr::OutputConfig speakers;
    speakers.caps.supportsVideo = false;
    speakers.caps.supportsAudio = true;
    CHECK(g.AddOutput(pr::kSpeakersOutputId, "Speakers", pr::SignalType::Audio, speakers).ok());
    CHECK(!g.AssignOutputBuses(pr::kSpeakersOutputId, "bus:9#v", "").ok());

    // ...and the both-signal row takes both, which is the sending side of NDI /
    // recording / streaming.
    CHECK(g.AssignOutputBuses("out:ndi", "bus:9#v", "bus:9#a").ok());

    CHECK(g.AddSource("vsrc:9", "Media", pr::SignalType::Video).ok());
    CHECK(g.Connect("vsrc:9", "bus:9#v", pr::SignalType::Video).ok());

    StubTapAudio taps;
    pr::AudioMixer mixer;
    mixer.Attach(&g);
    mixer.AttachTaps(&taps);
    mixer.BindSourceDevice("vsrc:9", bps::platform::IAudio::kStreamTapBase);

    int tapsHeard = 0;
    double peak = 0.0;
    const uint64_t tapId = mixer.AddMixTap(
        "out:ndi", [&](const float* samples, uint32_t frames, uint32_t channels,
                       uint32_t, uint64_t) {
            ++tapsHeard;
            for (uint32_t i = 0; i < frames * channels; ++i)
                peak = std::max(peak, static_cast<double>(std::abs(samples[i])));
        });

    // No speaker edge here on purpose: this row's tap is fed by ITS OWN edge, so
    // it must hear the bus whether or not the speakers are wired at all.
    float out[8] = {};
    (void)mixer.Render(out, 4, 2, 48000);
    CHECK(tapsHeard == 1);       // one chunk reached the output's own tap
    CHECK(peak > 0.5);           // ...with the bus's audio in it

    // Cutting the audio edge is what silences that tap: the edge IS the wire.
    CHECK(g.Disconnect("bus:9#a", "out:ndi").ok());
    peak = 0.0;
    (void)mixer.Render(out, 4, 2, 48000);
    CHECK(peak == 0.0);

    mixer.RemoveMixTap(tapId);
}

// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------
namespace {
class DisplayAudioFixture {
public:
    DisplayAudioFixture(bool onSpeakers, bool onDisplay, bool displayPlaysLocally,
                        const char *speakerLink = nullptr) : g()
    {
        (void)g.AddBus("bus:3#a", "Program", pr::BusRole::Custom, pr::SignalType::Audio);
        // -6 dB, so a bus summed TWICE is visibly louder instead of being hidden by
        // the mixer's 0 dBFS ceiling.
        pr::VolumeControl vc;
        vc.gainDb = -6.0;
        (void)g.SetVolume("bus:3#a", vc);
        (void)g.AddSource("asrc:3", "Mic", pr::SignalType::Audio);
        (void)g.Connect("asrc:3", "bus:3#a", pr::SignalType::Audio);

        pr::OutputConfig spk;
        spk.caps.supportsVideo = false;
        spk.caps.supportsAudio = true;
        (void)g.AddOutput(pr::kSpeakersOutputId, "Speakers", pr::SignalType::Audio, spk);
        if (onSpeakers)
            (void)g.Connect("bus:3#a", pr::kSpeakersOutputId, pr::SignalType::Audio);

        pr::OutputConfig hdmi;
        hdmi.caps.supportsVideo = true;
        hdmi.caps.supportsAudio = true;
        (void)g.AddOutput("out:hdmi", "Main Output", pr::SignalType::Video, hdmi);
        if (displayPlaysLocally)
            (void)g.SetMeta("out:hdmi", "playsLocally", "1");
        if (speakerLink != nullptr)
            (void)g.SetMeta("out:hdmi", pr::kOnSpeakersMeta, speakerLink);
        if (onDisplay)
            (void)g.AssignOutputBuses("out:hdmi", "", "bus:3#a");

        mixer.Attach(&g);
        mixer.AttachTaps(&taps);
        mixer.BindSourceDevice("asrc:3", bps::platform::IAudio::kStreamTapBase);
    }

    double renderPeak()
    {
        float out[8] = {};
        if (!mixer.Render(out, 4, 2, 48000))
            return 0.0;
        double peak = 0.0;
        for (const float v : out)
            peak = std::max(peak, static_cast<double>(std::abs(v)));
        return peak;
    }

    pr::ProductionGraph g;
    StubTapAudio taps;
    pr::AudioMixer mixer;
};
} // namespace

void TestProductionDisplayOutputAudioPlays() {
    // Wired to the display only — the wire that used to be drawn and silent.
    DisplayAudioFixture displayOnly(false, true, true);
    CHECK(displayOnly.renderPeak() > 0.3);

    // On the speakers as well: heard ONCE. If the display's copy were summed on
    // top of the program, the peak would be twice as loud (0.5 → 1.0 at -6 dB).
    DisplayAudioFixture both(true, true, true);
    DisplayAudioFixture speakersOnly(true, false, true);
    CHECK(speakersOnly.renderPeak() > 0.3);
    CHECK(std::abs(both.renderPeak() - speakersOnly.renderPeak()) < 0.01);

    DisplayAudioFixture unflagged(false, true, false);
    CHECK(unflagged.renderPeak() == 0.0);

    // THE ROUTING SCREEN'S WIRE FROM AN OUTPUT TO THE SPEAKERS decides it, either way.
    // Wired: an output that does not play locally (a stream, a recording, NDI) is heard too.
    DisplayAudioFixture wired(false, true, false, "1");
    CHECK(wired.renderPeak() > 0.3);
    // ...and only once: on the speakers as well, it is not summed on top of itself.
    DisplayAudioFixture wiredAndOnSpeakers(true, true, false, "1");
    CHECK(std::abs(wiredAndOnSpeakers.renderPeak() - speakersOnly.renderPeak()) < 0.01);
    // Cut: a screen that would play there by default is silent on the speakers.
    DisplayAudioFixture cut(false, true, true, "0");
    CHECK(cut.renderPeak() == 0.0);
    // Cutting it does not touch a bus wired straight to the speakers.
    DisplayAudioFixture cutButOnSpeakers(true, true, true, "0");
    CHECK(std::abs(cutButOnSpeakers.renderPeak() - speakersOnly.renderPeak()) < 0.01);
    // A value that is neither "1" nor "0" is no choice at all: the default applies.
    DisplayAudioFixture nonsense(false, true, true, "maybe");
    CHECK(nonsense.renderPeak() > 0.3);
    // An output switched off is not heard, wired or not.
    DisplayAudioFixture off(false, true, true, "1");
    CHECK(off.g.SetEnabled("out:hdmi", false).ok());
    CHECK(off.renderPeak() == 0.0);

    // The same answer, asked of the node itself.
    const auto node = wired.g.GetNode("out:hdmi");
    CHECK(node.ok() && pr::OutputOnSpeakers(node.value()));
    const auto plain = unflagged.g.GetNode("out:hdmi");
    CHECK(plain.ok() && !pr::OutputOnSpeakers(plain.value()));
    // And the speaker feedback warning reads the same wire.
    const auto heard = pr::AudioMixer::SourcesOnSpeakers(*wired.g.PublishedSnapshot());
    CHECK(heard.size() == 1 && heard[0] == "asrc:3");
    CHECK(pr::AudioMixer::SourcesOnSpeakers(*cut.g.PublishedSnapshot()).empty());
}

// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------
void TestProductionDispatchOutsideLock() {
    auto& eng = pr::ProductionEngine::Instance();
    CHECK(eng.Initialize().ok());
    CHECK(eng.Start().ok());

    std::atomic<bool> inHandler{false};
    std::atomic<bool> otherThreadDone{false};
    std::atomic<bool> reachedEngineWhileParked{false};
    Subscription sub = EventBus::Instance().Subscribe<events::ControlSignalReceived>(
        [&](const events::ControlSignalReceived&) {
            inHandler.store(true);
            for (int i = 0; i < 3000 && !otherThreadDone.load(); ++i)
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            // Recorded BEFORE returning: did the other thread get through the
            // engine's own lock while this dispatch was still in flight?
            reachedEngineWhileParked.store(otherThreadDone.load());
        }, 0);

    std::thread other([&] {
        for (int i = 0; i < 5000 && !inHandler.load(); ++i)
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        if (!inHandler.load()) return;   // the dispatch never happened
        (void)eng.Clock();                // every one of these takes the engine's lock
        (void)eng.ValidateProduction();
        (void)eng.MetricsSnapshot();
        otherThreadDone.store(true);
    });

    // Dispatches synchronously, so this call parks INSIDE the subscriber.
    CHECK(eng.SendControl("scope", "probe").ok());
    other.join();
    CHECK(inHandler.load());   // the subscriber really ran
    // The point of the hoist: with the lock held across the dispatch, none of
    // the other thread's calls could have completed while this one was parked.
    CHECK(reachedEngineWhileParked.load());

    (void)EventBus::Instance().Unsubscribe(sub);
    CHECK(eng.Stop().ok());
    CHECK(eng.Shutdown().ok());
}

// ---------------------------------------------------------------------------
// AudioDsp — the EQ band and the reverb on real sample buffers, and the graph's
// save/restore of the stage fields those blocks read. No device, no fake taps.
void TestProductionAudioDsp() {
    constexpr double kRate = 48000.0;
    constexpr double kPi = 3.14159265358979323846;

    // The band's steady-state gain at one frequency: drive a sine, read the output
    // peak once the filter has settled, and compare it with the input amplitude.
    auto bandGain = [&](double freq, double gainDb) {
        pr::dsp::PeakingBand band;
        band.Configure(kRate, 1000.0, gainDb, 1.0);
        float peak = 0.0f;
        const int total = 24000;
        for (int n = 0; n < total; ++n) {
            const float x = 0.25f * static_cast<float>(std::sin(2.0 * kPi * freq * n / kRate));
            const float y = band.Process(x);
            if (n >= total - 2000)
                peak = std::max(peak, std::abs(y));
        }
        return peak / 0.25f;
    };
    CHECK(std::abs(bandGain(1000.0, 6.0) - 1.995f) < 0.05f);    // +6 dB at the centre
    CHECK(std::abs(bandGain(1000.0, -6.0) - 0.501f) < 0.03f);   // -6 dB at the centre
    CHECK(std::abs(bandGain(100.0, 6.0) - 1.0f) < 0.05f);       // well below: untouched
    CHECK(std::abs(bandGain(10000.0, 6.0) - 1.0f) < 0.05f);     // well above: untouched

    // A band at 0 dB is the identity.
    pr::dsp::PeakingBand flat;
    flat.Configure(kRate, 1000.0, 0.0, 1.0);
    float maxErr = 0.0f;
    for (int n = 0; n < 4800; ++n) {
        const float x = 0.5f * static_cast<float>(std::sin(2.0 * kPi * 440.0 * n / kRate));
        maxErr = std::max(maxErr, std::abs(flat.Process(x) - x));
    }
    CHECK(maxErr < 1e-4f);

    // Reverb: an impulse leaves a finite tail that is still ringing at one second and
    // has decayed by then.
    pr::dsp::Reverb reverb;
    reverb.Configure(kRate);
    double early = 0.0, late = 0.0;
    bool finite = true;
    const int frames = static_cast<int>(kRate * 1.5);
    for (int n = 0; n < frames; ++n) {
        const float y = reverb.Process(n == 0 ? 1.0f : 0.0f);
        finite = finite && std::isfinite(y);
        const double t = n / kRate;
        if (t >= 0.10 && t < 0.20) early += std::abs(y);
        if (t >= 1.00 && t < 1.10) late += std::abs(y);
    }
    CHECK(finite);
    CHECK(early > 0.0);
    CHECK(late > 0.0);
    CHECK(late < early);

    // The stage fields survive a save and a restore of the graph.
    pr::ProductionGraph graph;
    CHECK(graph.AddSource("eqsrc", "Mic", pr::SignalType::Audio).ok());
    pr::ProcessingStage eq;
    eq.kind = pr::ProcessKind::Eq;
    eq.freqHz = 2500.0;
    eq.gainDb = -4.5;
    eq.q = 1.4;
    CHECK(graph.AddProcessing("eqsrc", eq).ok());
    auto doc = graph.Serialize();
    CHECK(doc.ok());
    pr::ProductionGraph restored;
    CHECK(restored.Restore(doc.value()).ok());
    auto node = restored.GetNode("eqsrc");
    CHECK(node.ok());
    CHECK(node.value().processing.size() == 1);
    const pr::ProcessingStage &got = node.value().processing.front();
    CHECK(got.kind == pr::ProcessKind::Eq);
    CHECK(std::abs(got.freqHz - 2500.0) < 1e-6);
    CHECK(std::abs(got.gainDb - (-4.5)) < 1e-6);
    CHECK(std::abs(got.q - 1.4) < 1e-6);

    // The noise reducer: at depth 0 it changes nothing; after it has learned a quiet
    // floor, quiet noise comes down, and loud material passes.
    uint32_t seed = 12345;
    auto noise = [&seed]() {   // uniform in [-1, 1)
        seed = seed * 1664525u + 1013904223u;
        return static_cast<float>(seed) / 2147483648.0f - 1.0f;
    };
    {
        pr::dsp::NoiseReducer off;
        float maxChange = 0.0f;
        for (int n = 0; n < static_cast<int>(kRate); ++n) {
            float l = 0.3f * noise(), r = 0.3f * noise();
            const float l0 = l, r0 = r;
            off.Process(l, r, 0.0, kRate);
            maxChange = std::max({maxChange, std::abs(l - l0), std::abs(r - r0)});
        }
        CHECK(maxChange < 1e-6f);
    }
    {
        pr::dsp::NoiseReducer reducer;
        double quietIn = 0.0, quietOut = 0.0, loudIn = 0.0, loudOut = 0.0;
        for (int n = 0; n < static_cast<int>(kRate * 3.0); ++n) {   // learn the floor
            float l = 0.01f * noise(), r = 0.01f * noise();
            const float il = l, ir = r;
            reducer.Process(l, r, 1.0, kRate);
            if (n >= static_cast<int>(kRate * 2.0)) {
                quietIn += il * il + ir * ir;
                quietOut += l * l + r * r;
            }
        }
        for (int n = 0; n < static_cast<int>(kRate); ++n) {         // loud material
            float l = 0.5f * noise(), r = 0.5f * noise();
            const float il = l, ir = r;
            reducer.Process(l, r, 1.0, kRate);
            if (n >= static_cast<int>(kRate * 0.5)) {
                loudIn += il * il + ir * ir;
                loudOut += l * l + r * r;
            }
        }
        CHECK(quietOut < 0.9 * quietIn);
        CHECK(loudOut > 0.9 * loudIn);
    }
}