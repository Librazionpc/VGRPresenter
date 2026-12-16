#include "platform/common/Timer.hpp"

#include <ctime>
#include <thread>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <mmsystem.h>   // timeBeginPeriod / timeEndPeriod (winmm)
#endif

namespace bps::platform {
int64_t TimerImpl::NowNs() const {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(
               std::chrono::steady_clock::now().time_since_epoch())
        .count();
}

int64_t TimerImpl::WallClockMs() const {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
               std::chrono::system_clock::now().time_since_epoch())
        .count();
}

void TimerImpl::SleepMicros(int64_t micros) const {
    if (micros <= 0) return;
    std::this_thread::sleep_for(std::chrono::microseconds(micros));
}

void TimerImpl::RequestFineTimers(bool on) const {
#if defined(_WIN32)
    // 1 ms instead of the 15.6 ms default tick (links winmm). Windows counts the requests, so on/off must pair.
    if (on)
        timeBeginPeriod(1);
    else
        timeEndPeriod(1);
#else
    (void)on;   // Linux and macOS timers are already fine-grained
#endif
}

namespace {
ITimer::ClockParts FromTm(const std::tm& t) {
    ITimer::ClockParts p;
    p.year = t.tm_year + 1900;
    p.month = t.tm_mon + 1;
    p.day = t.tm_mday;
    p.hour = t.tm_hour;
    p.minute = t.tm_min;
    p.second = t.tm_sec;
    p.weekday = t.tm_wday;   // 0=Sunday (matches struct tm)
    return p;
}
} // namespace

ITimer::ClockParts TimerImpl::UtcNow() const {
    std::time_t t = std::time(nullptr);
    return FromTm(*std::gmtime(&t));
}

ITimer::ClockParts TimerImpl::LocalNow() const {
    std::time_t t = std::time(nullptr);
    return FromTm(*std::localtime(&t));
}
} // namespace bps::platform