#pragma once

#include "modules/production/ProductionTypes.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <string>
#include <vector>

// The effect rack the settings screens show, turned into the processing chain a graph
// node runs. One translation for audio inputs and the speakers, and the one the unit
// tests drive, so a tile that is switched on is known to change the sound.
namespace bps::production::rack {
// The equalizer's five fixed frequencies. A band count picks which of them are in use,
// so each gain stays at its own frequency when the count changes.
inline constexpr int kEqBands = 5;
inline constexpr std::array<double, kEqBands> kEqFrequenciesHz = {80.0, 250.0, 1000.0, 4000.0, 12000.0};
inline constexpr double kEqMaxGainDb = 12.0;
inline constexpr double kEqQ = 0.9;

// The frequency slots (indexes into kEqFrequenciesHz) a band count of 1..5 uses.
inline std::vector<int> EqSlots(int bands)
{
    switch (std::clamp(bands, 1, kEqBands)) {
    case 1: return {2};
    case 2: return {1, 3};
    case 3: return {1, 2, 3};
    case 4: return {0, 1, 3, 4};
    default: return {0, 1, 2, 3, 4};
    }
}

struct EffectSetting {
    // "gain" | "eq" | "compressor" | "reverb" | "limiter" | "noiseGate" | "delay" (the echo)
    std::string key;
    bool enabled = false;
    // In the tile's own unit: dB, band count, ratio, percent or milliseconds.
    double value = 0.0;
    std::array<double, kEqBands> eqGainsDb{};
};

// The enabled effects as processing stages, in the order the sound goes through them:
// the gate sees the untouched signal, and the limiter comes last so nothing added
// before it (echo, reverb) can go over the ceiling.
inline std::vector<ProcessingStage> Chain(const std::vector<EffectSetting> &settings)
{
    static constexpr const char *kOrder[] = {"noiseGate", "gain",   "eq",     "compressor",
                                             "delay",     "reverb", "limiter"};
    std::vector<ProcessingStage> chain;
    for (const char *key : kOrder) {
        for (const EffectSetting &e : settings) {
            if (!e.enabled || e.key != key)
                continue;
            ProcessingStage stage;
            if (e.key == "gain") {
                stage.kind = ProcessKind::Gain;
                stage.amount = e.value;   // dB
            } else if (e.key == "eq") {
                for (int slot : EqSlots(static_cast<int>(std::lround(e.value)))) {
                    ProcessingStage band;
                    band.kind = ProcessKind::Eq;
                    band.freqHz = kEqFrequenciesHz[slot];
                    band.gainDb = std::clamp(e.eqGainsDb[slot], -kEqMaxGainDb, kEqMaxGainDb);
                    band.q = kEqQ;
                    chain.push_back(band);
                }
                continue;
            } else if (e.key == "compressor") {
                stage.kind = ProcessKind::Compressor;
                stage.amount = std::clamp((e.value - 1.0) / 9.0, 0.0, 1.0);   // 1:1..10:1
            } else if (e.key == "limiter") {
                stage.kind = ProcessKind::Limiter;
                stage.amount = std::clamp((e.value + 24.0) / 24.0, 0.0, 1.0);   // -24..0 dBFS
            } else if (e.key == "noiseGate") {
                stage.kind = ProcessKind::Gate;
                stage.amount = std::clamp((e.value + 80.0) / 80.0, 0.0, 1.0);   // -80..0 dBFS
            } else if (e.key == "delay") {
                stage.kind = ProcessKind::Delay;
                stage.amount = std::max(0.0, e.value) / 1000.0;   // ms -> seconds
            } else {
                stage.kind = ProcessKind::Custom;
                stage.custom = "reverb";
                stage.amount = std::clamp(e.value / 100.0, 0.0, 1.0);   // wet mix
            }
            chain.push_back(stage);
        }
    }
    return chain;
}
} // namespace bps::production::rack
