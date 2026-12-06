#pragma once

#include "core/common/LocalTime.hpp"
#include "modules/rendering/RenderTypes.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <ctime>
#include <format>
#include <functional>
#include <string>

namespace bps::rendering {
// A design's clock or timer item. What it shows depends on WHEN a frame is drawn, so the scene holds this
// description and the picture is made at draw time. The rules are the screens' own (LiveClock.qml and
// DesignPreview.qml): keep the two in step.
struct TimeFace {
    enum class Kind { Digital, Analog, Timer };
    enum class Count { Down, Up, ToTimeOfDay };

    Kind kind = Kind::Digital;
    Count count = Count::Down;         // a timer's way of counting
    bool hour12 = true;
    bool showSeconds = true;
    bool showDate = false;
    double durationSeconds = 300.0;    // ToTimeOfDay: the target, in seconds after midnight
    int64_t startedAtMs = 0;           // 0 = never started: the timer rests

    // The item's own box, in design (stage) units, and how many output pixels one unit is.
    float width = 160.0f, height = 40.0f;
    float scaleX = 1.0f, scaleY = 1.0f;

    bool hasColor = false;             // false = the screens' own colours for digits and hands
    Color color = Color::White();
    Color background = Color::Transparent();
    bool borderEnabled = false;
    float borderWidth = 0.0f;          // design units
    Color borderColor = Color::White();
    float radius = 0.0f;               // design units
    bool box = true;                   // a clock's plate (fill and border); off when it sits under the video
};

// A number that differs whenever two faces could look different at the same moment.
inline uint64_t TimeFaceSignature(const TimeFace& f) {
    const auto color = [](const Color& c) {
        return std::format("{:.3f},{:.3f},{:.3f},{:.3f}", c.r, c.g, c.b, c.a);
    };
    const std::string all = std::format(
        "{} {} {:d} {:d} {:d} {} {} {} {} {} {} {:d} {} {} {:d} {} {} {} {:d}",
        static_cast<int>(f.kind), static_cast<int>(f.count), f.hour12, f.showSeconds, f.showDate,
        f.durationSeconds, f.startedAtMs, f.width, f.height, f.scaleX, f.scaleY, f.hasColor, color(f.color),
        color(f.background), f.borderEnabled, f.borderWidth, color(f.borderColor), f.radius, f.box);
    return static_cast<uint64_t>(std::hash<std::string>{}(all));
}

// What a face shows at one moment.
struct TimeReading {
    std::string text;                  // digital clock and timer
    std::string date;                  // digital clock with the date on
    int hour = 0, minute = 0, second = 0;   // the analog hands (local time)
    int64_t nextChangeMs = 0;          // epoch ms at which the picture is next different
    std::string key;                   // equal keys = equal pictures
};

inline std::string FormatClockText(int hour, int minute, int second, bool hour12, bool showSeconds) {
    std::string suffix;
    if (hour12) {
        suffix = hour >= 12 ? " PM" : " AM";
        hour %= 12;
        if (hour == 0) hour = 12;
    }
    return showSeconds ? std::format("{:02}:{:02}:{:02}{}", hour, minute, second, suffix)
                       : std::format("{:02}:{:02}{}", hour, minute, suffix);
}

inline std::string FormatDurationText(int64_t totalSeconds) {
    const int64_t s = std::max<int64_t>(0, totalSeconds);
    return std::format("{:02}:{:02}:{:02}", s / 3600, (s % 3600) / 60, s % 60);
}

inline TimeReading ReadTimeFace(const TimeFace& face, int64_t nowMs) {
    TimeReading out;
    const std::time_t seconds = static_cast<std::time_t>(nowMs / 1000);
    const std::tm tm = bps::LocalTime(seconds);
    const int64_t nextSecond = (nowMs / 1000 + 1) * 1000;
    out.hour = tm.tm_hour;
    out.minute = tm.tm_min;
    out.second = std::min(tm.tm_sec, 59);
    out.nextChangeMs = nextSecond;
    if (face.kind == TimeFace::Kind::Timer) {
        const int64_t startedAt = face.startedAtMs > 0 ? face.startedAtMs : nowMs;
        const int64_t elapsed = static_cast<int64_t>(std::floor(static_cast<double>(nowMs - startedAt) / 1000.0));
        const int64_t duration = static_cast<int64_t>(face.durationSeconds);
        int64_t value = 0;
        if (face.count == TimeFace::Count::Up) {
            value = std::max<int64_t>(0, elapsed);
        } else if (face.count == TimeFace::Count::ToTimeOfDay) {
            value = duration - (tm.tm_hour * 3600 + tm.tm_min * 60 + out.second);
            if (value < 0) value += 86400;
        } else {
            value = std::max<int64_t>(0, duration - elapsed);
        }
        out.text = FormatDurationText(value);
        out.key = out.text;
        if (face.count != TimeFace::Count::ToTimeOfDay) {
            // Counted from its own start, not from the wall clock's second; a finished or unstarted one rests.
            const bool rests = face.startedAtMs <= 0 || (face.count == TimeFace::Count::Down && elapsed >= duration);
            out.nextChangeMs = rests ? INT64_MAX : startedAt + (elapsed + 1) * 1000;
        }
        return out;
    }
    if (face.kind == TimeFace::Kind::Analog) {
        // The minute hand creeps with the seconds, second hand or not.
        out.key = std::format("{}:{}:{}", out.hour % 12, out.minute, out.second);
        return out;
    }
    out.text = FormatClockText(out.hour, out.minute, out.second, face.hour12, face.showSeconds);
    if (face.showDate) {
        static constexpr const char* kDays[] = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday",
                                                "Friday", "Saturday"};
        static constexpr const char* kMonths[] = {"January", "February", "March", "April", "May", "June",
                                                  "July", "August", "September", "October", "November",
                                                  "December"};
        out.date = std::format("{}, {} {}", kDays[std::clamp(tm.tm_wday, 0, 6)],
                               kMonths[std::clamp(tm.tm_mon, 0, 11)], tm.tm_mday);
    }
    out.key = out.text + "|" + out.date;
    return out;
}
} // namespace bps::rendering
