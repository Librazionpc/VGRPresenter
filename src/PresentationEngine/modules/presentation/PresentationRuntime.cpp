#include "modules/presentation/PresentationRuntime.hpp"

#include "core/events/Events.hpp"
#include "core/logging/Logger.hpp"
#include "modules/presentation/PresentationValidator.hpp"
#include "modules/presentation/SceneBuilder.hpp"

namespace bps::presentation {
PresentationRuntime::PresentationRuntime() = default;

// ---------------------------------------------------------------------------
// Binding
// ---------------------------------------------------------------------------
Result<void> PresentationRuntime::Open(const Presentation& presentation) {
    std::lock_guard<std::recursive_mutex> lock(contentMutex_);
    if (pres_)
        return Error::Make(Err::Presentation_AlreadyOpen, "PresentationRuntime",
                           "a presentation is already open");
    pres_ = &presentation;
    nav_.Open(presentation);
    sm_.Reset(PresentationState::Created);
    clockSec_.store(0.0);
    autoAdvanceAccum_ = 0.0;
    timeline_.Clear();
    compiled_ = CompiledPresentation{};
    lastIssues_.clear();
    auto r = sm_.TransitionTo(PresentationState::Loaded);
    if (!r.ok()) return r;
    Logger::Instance().Info("Presentation opened: '" + presentation.name + "' (" +
                                std::format("{} slides)", nav_.Count()),
                            "PresentationRuntime");
    return Ok();
}

Result<void> PresentationRuntime::Close() {
    if (!IsOpen()) return Ok();
    (void)Stop();   // publishes: before the lock
    std::lock_guard<std::recursive_mutex> lock(contentMutex_);
    pres_ = nullptr;
    sm_.Reset(PresentationState::Closed);
    nav_ = PresentationNavigator{};
    timeline_.Clear();
    compiled_ = CompiledPresentation{};
    lastIssues_.clear();
    return Ok();
}

void PresentationRuntime::ReleaseSlides() {
    std::lock_guard<std::recursive_mutex> lock(contentMutex_);
    nav_ = PresentationNavigator{};
}

std::string PresentationRuntime::ActivePresentationId() const {
    std::lock_guard<std::recursive_mutex> lock(contentMutex_);
    return pres_ ? pres_->id : std::string{};
}

// ---------------------------------------------------------------------------
// Pipeline
// ---------------------------------------------------------------------------
Result<std::vector<ValidationIssue>> PresentationRuntime::Validate(
    const PresentationValidator& validator) {
    if (!pres_) return Error::Make(Err::Presentation_NotOpen, "PresentationRuntime",
                                   "no presentation open");
    lastIssues_ = validator.Validate(*pres_);
    auto r = sm_.TransitionTo(PresentationState::Validated);
    if (!r.ok()) return r.error();
    return lastIssues_;
}

Result<void> PresentationRuntime::Compile(
    const PresentationCompiler& compiler,
    const std::map<std::string, std::string, std::less<>>* sceneIds) {
    if (!pres_) return Error::Make(Err::Presentation_NotOpen, "PresentationRuntime",
                                   "no presentation open");
    compiled_ = compiler.Compile(*pres_, lastIssues_, sceneIds);
    if (!compiled_.ok)
        return Error::Make(Err::Presentation_CompileFailed, "PresentationRuntime",
                           "compilation failed (no slides?)");
    if (PresentationValidator::HasErrors(lastIssues_))
        return Error::Make(Err::Presentation_ValidationFailed, "PresentationRuntime",
                           "presentation has validation errors");
    auto r = sm_.TransitionTo(PresentationState::Compiled);
    if (!r.ok()) return r;
    return Ok();
}

Result<void> PresentationRuntime::Prepare(SceneBuilder& builder, rendering::RenderEngine& engine,
                                          const OutputStyleSpec& style) {
    if (!pres_) return Error::Make(Err::Presentation_NotOpen, "PresentationRuntime",
                                   "no presentation open");
    auto r = sm_.TransitionTo(PresentationState::Prepared);
    if (!r.ok()) return r;
    for (auto& cs : compiled_.slides) {
        auto it = std::find_if(pres_->slides.begin(), pres_->slides.end(),
                               [&](const Slide& s) { return s.id == cs.slideId; });
        if (it != pres_->slides.end()) {
            auto scene = builder.BuildSlideScene(*pres_, *it, style, engine);
            if (scene.ok()) cs.sceneId = scene.value();
        }
    }
    return sm_.TransitionTo(PresentationState::Ready);
}

Result<void> PresentationRuntime::RebuildScenes(SceneBuilder& builder,
                                                rendering::RenderEngine& engine,
                                                const OutputStyleSpec& style) {
    if (!pres_) return Error::Make(Err::Presentation_NotOpen, "PresentationRuntime",
                                   "no presentation open");
    if (compiled_.slides.empty()) return Ok();

    for (auto& cs : compiled_.slides) {
        auto it = std::find_if(pres_->slides.begin(), pres_->slides.end(),
                               [&](const Slide& s) { return s.id == cs.slideId; });
        if (it != pres_->slides.end()) {
            auto scene = builder.BuildSlideScene(*pres_, *it, style, engine);
            if (scene.ok()) cs.sceneId = scene.value();
        }
    }
    return Ok();
}

Result<void> PresentationRuntime::SwapLive(const Presentation& content,
                                           const PresentationCompiler& compiler) {
    std::lock_guard<std::recursive_mutex> lock(contentMutex_);
    if (sm_.State() != PresentationState::Live)
        return Error::Make(Err::Presentation_InvalidState, "PresentationRuntime",
                           "SwapLive is only legal while live");
    pres_ = &content;
    nav_.Open(content);
    clockSec_.store(0.0);
    autoAdvanceAccum_ = 0.0;
    timeline_.Clear();
    compiled_ = compiler.Compile(content, lastIssues_);
    if (!compiled_.ok)
        return Error::Make(Err::Presentation_CompileFailed, "PresentationRuntime",
                           "live swap compile failed");
    return Ok();
}

Result<void> PresentationRuntime::GoLive() {
    std::string name;
    SlideChange first;
    bool haveSlide = false;
    {
        std::lock_guard<std::recursive_mutex> lock(contentMutex_);
        if (!pres_) return Error::Make(Err::Presentation_NotOpen, "PresentationRuntime",
                                       "no presentation open");
        auto r = sm_.TransitionTo(PresentationState::Live);
        if (!r.ok()) return r;
        clockSec_.store(0.0);
        autoAdvanceAccum_ = 0.0;
        timeline_.Reset();
        name = pres_->name;
        first.presentationId = pres_->id;
        first.newIndex = nav_.Current();
        haveSlide = CaptureLocked(first.newIndex, first);
    }
    Logger::Instance().Info("Presentation LIVE: '" + name + "'", "PresentationRuntime");
    (void)EventBus::Instance().Publish(
        events::PresentationStarted{first.presentationId, static_cast<int>(first.newIndex)});
    if (haveSlide)
        (void)EventBus::Instance().Publish(events::SlideChanged{
            static_cast<int>(first.newIndex), static_cast<int>(first.count), first.title});
    return Ok();
}

Result<void> PresentationRuntime::Pause() {
    auto r = sm_.TransitionTo(PresentationState::Paused);
    if (r.ok())
        (void)EventBus::Instance().Publish(
            events::PresentationPaused{ActivePresentationId()});
    return r;
}

Result<void> PresentationRuntime::Resume() {
    auto r = sm_.TransitionTo(PresentationState::Live);
    if (r.ok())
        (void)EventBus::Instance().Publish(
            events::PresentationResumed{ActivePresentationId()});
    return r;
}

Result<void> PresentationRuntime::Stop() {
    if (sm_.State() != PresentationState::Live && sm_.State() != PresentationState::Paused)
        return Ok();
    auto r = sm_.TransitionTo(PresentationState::Stopped);
    if (r.ok())
        (void)EventBus::Instance().Publish(
            events::PresentationStopped{ActivePresentationId()});
    return r;
}

Result<void> PresentationRuntime::Finish() {
    auto r = sm_.TransitionTo(PresentationState::Finished);
    if (r.ok())
        (void)EventBus::Instance().Publish(
            events::PresentationCompleted{ActivePresentationId()});
    return r;
}

// ---------------------------------------------------------------------------
// Controller commands
// ---------------------------------------------------------------------------
bool PresentationRuntime::CaptureLocked(size_t prevIndex, SlideChange& out) const {
    const Slide* slide = nav_.CurrentSlide();
    if (!slide) return false;
    out.presentationId = pres_ ? pres_->id : std::string{};
    out.prevIndex = prevIndex;
    out.newIndex = nav_.Current();
    out.count = nav_.Count();
    out.title = slide->title;
    out.transition = slide->transitionIn;
    return true;
}

void PresentationRuntime::PublishSlideChanged(const SlideChange& change) {
    (void)EventBus::Instance().Publish(events::PresentationTransitionStarted{
        change.presentationId, static_cast<int>(change.prevIndex), static_cast<int>(change.newIndex),
        ToString(change.transition)});
    (void)EventBus::Instance().Publish(events::SlideChanged{
        static_cast<int>(change.newIndex), static_cast<int>(change.count), change.title});
    (void)EventBus::Instance().Publish(events::PresentationTransitionCompleted{
        change.presentationId, static_cast<int>(change.newIndex)});
}

template <class Move>
Result<void> PresentationRuntime::Step(Move&& move) {
    SlideChange change;
    bool changed = false;
    {
        std::lock_guard<std::recursive_mutex> lock(contentMutex_);
        const size_t prev = nav_.Current();
        Result<void> r = move(nav_);
        if (!r.ok()) return r;
        changed = CaptureLocked(prev, change);
    }
    if (changed) PublishSlideChanged(change);
    return Ok();
}

Result<void> PresentationRuntime::Next() {
    return Step([](PresentationNavigator& nav) { return nav.Next(); });
}

Result<void> PresentationRuntime::Previous() {
    return Step([](PresentationNavigator& nav) { return nav.Previous(); });
}

Result<void> PresentationRuntime::First() {
    return Step([](PresentationNavigator& nav) { return nav.First(); });
}

Result<void> PresentationRuntime::Last() {
    return Step([](PresentationNavigator& nav) { return nav.Last(); });
}

Result<void> PresentationRuntime::JumpTo(size_t index) {
    return Step([index](PresentationNavigator& nav) { return nav.JumpTo(index); });
}

Result<void> PresentationRuntime::JumpById(std::string_view slideId) {
    return Step([slideId](PresentationNavigator& nav) { return nav.JumpById(slideId); });
}

Result<void> PresentationRuntime::JumpByTag(std::string_view tag) {
    return Step([tag](PresentationNavigator& nav) { return nav.JumpByTag(tag); });
}

Result<size_t> PresentationRuntime::Search(std::string_view query) const {
    std::lock_guard<std::recursive_mutex> lock(contentMutex_);
    return nav_.Search(query);
}

Result<void> PresentationRuntime::Back() {
    return Step([](PresentationNavigator& nav) { return nav.Back(); });
}

// ---------------------------------------------------------------------------
// Playback clock
// ---------------------------------------------------------------------------
Result<size_t> PresentationRuntime::Tick(double dt) {
    if (sm_.State() != PresentationState::Live) return size_t{0};
    clockSec_.store(clockSec_.load() + dt);
    CueContext ctx;
    ctx.runtime = this;
    size_t fired = timeline_.Tick(clockSec_.load(), ctx);

    // Auto-advance for Timed/Automatic slides with a duration.
    SlideChange change;
    bool changed = false;
    {
        std::lock_guard<std::recursive_mutex> lock(contentMutex_);
        const Slide* slide = nav_.CurrentSlide();
        if (TimedAdvance() && slide && slide->durationMs > 0.0) {
            autoAdvanceAccum_ += dt;
            if (autoAdvanceAccum_ >= slide->durationMs / 1000.0) {
                autoAdvanceAccum_ = 0.0;
                const size_t prev = nav_.Current();
                if (nav_.Next().ok()) {
                    changed = CaptureLocked(prev, change);
                } else if (pres_ && pres_->mode == PlaybackMode::Loop) {
                    (void)nav_.First();
                    changed = CaptureLocked(nav_.Current(), change);
                }
            }
        }
    }
    if (changed) PublishSlideChanged(change);
    return fired;
}

// ---------------------------------------------------------------------------
// Cue hooks
// ---------------------------------------------------------------------------
Result<void> PresentationRuntime::FireMediaCue(std::string_view assetId) {
    // Media playback is the Media Engine's job (Phase 10); here we record the
    // trigger. Returns Ok — never fails the timeline.
    (void)assetId;
    return Ok();
}

Result<void> PresentationRuntime::FireAudioCue(std::string_view assetId) {
    (void)assetId;
    return Ok();
}

// ---------------------------------------------------------------------------
// Recovery
// ---------------------------------------------------------------------------
Result<void> PresentationRuntime::RecoverTo(size_t slideIndex) {
    std::string id;
    {
        std::lock_guard<std::recursive_mutex> lock(contentMutex_);
        if (!pres_) return Error::Make(Err::Presentation_RecoveryNotFound,
                                       "PresentationRuntime", "no presentation open");
        auto r = sm_.TransitionTo(PresentationState::Recovering);
        if (!r.ok()) return r;
        if (slideIndex >= nav_.Count()) slideIndex = 0;
        (void)nav_.JumpTo(slideIndex);
        (void)sm_.TransitionTo(PresentationState::Ready);
        id = pres_->id;
    }
    (void)EventBus::Instance().Publish(
        events::PresentationRecovered{id, static_cast<int>(slideIndex)});
    Logger::Instance().Info(std::format("Presentation recovered at slide {}", slideIndex),
                            "PresentationRuntime");
    return Ok();
}

// ---------------------------------------------------------------------------
// State accessors
// ---------------------------------------------------------------------------
PresentationState PresentationRuntime::State() const {
    return sm_.State();
}

size_t PresentationRuntime::CurrentIndex() const {
    std::lock_guard<std::recursive_mutex> lock(contentMutex_);
    return nav_.Current();
}

const Slide* PresentationRuntime::CurrentSlide() const {
    std::lock_guard<std::recursive_mutex> lock(contentMutex_);
    return nav_.CurrentSlide();
}

// ---------------------------------------------------------------------------
// Events
// ---------------------------------------------------------------------------
void PresentationRuntime::WireEvents() {
    if (eventsWired_) return;
    eventsWired_ = true;
    subscriptions_.push_back(EventBus::Instance().Subscribe<events::ConfigHotReload>(
        [this](const events::ConfigHotReload& e) { OnConfigReload(e); }, 0));
}

void PresentationRuntime::UnwireEvents() {
    if (!eventsWired_) return;
    eventsWired_ = false;
    for (auto& s : subscriptions_)
        if (s.Valid()) (void)EventBus::Instance().Unsubscribe(s);
    subscriptions_.clear();
}

void PresentationRuntime::OnConfigReload(const events::ConfigHotReload&) {
    // Nothing to reconfigure at runtime level today (themes are Phase 11).
}
} // namespace bps::presentation