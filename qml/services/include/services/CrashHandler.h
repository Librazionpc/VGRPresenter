#pragma once

#include <QString>

void InstallCrashHandler();

QString ConsumePendingCrashSummary();

void WriteHangDump(const char *reason);

// The first line of every hang capture (crashes/hang-*-gdb.txt / -lldb.txt) written since argument values were
// switched off. The problem report exports only captures that start with it: an older one may hold argument
// values (a string argument could be the stream key — AGENTS.md: never in a report).
inline constexpr const char *kHangCaptureMarker = "# VGR hang capture: every thread, no argument values\n";

// Always-on diagnostic (BPS_GUI_STALL_MS=<ms>, default 100, 0 = off): a sampler thread that, whenever the interface thread has not ticked
// for that long, captures WHERE it is (module+offset frames) a few times during the stall and logs them.
void StartGuiStallSampler(int thresholdMs);

// Opt-in (BPS_LIVE_PROFILE=1, every OS): samples the live compose thread every ~3 ms and logs, every 15 s, the most
// frequent stacks (module+offset frames, resolve with gdb `info symbol`). Where the audience frame's time actually goes.
void StartLoopProfiler();

void VerifyForensicsTooling();