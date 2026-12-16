#include "platform/sensors/HwinfoProbe.hpp"

#include "platform/sensors/SensorsPolicy.hpp"

#include <hwinfo/battery.h>
#include <hwinfo/gpu.h>
#include <hwinfo/monitoring.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <mutex>
#include <optional>
#include <thread>
#include <utility>

namespace bps::platform {

// One GPU (the first adapter: the one the compositor draws on in practice) and one battery, asked for once — or
// again when the privacy page turns a grant that was off back on (a device a query skipped cannot be sampled).
struct HwinfoProbe::Impl {
    std::mutex mutex;
    // The device query's own thread. It lives for one query, not for the life of the app; a new grant starts a
    // new one, and the old one is joined first (it finished long ago in every real case).
    std::thread worker;
    bool started = false;   // a worker was started (or the attempt failed and may be retried)
    bool ready = false;     // a query finished, whatever it found
    // What the last query asked hwinfo for: a grant turned ON later needs its own query.
    bool askedGpu = false;
    bool askedVendor = false;
    bool askedBattery = false;
    std::optional<hwinfo::Gpu> gpu;
    std::unique_ptr<hwinfo::GpuSampler> sampler;
    std::optional<std::uint32_t> batteryIndex;   // empty: no battery, nothing to try again
};

namespace {

// What one query should ask for, taken from the grants at the moment it starts.
struct Want {
    bool gpu = false;
    bool vendor = false;
    bool battery = false;
};

// THE ONE SLOW CALL, ON ITS OWN THREAD. hwinfo::gpus() loads the vendor libraries where they are installed
// (NVML, Level Zero, OpenCL) and walks the device tree: ~100 ms on a machine with a driver. Telemetry samples
// on the interface thread, so doing it there would hitch the UI on its first tick. The sampler is built here
// too, so all driver setup stays on this thread; sampling afterwards is a counter delta.
//
// A GRANT THAT IS OFF IS NOT ASKED FOR: nothing is enumerated for a device the operator did not allow, so a
// machine whose GPU row is off never loads a vendor library through this probe.
//
// hwinfo touches no Qt object (it reads sysfs / IOKit and dlopens vendor libraries), so a plain std::thread is
// safe here — unlike a thread that reaches QFile or any other Qt class, which must be a bps::QtThread.
void QueryDevices(HwinfoProbe::Impl& impl, Want want)
{
    std::optional<hwinfo::Gpu> gpu;
    std::optional<std::uint32_t> batteryIndex;
    std::unique_ptr<hwinfo::GpuSampler> sampler;
    if (want.gpu) {
        const hwinfo::GpuQuery query = want.vendor ? hwinfo::GpuQuery{} : hwinfo::GpuQuery::os_only();
        if (auto gpus = hwinfo::gpus(query); gpus.has_value() && !gpus->empty()) {
            gpu = gpus->front();
            sampler = std::make_unique<hwinfo::GpuSampler>(*gpu, query);
        }
    }
    if (want.battery) {
        // batteries() answers empty on a desktop; that answer is kept, so a machine without a battery never pays
        // for the query again.
        if (auto batteries = hwinfo::batteries(); batteries.has_value() && !batteries->empty())
            batteryIndex = batteries->front().index;
    }

    std::lock_guard<std::mutex> lock(impl.mutex);
    impl.gpu = std::move(gpu);
    impl.batteryIndex = batteryIndex;
    impl.sampler = std::move(sampler);
    impl.askedGpu = want.gpu;
    impl.askedVendor = want.vendor;
    impl.askedBattery = want.battery;
    impl.ready = true;
}

} // namespace

HwinfoProbe::HwinfoProbe() = default;

HwinfoProbe::~HwinfoProbe()
{
    if (impl_ && impl_->worker.joinable())
        impl_->worker.join();   // the query is short and bounded; there is no half-done state to protect
}

bool HwinfoProbe::Available() const { return true; }

void HwinfoProbe::Fill(Snapshot& snapshot) {
    if (!impl_) impl_ = std::make_unique<Impl>();
    Impl& impl = *impl_;

    const SensorGrants grants = SensorsPolicy::Instance().Read();
    const Want want{grants.gpuSensors, grants.gpuSensors && grants.gpuVendorData, grants.battery};

    bool needsQuery = false;
    std::thread finished;
    {
        std::lock_guard<std::mutex> lock(impl.mutex);
        // A grant that was OFF during the last query needs a new one: the device was never enumerated. Turning a
        // grant OFF needs nothing — the fill below simply stops asking.
        needsQuery = !impl.started
                  || (impl.ready
                      && ((want.gpu && !impl.askedGpu) || (want.vendor && !impl.askedVendor)
                          || (want.battery && !impl.askedBattery)));
        if (needsQuery) {
            impl.started = true;   // claim it here: a second caller must not start a second query
            impl.ready = false;
            finished = std::move(impl.worker);
        }
    }
    if (needsQuery) {
        if (finished.joinable())
            finished.join();   // the previous query, outside the lock (finished long ago in every real case)
        bool started = false;
        try {
            impl.worker = std::thread([&obj = impl, want] { QueryDevices(obj, want); });
            started = true;
        } catch (...) {
        }
        if (!started) {
            std::lock_guard<std::mutex> lock(impl.mutex);
            impl.started = false;   // no thread for it: the next sample tries again
        }
        return;   // this sample has nothing yet; the query runs off-thread
    }

    std::lock_guard<std::mutex> lock(impl.mutex);
    if (!impl.ready)
        return;   // still querying: the fields stay unknown (-1), the next sample has them

    // GPU engine load, only when the platform read nothing and the operator allows it. GpuSampler reports the
    // average since the last call, in [0, 1]; the first call after construction has just the baseline.
    if (impl.sampler && grants.gpuSensors && snapshot.gpuPct < 0.0) {
        if (auto status = impl.sampler->sample(); status.has_value() && status->utilization)
            snapshot.gpuPct = std::clamp(*status->utilization * 100.0, 0.0, 100.0);
    }

    // Battery, only when the native read found none and the operator allows it. A desktop stays -1.
    if (impl.batteryIndex && grants.battery && snapshot.batteryPercent < 0) {
        if (auto status = hwinfo::battery_status(*impl.batteryIndex); status.has_value()) {
            if (status->charge)
                snapshot.batteryPercent =
                    static_cast<int>(std::lround(std::clamp(*status->charge, 0.0, 1.0) * 100.0));
            switch (status->state) {
                case hwinfo::BatteryState::charging:
                    snapshot.batteryCharging = true;
                    snapshot.onBattery = false;
                    break;
                case hwinfo::BatteryState::discharging:
                    snapshot.batteryCharging = false;
                    snapshot.onBattery = true;
                    break;
                case hwinfo::BatteryState::full:
                case hwinfo::BatteryState::not_charging:
                    snapshot.batteryCharging = false;
                    snapshot.onBattery = false;
                    break;
                case hwinfo::BatteryState::unknown:
                    break;
            }
        }
    }
}

} // namespace bps::platform
