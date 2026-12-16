#include "core/common/LocalTime.hpp"
#include "core/common/StageTiming.hpp"
#include "modules/rendering/RenderEngine.hpp"

#include "core/config/ConfigurationManager.hpp"
#include "core/events/Events.hpp"
#include "core/logging/Logger.hpp"
#include "core/resources/ResourceManager.hpp"
#include "modules/adaptive/AdaptiveRuntime.hpp"
#include "modules/content/ContentManager.hpp"
#include "modules/rendering/RhiBackend.hpp"     // the cross-platform GPU backend's factory (no Qt type in it)

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <format>
#include <mutex>

namespace bps::rendering {
RenderEngine& RenderEngine::Instance() {
    static RenderEngine instance;
    return instance;
}

// ---------------------------------------------------------------------------
// Lifecycle
// ---------------------------------------------------------------------------

namespace {
constexpr const char *kDefaultRenderBackend = "software";

// The GPU path the "hardware acceleration" switch asks for: "the best GPU backend this OS has" — not an
// API's name, so the same setting means the same thing on Windows, macOS and Linux. SelectBackend
// resolves it: Direct3D 11 where it exists, the QRhi backend (Metal / Vulkan / OpenGL) everywhere else.
constexpr const char *kHardwareRenderBackend = "gpu";

constexpr const char *kHardwarePreferenceKey = "render.hardwareAcceleration";

// The explicit choice, as the configuration spells it.
constexpr const char *kBackendKey = "render.backend";
} // namespace

Result<void> RenderEngine::Initialize() {
    if (initialized_.load()) return Ok();

    fonts_.RegisterBuiltin();

    // Backends: the GPU when there is one, software otherwise, null for headless
    // (see SelectBackend for the contract and the fallback order).
    softwareBackend_ = std::make_unique<SoftwareGraphicsBackend>();
    nullBackend_ = std::make_unique<NullGraphicsBackend>();

    auto selected = SelectBackend(ConfiguredBackendName());
    if (!selected.ok())
        return selected.error();

    gpu_.BindBackend(backend_);
    uploader_.BindGpu(&gpu_);

    // Adaptive Runtime integration: texture budget + thread count.
    auto& adaptive = adaptive::AdaptiveRuntime::Instance();
    gpu_.SetTextureBudget(adaptive.GetTextureBudget());

    initialized_.store(true);
    return Ok();
}

Result<void> RenderEngine::Start() {
    if (running_.load()) return Ok();
    WireEvents();
    running_.store(true);
    lastFrameAt_ = std::chrono::steady_clock::now();
    return Ok();
}

Result<void> RenderEngine::Stop() {
    if (!running_.load()) return Ok();
    UnwireEvents();
    running_.store(false);
    return Ok();
}

Result<void> RenderEngine::Shutdown() {
    (void)Stop();
    gpu_.Clear();
    cache_.Clear();
    uploader_.Shutdown();
    outputs_.Clear();
    scenes_.Clear();
    if (backend_) (void)backend_->Shutdown();
    backend_ = nullptr;
    // The GPU device goes with it: a shutdown that left the device alive would
    // hand the next Initialize a stale one (and keep the GPU's memory booked).
    rhiBackend_.reset();
    rhiTried_ = false;
    softwareBackend_.reset();
    nullBackend_.reset();
    loggedBackendOnce_ = false;
    loggedBackend_.clear();
    {
        std::lock_guard<std::mutex> lock(backendNameMutex_);
        requestedBackendName_.clear();
        activeBackendName_.clear();
    }
    initialized_.store(false);
    return Ok();
}

Result<void> RenderEngine::Reload() {
    (void)SelectBackend(ConfiguredBackendName());
    gpu_.SetTextureBudget(adaptive::AdaptiveRuntime::Instance().GetTextureBudget());
    return Ok();
}

Result<void> RenderEngine::Reset() {
    (void)Stop();
    gpu_.Clear();
    cache_.Clear();
    outputs_.Clear();
    scenes_.Clear();
    frameCounter_.store(0);
    frameDrops_.store(0);
    return Ok();
}

HealthReport RenderEngine::GetHealth() const {
    HealthReport h;
    h.state = (running_.load() && backend_) ? HealthState::Healthy : HealthState::Degraded;
    h.detail = std::format("backend={} frames={}",
                           backend_ ? backend_->Capabilities().name : "none",
                           frameCounter_.load());
    h.errorCount = errorCount_.load();
    return h;
}

Metrics RenderEngine::MetricsSnapshot() const {
    Metrics m;
    m.cpuPct = 0.0;
    m.ramBytes = backend_ ? backend_->TextureMemoryBytes() : 0;
    m.queueLength = uploader_.Pending();
    m.threadCount = 0;
    m.errorCount = errorCount_.load();
    m.health = running_.load() ? HealthState::Healthy : HealthState::Degraded;
    return m;
}

// ---------------------------------------------------------------------------
// Backend
// ---------------------------------------------------------------------------

//   1. `render.backend`              an EXPLICIT choice — a config file, a
//   2. else `render.hardwareAcceleration`
//   3. else                         the software rasterizer.
std::string RenderEngine::ResolveBackendName(std::string_view explicitBackend, bool hardwareAcceleration) {
    if (!explicitBackend.empty())
        return std::string(explicitBackend);
    return hardwareAcceleration ? kHardwareRenderBackend : kDefaultRenderBackend;
}

std::string RenderEngine::ConfiguredBackendName() {
    auto& config = ConfigurationManager::Instance();
    return ResolveBackendName(config.GetString(kBackendKey, ""),
                              config.GetBool(kHardwarePreferenceKey, false));
}

Result<void> RenderEngine::SelectBackend(std::string_view requested) {
    const std::string name(requested.empty() ? "auto" : requested);
    // The GPU is asked for by name ("rhi") or as "gpu"/"auto". "directx11" / "d3d11" named the hand-written
    // Direct3D 11 backend that QRhi replaced (deleted): a config that still says so gets the QRhi one.
    const bool wantsRhi = (name == kRhiBackendName || name == "directx11" || name == "d3d11");
    const bool wantsAnyGpu = (name == kHardwareRenderBackend || name == "auto");
    const bool gpuWanted = wantsRhi || wantsAnyGpu;

    // ONE switch at a time. Bringing a GPU device up is slow, so it happens here, BEFORE the frame lock:
    // the live loop keeps drawing on the current backend while the new one is built.
    std::lock_guard<std::mutex> selecting(selectMutex_);

    // THE GPU PATH IS QRHI ON EVERY OS (docs/platform/qt612_migration.md, wave 1): Direct3D 11 on Windows,
    // Metal on macOS, OpenGL / Vulkan on Linux, one set of shaders. "gpu"/"auto" builds it first.
    if ((wantsRhi || wantsAnyGpu) && !rhiBackend_ && !rhiTried_) {
        rhiTried_ = true;
        std::string why;
        rhiBackend_ = CreateRhiBackend(&why);
        if (!rhiBackend_)
            Logger::Instance().Info(
                std::format("no QRhi GPU backend ({}){}", why.empty() ? "unavailable" : why,
                            ": frames are drawn by the software rasterizer"),
                "RenderEngine");
    }

    IGraphicsBackend* chosen = nullptr;
    if (name == "null") {
        chosen = nullBackend_.get();
    } else if (name == "software") {
        chosen = softwareBackend_.get();
    } else if (gpuWanted && rhiBackend_) {
        chosen = rhiBackend_.get();
    } else if (gpuWanted) {
        // The GPU was asked for (explicitly or by "gpu"/"auto") and this machine has
        // none: the software rasterizer is the fallback, never a failed boot.
        chosen = softwareBackend_.get();
    } else {
        return Error::Make(Err::Render_BackendUnavailable, "Render",
                           "backend '" + name + "' unavailable");
    }
    const auto textureBudget = adaptive::AdaptiveRuntime::Instance().GetTextureBudget();   // read before the frame lock
    const std::string activeName = chosen->Capabilities().name;

    // THE SWAP, under the frame lock. It used to run unlocked: a frame in flight on the old backend then
    // saw backend_, the bound GPU resources and the texture cache change under it (the intermittent
    // crash when "hardware rendering" was switched on while the output was live). Render holds this
    // same lock for a whole frame, so the swap lands between two frames.
    {
        std::lock_guard<std::mutex> frameLock(renderMutex_);
        IGraphicsBackend* const before = backend_;
        backend_ = chosen;
        gpu_.BindBackend(backend_);
        uploader_.BindGpu(&gpu_);
        gpu_.SetTextureBudget(textureBudget);
        if (before != backend_) {
            cache_.Clear();
        }
    }
    {
        std::lock_guard<std::mutex> lock(backendNameMutex_);
        requestedBackendName_ = name;
        activeBackendName_ = activeName;
    }
    if (loggedBackend_ != name || !loggedBackendOnce_) {
        loggedBackend_ = name;
        loggedBackendOnce_ = true;
        Logger::Instance().Info(
            std::format("render backend: requested '{}' -> active '{}'", name, activeName),
            "RenderEngine");
    }
    return Ok();
}

std::string RenderEngine::ActiveBackendName() const {
    std::lock_guard<std::mutex> lock(backendNameMutex_);
    return activeBackendName_;
}

std::string RenderEngine::RequestedBackendName() const {
    std::lock_guard<std::mutex> lock(backendNameMutex_);
    return requestedBackendName_;
}

Result<void> RenderEngine::SetBackend(std::string_view name) {
    if (!initialized_.load()) return Error::Make(Err::InvalidState, "Render", "not initialized");
    return SelectBackend(name);
}

FrameCostProfile RenderEngine::CostProfileFor(std::string_view sceneId) const {
    std::lock_guard<std::mutex> lock(renderMutex_);
    const auto it = costProfiles_.find(std::string(sceneId));
    if (it != costProfiles_.end())
        return it->second;
    return FrameCostProfile{};
}

const ElementCost* FrameCostProfile::HeaviestContent() const {
    // items are sorted heaviest-first, so the first non-background entry is the
    // heaviest element the scene itself drew.
    for (const ElementCost& c : items)
        if (!c.isBackground)
            return &c;
    return nullptr;
}

double FrameCostProfile::BackgroundSharePct() const {
    for (const ElementCost& c : items)
        if (c.isBackground)
            return c.sharePct;
    return 0.0;
}

FrameCostProfile RenderEngine::LastCostProfile() const {
    std::lock_guard<std::mutex> lock(renderMutex_);
    return costLast_;
}

const BackendCapabilities& RenderEngine::BackendCaps() const {
    return backend_ ? backend_->Capabilities()
                    : softwareBackend_ ? softwareBackend_->Capabilities()
                                       : nullBackend_->Capabilities();
}

// ---------------------------------------------------------------------------
// Scenes / objects / layers
// ---------------------------------------------------------------------------

Result<std::shared_ptr<Scene>> RenderEngine::CreateScene(std::string_view id,
                                                         std::string_view name, Size size) {
    // VGR_SCENE_CAP=<n> overrides how many slide scenes are kept (0 = keep every one, the old
    // behaviour — for an A/B soak). Read once; see SceneGraph's note on retiring.
    static std::once_flag capOnce;
    std::call_once(capOnce, [this] {
        if (const char* cap = std::getenv("VGR_SCENE_CAP"); cap && *cap) {
            scenes_.SetRetainCap(static_cast<size_t>(std::max(0, std::atoi(cap))));
            Logger::Instance().Info(std::format("scene retain cap {} (VGR_SCENE_CAP)",
                                                scenes_.RetainCap()), "RenderEngine");
        }
    });
    std::vector<std::string> retired;
    auto made = scenes_.CreateScene(id, name, size, &retired);
    if (!retired.empty()) {
        // A retired scene's cost profile goes with it (it was keyed by the scene, and grew with them).
        std::lock_guard<std::mutex> lock(renderMutex_);
        for (const std::string& gone : retired)
            costProfiles_.erase(gone);
    }
    // One line per hundred retired: the graph's size stays visible in the log without a line per pick.
    static std::atomic<uint64_t> retiredTotal{0};
    if (!retired.empty()) {
        const uint64_t before = retiredTotal.fetch_add(retired.size());
        if (before / 100 != (before + retired.size()) / 100)
            Logger::Instance().Info(std::format("scenes: {} slide scene(s) retired so far, {} kept",
                                                before + retired.size(), scenes_.Count()),
                                    "RenderEngine");
    }
    return made;
}

bool RenderEngine::HasScene(std::string_view id) const {
    return scenes_.HasScene(id);
}

Result<std::shared_ptr<Scene>> RenderEngine::GetScene(std::string_view id) const {
    return scenes_.GetScene(id);
}

Result<void> RenderEngine::DestroyScene(std::string_view id) {
    return scenes_.DestroyScene(id);
}

Result<RenderObject*> RenderEngine::AddObject(std::string_view sceneId,
                                              std::shared_ptr<RenderObject> obj,
                                              std::string_view layerId) {
    auto scene = scenes_.GetScene(sceneId);
    if (!scene.ok()) return scene.error();
    if (!obj) return Error::Make(Err::InvalidArgument, "Render", "null object");
    obj->SetLayer(std::string(layerId));
    auto node = std::make_shared<SceneNode>(obj->Id(), obj->Name());
    scene.value()->Root()->AddChild(node);
    node->AddComponent(obj);
    return obj.get();
}

Result<void> RenderEngine::RemoveObject(std::string_view sceneId, std::string_view objId) {
    auto scene = scenes_.GetScene(sceneId);
    if (!scene.ok()) return scene.error();
    if (!scene.value()->Root()->RemoveChild(objId))
        return Error::Make(Err::Render_ObjectNotFound, "Render",
                           "object '" + std::string(objId) + "' not found");
    return Ok();
}

Result<RenderObject*> RenderEngine::GetObject(std::string_view sceneId,
                                              std::string_view objId) const {
    auto scene = scenes_.GetScene(sceneId);
    if (!scene.ok()) return scene.error();
    SceneNode* node = scene.value()->FindNode(objId);
    if (!node) return Error::Make(Err::Render_ObjectNotFound, "Render",
                                  "object '" + std::string(objId) + "' not found");
    for (const auto& c : node->Components())
        if (auto* obj = dynamic_cast<RenderObject*>(c.get())) return obj;
    return Error::Make(Err::Render_ObjectNotFound, "Render", "no render object on node");
}

std::vector<RenderObject*> RenderEngine::CollectObjects(std::string_view sceneId) const {
    std::vector<RenderObject*> out;
    auto scene = scenes_.GetScene(sceneId);
    if (!scene.ok()) return out;
    std::function<void(SceneNode*)> walk = [&](SceneNode* n) {
        for (const auto& c : n->Components())
            if (auto* obj = dynamic_cast<RenderObject*>(c.get())) out.push_back(obj);
        for (const auto& child : n->Children()) walk(child.get());
    };
    walk(scene.value()->Root());
    return out;
}

Result<void> RenderEngine::AddLayer(std::string_view sceneId, const Layer& layer) {
    auto scene = scenes_.GetScene(sceneId);
    if (!scene.ok()) return scene.error();
    return scene.value()->AddLayer(layer);
}

// ---------------------------------------------------------------------------
// Outputs
// ---------------------------------------------------------------------------

Result<void> RenderEngine::AddOutput(std::shared_ptr<IRenderOutput> output) {
    return outputs_.Add(std::move(output));
}

Result<std::shared_ptr<IRenderOutput>> RenderEngine::GetOutput(std::string_view name) const {
    return outputs_.Get(name);
}

Result<void> RenderEngine::RemoveOutput(std::string_view name) {
    return outputs_.Remove(name);
}

size_t RenderEngine::OutputCount() const { return outputs_.Count(); }

// ---------------------------------------------------------------------------
// Feed health — the automatic blackout's two questions
// ---------------------------------------------------------------------------
std::vector<RenderEngine::OutputFeedAge> RenderEngine::OutputFeedAges() const {
    std::vector<OutputFeedAge> out;
    const auto now = std::chrono::duration_cast<std::chrono::milliseconds>(
                         std::chrono::steady_clock::now().time_since_epoch())
                         .count();
    for (const auto& output : outputs_.All()) {
        if (!output) continue;
        OutputFeedAge row;
        row.name = output->Name();
        row.enabled = output->Enabled();
        // The output's own delivered-frame count (atomic, no device, no frame
        // copy) — the same fact the NDI pill shows, available for every kind.
        row.frames = output->FramesReceived();
        const int64_t stamp = output->LastPresentSteadyMs();
        row.ageMs = stamp > 0 ? now - stamp : -1;
        out.push_back(std::move(row));
    }
    return out;
}

int RenderEngine::BlackoutOutputs(const std::vector<std::string>& names) {
    if (names.empty()) return 0;
    int blacked = 0;
    for (const auto& name : names) {
        auto found = outputs_.Get(name);
        if (!found.ok() || !found.value()) continue;
        const auto& output = found.value();
        if (!output->Enabled()) continue;
        const Size target = output->TargetSize();
        if (target.width <= 0 || target.height <= 0) continue;
        Frame black;
        black.sceneId = "feed-stalled";
        black.width = static_cast<int>(target.width);
        black.height = static_cast<int>(target.height);
        black.pixels.assign(static_cast<size_t>(black.width) * black.height, 0xFF000000u);
        black.timestampMs = static_cast<double>(std::chrono::duration_cast<std::chrono::milliseconds>(
                                                    std::chrono::steady_clock::now().time_since_epoch())
                                                    .count());
        if (output->Present(black).ok()) ++blacked;
    }
    return blacked;
}

// ---------------------------------------------------------------------------
// Resources
// ---------------------------------------------------------------------------

Result<TextureId> RenderEngine::UploadTexture(std::string_view name,
                                              const RgbaImage& image) {
    auto id = gpu_.AcquireTexture(name, image);
    if (id.ok()) {
        (void)EventBus::Instance().Publish(events::RenderTextureLoaded{
            std::string(name), image.width, image.height});
    }
    return id;
}

Result<void> RenderEngine::ReleaseTexture(std::string_view name) {
    return gpu_.ReleaseTexture(name);
}

Result<TextureId> RenderEngine::GetTexture(std::string_view name) const {
    return gpu_.GetTexture(name);
}

void RenderEngine::SubmitAsyncUpload(std::string name, std::vector<uint8_t> bytes,
                                     ResourceUploader::Decoder decoder,
                                     ResourceUploader::DoneFn done) {
    uploader_.Submit(std::move(name), std::move(bytes), std::move(decoder),
                     std::move(done));
}

// ---------------------------------------------------------------------------
// Drawing (pipeline pass callback)
// ---------------------------------------------------------------------------

namespace {
void LogDrawFailureOnce(const std::string& objId, const std::string& why) {
    static std::mutex m;
    static std::map<std::string, std::string> seen;
    bool first = false;
    {
        std::lock_guard<std::mutex> lock(m);
        auto [it, inserted] = seen.emplace(objId, why);
        if (inserted || it->second != why) {
            it->second = why;
            first = true;
        }
    }
    if (first)
        Logger::Instance().Warning(std::format("draw skip: object '{}' — {}", objId, why),
                                   "RenderEngine");
}
} // namespace

void RenderEngine::DrawObject(RenderObject* obj, std::vector<DrawCommand>& cmds) {
    if (!obj || !obj->Visible() || obj->EffectiveAlpha() <= 0.0f) return;

    DrawCommand base;
    base.blend = static_cast<int>(obj->Blend());
    base.color = obj->Tint();

    switch (obj->Kind()) {
        case ObjectKind::Background: {
            auto* b = static_cast<BackgroundObject*>(obj);
            DrawCommand c = base;
            c.type = DrawCommand::Type::FillRect;
            c.rect = obj->Bounds();
            c.color = b->BackgroundColor();
            c.color.a *= obj->Opacity();
            cmds.push_back(c);
            break;
        }
        case ObjectKind::Gradient: {
            // Approximate vertical gradient with two stacked rects (software).
            auto* g = static_cast<GradientObject*>(obj);
            auto* grad = g->Gradient();
            if (!grad) break;
            const Rect r = obj->Bounds();
            DrawCommand c = base;
            c.type = DrawCommand::Type::FillRect;
            c.rect = Rect(r.x, r.y, r.width, r.height * 0.5f);
            c.color = grad->top;
            c.color.a *= obj->Opacity();
            cmds.push_back(c);
            c.rect.y += r.height * 0.5f;
            c.color = grad->bottom;
            c.color.a *= obj->Opacity();
            cmds.push_back(c);
            break;
        }
        case ObjectKind::Image: {
            auto* img = static_cast<ImageObject*>(obj);
            const auto* src = img->Source();
            if (!src || !src->source.loaded || src->source.image.empty()) {
                LogDrawFailureOnce(img->Id(), "no image pixels loaded (and 0 visible in the frame)");
                break;
            }
            auto tex = gpu_.GetTexture(src->source.assetId.empty()
                                           ? img->Id()
                                           : src->source.assetId);
            TextureId tid = tex.ok() ? tex.value() : TextureId{};
            if (!tid.valid()) {
                // Upload lazily (synchronous on first draw).
                auto up = gpu_.AcquireTexture(src->source.assetId.empty()
                                                  ? img->Id()
                                                  : src->source.assetId,
                                              src->source.image);
                if (!up.ok()) {
                    LogDrawFailureOnce(img->Id(), std::format(
                        "texture upload failed: {} (image {}x{} {} bytes, budget {} bytes, {} uploaded)",
                        up.error().message, src->source.image.width, src->source.image.height,
                        src->source.image.ByteSize(), gpu_.TextureBudget(),
                        gpu_.TextureMemoryBytes()));
                    break;
                }
                tid = up.value();
            }
            DrawCommand c = base;
            c.type = DrawCommand::Type::BlitImage;
            c.rect = obj->Bounds();
            c.texture = tid;
            c.srcRect = Rect(0, 0, static_cast<float>(src->source.image.width),
                             static_cast<float>(src->source.image.height));
            c.color = Color(1, 1, 1, obj->Opacity());
            cmds.push_back(c);
            break;
        }
        case ObjectKind::Video: {
            auto* v = static_cast<VideoObject*>(obj);
            if (!v->HasFrame()) break;
            auto up = v->SharedFrame()
                ? gpu_.UpdateTextureShared(v->Id(), v->SharedFrame(), v->FrameRevision())
                : gpu_.UpdateTexture(v->Id(), v->Frame(), v->FrameRevision());
            if (!up.ok()) {
                LogDrawFailureOnce(v->Id(), std::format(
                    "video texture upload failed: {} (frame {}x{} {} bytes, budget {} bytes, {} uploaded)",
                    up.error().message, v->Frame().width, v->Frame().height,
                    v->Frame().ByteSize(), gpu_.TextureBudget(), gpu_.TextureMemoryBytes()));
                break;
            }
            const TextureId tid = up.value();
            DrawCommand c = base;
            c.type = DrawCommand::Type::BlitImage;
            c.rect = obj->Bounds();
            c.texture = tid;
            c.srcRect = Rect(0, 0, static_cast<float>(v->Frame().width),
                             static_cast<float>(v->Frame().height));
            c.color = Color(1, 1, 1, obj->Opacity());
            cmds.push_back(c);
            break;
        }
        case ObjectKind::Shape: {
            auto* s = static_cast<ShapeObject*>(obj);
            const auto* shp = s->Shape();
            if (!shp) break;
            DrawCommand c = base;
            c.type = DrawCommand::Type::DrawShape;
            c.rect = obj->Bounds();
            c.color = shp->fill;
            c.color.a *= obj->Opacity();
            c.cornerRadius = shp->radius;
            const bool bordered = shp->strokeWidth > 0.0f && shp->stroke.a > 0.0f;
            // Under a see-through border the fill stops at the border's inner edge, or it would tint it. Under a
            // solid one it runs to the edge, so no seam shows between the two along a rounded corner.
            if (bordered && shp->stroke.a * obj->Opacity() < 1.0f) {
                const float inset = shp->strokeWidth;
                c.rect = Rect(c.rect.x + inset, c.rect.y + inset,
                              std::max(0.0f, c.rect.width - inset * 2.0f), std::max(0.0f, c.rect.height - inset * 2.0f));
                c.cornerRadius = std::max(0.0f, shp->radius - inset);
            }
            if (!bordered || (c.rect.width > 0.0f && c.rect.height > 0.0f && c.color.a > 0.0f))
                cmds.push_back(c);
            if (bordered) {
                DrawCommand ring = base;
                ring.type = DrawCommand::Type::DrawShape;
                ring.rect = obj->Bounds();
                ring.color = shp->stroke;
                ring.color.a *= obj->Opacity();
                ring.cornerRadius = shp->radius;
                ring.ringWidth = shp->strokeWidth;
                cmds.push_back(ring);
            }
            break;
        }
        case ObjectKind::Countdown: {
            auto* cd = static_cast<CountdownObject*>(obj);
            auto* style = cd->FindComponent<TextStyleComponent>();
            std::string text = cd->FormatRemaining(
                std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::system_clock::now().time_since_epoch())
                    .count());
            TextObject tmp("__cd", "countdown", text);
            if (style) tmp.AddComponent(std::make_shared<TextStyleComponent>(*style));
            tmp.SetBounds(obj->Bounds());
            tmp.SetTint(obj->Tint());
            tmp.SetOpacity(obj->Opacity());
            DrawTextObject(&tmp, cmds);
            break;
        }
        case ObjectKind::Clock: {
            auto* cl = static_cast<ClockObject*>(obj);
            auto* style = cl->FindComponent<TextStyleComponent>();
            auto now = std::chrono::system_clock::now();
            std::time_t t = std::chrono::system_clock::to_time_t(now);
            const std::tm tm = bps::LocalTime(t);
            TextObject tmp("__clock", "clock",
                           std::format("{:02}:{:02}:{:02}", tm.tm_hour, tm.tm_min,
                                       tm.tm_sec));
            if (style) tmp.AddComponent(std::make_shared<TextStyleComponent>(*style));
            tmp.SetBounds(obj->Bounds());
            tmp.SetTint(obj->Tint());
            tmp.SetOpacity(obj->Opacity());
            DrawTextObject(&tmp, cmds);
            break;
        }
        case ObjectKind::Text: {
            DrawTextObject(static_cast<TextObject*>(obj), cmds);
            break;
        }
        case ObjectKind::TimeFace: {
            auto* item = static_cast<TimeFaceObject*>(obj);
            const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                                      std::chrono::system_clock::now().time_since_epoch())
                                      .count();
            const TimeReading reading = ReadTimeFace(item->Face(), nowMs);
            int64_t due = nextTimeFaceChangeMs_.load();
            while (reading.nextChangeMs < due
                   && !nextTimeFaceChangeMs_.compare_exchange_weak(due, reading.nextChangeMs)) {}
            if (item->drawn.empty() || item->drawnKey != reading.key) {
                item->drawn = fonts_.TimeFaceImage(item->Face(), reading);
                item->drawnKey = reading.key;
            }
            if (item->drawn.empty()) break;
            // One texture for each distinct item, moved in place: faces that look alike share it.
            const std::string texture = std::format("timeface:{:016x}", TimeFaceSignature(item->Face()));
            auto up = gpu_.UpdateTexture(texture, item->drawn, std::hash<std::string>{}(reading.key) | 1u);
            if (!up.ok()) {
                LogDrawFailureOnce(item->Id(), "clock or timer texture upload failed: " + up.error().message);
                break;
            }
            DrawCommand c = base;
            c.type = DrawCommand::Type::BlitImage;
            c.rect = obj->Bounds();
            c.texture = up.value();
            c.srcRect = Rect(0, 0, static_cast<float>(item->drawn.width), static_cast<float>(item->drawn.height));
            c.color = Color(1, 1, 1, obj->Opacity());
            cmds.push_back(c);
            break;
        }
        case ObjectKind::Overlay:
        case ObjectKind::Custom:
        default:
            break;
    }
}

namespace {
bool ClipQuad(const Rect& clip, Rect& dest, Rect& src) {
    const float x0 = std::max(dest.x, clip.x);
    const float y0 = std::max(dest.y, clip.y);
    const float x1 = std::min(dest.Right(), clip.Right());
    const float y1 = std::min(dest.Bottom(), clip.Bottom());
    if (x1 <= x0 || y1 <= y0 || dest.width <= 0.0f || dest.height <= 0.0f)
        return false;
    if (src.width > 0.0f && src.height > 0.0f) {
        const float sx = src.width / dest.width;
        const float sy = src.height / dest.height;
        src = Rect(src.x + (x0 - dest.x) * sx, src.y + (y0 - dest.y) * sy,
                   (x1 - x0) * sx, (y1 - y0) * sy);
    }
    dest = Rect(x0, y0, x1 - x0, y1 - y0);
    return true;
}

std::string FoldAscii(std::string s) {
    for (char& c : s)
        if (c >= 'A' && c <= 'Z')
            c = static_cast<char>(c - 'A' + 'a');
    return s;
}

// The passage and the words are searched in the bytes the laid-out lines hold (see TextLayout::FoldForAtlas):
// searching the raw text, a line with a curly apostrophe or a dash was never found in it, and got no mark.
std::string FoldForSearch(const std::string& s) { return FoldAscii(TextLayout::FoldForAtlas(s)); }

// The bytes of `hay` (folded) the pointer is on: [first, second), empty when this text does not hold them.
std::pair<size_t, size_t> PointedRange(const std::string& hay, const ReadingPointer& pointer) {
    const std::string before = FoldForSearch(pointer.before), words = FoldForSearch(pointer.words),
                      after = FoldForSearch(pointer.after);
    if (words.empty() || hay.empty())
        return {0, 0};
    size_t at = hay.find(before + words + after);
    if (at != std::string::npos) {
        at += before.size();
    } else if (words.size() + after.size() >= 12 && (at = hay.find(words + after)) != std::string::npos) {
        // (a window of the passage that begins at these words has nothing before them)
    } else if (before.size() + words.size() >= 12 && (at = hay.find(before + words)) != std::string::npos) {
        at += before.size();   // (...or one that ends at them)
    } else {
        return {0, 0};
    }
    return {at, at + words.size()};
}
} // namespace

void RenderEngine::DrawTextObject(TextObject* obj, std::vector<DrawCommand>& cmds) {
    if (!obj || obj->Text().empty() || obj->EffectiveAlpha() <= 0.0f) return;
    const auto* styleComp = obj->FindComponent<TextStyleComponent>();
    TextStyle style = styleComp ? styleComp->style : TextStyle{};
    style.color.a *= obj->Opacity();

    auto layoutRes = cache_.Layout(obj->Text(), style, fonts_);
    if (!layoutRes.ok() || layoutRes.value().lines.empty()) return;

    auto atlas = cache_.GlyphAtlas(style, fonts_);
    if (!atlas.ok()) return;
    const auto& entry = *atlas.value();

    const std::string substitutedFamily = fonts_.SubstituteFamily(style.fontId);
    const bool useSystemFont = !substitutedFamily.empty()
                               && fonts_.HasSystemFont(substitutedFamily);
    const int atlasSizeKey = useSystemFont ? FontManager::QtPixelSize(style.size)
                                           : static_cast<int>(style.size + 0.5f);
    const QFont::Weight atlasFontWeight = style.bold ? QFont::Bold : style.fontWeight;
    const std::string atlasName = std::format("__font_atlas_{}_{}_{}_{}_{}_{}_{}x{}",
                                              substitutedFamily.empty() ? style.fontId
                                                                        : substitutedFamily,
                                              atlasSizeKey,
                                              static_cast<int>(atlasFontWeight), style.italic,
                                              style.underline, style.strikeout,
                                              entry.atlas.width, entry.atlas.height);
    auto tex = gpu_.GetTexture(atlasName);
    TextureId tid = tex.ok() ? tex.value() : TextureId{};
    if (!tid.valid()) {
        auto up = gpu_.AcquireTexture(atlasName, entry.atlas);
        if (!up.ok()) {
            LogDrawFailureOnce(atlasName, std::format(
                "glyph atlas upload failed: {} (atlas {}x{} {} bytes, budget {} bytes, {} uploaded) "
                "- every glyph of this style draws nothing, so the frame carries only its background",
                up.error().message, entry.atlas.width, entry.atlas.height,
                entry.atlas.ByteSize(), gpu_.TextureBudget(), gpu_.TextureMemoryBytes()));
            return;
        }
        tid = up.value();
    }
    if (entry.textureName != atlasName)   // (read under renderMutex_, the only writer's lock too)
        cache_.NoteAtlasTexture(&entry, atlasName);   // the texture leaves with the atlas (Trim)

    const auto& result = layoutRes.value();
    const float naturalLineHeight = result.lineStep > 0.0f ? result.lineStep
                                                           : style.size + style.lineSpacing + style.lineGap;
    const Rect bounds = obj->Bounds();

    const bool flowing = obj->HasReadingFlow();
    // A BOOK PAGE SHOWS WHOLE LINES. Scroll's column fills its text area, but only down to the last line
    // that fits entirely: the next line peeking in half-cut at the bottom made a tall box (Main Output)
    // show the next paragraph's first words while a shorter one (the Lower Third) did not.
    const int wholeLines = naturalLineHeight > 0.0f
        ? std::max(1, static_cast<int>(std::floor(bounds.height / naturalLineHeight + 0.02f))) : 0;
    // ...AND THE PAGE FILLS ITS BOX. The slack below the last whole line (up to a line of the text area) is shared out
    // between the lines instead of left empty: the first line stays on the top edge and the last ends on the bottom
    // one, by at most half a line more each. The monitors (DesignPreview.stretchedPitch) do the same sum.
    float lineHeight = naturalLineHeight;
    if (flowing && obj->FlowFillsBox() && obj->FlowSpreadLines() && wholeLines >= 2 && bounds.height > naturalLineHeight)
        lineHeight = std::min(std::max((bounds.height - naturalLineHeight) / static_cast<float>(wholeLines - 1),
                                       naturalLineHeight),
                              naturalLineHeight * 1.5f);
    const float wholeLinesHeight = wholeLines > 0
        ? static_cast<float>(wholeLines - 1) * lineHeight + naturalLineHeight
        : bounds.height;
    const float alignHeight = flowing
        ? (obj->FlowFillsBox() ? wholeLinesHeight
                               : static_cast<float>(obj->FlowPageLines()) * lineHeight)
        : result.totalHeight;
    // The scroll itself, in the text's OWN line heights — the same advance the
    // lines below step by, so one line of the number is one line of the picture.
    const float scrollChars = !flowing ? 0.0f
                             : contentScrollFromScene_ ? obj->FlowCharAt()
                                                       : contentScrollChars_;
    // (a scene's own resting position carries no step: contentScrollFromScene_ has no span)
    const float scrollLines = flowing
        ? obj->FlowLineForChar(scrollChars, contentScrollFromScene_ ? -1.0f : contentScrollFrom_,
                               contentScrollFromScene_ ? -1.0f : contentScrollTo_)
        : 0.0f;
    const float scrollPx = scrollLines * lineHeight;

    // WHERE THE PAGE SITS — the top edge of the reading window.
    float pageTop = bounds.y;
    if (style.valign == TextVAlign::Middle)
        pageTop = bounds.y + (bounds.height - alignHeight) / 2.0f;
    else if (style.valign == TextVAlign::Bottom)
        pageTop = bounds.y + (bounds.height - alignHeight);

    const Rect clipRect = flowing
        ? Rect(bounds.x, pageTop, bounds.width, alignHeight)
        : bounds;

    // THE WIDTH A LINE IS REALLY PAINTED AT, before any justification: the glyph pass below advances by each glyph's own
    // advance + letter spacing (+ word spacing at a space), with no kerning. The layout's `line.width` is measured by the
    // text engine, which can come out narrower; a justified line padded from THAT width ended past the box and the clip
    // took its last letters off on every output ("except i", "adultery" without its mark).
    const auto naturalLineWidth = [&](const LineLayout& line) {
        float w = 0.0f;
        for (char ch : line.text) {
            const auto gIt = entry.glyphs.find(static_cast<uint8_t>(ch));
            if (gIt == entry.glyphs.end()) {
                if (ch == '\r') continue;
                w += (ch == '\t') ? style.size * 1.2f : style.size * 0.25f;
                continue;
            }
            w += gIt->second.advance + style.letterSpacing;
            if (ch == ' ')
                w += style.wordSpacing;
        }
        return w;
    };
    const auto justifiedExtraPerSpace = [&](const LineLayout& line) {
        if (style.wrapWidth <= 0.0f)
            return 0.0f;
        const bool justified = style.align == TextAlign::Justify && !line.paragraphEnd;
        // A reading line wider than its box is squeezed back into it (at most a fifth of the text size per space, so a real
        // overflow still shows rather than being crushed); a justified line is spread out to it.
        if (!justified && !flowing)
            return 0.0f;
        const float width = flowing ? naturalLineWidth(line) : line.width;
        if (width <= style.wrapWidth ? !justified : !flowing)
            return 0.0f;
        const auto spaces = std::count(line.text.begin(), line.text.end(), ' ');
        if (spaces <= 0)
            return 0.0f;
        const float extra = (style.wrapWidth - width) / static_cast<float>(spaces);
        return std::max(extra, -style.size * 0.2f);
    };
    const auto paintedLineWidth = [&](const LineLayout& line) {
        const auto spaces = std::count(line.text.begin(), line.text.end(), ' ');
        const float base = flowing ? naturalLineWidth(line) : line.width;
        return base + justifiedExtraPerSpace(line) * static_cast<float>(spaces);
    };

    // Vertical alignment offset.
    const float startY = pageTop - scrollPx;

    int firstLine = 0;
    int lastLine = static_cast<int>(result.lines.size());
    if (flowing && lineHeight > 0.0f) {
        const float top = clipRect.y;
        const float bottom = clipRect.Bottom();
        firstLine = std::max(0, static_cast<int>(std::floor((top - startY) / lineHeight)) - 1);
        lastLine = std::min(lastLine,
                            static_cast<int>(std::ceil((bottom - startY) / lineHeight)) + 1);
        if (lastLine <= firstLine)
            return;   // the viewport holds none of the passage (an offset past its end)
    }

    if (style.lineBg.a > 0.0f) {
        const float bandHeight = result.lineBox > 0.0f ? result.lineBox
                                                       : style.size + style.lineSpacing;
        for (int lineIndex = firstLine; lineIndex < lastLine; ++lineIndex) {
            const auto& line = result.lines[static_cast<size_t>(lineIndex)];
            const float by = startY + static_cast<float>(lineIndex) * lineHeight;
            float lx = bounds.x;
            const float lineWidth = paintedLineWidth(line);
            if (style.align == TextAlign::Center)
                lx = bounds.x + (bounds.width - lineWidth) / 2.0f;
            else if (style.align == TextAlign::Right)
                lx = bounds.x + (bounds.width - lineWidth);
            DrawCommand c;
            c.type = style.lineRadius > 0.0f ? DrawCommand::Type::DrawShape
                                            : DrawCommand::Type::FillRect;
            c.blend = static_cast<int>(BlendMode::Alpha);
            c.rect = Rect(lx, by, lineWidth, bandHeight);
            c.cornerRadius = style.lineRadius > 0.0f
                                 ? std::min(style.lineRadius, bandHeight * 0.5f)
                                 : 0.0f;
            c.color = style.lineBg;
            c.color.a *= obj->Opacity();
            // A band rides the same clip as its words: a scrolled band that
            // stayed whole would band air below the box.
            Rect src;
            if (!flowing || ClipQuad(clipRect, c.rect, src))
                cmds.push_back(c);
        }
    }

    // THE OPERATOR'S POINTER: a mark behind the pointed words, wherever this layout put them, as tall as the letters
    // themselves (the monitors draw the same, see ReadingPointerLayer.qml).
    // The stretches the operator kept are drawn the same way, each in its own colour, before the moving mark (so it is on
    // top of them).
    if (readingPointer_ && !style.rtl) {
        const std::string hay = FoldForSearch(obj->Text());
        std::vector<const ReadingPointer*> marks;
        marks.reserve(readingPointer_->kept.size() + 1);
        for (const ReadingPointer& kept : readingPointer_->kept)
            marks.push_back(&kept);
        marks.push_back(readingPointer_);
        bool measured = false;
        float markTop = 0.0f;
        float markHeight = result.lineBox > 0.0f ? result.lineBox : style.size + style.lineSpacing;
        for (const ReadingPointer* mark : marks) {
            const auto [from, to] = PointedRange(hay, *mark);
            if (to <= from)
                continue;
            if (!measured) {
                measured = true;
                FontManager::LineMetrics letters;
                if (useSystemFont
                    && fonts_.SystemLineMetrics(substitutedFamily, style.size, style.bold, style.italic, letters,
                                                style.fontWeight)
                    && letters.letterHeight > 0.0f) {
                    const float air = style.size * 0.04f;
                    markTop = letters.letterTop - air;
                    markHeight = letters.letterHeight + 2.0f * air;
                }
            }
            size_t cursor = 0;
            for (int lineIndex = 0; lineIndex < lastLine; ++lineIndex) {
                const auto& line = result.lines[static_cast<size_t>(lineIndex)];
                if (line.text.empty())
                    continue;
                const size_t start = hay.find(FoldAscii(line.text), cursor);
                if (start == std::string::npos)
                    continue;
                cursor = start + line.text.size();
                if (lineIndex < firstLine || cursor <= from || start >= to)
                    continue;
                // Where the glyph pass below puts the line's n-th character.
                float lx = bounds.x;
                const float lineWidth = paintedLineWidth(line);
                if (style.align == TextAlign::Center)
                    lx = bounds.x + (bounds.width - lineWidth) / 2.0f;
                else if (style.align == TextAlign::Right)
                    lx = bounds.x + (bounds.width - lineWidth);
                const auto xAt = [&](size_t n) {
                    float x = lx;
                    for (size_t k = 0; k < n && k < line.text.size(); ++k) {
                        const char ch = line.text[k];
                        const auto gIt = entry.glyphs.find(static_cast<uint8_t>(ch));
                        if (gIt == entry.glyphs.end()) {
                            if (ch != '\r')
                                x += (ch == '\t') ? style.size * 1.2f : style.size * 0.25f;
                            continue;
                        }
                        x += gIt->second.advance + style.letterSpacing;
                        if (ch == ' ')
                            x += style.wordSpacing + justifiedExtraPerSpace(line);
                    }
                    return x;
                };
                const float x0 = xAt(std::max(from, start) - start);
                const float x1 = xAt(std::min(to, cursor) - start);
                const float pad = style.size * 0.08f;
                DrawCommand c;
                c.type = DrawCommand::Type::FillRect;
                c.blend = static_cast<int>(BlendMode::Alpha);
                c.rect = Rect(x0 - pad, startY + static_cast<float>(lineIndex) * lineHeight + markTop,
                              x1 - x0 + 2.0f * pad, markHeight);
                c.color = mark->color;
                c.color.a = 0.5f * obj->Opacity();
                Rect src;
                if (!flowing || ClipQuad(clipRect, c.rect, src))
                    cmds.push_back(c);
            }
        }
    }

    // Shadow pass (offset, dark).
    if (style.shadowEnabled) {
        DrawCommand c;
        c.type = DrawCommand::Type::FillRect;
        c.blend = static_cast<int>(BlendMode::Alpha);
        for (int lineIndex = firstLine; lineIndex < lastLine; ++lineIndex) {
            const auto& line = result.lines[static_cast<size_t>(lineIndex)];
            const float sy = startY + static_cast<float>(lineIndex) * lineHeight;
            float lx = bounds.x + style.shadowOffset.x;
            const float lineWidth = paintedLineWidth(line);
            if (style.align == TextAlign::Center)
                lx = bounds.x + (bounds.width - lineWidth) / 2.0f + style.shadowOffset.x;
            else if (style.align == TextAlign::Right)
                lx = bounds.x + (bounds.width - lineWidth) + style.shadowOffset.x;
            c.rect = Rect(lx, sy + style.shadowOffset.y, lineWidth, style.size);
            c.color = style.shadowColor;
            c.color.a *= obj->Opacity();
            Rect src;
            if (!flowing || ClipQuad(clipRect, c.rect, src))
                cmds.push_back(c);
        }
    }

    // Glyph pass.
    for (int lineIndex = firstLine; lineIndex < lastLine; ++lineIndex) {
        const auto& line = result.lines[static_cast<size_t>(lineIndex)];
        const float ly = startY + static_cast<float>(lineIndex) * lineHeight;
        float lx = bounds.x;
        const float lineWidth = paintedLineWidth(line);
        if (style.align == TextAlign::Center)
            lx = bounds.x + (bounds.width - lineWidth) / 2.0f;
        else if (style.align == TextAlign::Right)
            lx = bounds.x + (bounds.width - lineWidth);
        std::string reversed;
        const std::string& visual = style.rtl
            ? (reversed.assign(line.text.rbegin(), line.text.rend()), reversed)
            : line.text;
        float cx = lx;
        for (char ch : visual) {
            const uint8_t cp = static_cast<uint8_t>(ch);
            const auto gIt = entry.glyphs.find(cp);
            if (gIt == entry.glyphs.end()) {
                if (ch == '\r') continue;
                cx += (ch == '\t') ? style.size * 1.2f : style.size * 0.25f;
                continue;
            }
            const FontGlyph& g = gIt->second;
            DrawCommand c;
            c.type = DrawCommand::Type::DrawGlyph;
            c.texture = tid;
            c.rect = Rect(cx + static_cast<float>(g.bearingX),
                          ly + static_cast<float>(g.bearingY),
                          static_cast<float>(g.width), static_cast<float>(g.height));
            c.srcRect = Rect(static_cast<float>(g.x), static_cast<float>(g.y),
                             static_cast<float>(g.width), static_cast<float>(g.height));
            c.color = style.color;
            c.blend = static_cast<int>(obj->Blend());
            if (flowing && !ClipQuad(clipRect, c.rect, c.srcRect))
                continue;
            cmds.push_back(c);
            cx += g.advance + style.letterSpacing;
            if (ch == ' ')
                cx += style.wordSpacing + justifiedExtraPerSpace(line);
        }
    }
}

namespace {
void CompositeOverCheckerboard(RgbaImage& img) {
    constexpr int kTile = 16;
    constexpr uint32_t kLight = 0xFFCCCCCCu;
    constexpr uint32_t kDark = 0xFF808080u;
    for (int y = 0; y < img.height; ++y) {
        for (int x = 0; x < img.width; ++x) {
            uint32_t& px = img.pixels[static_cast<size_t>(y) * static_cast<size_t>(img.width) + static_cast<size_t>(x)];
            const uint32_t a = (px >> 24) & 0xFFu;
            if (a == 0xFFu)
                continue;   // opaque: nothing to prove
            const uint32_t bg = ((((x / kTile) + (y / kTile)) & 1) == 0) ? kLight : kDark;
            const uint32_t inv = 255u - a;
            const uint32_t r = ((px & 0xFFu) * a + (bg & 0xFFu) * inv + 127u) / 255u;
            const uint32_t g = (((px >> 8) & 0xFFu) * a + ((bg >> 8) & 0xFFu) * inv + 127u) / 255u;
            const uint32_t b = (((px >> 16) & 0xFFu) * a + ((bg >> 16) & 0xFFu) * inv + 127u) / 255u;
            px = 0xFF000000u | (b << 16) | (g << 8) | r;
        }
    }
}
} // namespace

// ---------------------------------------------------------------------------
// Render
// ---------------------------------------------------------------------------

namespace {
uint64_t ClippedArea(const Rect& r, int frameW, int frameH) {
    const float x0 = std::clamp(r.x, 0.0f, static_cast<float>(frameW));
    const float y0 = std::clamp(r.y, 0.0f, static_cast<float>(frameH));
    const float x1 = std::clamp(r.Right(), 0.0f, static_cast<float>(frameW));
    const float y1 = std::clamp(r.Bottom(), 0.0f, static_cast<float>(frameH));
    if (x1 <= x0 || y1 <= y0)
        return 0;
    return static_cast<uint64_t>((x1 - x0) * (y1 - y0));
}

uint64_t CommandWork(const DrawCommand& cmd, int frameW, int frameH) {
    switch (cmd.type) {
        case DrawCommand::Type::Clear:
            return static_cast<uint64_t>(frameW) * static_cast<uint64_t>(frameH);
        case DrawCommand::Type::FillRect:
        case DrawCommand::Type::DrawShape:
            return ClippedArea(cmd.rect, frameW, frameH);
        case DrawCommand::Type::BlitImage:
        case DrawCommand::Type::DrawGlyph: {
            const uint64_t dest = ClippedArea(cmd.rect, frameW, frameH);
            const uint64_t src = ClippedArea(cmd.srcRect, frameW, frameH);
            return src > dest ? src : dest;
        }
        case DrawCommand::Type::PushEffect:
        case DrawCommand::Type::PopEffect: {
            const uint64_t region = ClippedArea(cmd.rect, frameW, frameH);
            const double radius = std::max(1.0, static_cast<double>(cmd.effectParam));
            const double taps = (cmd.effect == 0 || cmd.effect == 1) ? radius * radius : 1.0;
            return static_cast<uint64_t>(static_cast<double>(region) * taps);
        }
        case DrawCommand::Type::SetBlend:
            return 0;
    }
    return 0;
}
} // namespace

// Once a second, at the start of a frame (caller holds renderMutex_): retire the glyph atlases and text
// layouts no frame has used for a while, and release the retired atlases' textures (see RenderCache::Trim).
void RenderEngine::TrimTextCachesLocked(std::chrono::steady_clock::time_point now) {
    const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                              now.time_since_epoch()).count();
    if (nowMs - lastCacheTrimMs_ < 1000)
        return;
    lastCacheTrimMs_ = nowMs;
    const RenderCache::TrimReport trim = cache_.Trim(nowMs);
    for (const std::string& name : trim.retiredTextures)
        (void)gpu_.ReleaseTexture(name);
    if (trim.atlasesRetired > 0 || trim.layoutsRetired > 0)
        Logger::Instance().Info(std::format(
            "text caches: retired {} glyph atlas(es) ({:.1f} MB) and {} layout(s); kept {} atlas(es) "
            "({:.1f} MB) and {} layout(s)",
            trim.atlasesRetired, static_cast<double>(trim.atlasBytesRetired) / 1048576.0,
            trim.layoutsRetired, trim.atlasesLeft,
            static_cast<double>(trim.atlasBytesLeft) / 1048576.0, trim.layoutsLeft), "RenderEngine");
}

Result<RgbaImage> RenderEngine::Render(std::string_view sceneId, const RenderOptions& opts) {
    static timing::StageTiming stageTiming("render");
    if (!backend_) return Error::Make(Err::Render_BackendUnavailable, "Render", "no backend");
    auto scene = scenes_.GetScene(sceneId);
    if (!scene.ok()) return scene.error();

    RgbaImage frame;
    double frameMs = 0.0;
    bool dropped = false;
    uint32_t commandCount = 0;
    uint64_t frameNumber = 0;
    // One frame at a time: the backend framebuffer and the lazy texture uploads
    // (DrawObject → gpu_.AcquireTexture) are not safe under concurrent renders.
    {
    std::lock_guard<std::mutex> frameLock(renderMutex_);

    const auto frameStart = std::chrono::steady_clock::now();
    frameNumber = frameCounter_.fetch_add(1) + 1;
    scene.value()->BumpFrame();
    TrimTextCachesLocked(frameStart);   // between frames: nothing handed out by the cache is in use

    // Layout: size the backend to the scene.
    const int w = static_cast<int>(scene.value()->SceneSize().width);
    const int h = static_cast<int>(scene.value()->SceneSize().height);
    const auto tBegin = std::chrono::steady_clock::now();
    if (auto r = backend_->BeginFrame(w, h); !r.ok()) return r.error();
    stageTiming.Add("begin", timing::MsSince(tBegin));

    std::vector<DrawCommand> cmds;
    cmds.reserve(64);
    if (opts.clearBefore) {
        DrawCommand clear;
        clear.type = DrawCommand::Type::Clear;
        clear.color = opts.clearColor;
        if (scene.value()->TransparentBackground())
            clear.color.a = 0.0f;
        cmds.push_back(clear);
    }

    const auto tCmds = std::chrono::steady_clock::now();
    auto objects = CollectObjects(sceneId);
    readingPointer_ = opts.readingPointer.get();
    contentScrollChars_ = opts.contentScrollChars;
    contentScrollFrom_ = opts.contentScrollFrom;
    contentScrollTo_ = opts.contentScrollTo;
    contentScrollFromScene_ = opts.contentScrollFromScene;
    const auto layers = scene.value()->LayersSorted();
    std::vector<ElementCost> costs;
    uint64_t totalWork = 0;
    // The clear is the scene's own background, and it is real work — charged to
    // a named element so the shares add up to the whole frame.
    if (!cmds.empty() && cmds.front().type == DrawCommand::Type::Clear)
        totalWork += CommandWork(cmds.front(), w, h);
    auto layerNameFor = [&layers](const std::string& id) -> std::string {
        for (const auto& l : layers)
            if (l.id == id)
                return l.name;
        return id;
    };
    pipeline_.Distribute(objects, layers);
    pipeline_.Execute([&](PassId pass, const std::vector<RenderObject*>& objs) {
        (void)pass;
        for (auto* obj : objs) {
            const size_t before = cmds.size();
            DrawObject(obj, cmds);
            ElementCost cost;
            cost.layerId = obj->LayerId();
            cost.layerName = layerNameFor(cost.layerId);
            cost.objectId = obj->Id();
            cost.objectName = obj->Name();
            for (size_t i = before; i < cmds.size(); ++i) {
                cost.pixels += CommandWork(cmds[i], w, h);
                ++cost.commands;
            }
            totalWork += cost.pixels;
            costs.push_back(std::move(cost));
        }
    });
    // The scroll is over for this frame: nothing outside the draw loop may see a
    // scene drawn at an offset (see the member's comment in the header).
    contentScrollChars_ = 0.0f;
    contentScrollFrom_ = contentScrollTo_ = -1.0f;
    contentScrollFromScene_ = false;
    readingPointer_ = nullptr;

    {
        static std::mutex logMutex;
        static std::map<std::string, std::string> lastState;
        int nClear = 0, nFill = 0, nBlit = 0, nGlyph = 0, nShape = 0;
        std::string firstCmds;
        for (const DrawCommand& c : cmds) {
            switch (c.type) {
                case DrawCommand::Type::Clear: ++nClear; break;
                case DrawCommand::Type::FillRect: ++nFill; break;
                case DrawCommand::Type::BlitImage: ++nBlit; break;
                case DrawCommand::Type::DrawGlyph: ++nGlyph; break;
                case DrawCommand::Type::DrawShape: ++nShape; break;
                // Effects and blend changes are state commands, not draw
                // primitives counted by this dispatch summary.
                case DrawCommand::Type::PushEffect:
                case DrawCommand::Type::PopEffect:
                case DrawCommand::Type::SetBlend: break;
            }
            if (firstCmds.size() < 220)
                firstCmds += std::format(" [{}({:.0f},{:.0f},{:.0f}x{:.0f})]",
                                         static_cast<int>(c.type), c.rect.x, c.rect.y,
                                         c.rect.width, c.rect.height);
        }
        const std::string state = std::format(
            "objects={} layers={} cmds={} size={}x{} backend={} clear={} fill={} blit={} glyph={} shape={} |{}",
            objects.size(), layers.size(), cmds.size(), w, h,
            backend_ ? backend_->Capabilities().name : "none",
            nClear, nFill, nBlit, nGlyph, nShape, firstCmds);
        bool changed = false;
        {
            std::lock_guard<std::mutex> lock(logMutex);
            std::string& last = lastState[std::string(sceneId)];
            if (last != state) {
                last = state;
                changed = true;
            }
        }
        if (changed)
            Logger::Instance().Info(
                std::format("render dispatch: [{}] {}", sceneId, state), "RenderEngine");
    }

    // Custom graph passes run after the fixed pipeline (extensible effects).
    graph_.ExecutePasses();

    stageTiming.Add("commands", timing::MsSince(tCmds));
    lastCommandCount_.store(static_cast<uint32_t>(cmds.size()));
    const auto tSubmit = std::chrono::steady_clock::now();
    if (auto r = backend_->Submit(cmds); !r.ok()) return r.error();
    if (auto r = backend_->EndFrame(); !r.ok()) return r.error();
    stageTiming.Add("submit", timing::MsSince(tSubmit));

    // Readback + distribute to outputs.
    if (opts.capture || opts.distribute) {
        const auto tReadback = std::chrono::steady_clock::now();
        auto rb = backend_->ReadbackMove();   // a system-memory backend hands its framebuffer over
        if (!rb.ok()) return rb.error();
        frame = std::move(rb.value());   // the readback is ours: no copy of 8 MB
        stageTiming.Add("readback", timing::MsSince(tReadback));
        const auto tFilters = std::chrono::steady_clock::now();
        if (!frame.empty())
            ApplyFilters(frame, opts.filters);
        stageTiming.Add("filters", timing::MsSince(tFilters));
        // Transparency inspection (opt-in): make the alpha VISIBLE downstream.
        if (alphaInspect_.load(std::memory_order_relaxed) && !frame.empty())
            CompositeOverCheckerboard(frame);
    }
    if (opts.distribute) {
        const auto tDistribute = std::chrono::steady_clock::now();
        // When the last holder lets go, the 8 MB buffer goes back to the pool for the next frame.
        std::shared_ptr<Frame> out(new Frame(), [](Frame* f) {
            FramebufferPool::Instance().Give(std::move(f->pixels));
            delete f;
        });
        out->sceneId = std::string(sceneId);
        out->frame = frameNumber;
        out->width = frame.width;
        out->height = frame.height;
        if (opts.capture || opts.keepFrame) {
            out->pixels = frame.pixels;   // the caller wants the picture too: one copy
        } else {
            out->pixels = std::move(frame.pixels);   // distribute-only: the pixels move, nobody copies them
            frame = RgbaImage{};
        }
        out->timestampMs = std::chrono::duration<double, std::milli>(
                               std::chrono::system_clock::now().time_since_epoch())
                               .count();
        const std::shared_ptr<const Frame> shared(std::move(out));
        {
            std::lock_guard<std::mutex> keep(lastDistributedMutex_);
            lastDistributed_ = shared;
        }
        outputs_.Distribute(shared);   // every output holds THIS frame (see FrameBufferOutput::PresentShared)
        stageTiming.Add("distribute", timing::MsSince(tDistribute));
    }
    stageTiming.Add("frame total (locked)", timing::MsSince(frameStart));
    stageTiming.EndUnit();

    // Diagnostics + frame budget (60 FPS target ⇒ 16.67 ms; drops logged).
    const auto frameEnd = std::chrono::steady_clock::now();
    lastFrameMs_ = std::chrono::duration<double, std::milli>(
                       frameEnd.time_since_epoch() - frameStart.time_since_epoch())
                       .count();
    frameMs = lastFrameMs_;

    {
        if (!cmds.empty() && cmds.front().type == DrawCommand::Type::Clear) {
            ElementCost clear;
            clear.objectId = "scene:background";
            clear.objectName = "Background clear";
            clear.isBackground = true;   // accounted for, never the one NAMED
            clear.pixels = CommandWork(cmds.front(), w, h);
            clear.commands = 1;
            costs.push_back(std::move(clear));
        }
        std::sort(costs.begin(), costs.end(),
                  [](const ElementCost& a, const ElementCost& b) { return a.pixels > b.pixels; });
        if (costs.size() > FrameCostProfile::kProfileItems)
            costs.resize(FrameCostProfile::kProfileItems);
        for (ElementCost& c : costs) {
            c.sharePct = totalWork > 0 ? 100.0 * static_cast<double>(c.pixels)
                                             / static_cast<double>(totalWork)
                                       : 0.0;
            c.estimatedMs = frameMs * c.sharePct / 100.0;
        }
        FrameCostProfile profile;
        profile.frame = frameNumber;
        profile.frameMs = frameMs;
        profile.totalPixels = totalWork;
        profile.items = std::move(costs);
        costProfiles_[std::string(sceneId)] = profile;
        costLast_ = profile;
    }
    dropped = frameMs > 16.67;
    if (dropped) ++frameDrops_;
    uploader_.Pump();
    frameGraph_.BeginFrame();
    frameGraph_.EndFrame();
    commandCount = static_cast<uint32_t>(cmds.size());
    }   // renderMutex_ released here

    // Published with the render lock RELEASED (see the note where it is taken).
    static timing::StageTiming tailTiming("render tail");
    const auto tPublish = std::chrono::steady_clock::now();
    struct PublishTimer {
        timing::StageTiming& t;
        std::chrono::steady_clock::time_point at;
        ~PublishTimer() { t.Add("events", timing::MsSince(at)); t.EndUnit(); }
    } publishTimer{tailTiming, tPublish};
    if (dropped)
        (void)EventBus::Instance().Publish(events::RenderFrameDropped{
            std::string(sceneId), frameMs, 16.67});
    (void)EventBus::Instance().Publish(events::RenderFrameRendered{
        std::string(sceneId), frameNumber, frameMs, commandCount});
    return frame;
}

Result<RgbaImage> RenderEngine::RenderOffscreen(std::string_view sceneId, Size size,
                                                const RenderOptions& opts) {
    auto scene = scenes_.GetScene(sceneId);
    if (!scene.ok()) return scene.error();
    const Size saved = scene.value()->SceneSize();
    RenderOptions o = opts;
    o.capture = true;
    // Temporarily set the scene size for offscreen rendering.
    scene.value()->SetSize(size);
    auto r = Render(sceneId, o);
    scene.value()->SetSize(saved);
    return r;
}

Result<RgbaImage> RenderEngine::RenderThumbnail(std::string_view sceneId, Size size) {
    return RenderOffscreen(sceneId, size, RenderOptions{});
}

// ---------------------------------------------------------------------------
// Diagnostics
// ---------------------------------------------------------------------------

RenderStats RenderEngine::Stats() const {
    std::lock_guard<std::mutex> lock(renderMutex_);
    RenderStats s;
    s.frames = frameCounter_.load();
    s.frameMs = lastFrameMs_;
    s.frameDrops = frameDrops_.load();
    s.gpuMemoryBytes = backend_ ? backend_->TextureMemoryBytes() : 0;
    s.textureCount = static_cast<uint32_t>(gpu_.TextureCount());
    s.shaderCount = static_cast<uint32_t>(gpu_.ShaderCount());
    s.renderQueueSize = static_cast<uint32_t>(uploader_.Pending());
    s.commands = lastCommandCount_.load();
    const auto now = std::chrono::steady_clock::now();
    const double elapsed = std::chrono::duration<double>(now - lastFrameAt_).count();
    if (elapsed > 0 && s.frames > 0) s.fps = 1.0 / std::max(elapsed, 1e-9);
    lastFrameAt_ = now;
    return s;
}

void RenderEngine::ResetStats() {
    frameCounter_.store(0);
    frameDrops_.store(0);
}

// ---------------------------------------------------------------------------
// Memory pressure + events
// ---------------------------------------------------------------------------

void RenderEngine::OnMemoryPressure(PressureLevel level) {
    pressure_.store(level);
    std::lock_guard<std::mutex> lock(renderMutex_);
    for (const std::string& atlasTexture : cache_.InvalidateGlyphAtlas())
        (void)gpu_.ReleaseTexture(atlasTexture);   // (an atlas built again uploads its texture again)
    cache_.InvalidateLayouts();
    if (level >= PressureLevel::High) {
        const size_t evicted = gpu_.TextureCount();
        gpu_.Clear();
        if (evicted > 0)
            Logger::Instance().Info("RenderEngine: cleared " + std::to_string(evicted) +
                                        " GPU textures (" + std::string(ToString(level)) + ")",
                                    "Render");
    } else if (level == PressureLevel::Medium) {
        size_t evicted = gpu_.EvictIdle(gpu_.TextureMemoryBytes() * 3 / 4);
        if (evicted > 0)
            Logger::Instance().Info("RenderEngine: evicted " + std::to_string(evicted) +
                                        " idle textures (" + std::string(ToString(level)) + ")",
                                    "Render");
    }
}

void RenderEngine::WireEvents() {
    auto& bus = EventBus::Instance();
    subscriptions_.push_back(bus.Subscribe<events::ContentAssetLoaded>(
        [this](const events::ContentAssetLoaded&) {}));
    subscriptions_.push_back(bus.Subscribe<events::ContentAssetDeleted>(
        [this](const events::ContentAssetDeleted& e) { OnAssetDeleted(e); }));
    subscriptions_.push_back(bus.Subscribe<events::DisplayChanged>(
        [this](const events::DisplayChanged& e) { OnDisplayChanged(e); }));
    subscriptions_.push_back(bus.Subscribe<events::ConfigHotReload>(
        [this](const events::ConfigHotReload& e) { OnConfigReload(e); }));
    subscriptions_.push_back(bus.Subscribe<events::ResourcePressureChanged>(
        [this](const events::ResourcePressureChanged& e) { OnPressure(e); }));
}

void RenderEngine::UnwireEvents() {
    auto& bus = EventBus::Instance();
    for (auto& s : subscriptions_) (void)bus.Unsubscribe(s);
    subscriptions_.clear();
}

void RenderEngine::OnAssetDeleted(const events::ContentAssetDeleted& e) {
    // Evict textures that referenced the deleted asset.
    (void)gpu_.ReleaseTexture(e.uuid);
    (void)EventBus::Instance().Publish(events::RenderError{
        "asset deleted: texture evicted (" + e.uuid + ")"});
}

void RenderEngine::OnDisplayChanged(const events::DisplayChanged&) {
    // Output routing is owned by Phase 6; refresh display-driven sizes here.
}

void RenderEngine::OnConfigReload(const events::ConfigHotReload&) {
    (void)Reload();
}

void RenderEngine::OnPressure(const events::ResourcePressureChanged& e) {
    if (e.resource == "memory") OnMemoryPressure(e.to);
}
} // namespace bps::rendering