#pragma once

#include "core/common/Common.hpp"

#include <string>
#include <thread>

namespace bps::platform {
class IThreading {
public:
    virtual ~IThreading() = default;

    virtual unsigned HardwareConcurrency() const = 0;

    virtual Result<void> SetCurrentThreadName(std::string_view name) = 0;
    virtual std::string CurrentThreadName() const = 0;
    virtual uint64_t CurrentThreadId() const = 0;   // OS thread id (tid)

    // Pin `thread` to `cpu` (0-based logical CPU). Unsupported where the OS
    // does not allow it.
    virtual Result<void> SetThreadAffinity(std::thread& thread, unsigned cpu) = 0;

    // The same, for a thread known only by its OS thread id (a QtThread: its handle is not a
    // std::thread). Where the OS cannot do it the answer is Unsupported.
    virtual Result<void> SetThreadAffinityById(uint64_t nativeThreadId, unsigned cpu) {
        (void)nativeThreadId; (void)cpu;
        return Error::Make(Err::Unsupported, "Threading", "affinity by thread id is not available here");
    }

    virtual Result<void> SetCurrentThreadPriority(int priority) = 0;

    // The logical CPUs THIS PROCESS may run on — its affinity (a VM, a job object, a pinned run), never more than
    // HardwareConcurrency(). Worker pools and the output threads' priority size themselves by this: a pool sized for
    // the whole machine, on a process allowed two cores, is a crowd of threads queuing for them.
    virtual unsigned AvailableCpus() const { return HardwareConcurrency(); }
};

// THE PRIORITY OF THE THREADS THAT COMPOSE AND SEND THE PICTURE (the live loop, its raster workers, the GPU executor,
// the NDI feed). Above normal only where the machine has room to spare (more than four CPUs this process may use): there
// it keeps the picture steady against the rest of the machine at no cost to anything. On a SMALL machine they run at
// normal priority, level with the interface thread: above it, a two- or four-core laptop handed every spare moment to
// the outputs and the window stopped answering — an output may drop a frame there, the operator's window may not.
inline int OutputThreadPriority(const IThreading& threading) {
    return threading.AvailableCpus() > 4 ? 4 : 3;
}

// THE OPERATOR'S WINDOW: the interface thread and the thread that draws the main window run above normal on every
// machine. Level with everything else was not enough: on a busy four-core laptop (the low-end soak: two other busy
// programs, three NDI outputs) the interface thread got a third of a core while it had work, and every binding,
// layout and press stretched into 1-3 s freezes. It is ONE thread that is idle almost all the time, so above normal
// costs the outputs at most one core, and only while the operator's window has something to do.
inline int InterfaceThreadPriority() {
    return 4;
}
} // namespace bps::platform