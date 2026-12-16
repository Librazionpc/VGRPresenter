#pragma once

// WHAT THE OPERATOR ALLOWS THE APP TO READ — Settings > Privacy & Sensors (docs/privacy_and_sensors.md).
//
// One flag per row of that page. The settings store pushes them here when it loads and on every change
// (settings::ApplyToEngine), and a read asks before it touches a device or a file: "off" means the app does not
// read the data, not that it reads it and hides it. A refused read leaves the Snapshot field unknown (-1), so the
// UI shows "not shared" and never 0.
//
// NO LOCK. Each flag is atomic: a Sample() on the interface thread sees either the old grant or the new one,
// never waits, and never holds anything across a device read.
//
// NOT A PERMISSION SYSTEM. An OS right the app cannot grant itself (macOS Screen Recording, the Windows
// firewall rule) is still the OS's to give; a flag here only lets the app stop reading. The page
// shows both, and this class only answers the second question.

#include <atomic>

namespace bps::platform {

struct SensorGrants {
    bool gpuSensors = true;        // GPU load / temperature from the OS
    bool gpuVendorData = false;    // and from NVML / Level Zero / ADLX (loads a vendor library)
    bool battery = true;           // charge %, charging, on battery
    bool windowTitles = true;      // window titles, read only while the capture picker is open
    bool clipboardImages = false;  // images on the clipboard, on paste
    bool globalInput = false;      // keys and pointer for shortcuts, never text
    bool microphone = false;       // a microphone, only while it is routed
    bool camera = false;           // a camera, only while it is routed
    bool problemReports = true;    // health.csv, problems.log, crash dumps — local files only
};

class SensorsPolicy {
public:
    static SensorsPolicy& Instance();

    // Called from the settings store: the whole set at once, so a half-applied page can never be read.
    void Apply(const SensorGrants& grants);
    SensorGrants Read() const;

    bool GpuSensors() const { return gpuSensors_.load(std::memory_order_relaxed); }
    bool GpuVendorData() const { return gpuVendorData_.load(std::memory_order_relaxed); }
    bool Battery() const { return battery_.load(std::memory_order_relaxed); }
    bool WindowTitles() const { return windowTitles_.load(std::memory_order_relaxed); }
    bool ClipboardImages() const { return clipboardImages_.load(std::memory_order_relaxed); }
    bool GlobalInput() const { return globalInput_.load(std::memory_order_relaxed); }
    bool Microphone() const { return microphone_.load(std::memory_order_relaxed); }
    bool Camera() const { return camera_.load(std::memory_order_relaxed); }
    bool ProblemReports() const { return problemReports_.load(std::memory_order_relaxed); }

private:
    SensorsPolicy() = default;

    std::atomic<bool> gpuSensors_{true};
    std::atomic<bool> gpuVendorData_{false};
    std::atomic<bool> battery_{true};
    std::atomic<bool> windowTitles_{true};
    std::atomic<bool> clipboardImages_{false};
    std::atomic<bool> globalInput_{false};
    std::atomic<bool> microphone_{false};
    std::atomic<bool> camera_{false};
    std::atomic<bool> problemReports_{true};
};

} // namespace bps::platform
