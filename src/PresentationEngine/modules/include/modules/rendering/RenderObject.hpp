#pragma once

#include "core/common/Common.hpp"
#include "modules/rendering/FlowScrollMath.hpp"
#include "modules/rendering/IGraphicsBackend.hpp"
#include "modules/rendering/RenderTypes.hpp"
#include "modules/rendering/Scene.hpp"
#include "modules/rendering/TimeFace.hpp"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <memory>
#include <string>
#include <vector>

namespace bps::rendering {
// Component carried by image/video objects: where the pixels come from.
struct ImageSource {
    std::string assetId;      // CAMS uuid (for async load)
    std::string name;
    int width = 0;
    int height = 0;
    RgbaImage image;          // decoded pixels (uploaded by the engine)
    bool loaded = false;
};

struct ImageSourceComponent : Component {
    const char* TypeName() const noexcept override { return "ImageSource"; }
    ImageSource source;
};

// Text content + style component (styles live in TextEngine.hpp; forward decl).
struct TextStyleComponent;   // defined in TextEngine.hpp

struct ShapeComponent : Component {
    const char* TypeName() const noexcept override { return "Shape"; }
    ShapeKind kind = ShapeKind::Rectangle;
    Color fill = Color::White();
    Color stroke = Color::Transparent();
    float strokeWidth = 0.0f;
    float radius = 0.0f;            // rounded-rect corner radius (Rectangle)
    std::vector<Vec2> points;       // Polygon/Path/Bezier control points
};

struct GradientComponent : Component {
    const char* TypeName() const noexcept override { return "Gradient"; }
    bool vertical = true;
    Color top{1, 1, 1, 1};
    Color bottom{0, 0, 0, 1};
};

// Countdown: renders the remaining time as text until targetMs.
struct CountdownComponent : Component {
    const char* TypeName() const noexcept override { return "Countdown"; }
    int64_t targetEpochMs = 0;
    std::string format = "MM:SS";
};

// Clock: renders the current time (UTC/local) as text.
struct ClockComponent : Component {
    const char* TypeName() const noexcept override { return "Clock"; }
    bool local = true;
    std::string format = "HH:MM:SS";
};

// ---------------------------------------------------------------------------
// RenderObject base
// ---------------------------------------------------------------------------
class RenderObject : public Component {
public:
    RenderObject() = default;
    RenderObject(std::string id, std::string name, ObjectKind kind)
        : id_(std::move(id)), name_(std::move(name)), kind_(kind) {}

    virtual ~RenderObject() = default;

    const std::string& Id() const { return id_; }
    const std::string& Name() const { return name_; }
    ObjectKind Kind() const { return kind_; }
    virtual const char* TypeName() const noexcept = 0;

    // Placement (world-space for simple objects; children may nest via nodes).
    Rect& Bounds() { return bounds_; }
    const Rect& Bounds() const { return bounds_; }
    void SetBounds(const Rect& r) { bounds_ = r; }

    Color& Tint() { return tint_; }
    const Color& Tint() const { return tint_; }
    void SetTint(const Color& c) { tint_ = c; }

    float Opacity() const { return opacity_; }
    void SetOpacity(float o) { opacity_ = o; }
    bool Visible() const { return visible_; }
    void SetVisible(bool v) { visible_ = v; }
    float RotationRad() const { return rotationRad_; }
    void SetRotationRad(float r) { rotationRad_ = r; }

    BlendMode Blend() const { return blend_; }
    void SetBlendMode(BlendMode b) { blend_ = b; }

    const std::string& LayerId() const { return layerId_; }
    void SetLayer(std::string layerId) { layerId_ = std::move(layerId); }

    // Components (generic data attachment).
    template <typename T>
    T* FindComponent() {
        for (auto& c : components_)
            if (auto* t = dynamic_cast<T*>(c.get())) return t;
        return nullptr;
    }
    template <typename T>
    const T* FindComponent() const {
        for (const auto& c : components_)
            if (auto* t = dynamic_cast<T*>(c.get())) return t;
        return nullptr;
    }
    void AddComponent(std::shared_ptr<Component> c) {
        if (c) components_.push_back(std::move(c));
    }
    const std::vector<std::shared_ptr<Component>>& Components() const {
        return components_;
    }

    // Opacity * tint alpha (effective alpha for compositing).
    float EffectiveAlpha() const { return opacity_ * tint_.a; }

protected:
    std::string id_;
    std::string name_;
    ObjectKind kind_ = ObjectKind::Custom;
    Rect bounds_;
    Color tint_{1, 1, 1, 1};
    float opacity_ = 1.0f;
    float rotationRad_ = 0.0f;
    BlendMode blend_ = BlendMode::Alpha;
    bool visible_ = true;
    std::string layerId_;
    std::vector<std::shared_ptr<Component>> components_;
};

// ---------------------------------------------------------------------------
// Concrete objects
// ---------------------------------------------------------------------------
class TextObject final : public RenderObject {
public:
    TextObject() { kind_ = ObjectKind::Text; }
    TextObject(std::string id, std::string name, std::string text)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Text),
          text_(std::move(text)) {}
    const char* TypeName() const noexcept override { return "Text"; }
    const std::string& Text() const { return text_; }
    void SetText(std::string t) { text_ = std::move(t); }
    // TextStyleComponent is set via AddComponent (defined in TextEngine.hpp).

    // ---- THE READING FLOW (see SceneBuilder::ApplyReadingFlow) -------------
    void SetReadingFlow(int pageLines, float charAt) {
        if (pageLines > 0 && flowPageLines_ == 0)
            pageText_ = text_;
        flowPageLines_ = pageLines > 0 ? pageLines : 0;
        flowCharAt_ = charAt;
    }
    void ClearReadingFlow() {
        if (flowPageLines_ > 0)
            text_ = std::move(pageText_);
        pageText_.clear();
        flowPageLines_ = 0;
        flowCharAt_ = 0.0f;
        flowCharStarts_.clear();
    }
    bool HasReadingFlow() const { return flowPageLines_ > 0; }
    void SetFlowFillsBox(bool on) { flowFillsBox_ = on; }
    // The template's "Scroll fills the box" (default on): share the slack below the last whole line out between the lines.
    void SetFlowSpreadLines(bool on) { flowSpreadLines_ = on; }
    bool FlowSpreadLines() const { return flowSpreadLines_; }
    // The output style whose line table this reading block draws (see Slide::flowBreaks).
    void SetReadingStyleKey(std::string key) { readingStyleKey_ = std::move(key); }
    const std::string& ReadingStyleKey() const { return readingStyleKey_; }
    bool FlowFillsBox() const { return flowFillsBox_; }
    int FlowPageLines() const { return flowPageLines_; }
    float FlowCharAt() const { return flowCharAt_; }
    void SetFlowCharTable(std::vector<int> lineStarts) { flowCharStarts_ = std::move(lineStarts); }
    bool HasFlowCharTable() const { return !flowCharStarts_.empty(); }
    float FlowLineForChar(float charAt, float spanFrom = -1.0f, float spanTo = -1.0f) const {
        // The same function the monitor tiles use (FlowScrollMath.hpp): the shared
        // character position, turned into THIS output's own whole line (glided between the
        // step's two lines while it moves).
        return static_cast<float>(flowscroll::SnappedLineForChar(flowCharStarts_, charAt, spanFrom, spanTo));
    }

private:
    std::string text_;
    std::string pageText_;
    int flowPageLines_ = 0;
    bool flowFillsBox_ = false;
    bool flowSpreadLines_ = true;
    std::string readingStyleKey_;
    float flowCharAt_ = 0.0f;
    std::vector<int> flowCharStarts_;
};

class ImageObject final : public RenderObject {
public:
    ImageObject() { kind_ = ObjectKind::Image; }
    ImageObject(std::string id, std::string name)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Image) {}
    const char* TypeName() const noexcept override { return "Image"; }
    ImageSourceComponent* Source() { return FindComponent<ImageSourceComponent>(); }
    const ImageSourceComponent* Source() const {
        return FindComponent<ImageSourceComponent>();
    }
    void SetImage(RgbaImage img, std::string assetId = {}) {
        auto src = std::make_shared<ImageSourceComponent>();
        src->source.image = std::move(img);
        src->source.assetId = std::move(assetId);
        src->source.loaded = !src->source.image.empty();
        src->source.width = src->source.image.width;
        src->source.height = src->source.image.height;
        components_.push_back(std::move(src));
    }
};

class VideoObject final : public RenderObject {
public:
    VideoObject() { kind_ = ObjectKind::Video; }
    VideoObject(std::string id, std::string name)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Video) {}
    const char* TypeName() const noexcept override { return "Video"; }
    // The engine treats video as a frame source: modules push decoded frames.
    void SetFrame(RgbaImage frame) {
        shared_.reset();
        frame_ = std::move(frame);
        frameRev_ = NextRevision();
    }
    // The frame by pointer: the object keeps the shared picture instead of a copy of its pixels.
    void SetFrameShared(SharedRgbaImage frame) {
        frame_ = RgbaImage{};
        shared_ = std::move(frame);
        frameRev_ = NextRevision();
    }
    const RgbaImage& Frame() const { return shared_ ? *shared_ : frame_; }
    // Non-null when the frame is held by pointer (SetFrameShared).
    const SharedRgbaImage& SharedFrame() const { return shared_; }
    bool HasFrame() const { return shared_ ? !shared_->empty() : !frame_.empty(); }
    uint64_t SourceSeq() const { return sourceSeq_; }
    void SetSourceSeq(uint64_t seq) { sourceSeq_ = seq; }
    // Version of the pixels currently in Frame() (0 = never pushed). Unique across ALL video
    // objects and only ever larger: two scenes' objects of the same name never share a revision.
    uint64_t FrameRevision() const { return frameRev_; }

private:
    static uint64_t NextRevision() {
        static std::atomic<uint64_t> counter{0};
        return ++counter;
    }
    RgbaImage frame_;
    SharedRgbaImage shared_;
    uint64_t frameRev_ = 0;
    uint64_t sourceSeq_ = 0;
};

class ShapeObject final : public RenderObject {
public:
    ShapeObject() { kind_ = ObjectKind::Shape; }
    ShapeObject(std::string id, std::string name)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Shape) {}
    const char* TypeName() const noexcept override { return "Shape"; }
    ShapeComponent* Shape() { return FindComponent<ShapeComponent>(); }
    const ShapeComponent* Shape() const { return FindComponent<ShapeComponent>(); }
    void SetRectangle(Color fill, float cornerRadius = 0.0f) {
        auto c = std::make_shared<ShapeComponent>();
        c->kind = ShapeKind::Rectangle;
        c->fill = fill;
        c->radius = cornerRadius > 0.0f ? cornerRadius : 0.0f;
        components_.push_back(std::move(c));
    }
    // A line along the inside of the rectangle's edge, following its corners. Call after SetRectangle.
    void SetBorder(Color color, float width) {
        if (auto* c = Shape()) {
            c->stroke = color;
            c->strokeWidth = width > 0.0f ? width : 0.0f;
        }
    }
};

class BackgroundObject final : public RenderObject {
public:
    BackgroundObject() { kind_ = ObjectKind::Background; }
    BackgroundObject(std::string id, std::string name, Color color)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Background) {
        color_ = color;
    }
    const char* TypeName() const noexcept override { return "Background"; }
    Color BackgroundColor() const { return color_; }
    void SetBackgroundColor(Color c) { color_ = c; }

private:
    Color color_{0, 0, 0, 1};
};

class GradientObject final : public RenderObject {
public:
    GradientObject() { kind_ = ObjectKind::Gradient; }
    GradientObject(std::string id, std::string name)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Gradient) {}
    const char* TypeName() const noexcept override { return "Gradient"; }
    GradientComponent* Gradient() { return FindComponent<GradientComponent>(); }
    const GradientComponent* Gradient() const {
        return FindComponent<GradientComponent>();
    }
    void SetVertical(Color top, Color bottom) {
        auto c = std::make_shared<GradientComponent>();
        c->vertical = true;
        c->top = top;
        c->bottom = bottom;
        components_.push_back(std::move(c));
    }
};

class OverlayObject final : public RenderObject {
public:
    OverlayObject() { kind_ = ObjectKind::Overlay; }
    OverlayObject(std::string id, std::string name, std::string assetId)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Overlay),
          assetId_(std::move(assetId)) {}
    const char* TypeName() const noexcept override { return "Overlay"; }
    const std::string& AssetId() const { return assetId_; }
    RgbaImage& Image() { return image_; }
    const RgbaImage& Image() const { return image_; }

private:
    std::string assetId_;
    RgbaImage image_;
};

class CountdownObject final : public RenderObject {
public:
    CountdownObject() { kind_ = ObjectKind::Countdown; }
    CountdownObject(std::string id, std::string name, int64_t targetEpochMs)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Countdown) {
        auto c = std::make_shared<CountdownComponent>();
        c->targetEpochMs = targetEpochMs;
        components_.push_back(std::move(c));
    }
    const char* TypeName() const noexcept override { return "Countdown"; }
    CountdownComponent* Countdown() { return FindComponent<CountdownComponent>(); }
    const CountdownComponent* Countdown() const {
        return FindComponent<CountdownComponent>();
    }
    // Formatted remaining time (MM:SS / HH:MM:SS).
    std::string FormatRemaining(int64_t nowMs) const;
};

class ClockObject final : public RenderObject {
public:
    ClockObject() {
        kind_ = ObjectKind::Clock;
        auto c = std::make_shared<ClockComponent>();
        components_.push_back(std::move(c));
    }
    ClockObject(std::string id, std::string name)
        : RenderObject(std::move(id), std::move(name), ObjectKind::Clock) {
        auto c = std::make_shared<ClockComponent>();
        components_.push_back(std::move(c));
    }
    const char* TypeName() const noexcept override { return "Clock"; }
    ClockComponent* Clock() { return FindComponent<ClockComponent>(); }
    const ClockComponent* Clock() const { return FindComponent<ClockComponent>(); }
};

// A design's clock or timer item: a picture the size of its box, made again when what it shows changes.
class TimeFaceObject final : public RenderObject {
public:
    TimeFaceObject(std::string id, std::string name, TimeFace face)
        : RenderObject(std::move(id), std::move(name), ObjectKind::TimeFace), face_(face) {}
    const char* TypeName() const noexcept override { return "TimeFace"; }
    const TimeFace& Face() const { return face_; }

    // The picture last made, and the reading it shows. Both are the render thread's (under the engine's frame lock).
    std::string drawnKey;
    RgbaImage drawn;

private:
    TimeFace face_;
};
} // namespace bps::rendering