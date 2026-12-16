#pragma once

#include "core/common/Common.hpp"

#include <string>
#include <vector>

namespace bps::platform {
// What QInputDevice can report. (No gamepads: a presentation app has no use for one, and Qt 6 lists none.)
enum class InputDeviceKind : int { Keyboard, Mouse, Touch, Pen, Other };

inline const char* ToString(InputDeviceKind k) {
    switch (k) {
        case InputDeviceKind::Keyboard: return "Keyboard";
        case InputDeviceKind::Mouse:    return "Mouse";
        case InputDeviceKind::Touch:    return "Touch";
        case InputDeviceKind::Pen:      return "Pen";
        case InputDeviceKind::Other:    return "Other";
    }
    return "Other";
}

struct InputDeviceInfo {
    std::string id;    // "qt<systemId>", else the name
    std::string name;  // friendly name
    InputDeviceKind kind = InputDeviceKind::Other;
};

class IInput {
public:
    virtual ~IInput() = default;

    // All input devices reported by the OS (best effort; empty on systems
    // without a supported input stack).
    virtual std::vector<InputDeviceInfo> Enumerate() const = 0;

    virtual bool HasKeyboard() const = 0;
    virtual bool HasPointer() const = 0;   // mouse, touch or pen
};
} // namespace bps::platform