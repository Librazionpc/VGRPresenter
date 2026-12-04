#include "services/CallTrace.h"

#include "services/CrashHandler.h"
#include "services/EngineBridge.h"
#include "services/EventBus.h"

#include <QCoreApplication>
#include <QDebug>
#include <QThread>
#include <QTimer>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <thread>

// ============================================================================
// ============================================================================

namespace calltrace {
namespace {
constexpr int kMaxDepth   = 32;    // deepest chain recorded (a diagnostic, not a stack)
constexpr int kSlotBytes  = 512;   // per-slot text; deeper chains are truncated with ">+…"
constexpr int kGuiSlots   = 8;     // GUI snapshot ring: one slot per publish, so a
constexpr int kLastSlots  = 16;    // reader is never reading the slot being rewritten

thread_local const char *t_names[kMaxDepth];
thread_local int t_depth = 0;

// GUI-thread snapshot ("what is the GUI thread inside right now?"), republished
// on entry AND exit.
char g_guiRing[kGuiSlots][kSlotBytes];
std::atomic<int> g_guiSlot{-1};

char g_lastRing[kLastSlots][kSlotBytes];
std::atomic<int> g_lastSlot{-1};

std::atomic<long long> g_lastHeartbeat{0};
std::atomic<long long> g_heartbeatCount{0};
constexpr long long kTicksBeforeWatchdogArms = 3;
std::atomic<bool> g_watchdogStop{false};

std::atomic<quintptr> g_guiThreadId{0};

bool onGuiThread()
{
    // Not marked yet (static init) → nobody is publishing to the GUI ring, which is correct:
    // there is no GUI thread to blame. QThread::currentThreadId() is the native id — it
    // never registers the caller with Qt (see markGuiThread in the header for why that matters).
    const quintptr gui = g_guiThreadId.load(std::memory_order_relaxed);
    return gui != 0 && reinterpret_cast<quintptr>(QThread::currentThreadId()) == gui;
}

// Renders the live chain into `out`, truncating rather than overflowing.
int renderChain(char *out)
{
    int written = 0;
    for (int i = 0; i < t_depth; ++i) {
        const char *name = t_names[i];
        if (name == nullptr) continue;
        const int len = static_cast<int>(std::strlen(name));
        if (written + len + 4 >= kSlotBytes) {
            // " +N" tells a reader the chain was cut, not that it ended here.
            std::snprintf(out + written, static_cast<size_t>(kSlotBytes - written),
                          "%s>+%d", i > 0 ? " > " : "", t_depth - i);
            return kSlotBytes - 1;
        }
        if (i > 0) {
            std::memcpy(out + written, " > ", 3);
            written += 3;
        }
        std::memcpy(out + written, name, static_cast<size_t>(len));
        written += len;
    }
    out[written] = '\0';
    return written;
}

void publish(char (*ring)[kSlotBytes], int slotCount, std::atomic<int> &slot)
{
    const int next = slot.load(std::memory_order_relaxed) + 1;
    char *dst = ring[next % slotCount];
    renderChain(dst);
    slot.store(next, std::memory_order_release);
}
} // namespace

// ---------------------------------------------------------------------------
// Breadcrumbs
// ---------------------------------------------------------------------------

Scope::Scope(const char *what)
    : onGuiThread_(false)
{
    if (t_depth < kMaxDepth) {
        t_names[t_depth] = what;
        ++t_depth;
    }
    // Publish the chain INCLUDING this entry: the deepest breadcrumb is the one
    // a crash or a hang happened in.
    publish(g_lastRing, kLastSlots, g_lastSlot);
    onGuiThread_ = onGuiThread();
    if (onGuiThread_)
        publish(g_guiRing, kGuiSlots, g_guiSlot);
}

Scope::~Scope()
{
    if (t_depth > 0) --t_depth;
    if (onGuiThread_)
        publish(g_guiRing, kGuiSlots, g_guiSlot);
}

QString current()
{
    char buf[kSlotBytes];
    renderChain(buf);
    return QString::fromUtf8(buf);
}

QString chain()
{
    // The sticky last-entered snapshot — readable after an unwind popped the
    // live chain (reportException's whole reason to exist).
    const int slot = g_lastSlot.load(std::memory_order_acquire);
    if (slot < 0) return QString();
    return QString::fromUtf8(g_lastRing[slot % kLastSlots]);
}

QString guiChain()
{
    const int slot = g_guiSlot.load(std::memory_order_acquire);
    if (slot < 0) return QString();
    return QString::fromUtf8(g_guiRing[slot % kGuiSlots]);
}

int guiChainRaw(const char **out)
{
    const int slot = g_guiSlot.load(std::memory_order_acquire);
    if (slot < 0) {
        if (out) *out = "";
        return 0;
    }
    const char *text = g_guiRing[slot % kGuiSlots];
    if (out) *out = text;
    return static_cast<int>(std::strlen(text));
}

// ---------------------------------------------------------------------------
// Liveness + the hang watchdog
// ---------------------------------------------------------------------------

void markGuiThread()
{
    g_guiThreadId.store(reinterpret_cast<quintptr>(QThread::currentThreadId()),
                        std::memory_order_relaxed);
}

bool onGuiThreadNow()
{
    return onGuiThread();
}

void heartbeat()
{
    g_lastHeartbeat.store(
        std::chrono::steady_clock::now().time_since_epoch().count(),
        std::memory_order_relaxed);
    g_heartbeatCount.fetch_add(1, std::memory_order_relaxed);
}

long long lastHeartbeatTicks() { return g_lastHeartbeat.load(std::memory_order_relaxed); }
unsigned long long heartbeatTickCount() { return static_cast<unsigned long long>(g_heartbeatCount.load(std::memory_order_relaxed)); }
unsigned long long guiNativeThreadId() { return static_cast<unsigned long long>(g_guiThreadId.load(std::memory_order_relaxed)); }

void installHangWatchdog(int stallSeconds)
{
    static std::atomic<bool> installed{false};
    if (installed.exchange(true))
        return;
    const auto threshold =
        std::chrono::seconds(stallSeconds > 0 ? stallSeconds : 5);
    // A raw std::thread, deliberately NOT a QThread: the whole point is to
    // observe a GUI thread that is no longer pumping its event loop.
    std::thread([threshold] {
        using namespace std::chrono_literals;
        // THE APP FROZE, OR THE PC DID? This thread sleeps 1 s and does almost nothing else, so when it wakes SECONDS
        // late, Windows was not running this process at all — paging to a full disk with no free RAM, the machine
        // asleep, or a driver holding every CPU. An interface stop that is mostly such time is the PC's, and is
        // reported as that (a "PcFreeze" warning, with a plain notice), never as a hang to hunt in our code. Found on
        // the field report of 2026-11-29: a "22.7 s hang" whose watchdog (5 s limit) and stall sampler (every 250 ms)
        // had both gone silent for the same 22 s, at 98% memory — the dump and gdb then photographed a recovered app.
        constexpr auto kStarvedWake = 2s;              // a 1 s sleep that came back this late (or more) is the PC
        std::chrono::steady_clock::duration starvedInStall{};   // time Windows did not run us, during this stop
        bool reported = false;
        bool pcReported = false;   // this stop's PcFreeze line is written (one per stop)
        const auto reportPcFreeze = [](double starvedSecs, double stalledSecs) {
            // The interface's own stop is only known while it lasts; once it ticks again, the lag tick has the number.
            const QString stop = stalledSecs >= starvedSecs
                ? QStringLiteral("; the interface had stopped for %1 s").arg(stalledSecs, 0, 'f', 1)
                : QString();
            EngineBridge::write(
                QStringLiteral("warning"), QStringLiteral("PcFreeze"),
                QStringLiteral("the PC froze, not the app: Windows did not run this app for %1 s (the watchdog's 1 s "
                               "sleep came back that late%2) — the computer was out of memory and paging, asleep, or "
                               "overloaded")
                    .arg(starvedSecs, 0, 'f', 1)
                    .arg(stop));
            EventBus::instance().notify(
                QStringLiteral("The computer stopped running VGRPresenter for %1 seconds — it is short of memory. "
                               "Closing other programs will help.")
                    .arg(starvedSecs, 0, 'f', 0),
                QStringLiteral("warning"), QStringLiteral("The computer froze"),
                QStringLiteral("app.pc.freeze"));
        };
        while (!g_watchdogStop.load(std::memory_order_relaxed)) {
            const auto sleptFrom = std::chrono::steady_clock::now();
            std::this_thread::sleep_for(1s);
            if (g_watchdogStop.load(std::memory_order_relaxed)) return;
            const auto now = std::chrono::steady_clock::now();
            const auto wokeLate = now - sleptFrom - std::chrono::steady_clock::duration(1s);
            if (wokeLate >= 250ms)
                starvedInStall += wokeLate;
            const long long ticks = g_lastHeartbeat.load(std::memory_order_relaxed);
            // Not armed yet: the event loop has not ticked a few times, so a
            // quiet GUI thread is startup, not a stall.
            if (g_heartbeatCount.load(std::memory_order_relaxed) < kTicksBeforeWatchdogArms) {
                starvedInStall = {};
                continue;
            }
            const auto last = std::chrono::steady_clock::time_point(
                std::chrono::steady_clock::duration(ticks));
            const auto stalled = std::max(now - last, std::chrono::steady_clock::duration{});
            const auto inSecs = [](auto d) { return std::chrono::duration<double>(d).count(); };
            if (stalled < threshold) {
                // A short interface stop (or none) — but if this very sleep came back seconds late, the PC still froze.
                // Usual order when Windows runs us again: the interface thread (above normal) ticks FIRST, so the stop
                // already reads as over here — report before the count below is cleared.
                if (wokeLate >= kStarvedWake && !pcReported) {
                    reportPcFreeze(inSecs(std::max(starvedInStall, wokeLate)), inSecs(stalled));
                    pcReported = true;
                }
                reported = false;   // recovered; re-arm for the next one
                if (stalled < 1s) {
                    // The interface is ticking: this stop (if any) is over, so is its count of time the PC took.
                    starvedInStall = {};
                    pcReported = false;
                }
                continue;
            }
            if (reported) continue;   // one report per stall, not one per second
            reported = true;
            // Most of this stop was time Windows did not run us: the PC's freeze. No dump and no gdb — they would only
            // photograph an app that is running again, and starting gdb on a machine that is paging makes it worse.
            if (starvedInStall >= kStarvedWake && starvedInStall * 2 >= stalled) {
                if (!pcReported)
                    reportPcFreeze(inSecs(starvedInStall), inSecs(stalled));
                pcReported = true;
                continue;
            }
            const QString where = guiChain();
            const double secs = inSecs(stalled);
            // The app's own hang — and how much of it, if any, was the PC (under half, or it would be a PcFreeze).
            const QString pcShare = starvedInStall >= 250ms
                ? QStringLiteral(" (Windows did not run the app for %1 s of it)").arg(inSecs(starvedInStall), 0, 'f', 1)
                : QString();
            {
                const QByteArray reason = (QStringLiteral("GUI thread has not ticked for %1 s").arg(secs, 0, 'f', 1)
                                           + pcShare).toUtf8();
                WriteHangDump(reason.constData());
            }
            EngineBridge::write(
                QStringLiteral("error"), QStringLiteral("HangWatchdog"),
                QStringLiteral("GUI thread has not ticked for %1 s%3 — it was inside: %2")
                    .arg(secs, 0, 'f', 1)
                    .arg(where.isEmpty()
                             ? QStringLiteral("(no instrumented call in flight — the stall is outside the traced entry points)")
                             : where)
                    .arg(pcShare));
            EventBus::instance().notify(
                QStringLiteral("The interface stopped responding for %1 s. It was inside: %2")
                    .arg(secs, 0, 'f', 1)
                    .arg(where.isEmpty() ? QStringLiteral("(an untraced call)") : where),
                QStringLiteral("error"), QStringLiteral("Interface stalled"),
                QStringLiteral("app.ui.hang"));
        }
    }).detach();
}

void shutdown()
{
    g_watchdogStop.store(true, std::memory_order_relaxed);
}

// ---------------------------------------------------------------------------
// Exception reporting
// ---------------------------------------------------------------------------

void reportException(const char *what, const char *detail)
{
    const QString where = chain();
    const QString message = QStringLiteral("Caught %1: %2 — last call in flight: %3")
                                .arg(QString::fromUtf8(what != nullptr ? what : "exception"),
                                     QString::fromUtf8(detail != nullptr ? detail : ""),
                                     where.isEmpty()
                                         ? QStringLiteral("(none instrumented — the fault is outside the traced entry points)")
                                         : where);
    EngineBridge::write(QStringLiteral("error"), QStringLiteral("Exception"), message);
    EventBus::instance().notify(message, QStringLiteral("error"),
                                QStringLiteral("Unexpected error"),
                                QStringLiteral("app.exception"));
}

// ---------------------------------------------------------------------------
// Self-test
// ---------------------------------------------------------------------------

void runEnvSelfTest()
{
    const bool wantTraceProbe = qEnvironmentVariableIsSet("VGR_CALLTRACE_SELFTEST");
    const bool wantHangProbe = qEnvironmentVariableIsSet("VGR_HANG_SELFTEST");
    const bool wantBoundaryProbe = qEnvironmentVariableIsSet("VGR_BOUNDARY_SELFTEST");
    if (!wantTraceProbe && !wantHangProbe && !wantBoundaryProbe)
        return;
    if (wantTraceProbe) {
        EngineBridge::write(QStringLiteral("info"), QStringLiteral("CallTrace"),
                            QStringLiteral("self-test: expecting ONE annotated warning and ONE 'Caught ...' exception line below"));
        Scope outer("CallTraceSelfTest.outer");
        {
            Scope inner("CallTraceSelfTest.inner");
            qWarning("CallTrace self-test: a warning raised inside a breadcrumb");
        }
        try {
            throw std::runtime_error("CallTrace self-test exception");
        } catch (const std::exception &e) {
            reportException(e.what(), "raised by the VGR_CALLTRACE_SELFTEST probe");
        }
        EngineBridge::write(QStringLiteral("info"), QStringLiteral("CallTrace"),
                            QStringLiteral("self-test done"));
    }

    if (wantHangProbe) {
        QTimer::singleShot(2000, [] {
            Scope stall("HangSelfTest.blockingTheGuiThread");
            EngineBridge::write(QStringLiteral("info"), QStringLiteral("CallTrace"),
                                QStringLiteral("hang self-test: blocking the GUI thread for 7 s — the watchdog must report it naming this call"));
            std::this_thread::sleep_for(std::chrono::seconds(7));
        });
    }

    if (wantBoundaryProbe) {
        QTimer::singleShot(2500, [] {
            Scope throwing("BoundarySelfTest.throwingFromEventHandler");
            EngineBridge::write(QStringLiteral("info"), QStringLiteral("CallTrace"),
                                QStringLiteral("boundary self-test: throwing out of an event handler — the app must report it and stay alive"));
            throw std::runtime_error("BoundarySelfTest exception");
        });
    }
}
} // namespace calltrace