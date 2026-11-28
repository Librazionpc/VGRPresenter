#include "modules/rendering/GpuResources.hpp"

#include "core/threading/ThreadPool.hpp"

#include <algorithm>
#include <chrono>

namespace bps::rendering {
// ===========================================================================
// GPUResourceManager
// ===========================================================================

Result<TextureId> GPUResourceManager::AcquireTexture(std::string_view name,
                                                     const RgbaImage& image) {
    if (!backend_) return Error::Make(Err::Render_BackendUnavailable, "GPU", "no backend");
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = textures_.find(name);
    if (it != textures_.end()) {
        ++it->second.refs;
        return it->second.id;
    }
    if (textureBudget_ > 0 && image.ByteSize() > textureBudget_)
        return Error::Make(Err::Render_TextureAllocFailed, "GPU", "over texture budget");
    auto id = backend_->CreateTexture(image);
    if (!id.ok())
        return Error::Make(Err::Render_TextureAllocFailed, "GPU", id.error().message);
    Entry e;
    e.id = id.value();
    e.name = std::string(name);
    e.bytes = image.ByteSize();
    textures_[std::string(name)] = std::move(e);
    return id.value();
}

Result<TextureId> GPUResourceManager::UpdateTexture(std::string_view name,
                                                    const RgbaImage& image,
                                                    uint64_t rev) {
    if (!backend_) return Error::Make(Err::Render_BackendUnavailable, "GPU", "no backend");
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = textures_.find(name);
    if (it != textures_.end()) {
        if (it->second.rev == rev)
            return it->second.id;   // already showing this revision — no re-upload
        if (textureBudget_ > 0 && image.ByteSize() > textureBudget_)
            return Error::Make(Err::Render_TextureAllocFailed, "GPU", "over texture budget");
        // In place: the TextureId is stable, so every DrawCommand already
        // referencing this name keeps working while the pixels move.
        if (auto up = backend_->UpdateTexture(it->second.id, image); !up.ok())
            return Error::Make(Err::Render_TextureAllocFailed, "GPU", up.error().message);
        it->second.bytes = image.ByteSize();
        it->second.rev = rev;
        return it->second.id;
    }
    if (textureBudget_ > 0 && image.ByteSize() > textureBudget_)
        return Error::Make(Err::Render_TextureAllocFailed, "GPU", "over texture budget");
    auto id = backend_->CreateTexture(image);
    if (!id.ok())
        return Error::Make(Err::Render_TextureAllocFailed, "GPU", id.error().message);
    Entry e;
    e.id = id.value();
    e.name = std::string(name);
    e.bytes = image.ByteSize();
    e.rev = rev;
    textures_[std::string(name)] = std::move(e);
    return id.value();
}

Result<TextureId> GPUResourceManager::UpdateTextureShared(std::string_view name,
                                                          const SharedRgbaImage& image,
                                                          uint64_t rev) {
    if (!backend_) return Error::Make(Err::Render_BackendUnavailable, "GPU", "no backend");
    if (!image) return Error::Make(Err::Render_TextureAllocFailed, "GPU", "no image");
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = textures_.find(name);
    if (it != textures_.end()) {
        if (it->second.rev == rev)
            return it->second.id;   // already showing this revision — no re-upload
        if (textureBudget_ > 0 && image->ByteSize() > textureBudget_)
            return Error::Make(Err::Render_TextureAllocFailed, "GPU", "over texture budget");
        if (auto up = backend_->UpdateTextureShared(it->second.id, image); !up.ok())
            return Error::Make(Err::Render_TextureAllocFailed, "GPU", up.error().message);
        it->second.bytes = image->ByteSize();
        it->second.rev = rev;
        return it->second.id;
    }
    if (textureBudget_ > 0 && image->ByteSize() > textureBudget_)
        return Error::Make(Err::Render_TextureAllocFailed, "GPU", "over texture budget");
    auto id = backend_->CreateTextureShared(image);
    if (!id.ok())
        return Error::Make(Err::Render_TextureAllocFailed, "GPU", id.error().message);
    Entry e;
    e.id = id.value();
    e.name = std::string(name);
    e.bytes = image->ByteSize();
    e.rev = rev;
    textures_[std::string(name)] = std::move(e);
    return id.value();
}

Result<void> GPUResourceManager::ReleaseTexture(std::string_view name) {
    if (!backend_) return Error::Make(Err::Render_BackendUnavailable, "GPU", "no backend");
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = textures_.find(name);
    if (it == textures_.end())
        return Error::Make(Err::Render_TextureNotFound, "GPU", "no texture '" + std::string(name) + "'");
    if (--it->second.refs <= 0) {
        (void)backend_->DestroyTexture(it->second.id);
        textures_.erase(it);
    }
    return Ok();
}

Result<TextureId> GPUResourceManager::GetTexture(std::string_view name) const {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = textures_.find(name);
    if (it == textures_.end())
        return Error::Make(Err::Render_TextureNotFound, "GPU", "no texture '" + std::string(name) + "'");
    return it->second.id;
}

size_t GPUResourceManager::TextureCount() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return textures_.size();
}

Result<uint32_t> GPUResourceManager::AcquireShader(std::string_view name,
                                                   std::string_view source) {
    if (!backend_) return Error::Make(Err::Render_BackendUnavailable, "GPU", "no backend");
    return backend_->CreateShader(name, source);
}

size_t GPUResourceManager::EvictIdle(uint64_t keepBytes) {
    if (!backend_) return 0;
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<std::string> drop;
    uint64_t current = backend_->TextureMemoryBytes();
    for (const auto& [name, e] : textures_) {
        if (e.refs > 0) continue;   // referenced resources stay
        if (current <= keepBytes) break;
        drop.push_back(name);
        current -= e.bytes;
    }
    for (const auto& name : drop) {
        auto it = textures_.find(name);
        (void)backend_->DestroyTexture(it->second.id);
        textures_.erase(it);
    }
    return drop.size();
}

void GPUResourceManager::Clear() {
    if (!backend_) return;
    std::lock_guard<std::mutex> lock(mutex_);
    for (const auto& [name, e] : textures_) {
        (void)name;
        (void)backend_->DestroyTexture(e.id);
    }
    textures_.clear();
}

void GPUResourceManager::BindBackend(IGraphicsBackend* backend) {
    if (backend_ == backend)
        return;
    std::vector<TextureId> stale;
    IGraphicsBackend* previous = nullptr;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (backend_ == backend)
            return;   // another thread got here first
        previous = backend_;
        stale.reserve(textures_.size());
        for (const auto& [name, e] : textures_) {
            (void)name;
            stale.push_back(e.id);
        }
        textures_.clear();
        backend_ = backend;
    }
    if (previous) {
        for (TextureId id : stale)
            (void)previous->DestroyTexture(id);
    }
}

// ===========================================================================
// RenderCache
// ===========================================================================

namespace {
int64_t SteadyNowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
               std::chrono::steady_clock::now().time_since_epoch()).count();
}
} // namespace

Result<const RenderCache::AtlasEntry*> RenderCache::GlyphAtlas(float sizePx) {
    std::lock_guard<std::mutex> lock(mutex_);
    const int key = static_cast<int>(sizePx + 0.5f);
    auto it = atlases_.find(key);
    if (it != atlases_.end()) {
        it->second->lastUseMs = SteadyNowMs();
        return it->second.get();
    }

    auto entry = std::make_unique<AtlasEntry>();
    entry->atlas = fonts_.BuildAtlas(sizePx, entry->glyphs);
    entry->lastUseMs = SteadyNowMs();
    auto* raw = entry.get();
    atlases_[key] = std::move(entry);
    return raw;
}
Result<const RenderCache::AtlasEntry*> RenderCache::GlyphAtlas(const TextStyle& style,
                                                                const FontManager& fonts) {
    const std::string substituted = fonts.SubstituteFamily(style.fontId);
    const std::string drawFamily = substituted.empty() ? style.fontId : substituted;
    const bool useSystemFont = !drawFamily.empty() && drawFamily != "builtin"
                               && fonts.HasSystemFont(drawFamily);
    std::lock_guard<std::mutex> lock(mutex_);
    const int sizeKey = useSystemFont ? FontManager::QtPixelSize(style.size)
                                     : static_cast<int>(style.size + 0.5f);
    const QFont::Weight fontWeight = style.bold ? QFont::Bold : style.fontWeight;
    const FontAtlasKey key{drawFamily, sizeKey, fontWeight, style.italic,
                           style.underline, style.strikeout};
    auto it = fontAtlases_.find(key);
    if (it != fontAtlases_.end()) {
        it->second->lastUseMs = SteadyNowMs();
        return it->second.get();
    }

    auto entry = std::make_unique<AtlasEntry>();
    if (useSystemFont)
        entry->atlas = fonts.BuildSystemAtlas(drawFamily, style.size, style.bold,
                                              style.italic, entry->glyphs, style.fontWeight,
                                              style.underline, style.strikeout);
    if (entry->atlas.empty())
        entry->atlas = fonts.BuildAtlas(style.size, entry->glyphs);
    entry->lastUseMs = SteadyNowMs();
    auto* raw = entry.get();
    fontAtlases_[key] = std::move(entry);
    return raw;
}

void RenderCache::NoteAtlasTexture(const AtlasEntry* entry, const std::string& textureName) {
    if (!entry) return;
    std::lock_guard<std::mutex> lock(mutex_);
    entry->textureName = textureName;
}

RenderCache::TrimReport RenderCache::Trim(int64_t nowMs) {
    TrimReport report;
    std::vector<std::unique_ptr<AtlasEntry>> dropped;   // freed after the lock
    std::lock_guard<std::mutex> lock(mutex_);
    // ---- glyph atlases: both maps, one budget ----
    struct Candidate { int64_t lastUseMs; bool sized; const void* key; };
    std::vector<Candidate> idle;
    size_t total = 0;
    for (auto& [key, e] : atlases_) {
        ++total;
        if (nowMs - e->lastUseMs >= kRetireIdleMs) idle.push_back({e->lastUseMs, true, &key});
    }
    for (auto& [key, e] : fontAtlases_) {
        ++total;
        if (nowMs - e->lastUseMs >= kRetireIdleMs) idle.push_back({e->lastUseMs, false, &key});
    }
    if (total > kAtlasKeep && !idle.empty()) {
        const size_t excess = std::min(idle.size(), total - kAtlasKeep);
        std::partial_sort(idle.begin(), idle.begin() + excess, idle.end(),
                          [](const Candidate& a, const Candidate& b) { return a.lastUseMs < b.lastUseMs; });
        for (size_t i = 0; i < excess; ++i) {
            std::unique_ptr<AtlasEntry> gone;
            if (idle[i].sized) {
                auto it = atlases_.find(*static_cast<const int*>(idle[i].key));
                gone = std::move(it->second);
                atlases_.erase(it);
            } else {
                auto it = fontAtlases_.find(*static_cast<const FontAtlasKey*>(idle[i].key));
                gone = std::move(it->second);
                fontAtlases_.erase(it);
            }
            ++report.atlasesRetired;
            report.atlasBytesRetired += gone->atlas.ByteSize();
            if (!gone->textureName.empty())
                report.retiredTextures.push_back(gone->textureName);
            dropped.push_back(std::move(gone));
        }
    }
    for (const auto& [key, e] : atlases_) { (void)key; report.atlasBytesLeft += e->atlas.ByteSize(); }
    for (const auto& [key, e] : fontAtlases_) { (void)key; report.atlasBytesLeft += e->atlas.ByteSize(); }
    report.atlasesLeft = atlases_.size() + fontAtlases_.size();
    // ---- text layouts ----
    if (layouts_.size() > kLayoutKeep) {
        std::vector<std::pair<int64_t, const LayoutKey*>> old;
        for (const auto& [key, slot] : layouts_)
            if (nowMs - slot.lastUseMs >= kRetireIdleMs) old.emplace_back(slot.lastUseMs, &key);
        const size_t excess = std::min(old.size(), layouts_.size() - kLayoutKeep);
        std::partial_sort(old.begin(), old.begin() + excess, old.end(),
                          [](const auto& a, const auto& b) { return a.first < b.first; });
        std::vector<LayoutKey> keys;
        keys.reserve(excess);
        for (size_t i = 0; i < excess; ++i) keys.push_back(*old[i].second);
        for (const LayoutKey& k : keys) layouts_.erase(k);
        report.layoutsRetired = excess;
    }
    report.layoutsLeft = layouts_.size();
    return report;
}

std::vector<std::string> RenderCache::InvalidateGlyphAtlas() {
    std::vector<std::string> textures;
    std::lock_guard<std::mutex> lock(mutex_);
    for (const auto& [key, e] : atlases_) {
        (void)key;
        if (!e->textureName.empty()) textures.push_back(e->textureName);
    }
    for (const auto& [key, e] : fontAtlases_) {
        (void)key;
        if (!e->textureName.empty()) textures.push_back(e->textureName);
    }
    atlases_.clear();
    fontAtlases_.clear();
    return textures;
}

Result<TextLayoutResult> RenderCache::Layout(const std::string& text,
                                             const TextStyle& style,
                                             const FontManager& fonts) {
    std::lock_guard<std::mutex> lock(mutex_);
    LayoutKey key;
    key.text = text;
    key.font = style.fontId;
    key.size = style.size;
    key.wrap = style.wrapWidth;
    key.wrapOn = style.wrap;
    key.letterSpacing = style.letterSpacing;
    key.wordSpacing = style.wordSpacing;
    key.lineSpacing = style.lineSpacing;
    key.lineGap = style.lineGap;
    key.bold = style.bold;
    key.italic = style.italic;
    key.fontWeight = style.fontWeight;
    auto it = layouts_.find(key);
    if (it != layouts_.end()) {
        it->second.lastUseMs = SteadyNowMs();
        return it->second.result;
    }
    auto result = TextLayout::Measure(text, style, fonts);
    layouts_[std::move(key)] = LayoutSlot{result, SteadyNowMs()};
    return result;
}

void RenderCache::InvalidateLayouts() {
    std::lock_guard<std::mutex> lock(mutex_);
    layouts_.clear();
}

size_t RenderCache::LayoutCount() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return layouts_.size();
}

size_t RenderCache::AtlasCount() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return atlases_.size() + fontAtlases_.size();
}

void RenderCache::Clear() {
    std::lock_guard<std::mutex> lock(mutex_);
    atlases_.clear();
    fontAtlases_.clear();
    layouts_.clear();
}

// ===========================================================================
// ResourceUploader
// ===========================================================================

void ResourceUploader::Submit(std::string name, std::vector<uint8_t> bytes,
                              Decoder decoder, DoneFn done) {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        Job job;
        job.name = std::move(name);
        job.bytes = std::move(bytes);
        job.decoder = std::move(decoder);
        job.done = std::move(done);
        queued_.push_back(std::move(job));
    }
    auto decodeJob = [this](Job job) {
        RgbaImage img = job.decoder ? job.decoder(job.bytes) : RgbaImage{};
        Decoded d;
        d.name = std::move(job.name);
        d.image = std::move(img);
        d.done = std::move(job.done);
        {
            std::lock_guard<std::mutex> lock(mutex_);
            decoded_.push_back(std::move(d));
        }
    };
    auto job = [this, decodeJob]() {
        Job j;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (queued_.empty()) return;
            j = std::move(queued_.front());
            queued_.erase(queued_.begin());
        }
        decodeJob(std::move(j));
    };
    auto r = ThreadPool::Instance().Submit(job);
    if (!r.ok()) {
        // Pool unavailable: pop and decode inline now.
        Job j;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (!queued_.empty()) {
                j = std::move(queued_.front());
                queued_.erase(queued_.begin());
            }
        }
        if (j.decoder) decodeJob(std::move(j));
    }
}

void ResourceUploader::Pump() {
    std::vector<Decoded> take;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        take.swap(decoded_);
    }
    for (auto& d : take) {
        Result<TextureId> id = Error::Make(Err::Render_TextureAllocFailed, "Upload",
                                           "decoder produced no image for '" + d.name + "'");
        if (gpu_ && !d.image.empty()) {
            auto r = gpu_->AcquireTexture(d.name, d.image);
            if (r.ok()) id = r.value();
        }
        if (d.done) d.done(id);
    }
}

size_t ResourceUploader::Pending() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return queued_.size() + decoded_.size();
}

void ResourceUploader::Shutdown() {
    std::lock_guard<std::mutex> lock(mutex_);
    queued_.clear();
    decoded_.clear();
}

// ===========================================================================
// FrameGraph
// ===========================================================================

void FrameGraph::BeginFrame() {
    std::lock_guard<std::mutex> lock(mutex_);
    ++frame_;
}

void FrameGraph::Use(std::string_view name, uint64_t bytes) {
    std::lock_guard<std::mutex> lock(mutex_);
    auto& e = resources_[std::string(name)];
    e.bytes = bytes;
    e.unusedFrames = 0;
}

void FrameGraph::EndFrame() {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto& [name, e] : resources_) {
        (void)name;
        ++e.unusedFrames;
    }
}

std::vector<std::string> FrameGraph::IdleResources(int idleFrames) const {
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<std::string> out;
    for (const auto& [name, e] : resources_)
        if (e.unusedFrames >= idleFrames) out.push_back(name);
    return out;
}

size_t FrameGraph::LiveCount() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return resources_.size();
}
} // namespace bps::rendering