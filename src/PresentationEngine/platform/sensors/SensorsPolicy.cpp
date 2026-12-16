#include "platform/sensors/SensorsPolicy.hpp"

namespace bps::platform {

SensorsPolicy& SensorsPolicy::Instance() {
    static SensorsPolicy policy;
    return policy;
}

void SensorsPolicy::Apply(const SensorGrants& grants) {
    gpuSensors_.store(grants.gpuSensors, std::memory_order_relaxed);
    gpuVendorData_.store(grants.gpuVendorData, std::memory_order_relaxed);
    battery_.store(grants.battery, std::memory_order_relaxed);
    windowTitles_.store(grants.windowTitles, std::memory_order_relaxed);
    clipboardImages_.store(grants.clipboardImages, std::memory_order_relaxed);
    globalInput_.store(grants.globalInput, std::memory_order_relaxed);
    microphone_.store(grants.microphone, std::memory_order_relaxed);
    camera_.store(grants.camera, std::memory_order_relaxed);
    problemReports_.store(grants.problemReports, std::memory_order_relaxed);
}

SensorGrants SensorsPolicy::Read() const {
    SensorGrants g;
    g.gpuSensors = GpuSensors();
    g.gpuVendorData = GpuVendorData();
    g.battery = Battery();
    g.windowTitles = WindowTitles();
    g.clipboardImages = ClipboardImages();
    g.globalInput = GlobalInput();
    g.microphone = Microphone();
    g.camera = Camera();
    g.problemReports = ProblemReports();
    return g;
}

} // namespace bps::platform
