#include "core/common/StageTiming.hpp"
#include "modules/presentation/LiveOutputController.hpp"

#include "core/config/Json.hpp"
#include "core/logging/Logger.hpp"
#include "modules/presentation/CompositorState.hpp"
#include "modules/presentation/PresentationDocument.hpp"
#include "modules/presentation/PresentationEngine.hpp"
#include "modules/presentation/PresentationTypes.hpp"
#include "modules/presentation/SceneBuilder.hpp"
#include "modules/rendering/RenderEngine.hpp"
#include "modules/rendering/RenderTypes.hpp"
#include "modules/settings/Telemetry.hpp"
#include "platform/PlatformAccessor.hpp"
#include "platform/IPlatform.hpp"   // the live rate/frame-cost curve

#include <algorithm>
#include <chrono>
#include <algorithm>  // std::max, std::clamp — the glide's pace
#include <cmath>      // std::pow — the glide's curves
#include <utility>

namespace bps::live {
namespace presentation = bps::presentation;
namespace rendering = bps::rendering;

namespace {
// The 60Hz render target — the same budget the RenderEngine counts drops
// against and the Telemetry module assumes.
constexpr double kFrameSeconds = 1.0 / 60.0;
constexpr double kSyncSeconds = 1.0;

Result<void> RebindPausedRuntime(presentation::PresentationEngine& pres,
                                 const std::string& presentationId) {
    (void)pres.Close();
    auto open = pres.Open(presentationId);
    if (!open.ok()) return open.error();
    auto compile = pres.Compile(presentationId);
    if (!compile.ok()) return compile.error();
    auto prepare = pres.Prepare(presentationId);
    if (!prepare.ok()) return prepare.error();
    return Ok();
}

uint64_t HashSlideContent(const bps::presentation::Slide& s) {
    uint64_t h = 1469598103934665603ull;   // FNV offset basis
    const auto mix = [&h](uint64_t v) {
        h ^= v;
        h *= 1099511628211ull;             // FNV prime
    };
    const auto mixStr = [&h, &mix](std::string_view sv) {
        mix(sv.size());
        for (const char c : sv) mix(static_cast<unsigned char>(c));
    };
    mixStr(s.id);
    mixStr(s.title);
    mixStr(s.text);
    mix(s.blocks.size());
    for (const auto& b : s.blocks) {
        mixStr(b.id);
        mixStr(b.kind);
        mixStr(b.text);
        mixStr(b.bind);
    }
    mix(s.clearStage ? 1u : 0u);
    return h;
}

// The slide's meta WITHOUT its "ref" fields: the reference label ("Genesis 1:5") follows the walk from verse to verse while the
// pick stays the same pick, so a label change alone must not be mistaken for a new pick.
std::string MetaApartFromRef(const std::string& metaJson) {
    auto parsed = json::Parse(metaJson);
    if (!parsed.ok() || !parsed.value().asObject())
        return metaJson;
    json::Value::Object object = *parsed.value().asObject();
    object.erase("ref");
    object.erase("refFull");   // (the label's other forms move with it)
    object.erase("refLast");
    return json::Value(std::move(object)).ToString();
}

// The blocks with the reference label's text blanked: the label (a block bound to "ref") changes with the walk too.
std::vector<bps::presentation::ContentBlock> BlocksApartFromRef(std::vector<bps::presentation::ContentBlock> blocks) {
    for (auto& block : blocks)
        if (block.bind == "ref")
            block.text.clear();
    return blocks;
}

bool SamePickApartFromReading(const bps::presentation::Slide& a,
                              const bps::presentation::Slide& b) {
    return a.title == b.title && a.text == b.text && a.notes == b.notes
        && a.tags == b.tags && a.sections == b.sections && a.assetIds == b.assetIds
        && a.hidden == b.hidden && a.transitionIn == b.transitionIn
        && a.transitionMs == b.transitionMs && a.durationMs == b.durationMs
        && (a.blocks == b.blocks || BlocksApartFromRef(a.blocks) == BlocksApartFromRef(b.blocks))
        && a.background == b.background
        && a.filters == b.filters
        && (a.metaJson == b.metaJson || MetaApartFromRef(a.metaJson) == MetaApartFromRef(b.metaJson))
        && a.categoryId == b.categoryId && a.clearStage == b.clearStage;
}

bps::presentation::Presentation TempContent(const std::string& name,
                                            const std::vector<bps::presentation::Slide>& slides) {
    bps::presentation::Presentation content;
    content.id = "temp:" + name;
    content.name = name;
    content.slides = slides;
    for (size_t i = 0; i < content.slides.size(); ++i) {
        content.slides[i].id = std::format("{}-{}-{:016x}", content.id, i + 1,
                                           HashSlideContent(content.slides[i]));
    }
    content.createdAt = content.modifiedAt = std::chrono::system_clock::now();
    return content;
}
} // namespace

LiveOutputController& LiveOutputController::Instance() {
    static LiveOutputController instance;
    return instance;
}

Result<void> LiveOutputController::Initialize() {
    initialized_.store(true);
    return Ok();
}

Result<void> LiveOutputController::Start() {
    return Ok();   // the loop starts on StartFromOpenShow, not at boot
}

Result<void> LiveOutputController::Stop() {
    (void)StopLive();
    StopIdlePreview();
    return Ok();
}

Result<void> LiveOutputController::Shutdown() {
    (void)StopLive();
    StopIdlePreview();
    initialized_.store(false);
    return Ok();
}

Result<void> LiveOutputController::Reset() {
    (void)StopLive();
    StopIdlePreview();
    frames_.store(0);
    previewFrames_.store(0);
    replaceStampMs_.store(0);
    return Ok();
}

HealthReport LiveOutputController::GetHealth() const {
    HealthReport r;
    r.state = HealthState::Healthy;
    r.detail = std::format("live={} frames={}", running_.load(), frames_.load());
    return r;
}

Metrics LiveOutputController::MetricsSnapshot() const {
    Metrics m;
    m.errorCount = 0;
    m.threadCount = running_.load() ? 1 : 0;
    m.health = HealthState::Healthy;
    return m;
}

// ---------------------------------------------------------------------------
// Program start/stop
// ---------------------------------------------------------------------------
Result<void> LiveOutputController::StartFromOpenShow() {
    auto& render = rendering::RenderEngine::Instance();

    std::lock_guard<std::mutex> lifecycleLock(lifecycle_);
    if (running_.load()) return Ok();   // already live
    WaitForRetiredLoop();               // lock-ok: bounded (250 ms) wait for a loop already told to stop; the reaper that ends it never takes lifecycle_ (before control_: that loop may need it for its last frame)
    std::lock_guard<std::mutex> lock(control_);

    // The live loop owns the pipeline from here on; the idle preview would
    // only compete with it for the render engine.
    StopIdlePreviewLocked();

    presentation::PresentationEngine& pres = presentation::PresentationEngine::Instance();
    auto doc = pres.Document();
    if (!doc || !doc->HasDocument())
        return Error::Make(Err::InvalidState, "LiveOutputController",
                           "no show is open; open a show before going live");

    const presentation::Presentation snapshot = doc->Snapshot();
    if (snapshot.slides.empty())
        return Error::Make(Err::InvalidState, "LiveOutputController",
                           "the open show has no slides to put on air");

    pres_ = &pres;
    boundPresentationId_.clear();
    lastCompiledCount_ = 0;
    ownsOnAirContent_.store(false);   // a show's document is not ours to rewrite

    liveContent_ = snapshot;

    EnsurePreviewOutput(render);

    (void)pres.PutPresentation(liveContent_);
    auto live = pres.PresentLive(liveContent_);
    if (!live.ok())
        return live.error();
    boundPresentationId_ = liveContent_.id;
    lastCompiledCount_ = liveContent_.slides.size();
    // THE FIRST PICTURE IS ON AIR NOW: publish it for the interface thread (see
    // OnAirSlidesSnapshot) before the loop starts reading from it.
    PublishOnAirSnapshot();

    // Render loop — one worker thread at the frame target. Detached cleanly:
    // Stop() joins, Kernel shutdown calls Stop().
    LaunchLoop();

    Logger::Instance().Info(
        std::format("live output started: show '{}' ({} slides)", liveContent_.name,
                    liveContent_.slides.size()),
        "LiveOutputController");
    return Ok();
}

// ---------------------------------------------------------------------------
// Any-content start (scripture verses, sermons, media items -> on air)
// ---------------------------------------------------------------------------
Result<void> LiveOutputController::StartFromSlides(std::string_view name,
                                                   const std::vector<presentation::Slide>& slides) {
    // Hoisted out of both gates below (plain singleton getter) — see
    // StartFromOpenShow's note and tools/check_lock_scope.mjs.
    auto& render = rendering::RenderEngine::Instance();

    if (slides.empty())
        return Error::Make(Err::InvalidState, "LiveOutputController",
                           "nothing selected to put on air");
    // Same lifecycle gate as StartFromOpenShow (the fast GO LIVE -> STOP
    // crash) — held for the whole body.
    std::lock_guard<std::mutex> lifecycleLock(lifecycle_);
    presentation::Presentation content = TempContent(std::string(name), slides);

    presentation::PresentationEngine& pres = presentation::PresentationEngine::Instance();

    if (running_.load()) {
        std::lock_guard<std::mutex> pendingLock(pendingContentMutex_);
        pendingLiveContent_ = std::move(content);
        liveContentReplacementPending_.store(true);
        return Ok();
    }

    // Live takes priority over the idle preview (see StartFromOpenShow).
    StopIdlePreviewLocked();

    if (!running_.load()) {
        WaitForRetiredLoop();   // lock-ok: bounded (250 ms) wait for a loop already told to stop; its reaper never takes lifecycle_ (see StartFromOpenShow)
        std::lock_guard<std::mutex> lock(control_);
        pres_ = &pres;

        // The preview feed (same registration as StartFromOpenShow).
        EnsurePreviewOutput(render);

        liveContent_ = std::move(content);
        (void)pres.PutPresentation(liveContent_);
        auto live = pres.PresentLive(liveContent_);
        if (!live.ok()) {
            liveContent_ = presentation::Presentation{};
            return live.error();
        }

        boundPresentationId_.clear();   // not the document show; the sync stays out
        ownsOnAirContent_.store(true);  // ours to re-write (see UpdateReadingSlide)
        lastCompiledCount_ = liveContent_.slides.size();
        lastRenderedScene_.clear();
        lastStyleRevision_ = 0;
        SeedFlowCharFromContent();
        // THE FIRST PICTURE IS ON AIR (see OnAirSlidesSnapshot): the interface
        // thread reads THIS, never the runtime's raw pointer the loop owns.
        PublishOnAirSnapshot();

        LaunchLoop();
        Logger::Instance().Info(
            std::format("live output started from content: '{}' ({} slides)", liveContent_.name,
                        liveContent_.slides.size()),
            "LiveOutputController");
        return Ok();
    }

    std::lock_guard<std::mutex> lock(control_);
    pres_ = &pres;
    auto swap = ReplaceOnAir(std::move(content), render);
    if (!swap.ok())
        return swap.error();
    ownsOnAirContent_.store(true);   // ours to re-write (see UpdateReadingSlide)
    lastCompiledCount_ = liveContent_.slides.size();
    lastRenderedScene_.clear();
    lastStyleRevision_ = 0;
    SeedFlowCharFromContent();
    PublishOnAirSnapshot();   // the slides the interface thread may now read
    // Start the operator-visible clock: the loop reports how long this replace
    // took to reach the preview (see the publish in RenderOnce).
    replaceStampMs_.store(std::chrono::duration_cast<std::chrono::milliseconds>(
                              std::chrono::steady_clock::now().time_since_epoch()).count());
    Logger::Instance().Info(
        std::format("live output replaced with content: '{}' ({} slides)", liveContent_.name,
                    liveContent_.slides.size()),
        "LiveOutputController");
    return Ok();
}

Result<void> LiveOutputController::UpdateReadingSlide(std::string_view name,
                                                     const presentation::Slide& slide) {
    if (!running_.load())
        return Error::Make(Err::InvalidState, "LiveOutputController",
                           "no reading pick is on air");
    std::lock_guard<std::mutex> pendingLock(pendingReadingMutex_);
    pendingReadingSlide_ = PendingReading{std::string(name), slide};
    return Ok();
}

void LiveOutputController::ApplyPendingReadingSlide() {
    std::optional<PendingReading> pending;
    {
        std::lock_guard<std::mutex> pendingLock(pendingReadingMutex_);
        if (!pendingReadingSlide_)
            return;
        pending = std::move(*pendingReadingSlide_);
        pendingReadingSlide_.reset();
    }
    // True while the commit turns out to need a REAL re-commit instead.
    bool commitWhole = true;
    {
        std::lock_guard<std::mutex> lock(control_);
        if (!running_.load() || !pres_)
            return;
        const presentation::Presentation* active = pres_->Runtime().ActivePresentation();
        const presentation::Slide* current = pres_->CurrentSlide();
        const bool readingWindowChanged =
            current && current->flowText != pending->slide.flowText;
        if (readingWindowChanged)
            readingFlowWindowMoved_ = true;
        if (ownsOnAirContent_.load() && current && active && active == &liveContent_) {
            presentation::Slide* onAir = nullptr;
            for (size_t i = 0; i < liveContent_.slides.size(); ++i) {
                if (&liveContent_.slides[i] == current) {
                    onAir = &liveContent_.slides[i];
                    break;
                }
            }
            if (onAir && SamePickApartFromReading(*onAir, pending->slide)) {
                onAir->flowText = pending->slide.flowText;
                onAir->flowChar = pending->slide.flowChar;
                onAir->flowBreaks = pending->slide.flowBreaks;   // cut together with the text
                onAir->metaJson = pending->slide.metaJson;       // (the reference label may have moved with the walk)
                onAir->blocks = pending->slide.blocks;           // ...and it is a block bound to "ref"
                lastRenderedScene_.clear();
                commitWhole = false;
                PublishOnAirSnapshot();
                Logger::Instance().Info(
                    std::format("reading page kept on air: window {} ({} char(s)), resting at "
                                "{:.2f} — no content replacement",
                                readingWindowChanged ? "moved" : "same", onAir->flowText.size(),
                                onAir->flowChar),
                    "LiveOutputController");
            }
        }
    }
    if (!commitWhole)
        return;
    {
        std::lock_guard<std::mutex> pendingLock(pendingContentMutex_);
        pendingLiveContent_ = TempContent(pending->name, {pending->slide});
        liveContentReplacementPending_.store(true);
    }
    Logger::Instance().Info(
        std::format("reading commit needs a new pick ('{}'): queued as a content replacement",
                    pending->name),
        "LiveOutputController");
}

Result<void> LiveOutputController::StopLive() {
    // LIFECYCLE GATE: serializes against StartFrom* so a stop can never join
    // a half-built start (or let a start assign over a joinable thread).
    std::lock_guard<std::mutex> lifecycleLock(lifecycle_);
    bool wasRunning = running_.exchange(false);
    if (wasRunning) {
        if (worker_.joinable())
            worker_.join();
        Logger::Instance().Info("live output stopped", "LiveOutputController");
    }

    // ---- THREAD LIFECYCLE MOP-UP (the stop-then-start crash's other half):
    if (worker_.joinable())
        worker_.join();
    return StopLiveTail();   // lock-ok: the lifecycle gate is what orders it against a concurrent start (the crash it prevents)
}

void LiveOutputController::StopLiveAsync() {
    std::lock_guard<std::mutex> lifecycleLock(lifecycle_);
    if (!running_.exchange(false)) {
        (void)StopLiveTail();   // lock-ok: the lifecycle gate is what orders it against a concurrent start (see StopLive)
        return;
    }
    // Take the worker handle by moving it out under the gate — StopLive()'s
    // mop-up (or a later start) can then never see a joinable stale handle.
    QtThread doomed = std::move(worker_);
    worker_ = QtThread();
    {
        std::lock_guard<std::mutex> lock(retireMutex_);
        ++retiring_;
    }
    std::thread reaper([this, doomed = std::move(doomed)]() mutable {
        if (doomed.joinable())
            doomed.join();
        {
            std::lock_guard<std::mutex> lock(retireMutex_);
            --retiring_;
        }
        retired_.notify_all();
        Logger::Instance().Info("live output stopped", "LiveOutputController");
    });
    reaper.detach();   // a start waits for it (WaitForRetiredLoop); the loop generation stops it either way
}

// A start right after StopLiveAsync: give the retiring loop its last frame to finish (it has already been told to
// stop) so the new loop never composes beside it. Bounded — a loop stuck longer than that is stopped by the
// generation check instead, the moment it looks.
void LiveOutputController::WaitForRetiredLoop() {
    std::unique_lock<std::mutex> lock(retireMutex_);
    retired_.wait_for(lock, std::chrono::milliseconds(250), [this] { return retiring_ == 0; });
}

void LiveOutputController::LaunchLoop() {
    const uint64_t generation = loopGeneration_.fetch_add(1) + 1;
    running_.store(true);
    worker_ = QtThread([this, generation]() { Loop(generation); });
}

void LiveOutputController::EnsurePreviewOutput(rendering::RenderEngine& render) {
    if (!preview_) {
        auto existing = render.GetOutput(kPreviewName);
        if (existing.ok())
            preview_ = std::static_pointer_cast<rendering::FrameBufferOutput>(existing.value());
        else
            preview_ = std::make_shared<rendering::FrameBufferOutput>(
                rendering::OutputKind::Preview, kPreviewName,
                rendering::Size(kFrameBufferWidth, kFrameBufferHeight));
        (void)render.AddOutput(preview_);
    }
    preview_->SetEnabled(true);
}

// The shared off-air cleanup both stop paths run: unbind the runtime, clear
// the per-session state. Caller holds lifecycle_; takes control_ itself.
Result<void> LiveOutputController::StopLiveTail() {
    {
        std::lock_guard<std::mutex> pendingLock(pendingContentMutex_);
        pendingLiveContent_.reset();
        liveContentReplacementPending_.store(false);
    }
    {
        std::lock_guard<std::mutex> pendingLock(pendingReadingMutex_);
        pendingReadingSlide_.reset();
    }
    ownsOnAirContent_.store(false);   // nothing of ours is on air any more
    presentation::PresentationEngine* toClose = nullptr;
    {
        std::lock_guard<std::mutex> lock(control_);
        toClose = pres_;
        pres_ = nullptr;
        boundPresentationId_.clear();
        lastCompiledCount_ = 0;
        if (toClose) {
            auto hold = toClose->Runtime().LockContent();
            toClose->Runtime().ReleaseSlides();
            liveContent_ = presentation::Presentation{};
        } else {
            liveContent_ = presentation::Presentation{};
        }
        lastRenderedScene_.clear();
        lastStyleRevision_ = 0;
        // OFF AIR: the interface thread's copy goes with it, or a surface would
        // keep composing the session that just ended.
        PublishOnAirSnapshot();
    }
    if (toClose) (void)toClose->Close();
    return Ok();
}

// ---------------------------------------------------------------------------
// The loop
// ---------------------------------------------------------------------------
namespace {
std::function<void()>& LoopStartHook() { static std::function<void()> hook; return hook; }
}
void LiveOutputController::SetLoopStartHook(std::function<void()> hook) { LoopStartHook() = std::move(hook); }

void LiveOutputController::Loop(uint64_t generation) {
    if (const auto& hook = LoopStartHook(); hook)
        hook();
    // The thread that composes what goes to air: above normal where the machine has cores to spare, level with the
    // interface on a small one — the window must keep answering there (platform::OutputThreadPriority).
    if (platform::PlatformAccessor::Installed()) {
        auto& threading = platform::PlatformAccessor::Get().Threading();
        (void)threading.SetCurrentThreadPriority(platform::OutputThreadPriority(threading));
    }
    auto& telemetry = settings::Telemetry::Instance();
    auto& render = rendering::RenderEngine::Instance();
    auto last = std::chrono::steady_clock::now();
    double syncAccum = 0.0;
    uint64_t styleRevision = 0;
    {
        std::lock_guard<std::mutex> lock(control_);
        if (pres_) styleRevision = pres_->Runtime().StyleRevision();
    }
    while (running_.load() && loopGeneration_.load() == generation) {
        const auto now = std::chrono::steady_clock::now();
        double dt = std::chrono::duration<double>(now - last).count();
        last = now;

        ApplyPendingLiveContent();   // a whole new pick always wins over a page commit

        {
            // Under control_: a stop on the interface thread unbinds pres_ and closes the runtime.
            std::lock_guard<std::mutex> lock(control_);
            if (pres_ && pres_->Runtime().StyleRevision() != styleRevision) {
                styleRevision = pres_->Runtime().StyleRevision();
                (void)pres_->RebuildLiveScenes(render);
            }
        }

        syncAccum += dt;
        if (syncAccum >= kSyncSeconds) {
            syncAccum = 0.0;
            (void)SyncWithDocument();   // best-effort; a failing sync skips a beat
        }

        (void)RenderOnce();

        const int phase = lastPhase_.load();
        if (phase != static_cast<int>(Phase::Skipped)) {
            telemetry.OnLiveFrame(lastPhaseMs_.load(), phase == static_cast<int>(Phase::Composed));
            telemetry.OnLiveSharedCopies(sharedOutputCopies_.load());
        }

        if (phase == static_cast<int>(Phase::Composed)) {
            std::string scene;
            {
                std::lock_guard<std::mutex> lock(costMutex_);
                scene = composedSceneForCost_;
            }
            if (!scene.empty()) {
                const rendering::FrameCostProfile cost =
                    rendering::RenderEngine::Instance().CostProfileFor(scene);
                const rendering::ElementCost* heaviest = cost.HeaviestContent();
                if (!heaviest)
                    heaviest = cost.Heaviest();
                if (heaviest)
                    telemetry.OnLiveCost(heaviest->Label(), heaviest->layerName,
                                         heaviest->objectName, heaviest->sharePct,
                                         heaviest->estimatedMs, cost.BackgroundSharePct());
            }
        }

        // Pace to the 60Hz target (RenderOnce cost is inside the sleep calc).
        const auto frameEnd = std::chrono::steady_clock::now();
        double spent = std::chrono::duration<double>(frameEnd - now).count();
        double sleep = kFrameSeconds - spent;
        if (sleep > 0.0)
            std::this_thread::sleep_for(
                std::chrono::duration_cast<std::chrono::nanoseconds>(
                    std::chrono::duration<double>(sleep)));
    }

    {
        std::lock_guard<std::mutex> lock(control_);
        composedFrames_.store(0);
        representedFrames_.store(0);
        sharedOutputCopies_.store(0);
        lastComposedFrame_.reset();
        lastPhase_.store(static_cast<int>(Phase::Skipped));
        lastPhaseMs_.store(0.0);
        // A NEW SESSION IS NOT MID-MOVE: the pacing gate must not inherit the last
        // session's stamp and skip the first frame of a fresh scroll.
        scrollComposedAt_ = std::chrono::steady_clock::time_point{};
        // Nor is it 'already composed': the first frame of the new session must
        // rasterise whatever position it starts from.
        hasComposedFlow_ = false;
        lastComposedFlowChars_ = 0.0f;
    }
    {
        // The scene the hotspot came from is over with the session.
        std::lock_guard<std::mutex> lock(costMutex_);
        composedSceneForCost_.clear();
    }
    telemetry.OnLiveStopped();
}

void LiveOutputController::PublishOnAirSnapshot() {
    std::vector<presentation::Slide> slides;
    size_t index = 0;
    if (pres_) {
        if (const presentation::Presentation* active = pres_->Runtime().ActivePresentation())
            slides = active->slides;
        index = pres_->CurrentIndex();
    }
    std::lock_guard<std::mutex> lock(snapshotMutex_);
    onAirSnapshot_ = std::move(slides);
    onAirIndexSnapshot_ = index;
    ++onAirSnapshotSerial_;
}

uint64_t LiveOutputController::OnAirSnapshotSerial() const {
    std::lock_guard<std::mutex> lock(snapshotMutex_);
    return onAirSnapshotSerial_;
}

std::vector<presentation::Slide> LiveOutputController::OnAirSlidesSnapshot() const {
    std::lock_guard<std::mutex> lock(snapshotMutex_);
    return onAirSnapshot_;
}

bool LiveOutputController::OnAirSlideSnapshot(presentation::Slide& out) const {
    std::lock_guard<std::mutex> lock(snapshotMutex_);
    if (onAirIndexSnapshot_ >= onAirSnapshot_.size())
        return false;
    out = onAirSnapshot_[onAirIndexSnapshot_];
    return true;
}

void LiveOutputController::OnAirPositionSnapshot(size_t& index, size_t& total) const {
    std::lock_guard<std::mutex> lock(snapshotMutex_);
    index = onAirIndexSnapshot_;
    total = onAirSnapshot_.size();
}

Result<void> LiveOutputController::ReplaceOnAir(presentation::Presentation next,
                                                rendering::RenderEngine& render) {
    // The runtime holds a pointer to liveContent_, so the move and the rebind are one step for anybody
    // reading through it. `next` ends up holding whichever slides lost, and frees them after the lock.
    {
        auto hold = pres_->Runtime().LockContent();
        std::swap(liveContent_, next);
        auto bound = pres_->RebindLiveContent(liveContent_);
        if (!bound.ok()) {
            std::swap(liveContent_, next);
            auto restored = pres_->RebindLiveContent(liveContent_);
            if (restored.ok())
                return bound.error();
            pres_->Runtime().ReleaseSlides();
            return Error::Make(Err::InvalidState, "LiveOutputController",
                               bound.error().message + "; previous content restore failed: "
                                   + restored.error().message);
        }
    }
    return pres_->RebuildLiveScenes(render);
}

void LiveOutputController::ApplyPendingLiveContent() {
    // Hoisted before control_ (plain singleton getter — lock-scope guard).
    auto& render = rendering::RenderEngine::Instance();
    std::optional<presentation::Presentation> pending;
    {
        std::lock_guard<std::mutex> pendingLock(pendingContentMutex_);
        if (!pendingLiveContent_)
            return;
        pending = std::move(pendingLiveContent_);
        pendingLiveContent_.reset();
    }

    std::lock_guard<std::mutex> lock(control_);
    if (!running_.load() || !pres_)
        return;

    auto swap = ReplaceOnAir(std::move(*pending), render);
    if (!swap.ok()) {
        Logger::Instance().Warning(
            "LiveOutputController: queued live content replacement failed: " + swap.error().message,
            "LiveOutputController");
        std::lock_guard<std::mutex> pendingLock(pendingContentMutex_);
        liveContentReplacementPending_.store(pendingLiveContent_.has_value());
        return;
    }

    boundPresentationId_.clear();
    ownsOnAirContent_.store(true);   // a queued pick, same ownership as a direct one
    lastCompiledCount_ = liveContent_.slides.size();
    lastRenderedScene_.clear();
    lastStyleRevision_ = 0;
    SeedFlowCharFromContent();
    readingFlowWindowMoved_ = true;
    // THE OLD SLIDES DIE WITH THIS SWAP. The interface thread reads them through
    // the snapshot, so it has to be refreshed here, before the lock is released.
    PublishOnAirSnapshot();
    Logger::Instance().Info(
        std::format("live output replaced with content: '{}' ({} slides)", liveContent_.name,
                    liveContent_.slides.size()),
        "LiveOutputController");
    {
        std::lock_guard<std::mutex> pendingLock(pendingContentMutex_);
        liveContentReplacementPending_.store(pendingLiveContent_.has_value());
    }
}

Result<void> LiveOutputController::SyncWithDocument() {
    auto& render = rendering::RenderEngine::Instance();
    // unique_lock (not lock_guard): the paused rebind below RELEASES the
    // controller lock while RebindPausedRuntime closes/re-opens the runtime.
    std::unique_lock<std::mutex> lock(control_);
    if (!pres_ || !running_.load()) return Ok();

    if (!boundPresentationId_.empty()) {
        auto doc = pres_->Document();
        if (!doc || !doc->HasDocument()) return Ok();   // show closed; keep last state

        const presentation::Presentation snapshot = doc->Snapshot();
        const bool rebound = snapshot.id != boundPresentationId_;
        bool rebuilt = snapshot.slides.size() != lastCompiledCount_;

        if (rebound) {
            auto put = pres_->PutPresentation(snapshot);
            if (!put.ok()) return put.error();
            if (smIsLive()) {
                auto swap = ReplaceOnAir(snapshot, render);
                if (!swap.ok()) return swap.error();
            } else {
                presentation::PresentationEngine* const target = pres_;
                lock.unlock();
                Result<void> rebind = RebindPausedRuntime(*target, snapshot.id);
                lock.lock();
                if (!pres_ || pres_ != target) return Ok();   // stopped mid-rebind
                if (!rebind.ok()) return rebind.error();
            }
            boundPresentationId_ = snapshot.id;
            lastCompiledCount_ = snapshot.slides.size();
            rebuilt = false;
            lastRenderedScene_.clear();   // new binding: force a re-raster
        }
        if (rebuilt) {
            // Slides were added/removed while live: refresh the registry copy
            // and swap the runtime's content in place (no state transitions).
            auto put = pres_->PutPresentation(snapshot);
            if (!put.ok()) return put.error();
            if (smIsLive()) {
                auto swap = ReplaceOnAir(snapshot, render);
                if (!swap.ok()) return swap.error();
            } else {
                auto compile = pres_->Compile(snapshot.id);
                if (!compile.ok()) return compile.error();
                auto prepare = pres_->Prepare(snapshot.id);
                if (!prepare.ok()) return prepare.error();
            }
            lastCompiledCount_ = snapshot.slides.size();
            lastRenderedScene_.clear();   // content swapped in place: re-raster
        }
    }
    return Ok();
}

bool LiveOutputController::smIsLive() const {
    return pres_ && pres_->State() == presentation::PresentationState::Live;
}

std::string LiveOutputController::CurrentSceneId() const {
    if (!pres_) return {};
    const presentation::Slide* slide = pres_->CurrentSlide();
    if (!slide) return {};
    for (const auto& cs : pres_->Runtime().Compiled().slides)
        if (cs.slideId == slide->id)
            return cs.sceneId;
    return {};
}

// A NEW PICK rests where ITS OWN SLIDE says. The scroll position the outputs draw is the
// pushed one (FlowCharPush), which only moves while the reader steps: left alone, a pick
// made after a walk drew its passage at the previous walk's place, a different paragraph
// from the one the monitors showed. (Caller holds control_ or is the only thread yet.)
void LiveOutputController::SeedFlowCharFromContent() {
    const float rest = liveContent_.slides.empty()
        ? 0.0f : std::max(0.0f, liveContent_.slides.front().flowChar);
    flowChar_.store(rest);
    flowSpanFrom_.store(-1.0f);   // a fresh pick rests: no step in flight
    flowSpanTo_.store(-1.0f);
    hasComposedFlow_ = false;
}

void LiveOutputController::FlowCharPush(float chars) {
    flowChar_.store(chars);
    flowCharAtMs_.store(std::chrono::duration_cast<std::chrono::milliseconds>(
                              std::chrono::steady_clock::now().time_since_epoch()).count());
    flowCharSettle_.store(true);
}

void LiveOutputController::SetReadingPointer(std::string before, std::string words, std::string after, uint32_t rgb) {
    std::shared_ptr<const rendering::ReadingPointer> next;
    if (!words.empty()) {
        const rendering::Color color{static_cast<float>((rgb >> 16) & 0xFF) / 255.0f,
                                     static_cast<float>((rgb >> 8) & 0xFF) / 255.0f,
                                     static_cast<float>(rgb & 0xFF) / 255.0f};
        next = std::make_shared<const rendering::ReadingPointer>(
            rendering::ReadingPointer{std::move(before), std::move(words), std::move(after), color, {}});
    }
    std::lock_guard<std::mutex> lock(pointerMutex_);
    pointed_ = std::move(next);
    PublishPointerLocked();
}

void LiveOutputController::SetKeptMarks(std::vector<rendering::ReadingPointer> kept) {
    std::shared_ptr<const std::vector<rendering::ReadingPointer>> next;
    if (!kept.empty())
        next = std::make_shared<const std::vector<rendering::ReadingPointer>>(std::move(kept));
    std::lock_guard<std::mutex> lock(pointerMutex_);
    kept_ = std::move(next);
    PublishPointerLocked();
}

// What the loop draws: the moving mark (its words may be empty) carrying the kept ones; null when there is neither.
void LiveOutputController::PublishPointerLocked() {
    if (!pointed_ && !kept_) {
        pointer_.reset();
    } else {
        rendering::ReadingPointer all = pointed_ ? *pointed_ : rendering::ReadingPointer{};
        if (kept_) all.kept = *kept_;
        pointer_ = std::make_shared<const rendering::ReadingPointer>(std::move(all));
    }
    pointerRev_.fetch_add(1);
}

bool LiveOutputController::FlowCharMoving(int64_t nowMs) {
    const int64_t at = flowCharAtMs_.load();
    if (at != 0 && nowMs - at < kFlowCharSettleMs)
        return true;
    return flowCharSettle_.exchange(false);
}

Result<void> LiveOutputController::RenderOnce() {
    static timing::StageTiming stageTiming("live loop");
    // Hoisted before control_ (plain singleton getter — lock-scope guard).
    auto& render = rendering::RenderEngine::Instance();
    ApplyPendingReadingSlide();
    std::lock_guard<std::mutex> lock(control_);
    if (!pres_ || !running_.load()) return Ok();

    // A Functions variable moved (see RequestVariableRefresh): every scene's text was
    // filled when it was BUILT, so rebuild them here — same slides, same index — and
    // compose once. Clearing lastRenderedScene_ is what makes the gate below treat
    // the result as a new picture instead of re-presenting the old frame.
    if (variableRefreshPending_.exchange(false)) {
        if (pres_->RebuildLiveScenes(render).ok())
            lastRenderedScene_.clear();
    }

    // Advance playback (cues, auto-advance) by the real frame time.
    (void)pres_->Runtime().Tick(kFrameSeconds);

    const presentation::Presentation* active = pres_->Runtime().ActivePresentation();
    if (!active) return Ok();
    const size_t idx = pres_->CurrentIndex();
    if (idx >= pres_->Runtime().Compiled().slides.size()) return Ok();
    std::string sceneId = pres_->Runtime().Compiled().slides[idx].sceneId;

    const presentation::Slide* slide = pres_->CurrentSlide();
    const auto tBuild = std::chrono::steady_clock::now();
    if (slide) {
        // DRAW THE SCENE THAT WAS JUST BUILT, not the one named at compile time. A file taken on air over
        // a slide gives the slide another scene (the video layer, the cleared background); drawing the
        // compiled one left the program picture - and so the recording - without the file.
        if (auto built = pres_->Builder().BuildSlideScene(*active, *slide, pres_->ActiveOutputStyle(), render);
            built.ok())
            sceneId = built.value();
    }
    const double buildMs = timing::MsSince(tBuild);
    if (readingFlowWindowMoved_ && slide && render.GetScene(sceneId).ok())
        (void)pres_->Builder().RefreshReadingFlow(render, sceneId, *slide);

    const auto& compositor = presentation::CompositorState::Instance();
    const bool hasLiveCompositorContent = !compositor.GetTakenInput().deviceId.empty()
        || compositor.HasMediaFrame() || compositor.HasActiveOverlays()
        || compositor.HasBusFrames();
    const uint64_t styleRev = pres_->Runtime().StyleRevision();
    const rendering::SlideFilterValues activeFilters =
        pres_->CurrentSlide() ? pres_->CurrentSlide()->filters : rendering::SlideFilterValues{};
    const bool filtersChanged = !(activeFilters == lastFilters_);
    const int64_t nowSteadyMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                                    std::chrono::steady_clock::now().time_since_epoch()).count();
    const float scrollChars = flowChar_.load();
    const float spanFrom = flowSpanFrom_.load();
    const float spanTo = flowSpanTo_.load();
    const bool scrollMoving = FlowCharMoving(nowSteadyMs);
    // ---- THE SCROLL'S FRAME BUDGET ---------------------------------------
    // Composing per tick measured 0.4 s a frame — never motion. The budget is not a
    // fixed rate either: it is whatever one frame of this move actually cost, so the loop
    // spends at most half its time rasterising and the press arrives on a thread with
    // cores left.
    if (scrollMoving && scrollComposedAt_.time_since_epoch().count() != 0) {
        const auto since = std::chrono::steady_clock::now() - scrollComposedAt_;
        const auto budget = std::chrono::milliseconds(std::max<int64_t>(
            kScrollComposeMs, static_cast<int64_t>(scrollFrameMs_)));
        if (since < budget)
            return Ok();   // a frame of this move was already composed this budget
    }
    const bool freshScene = sceneId != lastRenderedScene_;
    const bool scrollUncomposed = !hasComposedFlow_ || scrollChars != lastComposedFlowChars_;
    // A clock or timer on any output has moved on: a still slide, but not the same picture.
    const bool timeMoved = std::chrono::duration_cast<std::chrono::milliseconds>(
                               std::chrono::system_clock::now().time_since_epoch()).count()
                           >= render.NextTimeFaceChangeMs();
    const uint64_t pointerRev = pointerRev_.load();
    const bool pointerMoved = pointerRev != lastPointerRev_;
    {
        std::lock_guard<std::mutex> pointerLock(pointerMutex_);
        framePointer_ = pointer_;
    }
    if (!scrollMoving && !scrollUncomposed && !hasLiveCompositorContent && !filtersChanged
        && !freshScene && !timeMoved && !pointerMoved && styleRev == lastStyleRevision_) {
        if (std::chrono::steady_clock::now() - lastRaster_
            < std::chrono::milliseconds(kHeartbeatMs))
            return Ok();
        // ---- DIRTY-FRAME SKIP: RE-PRESENT, DO NOT RE-RASTERISE ---------------
        const auto presentStart = std::chrono::steady_clock::now();
        if (RepresentLastFrame(render)) {
            RenderPerOutputPasses(scrollChars, spanFrom, spanTo);   // lock-ok: control_ is what keeps the runtime's compiled set stable under this pass
            const double ms = std::chrono::duration<double, std::milli>(
                                  std::chrono::steady_clock::now() - presentStart).count();
            representedFrames_.fetch_add(1);
            lastRaster_ = presentStart;   // the outputs are fed: that is what this gate times
            lastPhaseMs_.store(ms);
            lastPhase_.store(static_cast<int>(Phase::Represented));
            return Ok();
        }
        // Nothing composed yet this session: fall through and compose (the gate
        // above is the only thing standing between here and the first frame).
    }

    const auto composeStart = std::chrono::steady_clock::now();
    rendering::RenderOptions opts;
    opts.distribute = true;   // -> every enabled output -> Telemetry output meter
    opts.keepFrame = false;   // the pixels go to the outputs as ONE shared frame; read back via LastDistributed()
    opts.filters = activeFilters;   // slide-wide; applied to the composed frame
    // The reading scroll for THIS frame: how far the reading block's flow sits
    // into its passage, in its own line heights. Nothing else in the scene moves.
    opts.contentScrollChars = scrollChars;
    opts.contentScrollFrom = spanFrom;
    opts.contentScrollTo = spanTo;
    opts.contentScrollFromScene = freshScene;
    opts.readingPointer = framePointer_;
    const auto tRender = std::chrono::steady_clock::now();
    render.ResetTimeFaceChange();   // this compose and its output passes say when the next one is due
    auto frame = render.Render(sceneId, opts);
    const double renderMs = timing::MsSince(tRender);
    if (frame.ok()) {
        lastRenderedScene_ = sceneId;
        lastStyleRevision_ = styleRev;
        lastFilters_ = activeFilters;
        // ...and WHICH POSITION this frame is of: what makes the settle frame (and
        // any frame the budget skipped) recognisable as still owing a compose.
        lastComposedFlowChars_ = scrollChars;
        hasComposedFlow_ = true;
        lastPointerRev_ = pointerRev;
        // ...and which scene this compose was OF, for the loop's cost publish
        // once RenderOnce has let go of control_ (see the member's comment).
        {
            std::lock_guard<std::mutex> lock(costMutex_);
            composedSceneForCost_ = sceneId;
        }
    }
    // Measured from the attempt (not only a success) so a scene that keeps
    // failing to rasterize is retried on the heartbeat, not every frame.
    lastRaster_ = std::chrono::steady_clock::now();

    if (frame.ok()) {
        previewFrames_.fetch_add(1);
        {
            // The engine holds the composed picture as ONE shared frame (it just handed that frame to
            // every output): keep that very frame for re-presenting — no copy of 8 MB of our own.
            const std::shared_ptr<const rendering::Frame> shared = render.LastDistributed();
            if (shared && !shared->empty() && shared->sceneId == sceneId)
                lastComposedFrame_ = shared;
        }
        const int64_t stamp = replaceStampMs_.exchange(0);
        if (stamp > 0) {
            const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                                      std::chrono::steady_clock::now().time_since_epoch()).count();
            Logger::Instance().Info(
                std::format("live preview published {} ms after the content replace",
                            nowMs - stamp),
                "LiveOutputController");
        }
    }
    const auto tPasses = std::chrono::steady_clock::now();
    RenderPerOutputPasses(scrollChars, spanFrom, spanTo);   // lock-ok: control_ is what keeps the runtime's compiled set stable under this pass
    stageTiming.Add("build", buildMs);
    stageTiming.Add("program", renderMs);
    stageTiming.Add("outputs", timing::MsSince(tPasses));
    stageTiming.EndUnit();
    // What THIS frame of the move cost — the compose plus every per-output pass — is the
    // budget the next one is paced by (see the scroll gate above). Measured from the
    // attempt, so a scene that keeps failing to rasterize paces too.
    scrollFrameMs_ = std::chrono::duration<double, std::milli>(
                         std::chrono::steady_clock::now() - composeStart).count();
    // ...and it is stamped from the END of the frame, so the budget below is time the
    // loop is free rather than time it is already busy rasterising.
    if (scrollMoving)
        scrollComposedAt_ = std::chrono::steady_clock::now();

    if (frame.ok()) {
        frames_.fetch_add(1);
        composedFrames_.fetch_add(1);
        const double ms = std::chrono::duration<double, std::milli>(
                              std::chrono::steady_clock::now() - composeStart).count();
        lastPhaseMs_.store(ms);
        lastPhase_.store(static_cast<int>(Phase::Composed));
    }
    if (pres_) {
        bool stale = false;
        {
            std::lock_guard<std::mutex> lock(snapshotMutex_);
            stale = onAirSnapshot_.empty() || pres_->CurrentIndex() != onAirIndexSnapshot_;
        }
        if (stale)
            PublishOnAirSnapshot();
    }
    return Ok();
}

// See the header: the copy that replaced the heartbeat's per-second re-raster.
bool LiveOutputController::RepresentLastFrame(rendering::RenderEngine& render) {
    const std::shared_ptr<const rendering::Frame> frame = lastComposedFrame_;
    if (!frame || frame->empty())
        return false;
    render.Distribute(frame);   // the shared frame itself: nothing is copied to re-present it
    return true;
}

void LiveOutputController::RenderPerOutputPasses(float contentScrollChars, float spanFrom, float spanTo) {
    if (!pres_) return;
    const bool refreshReadingFlow = readingFlowWindowMoved_;
    readingFlowWindowMoved_ = false;
    std::vector<std::string> buffers;
    std::vector<std::pair<int, int>> sizes;
    const std::vector<presentation::OutputStyleSpec> specs = pres_->LiveOutputStyles(&buffers, &sizes);
    const presentation::Presentation* active = pres_->Runtime().ActivePresentation();
    const presentation::Slide* slide = pres_->CurrentSlide();

    rendering::RenderEngine &engine = rendering::RenderEngine::Instance();
    std::vector<std::pair<std::string, std::shared_ptr<const rendering::Frame>>> renderedThisPass;
    for (size_t i = 0; i < specs.size() && i < buffers.size(); ++i) {
        auto out = engine.GetOutput(buffers[i]);
        if (!out.ok()) {
            const bool hasSize = i < sizes.size() && sizes[i].first > 0 && sizes[i].second > 0;
            const rendering::Size bufSize = hasSize
                ? rendering::Size(sizes[i].first, sizes[i].second)
                : rendering::Size(kFrameBufferWidth, kFrameBufferHeight);
            auto created = std::make_shared<rendering::FrameBufferOutput>(
                rendering::OutputKind::Audience, buffers[i], bufSize);
            if (!engine.AddOutput(created).ok()) continue;
            out = engine.GetOutput(buffers[i]);
            if (!out.ok()) continue;
        }
        auto *fb = dynamic_cast<rendering::FrameBufferOutput *>(out.value().get());
        if (!fb || !fb->Enabled()) continue;

        if (i < sizes.size() && sizes[i].first > 0 && sizes[i].second > 0) {
            const rendering::Size want(sizes[i].first, sizes[i].second);
            const rendering::Size have = fb->TargetSize();
            if (have.width != want.width || have.height != want.height)
                fb->SetTargetSize(want);
        }

        const rendering::Size bufSize = fb->TargetSize();
        const rendering::Size sceneSize =
            (bufSize.width > 0.0f && bufSize.height > 0.0f)
                ? bufSize
                : rendering::Size(kFrameBufferWidth, kFrameBufferHeight);

        if (!active || !slide)
            continue;   // a program pass with nothing on air: nothing to compose
        static timing::StageTiming passTiming("output pass");
        const auto tPassBuild = std::chrono::steady_clock::now();
        auto sceneId = pres_->Builder().BuildGatedSlideScene(
            *active, *slide, specs[i], engine, sceneSize);
        passTiming.Add("build scene", timing::MsSince(tPassBuild));
        if (!sceneId.ok()) {
            fb->SetAcceptsDistributedFrames(true);
            continue;
        }
        // ---- SHARED COMPOSED FRAME: COPY, DO NOT RASTERIZE AGAIN -----------
        if (refreshReadingFlow)
            (void)pres_->Builder().RefreshReadingFlow(engine, sceneId.value(), *slide);
        if (sceneId.value() == lastRenderedScene_) {
            const bool ownedByItsOwnPass = !fb->AcceptsDistributedFrames();
            fb->SetAcceptsDistributedFrames(true);
            if (ownedByItsOwnPass && lastComposedFrame_ && !lastComposedFrame_->empty())
                (void)fb->PresentShared(lastComposedFrame_);
            sharedOutputCopies_.fetch_add(1);
            continue;
        }
        // ---- TWO OUTPUTS THAT DRAW THE SAME SCENE ARE ONE RASTERISATION -----------------------------------
        // The scene id carries the style, the size and the gating, so an equal id is an equal picture: the
        // Lower Third, the streaming and the recording output are all that one scene, and each used to be
        // rasterised (and read back, ~8 MB) on its own — about two thirds of the per-output cost of a frame.
        // The first output that draws it keeps the frame; the rest present that very frame.
        bool sharedWithPeer = false;
        for (const auto& drawn : renderedThisPass) {
            if (drawn.first == sceneId.value()) {
                fb->SetAcceptsDistributedFrames(false);
                (void)fb->PresentShared(drawn.second);
                sharedOutputCopies_.fetch_add(1);
                sharedWithPeer = true;
                break;
            }
        }
        if (sharedWithPeer)
            continue;
        fb->SetAcceptsDistributedFrames(false);
        rendering::RenderOptions passOpts;
        passOpts.distribute = false;
        passOpts.capture = true;
        passOpts.filters = slide->filters;
        passOpts.contentScrollChars = contentScrollChars;
        passOpts.contentScrollFrom = spanFrom;
        passOpts.contentScrollTo = spanTo;
        passOpts.contentScrollFromScene = false;
        passOpts.readingPointer = framePointer_;
        const auto tPassRender = std::chrono::steady_clock::now();
        auto img = engine.Render(sceneId.value(), passOpts);
        passTiming.Add("render", timing::MsSince(tPassRender));
        passTiming.EndUnit();
        if (img.ok() && !img.value().empty()) {
            // The buffer returns to the pool when the last holder drops the frame (next render reuses it).
            std::shared_ptr<rendering::Frame> f(new rendering::Frame(), [](rendering::Frame* fr) {
                rendering::FramebufferPool::Instance().Give(std::move(fr->pixels));
                delete fr;
            });
            f->sceneId = sceneId.value();
            f->width = img.value().width;
            f->height = img.value().height;
            f->pixels = std::move(img.value().pixels);
            f->timestampMs = std::chrono::duration<double, std::milli>(
                                 std::chrono::system_clock::now().time_since_epoch()).count();
            std::shared_ptr<const rendering::Frame> shared(std::move(f));
            renderedThisPass.emplace_back(sceneId.value(), shared);
            (void)fb->PresentShared(shared);   // held as is when the size matches
        }
    }
}

// ---------------------------------------------------------------------------
// Idle preview (a show is open but nothing is on air)
// ---------------------------------------------------------------------------
Result<void> LiveOutputController::StartIdlePreview() {
    if (running_.load()) return Ok();             // on air: the live loop owns it
    if (previewRunning_.load()) return Ok();      // already previewing
    std::lock_guard<std::mutex> gate(lifecycle_);
    if (running_.load() || previewRunning_.load()) return Ok();
    // Reap a worker that stopped itself (its own "no open show" exit).
    if (previewWorker_.joinable()) previewWorker_.join();
    presPreview_ = &presentation::PresentationEngine::Instance();
    previewRunning_.store(true);
    previewWorker_ = QtThread([this]() { PreviewLoop(); });
    return Ok();
}

void LiveOutputController::StopIdlePreview() {
    std::lock_guard<std::mutex> gate(lifecycle_);
    StopIdlePreviewLocked();
}

void LiveOutputController::StopIdlePreviewLocked() {
    previewRunning_.store(false);
    if (previewWorker_.joinable()) previewWorker_.join();
}

void LiveOutputController::PreviewLoop() {
    int emptyTicks = 0;
    presentation::Slide carrier;
    bool hadLayer = false;
    while (previewRunning_.load()) {
        bool rendered = false;
        if (presPreview_) {
            presentation::Presentation show;
            bool haveSlide = false;
            auto doc = presPreview_->Document();
            if (doc && doc->HasDocument()) {
                show = doc->Snapshot();
                haveSlide = !show.slides.empty();
            }
            const auto &compositor = presentation::CompositorState::Instance();
            const bool takenLayer = !compositor.GetTakenInput().deviceId.empty()
                                    || compositor.HasMediaFrame()
                                    || compositor.HasActiveOverlays()
                                    || compositor.HasBusFrames();
            const bool paintTheClear = !haveSlide && !takenLayer && hadLayer;
            if (haveSlide || takenLayer || paintTheClear) {
                // Nothing open to stand on: the carrier (no blocks, no title,
                // transparent) carries the compositor layers and nothing else.
                if (!haveSlide)
                    show.slides.push_back(carrier);
                rendering::RenderEngine &engine = rendering::RenderEngine::Instance();
                auto sceneId = presPreview_->Builder().BuildSlideScene(
                    show, show.slides.front(), presPreview_->ActiveOutputStyle(), engine,
                    rendering::Size(kFrameBufferWidth, kFrameBufferHeight));
                if (sceneId.ok()) {
                    rendering::RenderOptions opts;
                    opts.distribute = false;   // nothing goes on air
                    opts.capture = false;      // no readback: nobody reads this frame
                    auto frame = engine.Render(sceneId.value(), opts);
                    rendered = frame.ok();
                    hadLayer = takenLayer;
                }
            }
        }
        if (rendered) {
            emptyTicks = 0;
        } else if (++emptyTicks >= kPreviewIdleTicks) {
            previewRunning_.store(false);   // no open show: give the thread back
            break;
        }
        for (int slept = 0; slept < kPreviewIntervalMs && previewRunning_.load(); slept += 50)
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }
}
} // namespace bps::live