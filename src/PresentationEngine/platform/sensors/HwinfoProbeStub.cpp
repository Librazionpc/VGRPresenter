// The probe WITHOUT the hwinfo tree (CMakeLists.txt: the vendor directory is absent). Nothing is filled, so
// the Linux and macOS backends keep exactly the values their own code reads. The type has to be complete here
// for the member's deleter.

#include "platform/sensors/HwinfoProbe.hpp"

namespace bps::platform {

struct HwinfoProbe::Impl {};

HwinfoProbe::HwinfoProbe() = default;
HwinfoProbe::~HwinfoProbe() = default;

bool HwinfoProbe::Available() const { return false; }

void HwinfoProbe::Fill(Snapshot&) {}

} // namespace bps::platform
