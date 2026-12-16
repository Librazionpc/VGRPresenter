#pragma once

// THE SENSOR FILL FOR LINUX AND macOS (third_party/hwinfo, MIT — hwinfo 2, C++23).
//
// Qt has no API for GPU load and no battery API, and the OS calls alone leave gaps: on Linux a display
// server reports nothing about the GPU's engine, and a laptop's battery state is a handful of /sys files;
// on macOS nothing in the app reads the GPU at all. hwinfo reads both from the OS (and from NVML / Level
// Zero / ADMX where the vendor driver is installed), and this class puts the answer into the PAL Snapshot.
//
// IT ONLY FILLS A GAP. A value the platform already read stays: Fill() writes gpuPct only while it is -1
// and battery only while batteryPercent is -1. So Windows (its own PDH counters) does not compose this,
// and a machine whose native read works keeps exactly the number it had.
//
// OPTIONAL DEPENDENCY (CMakeLists.txt). Without third_party/hwinfo the stub in
// HwinfoProbeStub.cpp is compiled instead: Available() is false and Fill() does nothing, so the tree builds
// with no vendor directory and the Linux/macOS backends behave exactly as before.
//
// THREADING. Fill() may be called from more than one thread (the resource heartbeat, a pressure check, and
// the interface thread through TelemetryService), so it serialises on its own mutex.
//
// THE FIRST CALL DOES NOT BLOCK. hwinfo's device query (gpus() / batteries(), and building the sampler)
// loads vendor libraries where they are installed and takes ~100 ms. Telemetry samples on the interface
// thread, so that query runs on a thread of the probe's own, started by the first Fill(); that call returns
// at once with nothing filled (gpuPct / batteryPercent stay -1, "unknown"), and a later sample has the
// values. The thread lives for that one query and is joined by the destructor.
//
// Once ready, the sampler reports the average since the previous call, which is exactly one Sample() period.

#include "platform/IPlatform.hpp"

#include <memory>

namespace bps::platform {

class HwinfoProbe {
public:
    HwinfoProbe();
    ~HwinfoProbe();
    HwinfoProbe(const HwinfoProbe&) = delete;
    HwinfoProbe& operator=(const HwinfoProbe&) = delete;

    // True when the hwinfo tree was present at build time (diagnostics + tests).
    bool Available() const;

    // Fills Snapshot::gpuPct and the battery fields where they are still unknown (-1).
    void Fill(Snapshot& snapshot);

    struct Impl;   // defined next to the implementation that needs it

private:
    std::unique_ptr<Impl> impl_;
};

} // namespace bps::platform
