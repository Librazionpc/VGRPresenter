#pragma once

#include "modules/streaming/StreamTypes.hpp"

namespace bps::streaming {

// Whether this machine's Qt media backend can encode the picture a stream needs (H.264). Sound-only streaming
// needs only AAC. False when no Qt application is running to host the encoder.
bool QtCanStreamVideo();

// An RTMP / RTMPS sender built on Qt alone (Qt Multimedia encodes, Qt Network sends), so it is the same on
// Windows, Linux and macOS, with the Qt thread such a sender is fed from. The Qt types stay inside platform/qt/.
StreamBackend QtStreamBackend();

} // namespace bps::streaming
