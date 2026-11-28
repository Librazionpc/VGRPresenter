#pragma once

// A hook EVERY log record passes through first — before the global level, the floor (the shipped app keeps warnings
// and errors only) and the category filters — on whatever thread logged it. It is for a recorder that counts what went
// wrong even when the quiet log does not keep the line (the app's field recorder, FieldReportService: a held reading
// step or an NDI output falling behind is an Info line the shipped log drops).
//
// One tap at a time; nullptr removes it. The tap must be cheap and must NOT log (it runs inside Logger::Log).
// Its own header so the hook does not touch every file that includes Logger.hpp.

#include "core/common/Common.hpp"

#include <string_view>

namespace bps::logging {

using LogTapFn = void (*)(LogLevel level, std::string_view module, std::string_view category, std::string_view message);

void SetLogTap(LogTapFn tap) noexcept;
LogTapFn CurrentLogTap() noexcept;

} // namespace bps::logging
