#include "modules/media/FrameSource.hpp"

namespace bps::media {

// ONE decoder on every OS (platform/qt/QtFrameSource.cpp): QImageReader for stills (EXIF-rotated, downscaled at
// decode), QMediaPlayer + a bare QVideoSink for video posters, the tags' cover art for audio. A fix to picture
// decoding is made once and reaches Windows, Linux and macOS. The formats a platform's own codecs add reach it
// through Qt image plugins (on Windows: qwicimage, the Windows Imaging Component behind QImageReader). The
// Media Foundation + WIC + shell-preview decoder (WindowsFrameSource) was removed in the Qt 6.12 migration.
// Forward-declared here, not included: the engine's production code never includes a Qt header (see
// check_platform_boundary.mjs).
std::shared_ptr<IFrameSource> MakeQtFrameSource();   // platform/qt/QtFrameSource.cpp

std::shared_ptr<IFrameSource> MakePlatformFrameSource() {
    return MakeQtFrameSource();
}

} // namespace bps::media
