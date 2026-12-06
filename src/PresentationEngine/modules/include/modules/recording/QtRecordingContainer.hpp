#pragma once

#include "modules/recording/RecordingPlugin.hpp"

#include <memory>
#include <vector>

namespace bps::recording {

// The recording containers Qt Multimedia can ENCODE on this machine, beyond the portable WAV writer:
// the video containers (MP4, MKV, MOV, WebM) and the compressed audio-only ones (M4A, MP3, FLAC) —
// whatever the Qt backend (FFmpeg on Linux and macOS) was built with. Empty when no Qt application is
// running to host the media backend (a command-line tool, a bare test process).
std::vector<ContainerKind> QtSupportedContainers();

// Can a file of this kind hold H.264 on this machine? Where it cannot (Matroska with Qt's Windows media
// libraries), Open() falls back to the backend's own video format for the container.
bool QtContainerTakesH264(ContainerKind kind);

// One recording file written through QMediaRecorder, fed frame by frame: ONE implementation for every OS
// (Windows, Linux and macOS write the same files the same way). The Qt types stay inside platform/qt/.
std::shared_ptr<IRecordingContainer> MakeQtRecordingContainer(ContainerKind kind);

// A block of sound as interleaved float at `dstRate` / `dstChannels`: what Qt's encoders are fed, whether the
// result goes into a file or out on a stream.
std::vector<float> ConvertAudio(const AudioBlockIn& block, uint32_t dstRate, uint32_t dstChannels);

} // namespace bps::recording
