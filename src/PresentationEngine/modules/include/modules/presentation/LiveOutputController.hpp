#pragma once

#include "core/common/Common.hpp"
#include "core/services/ServiceManager.hpp"
#include "core/threading/QtThread.hpp"
#include "modules/presentation/PresentationTypes.hpp"
#include "modules/rendering/RenderOutputs.hpp"   // rendering::Frame (the re-present copy)

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

namespace bps::presentation {
class PresentationEngine;
class Presentation;   // full type comes from PresentationTypes.hpp above
}
namespace bps::rendering {
class FrameBufferOutput;
class RenderEngine;
struct ReadingPointer;
}

namespace bps::live {
class LiveOutputController final : public IService {
public:
    static LiveOutputController& Instance();

    LiveOutputController(const LiveOutputController&) = delete;
    LiveOutputController& operator=(const LiveOutputController&) = delete;

    // --- Lifecycle (engine-wide contract) ---
    Result<void> Initialize() override;
    Result<void> Start() override;
    Result<void> Stop() override;
    Result<void> Shutdown() override;
    Result<void> Reload() override { return Ok(); }
    Result<void> Reset() override;
    HealthReport GetHealth() const override;
    Metrics MetricsSnapshot() const override;
    const char* ServiceName() const noexcept override { return "LiveOutputController"; }

    Result<void> StartFromOpenShow();
    Result<void> StartFromSlides(std::string_view name,
                                 const std::vector<presentation::Slide>& slides);
    Result<void> StopLive();
    void StopLiveAsync();

    bool IsLive() const noexcept { return running_.load(); }

    uint64_t ComposedFrames() const noexcept { return composedFrames_.load(); }
    uint64_t RepresentedFrames() const noexcept { return representedFrames_.load(); }
    uint64_t SharedOutputCopies() const noexcept { return sharedOutputCopies_.load(); }
    bool IsLiveContentReplacementPending() const noexcept {
        return liveContentReplacementPending_.load();
    }
    uint64_t FramesSent() const noexcept { return frames_.load(); }
    uint64_t PreviewFrames() const noexcept { return previewFrames_.load(); }

    Result<void> StartIdlePreview();
    void StopIdlePreview();
    bool IsPreviewing() const noexcept { return previewRunning_.load(); }

    // Test seam: render one frame now (the loop body's single iteration).
    Result<void> RenderOnce();

    // ---- THE READING SCROLL (Alt+Down / Alt+Up) ----------------------------
    void SetFlowChar(float chars) { FlowCharPush(chars); }
    // The two characters the current step glides between (-1,-1 = no step in flight): every output
    // turns them into whole lines of its own table (flowscroll::SnappedLineForChar).
    void SetFlowSpan(float fromChar, float toChar) {
        flowSpanFrom_.store(fromChar);
        flowSpanTo_.store(toChar);
    }
    // The position the outputs are drawn with: the stored number, and whether it is
    // still moving ("keep composing" — see FlowCharMoving).
    float FlowChar() const { return flowChar_.load(); }

    // The operator's pointer into the reading on air (rendering::ReadingPointer); empty `words` remove it. The loop
    // composes a new frame when it moves. Any thread.
    void SetReadingPointer(std::string before, std::string words, std::string after, uint32_t rgb = 0xFFC208);
    // The stretches the operator kept (rendering::ReadingPointer::kept): drawn with the pointer, wherever their words
    // show, until the operator takes them off. Replaces the whole list. Any thread.
    void SetKeptMarks(std::vector<rendering::ReadingPointer> kept);

    // ---- A READING PAGE COMMIT IS AN OFFSET UPDATE, NOT A NEW PICK ----------
    Result<void> UpdateReadingSlide(std::string_view name, const presentation::Slide& slide);

    // ---- A FUNCTIONS VARIABLE MOVED: REPAINT WHAT IS ALREADY ON AIR ---------
    // A slide's `{variable_<id>}` tokens are resolved when its SCENE is built, and a
    // built scene is cached — so the frame on air keeps the words it was built with.
    // The loop takes this flag and rebuilds every compiled scene in place (see
    // PresentationEngine::RebuildLiveScenes), then composes one frame: the slide on
    // air shows the edit without being re-picked or advanced. Any thread may call it
    // (the settings write is on the interface thread) — it only sets a flag.
    void RequestVariableRefresh() noexcept { variableRefreshPending_.store(true); }

    // ---- WHAT IS ON AIR, READ FROM THE INTERFACE THREAD ----------------------
    std::vector<presentation::Slide> OnAirSlidesSnapshot() const;
    bool OnAirSlideSnapshot(presentation::Slide& out) const;
    // The current index and the active set's size, from the same snapshot (what
    // the on-air mirror's title/index/total line reads).
    void OnAirPositionSnapshot(size_t& index, size_t& total) const;
    // Moves every time the snapshot is published: a reader that converted the snapshot for this serial (and the same
    // style revision) already has its answer and need not copy and convert it again.
    uint64_t OnAirSnapshotSerial() const;
    // The loop's own publish point (caller holds control_): copies the runtime's
    // active slides + current index into the snapshot above.
    void PublishOnAirSnapshot();

    static constexpr const char *kPreviewName = "__live_preview__";
    static constexpr int kFrameBufferWidth = 1920;
    static constexpr int kFrameBufferHeight = 1080;

private:
    LiveOutputController() = default;

    void Loop(uint64_t generation);
public:
    // Called once on the compose thread as its loop starts: lets the app (not the engine, which stays OS-free) learn which
    // thread that is, for the opt-in render-thread profiler (BPS_LIVE_PROFILE).
    static void SetLoopStartHook(std::function<void()> hook);
private:
    bool RepresentLastFrame(rendering::RenderEngine& render);
    void ApplyPendingLiveContent();
    // Puts `next` on air in place of liveContent_ and rebuilds its scenes; on a failed rebind the previous slides
    // are back on air. The ONE way liveContent_ is replaced while live: the interface thread steps through those
    // slides at the same time (see PresentationRuntime::LockContent). Caller holds control_ and has checked pres_.
    Result<void> ReplaceOnAir(presentation::Presentation next, rendering::RenderEngine& render);
    void ApplyPendingReadingSlide();
    // The shared off-air cleanup both stop paths run (unbind the runtime,
    // clear per-session state). Caller holds lifecycle_.
    Result<void> StopLiveTail();
    // The idle preview's own loop — see StartIdlePreview. Exits on its own
    // when the open show has been gone for kPreviewIdleTicks ticks.
    void PreviewLoop();
    // Stop the preview worker; callers already hold lifecycle_.
    void StopIdlePreviewLocked();
    Result<void> SyncWithDocument();
    // The runtime's state machine is in Live? (guards the swap-vs-open choice.)
    bool smIsLive() const;
    // Scene id of the runtime's current slide (empty when none).
    std::string CurrentSceneId() const;

    std::atomic<bool> running_{false};
    // ONE LIVE LOOP AT A TIME. A start bumps the generation and the loop it starts runs only while the generation is
    // still its own: StopLiveAsync only clears running_ and leaves the join to a reaper, so a Clear followed at once by
    // Go Live used to set running_ back before the old loop looked — and that loop carried on beside the new one (two
    // threads composing and sending every frame). A start also waits (briefly) for a retiring loop to finish.
    std::atomic<uint64_t> loopGeneration_{0};
    std::mutex retireMutex_;
    std::condition_variable retired_;
    int retiring_ = 0;   // loops handed to a reaper and not joined yet (retireMutex_)
    void WaitForRetiredLoop();
    // Starts the live loop for a new generation (caller holds lifecycle_).
    void LaunchLoop();
    // The preview feed output, registered once (both starts share it). Caller holds control_.
    void EnsurePreviewOutput(rendering::RenderEngine& render);
    std::atomic<bool> initialized_{false};
    std::atomic<uint64_t> frames_{0};
    // See ComposedFrames()/RepresentedFrames()/SharedOutputCopies().
    std::atomic<uint64_t> composedFrames_{0};
    std::atomic<uint64_t> representedFrames_{0};
    std::atomic<uint64_t> sharedOutputCopies_{0};
    std::shared_ptr<const rendering::Frame> lastComposedFrame_;
    // What the last iteration did and what it cost, published to Telemetry by
    // Loop() — OUTSIDE control_ (never call across the engine under this lock).
    enum class Phase : int { Skipped = 0, Composed = 1, Represented = 2 };
    std::atomic<int> lastPhase_{static_cast<int>(Phase::Skipped)};
    std::atomic<double> lastPhaseMs_{0.0};
    std::atomic<uint64_t> previewFrames_{0};
    std::atomic<int64_t> replaceStampMs_{0};
    QtThread worker_;   // QThreads, not std::thread: the loop paints text with Qt (see QtThread.hpp)
    std::mutex control_;   // start/stop vs. the loop's document sync
    std::mutex lifecycle_;
    std::mutex pendingContentMutex_;
    std::optional<presentation::Presentation> pendingLiveContent_;
    std::atomic<bool> liveContentReplacementPending_{false};
    struct PendingReading {
        std::string name;
        presentation::Slide slide;
    };
    std::mutex pendingReadingMutex_;
    std::optional<PendingReading> pendingReadingSlide_;
    std::atomic<bool> ownsOnAirContent_{false};
    bool readingFlowWindowMoved_ = false;
    std::string lastRenderedScene_;
    uint64_t lastStyleRevision_ = 0;
    // See RequestVariableRefresh: an edit waiting to be rebuilt into the scenes.
    std::atomic<bool> variableRefreshPending_{false};
    rendering::SlideFilterValues lastFilters_;
    std::string composedSceneForCost_;
    std::mutex costMutex_;
    std::chrono::steady_clock::time_point lastRaster_{};
    static constexpr int kHeartbeatMs = 1000;

    void FlowCharPush(float chars);
    void SeedFlowCharFromContent();
    bool FlowCharMoving(int64_t nowMs);
    std::atomic<float> flowChar_{0.0f};
    std::atomic<float> flowSpanFrom_{-1.0f};
    std::atomic<float> flowSpanTo_{-1.0f};
    std::atomic<int64_t> flowCharAtMs_{0};
    std::atomic<bool> flowCharSettle_{false};
    static constexpr int kFlowCharSettleMs = 60;

    std::chrono::steady_clock::time_point scrollComposedAt_{};
    static constexpr int kScrollComposeMs = 50;
    // What one frame of a moving scroll cost last time (compose + per-output passes).
    // The gate paces off it instead of a fixed 50 ms: at ~250 ms a frame, a fixed budget
    // let the loop rasterise back to back for the whole walk.
    double scrollFrameMs_ = 0.0;
    float lastComposedFlowChars_ = 0.0f;
    bool hasComposedFlow_ = false;

    std::mutex pointerMutex_;
    std::shared_ptr<const rendering::ReadingPointer> pointer_;     // pointerMutex_
    std::shared_ptr<const rendering::ReadingPointer> pointed_;     // pointerMutex_: the moving mark alone (null = none)
    std::shared_ptr<const std::vector<rendering::ReadingPointer>> kept_;   // pointerMutex_ (null = none)
    void PublishPointerLocked();                                   // pointer_ = pointed_ + kept_
    std::atomic<uint64_t> pointerRev_{0};
    uint64_t lastPointerRev_ = 0;                                  // the loop's own
    std::shared_ptr<const rendering::ReadingPointer> framePointer_; // the loop's own: this iteration's copy

    std::atomic<bool> previewRunning_{false};
    QtThread previewWorker_;
    presentation::PresentationEngine* presPreview_ = nullptr;
    static constexpr int kPreviewIntervalMs = 1000;
    // How many empty preview ticks in a row (no open show) before the worker
    // gives its thread back.
    static constexpr int kPreviewIdleTicks = 3;

    // The engine (fetched at Start, held by pointer — it is a Kernel
    // singleton that outlives this controller's worker thread).
    presentation::PresentationEngine* pres_ = nullptr;
    std::string boundPresentationId_;
    size_t lastCompiledCount_ = 0;
    presentation::Presentation liveContent_;
    std::shared_ptr<rendering::FrameBufferOutput> preview_;   // the QML feed

    void RenderPerOutputPasses(float contentScrollChars = 0.0f, float spanFrom = -1.0f, float spanTo = -1.0f);

    // The interface thread's copy of what is on air (see OnAirSlidesSnapshot).
    mutable std::mutex snapshotMutex_;
    std::vector<presentation::Slide> onAirSnapshot_;
    size_t onAirIndexSnapshot_ = 0;
    uint64_t onAirSnapshotSerial_ = 0;
};
} // namespace bps::live