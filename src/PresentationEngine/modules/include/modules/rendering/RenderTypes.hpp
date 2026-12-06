#pragma once

#include <cmath>
#include <cstdint>
#include <string>
#include <string_view>

namespace bps::rendering {
// ---------------------------------------------------------------------------
// Math primitives
// ---------------------------------------------------------------------------
struct Vec2 {
    float x = 0.0f;
    float y = 0.0f;
    Vec2() = default;
    Vec2(float xx, float yy) : x(xx), y(yy) {}
};

struct Size {
    float width = 0.0f;
    float height = 0.0f;
    Size() = default;
    Size(float w, float h) : width(w), height(h) {}
};

struct Rect {
    float x = 0.0f;
    float y = 0.0f;
    float width = 0.0f;
    float height = 0.0f;
    Rect() = default;
    Rect(float xx, float yy, float w, float h) : x(xx), y(yy), width(w), height(h) {}

    float Right() const { return x + width; }
    float Bottom() const { return y + height; }
    bool Contains(float px, float py) const {
        return px >= x && px < Right() && py >= y && py < Bottom();
    }
};

inline Rect SnapRectToPixelEdges(const Rect& r) {
    const float x0 = std::round(r.x);
    const float y0 = std::round(r.y);
    const float x1 = std::round(r.Right());
    const float y1 = std::round(r.Bottom());
    return Rect(x0, y0, x1 > x0 ? x1 - x0 : 0.0f, y1 > y0 ? y1 - y0 : 0.0f);
}

// 2D transform: translate + rotate (radians) + scale. Applied as
// position → rotate → scale when composing object/local transforms.
struct Transform {
    Vec2 position;
    float rotationRad = 0.0f;
    Vec2 scale{1.0f, 1.0f};

    Transform() = default;
    Transform(Vec2 p) : position(p) {}
};

// ---------------------------------------------------------------------------
// Color
// ---------------------------------------------------------------------------
struct Color {
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
    float a = 1.0f;
    Color() = default;
    Color(float rr, float gg, float bb, float aa = 1.0f)
        : r(rr), g(gg), b(bb), a(aa) {}

    static Color White() { return {1, 1, 1, 1}; }
    static Color Black() { return {0, 0, 0, 1}; }
    static Color Red() { return {1, 0, 0, 1}; }
    static Color Green() { return {0, 1, 0, 1}; }
    static Color Blue() { return {0, 0, 1, 1}; }
    static Color Transparent() { return {0, 0, 0, 0}; }

    // Premultiplied-free RGBA8 pack (0xAABBGGRR, native little-endian order).
    uint32_t Pack() const {
        uint32_t rr = static_cast<uint32_t>(r * 255.0f + 0.5f) & 0xFF;
        uint32_t gg = static_cast<uint32_t>(g * 255.0f + 0.5f) & 0xFF;
        uint32_t bb = static_cast<uint32_t>(b * 255.0f + 0.5f) & 0xFF;
        uint32_t aa = static_cast<uint32_t>(a * 255.0f + 0.5f) & 0xFF;
        return (aa << 24) | (bb << 16) | (gg << 8) | rr;
    }
    static Color Unpack(uint32_t px) {
        Color c;
        c.r = static_cast<float>((px >> 0) & 0xFF) / 255.0f;
        c.g = static_cast<float>((px >> 8) & 0xFF) / 255.0f;
        c.b = static_cast<float>((px >> 16) & 0xFF) / 255.0f;
        c.a = static_cast<float>((px >> 24) & 0xFF) / 255.0f;
        return c;
    }
    Color WithAlpha(float aa) const { return {r, g, b, aa}; }
};

// ---------------------------------------------------------------------------
// Blending
// ---------------------------------------------------------------------------
enum class BlendMode : int {
    Alpha = 0,
    Additive,
    Multiply,
    Screen,
    Overlay,
    SoftLight,
    HardLight,
    ColorDodge,
    ColorBurn,
    Lighten,
    Darken,
    Difference,
    Exclusion,
    Hue,
    Saturation,
    Color,
    Luminosity,
};

// ---- blend modes travel as NAMES, render as numbers -------------------------
inline const char* BlendModeName(BlendMode m) {
    switch (m) {
        case BlendMode::Additive: return "additive";
        case BlendMode::Multiply: return "multiply";
        case BlendMode::Screen: return "screen";
        case BlendMode::Overlay: return "overlay";
        case BlendMode::SoftLight: return "soft-light";
        case BlendMode::HardLight: return "hard-light";
        case BlendMode::ColorDodge: return "color-dodge";
        case BlendMode::ColorBurn: return "color-burn";
        case BlendMode::Lighten: return "lighten";
        case BlendMode::Darken: return "darken";
        case BlendMode::Difference: return "difference";
        case BlendMode::Exclusion: return "exclusion";
        case BlendMode::Hue: return "hue";
        case BlendMode::Saturation: return "saturation";
        case BlendMode::Color: return "color";
        case BlendMode::Luminosity: return "luminosity";
        case BlendMode::Alpha:
        default: return "normal";
    }
}

inline BlendMode ParseBlendMode(std::string_view name) {
    std::string k;
    k.reserve(name.size());
    for (const char ch : name) {
        if (ch == '-' || ch == '_' || ch == ' ')
            continue;
        k.push_back(static_cast<char>(ch >= 'A' && ch <= 'Z' ? ch - 'A' + 'a' : ch));
    }
    if (k.empty() || k == "normal" || k == "sourceover" || k == "alpha")
        return BlendMode::Alpha;
    if (k == "additive" || k == "add") return BlendMode::Additive;
    if (k == "multiply") return BlendMode::Multiply;
    if (k == "screen") return BlendMode::Screen;
    if (k == "overlay") return BlendMode::Overlay;
    if (k == "softlight") return BlendMode::SoftLight;
    if (k == "hardlight") return BlendMode::HardLight;
    if (k == "colordodge" || k == "dodge") return BlendMode::ColorDodge;
    if (k == "colorburn" || k == "burn") return BlendMode::ColorBurn;
    if (k == "lighten" || k == "lighter") return BlendMode::Lighten;
    if (k == "darken" || k == "darker") return BlendMode::Darken;
    if (k == "difference") return BlendMode::Difference;
    if (k == "exclusion") return BlendMode::Exclusion;
    if (k == "hue") return BlendMode::Hue;
    if (k == "saturation" || k == "saturate") return BlendMode::Saturation;
    if (k == "color") return BlendMode::Color;
    if (k == "luminosity" || k == "luminance") return BlendMode::Luminosity;
    return BlendMode::Alpha;   // unknown name = draw it normally, never hide it
}

// ---------------------------------------------------------------------------
// Shape / geometry kinds
// ---------------------------------------------------------------------------
enum class ShapeKind : int {
    Rectangle = 0,
    Circle,
    Ellipse,
    Polygon,   // vertex list
    Bezier,    // control points (cubic)
    Path,      // polyline (open)
};

// ---------------------------------------------------------------------------
// Render object kinds (generic — nothing presentation-specific)
// ---------------------------------------------------------------------------
enum class ObjectKind : int {
    Text = 0,
    Image,
    Video,
    Shape,
    Background,
    Gradient,
    Overlay,
    Countdown,
    Clock,
    Custom,
    TimeFace,   // a design's clock or timer item
};

// ---------------------------------------------------------------------------
// Render statistics (docs/specs/17 Diagnostics)
// ---------------------------------------------------------------------------
struct RenderStats {
    double fps = 0.0;
    double frameMs = 0.0;        // last frame CPU time
    double gpuMs = 0.0;          // backend-reported GPU time (software: ~0)
    double cpuMs = 0.0;          // engine-side CPU time
    uint64_t gpuMemoryBytes = 0; // backend allocation accounting
    uint32_t drawCalls = 0;
    uint32_t triangles = 0;
    uint32_t batches = 0;
    uint32_t textureCount = 0;
    uint32_t shaderCount = 0;
    uint32_t frameDrops = 0;
    uint32_t renderQueueSize = 0;
    uint32_t commands = 0;
    uint64_t frames = 0;
};
} // namespace bps::rendering