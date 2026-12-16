#include "platform/qt/QtMediaDevices.hpp"
#include "platform/sensors/SensorsPolicy.hpp"
#include "core/logging/Logger.hpp"   // the camera's privacy refusal

#include <QAudioDevice>
#include <QAudioFormat>
#include <QBuffer>
#include <QCamera>
#include <QCapturableWindow>
#include <QCameraDevice>
#include <QCameraFormat>
#include <QCoreApplication>
#include <QImage>
#include <QMediaCaptureSession>
#include <QMediaDevices>
#include <QMetaObject>
#include <QPointer>
#include <QGuiApplication>
#include <QRect>
#include <QScreen>
#include <QScreenCapture>
#include <QSize>
#include <QThread>
#include <QTimer>
#include <QVideoFrame>
#include <QVideoSink>
#include <QWindow>
#include <QWindowCapture>
// The window's own handle (an HWND on Windows): Qt keeps it private, but it is what makes a "win:<id>"
// stable while the window lives — its title is not (a browser retitles itself on every tab).
#include <private/qcapturablewindow_p.h>

#include "platform/qt/QtGuiThread.hpp"
#include "platform/qt/QtScreens.hpp"

#if defined(Q_OS_MACOS)
#include <CoreGraphics/CoreGraphics.h>
#endif
#if defined(Q_OS_WIN)
#include "platform/windows/WinUtil.hpp"   // the graphics adapters (ChooseScreenCaptureBackend)
#endif

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <exception>
#include <format>
#include <iterator>
#include <limits>
#include <mutex>
#include <optional>
#include <regex>
#include <unordered_map>
#include <unordered_set>

namespace bps::platform {

namespace {
// Promotes a weak_ptr to a shared_ptr. Named so, rather than `weak.lock()` written out at each use,
// because the lock-scope guard (tools/check_lock_scope.mjs) cannot tell std::weak_ptr::lock() from a
// mutex lock and would treat every later QObject::connect / screen start in the function as a blocking
// call made under a held lock. Nothing here waits or blocks: it is one atomic reference-count step.
template <class T>
std::shared_ptr<T> Promote(const std::weak_ptr<T>& weak)
{
    return weak.lock();
}

// Defined below: the screen controller (declared with State) needs it before its definition.
QScreen* TargetScreen(QGuiApplication* app, const std::string& monitorId);

// HOW A DISPLAY IS CAPTURED ON WINDOWS. Qt's default there is DXGI desktop duplication, which is refused
// (DXGI_ERROR_UNSUPPORTED, "Failed to duplicate IDXGIOutput1") whenever the process renders on another GPU
// than the one driving the display — every hybrid laptop, since main.cpp asks for the discrete GPU
// (NvOptimusEnablement), so display capture delivered nothing there. Qt's other backend copies the screen
// with QScreen::grabWindow: it works on any adapter, at the cost of a GDI copy per frame — what the old
// Windows adapter's display tap did. Qt reads QT_SCREEN_CAPTURE_BACKEND ONCE, at the first capture it makes,
// so it is chosen here before ours; an operator's own value is never overridden.
//
// The GDI copy is only paid where duplication cannot work, and that is found out by TRYING it once
// (win::DesktopDuplicationRefused): the adapter list cannot tell — a process that asks for the discrete GPU
// sees it listed first and owning the displays on a hybrid laptop, and duplication still fails there. A
// single-GPU PC, or a desktop whose displays all sit on the discrete card, keeps Qt's faster duplication.
void ChooseScreenCaptureBackend()
{
#if defined(Q_OS_WIN)
    static const bool chosen = [] {
        // Said once in the log, so a slow display capture in a problem report names its cause.
        if (qEnvironmentVariableIsSet("QT_SCREEN_CAPTURE_BACKEND")) {
            Logger::Instance().Info("screen capture: '" + qEnvironmentVariable("QT_SCREEN_CAPTURE_BACKEND").toStdString() +
                                        "' (set by QT_SCREEN_CAPTURE_BACKEND)",
                                    "Capture");
        } else if (win::DesktopDuplicationRefused()) {
            qputenv("QT_SCREEN_CAPTURE_BACKEND", QByteArrayLiteral("grabwindow"));
            Logger::Instance().Info(std::format("screen capture: grabwindow — desktop duplication refused (0x{:08x})",
                                                static_cast<unsigned long>(win::DesktopDuplicationProbe())),
                                    "Capture");
        } else {
            Logger::Instance().Info("screen capture: desktop duplication", "Capture");
        }
        return true;
    }();
    (void)chosen;
#endif
}

// An open window is a capture source named "win:<native id>" (the same ids the old Windows adapter used).
constexpr const char* kWindowPrefix = "win:";
bool IsWindowSource(const std::string& id) { return id.rfind(kWindowPrefix, 0) == 0; }

std::string WindowSourceId(const QCapturableWindow& window)
{
    const QCapturableWindowPrivate* d = QCapturableWindowPrivate::handle(window);
    return d && d->id ? kWindowPrefix + std::to_string(d->id) : std::string{};
}

std::optional<QCapturableWindow> FindCapturableWindow(const std::string& id)
{
    for (const QCapturableWindow& window : QWindowCapture::capturableWindows())
        if (window.isValid() && WindowSourceId(window) == id) return window;
    return std::nullopt;
}

// A preview pane needs ~15 frames a second; a capture that is ON AIR follows the display (as the old GDI
// grabber did: 16 ms when live, 66 ms for a pane). Qt 6.12 lets a capture be capped at the source.
constexpr qreal kPaneCaptureFps = 15.0;
constexpr qreal kLiveCaptureFps = 60.0;

// A camera by its id, else by the name the roster shows. A saved pick keeps its id, but an id is the OS's
// device path and may change (another USB port, a driver update, the media backend naming it its own way);
// the name is what the operator chose, so it is the fallback.
std::optional<QCameraDevice> FindCamera(const std::string& id, const std::string& name)
{
    const QList<QCameraDevice> devices = QMediaDevices::videoInputs();
    for (const QCameraDevice& device : devices)
        if (!device.isNull() && device.id().toStdString() == id) return device;
    if (!name.empty())
        for (const QCameraDevice& device : devices)
            if (!device.isNull() && device.description().toStdString() == name) return device;
    return std::nullopt;
}

// NDI's virtual cameras are served by the app's own NDI receiver; opening one here as a camera would take
// the same source twice (and at webcam quality).
bool IsNdiDeviceName(std::string name)
{
    std::transform(name.begin(), name.end(), name.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return name.find("ndi") != std::string::npos;
}
} // namespace

struct QtVideoDevices::State {
    struct Frame {
        uint32_t width = 0;
        uint32_t height = 0;
        uint64_t sequence = 0;
        // The newest picture as ONE immutable buffer, shared with whoever reads it (see PreviewFrameShared):
        // a reader takes a reference under the lock and copies — or does not copy — outside it.
        std::shared_ptr<const std::vector<uint8_t>> rgba;
        std::vector<uint8_t> jpeg;
        std::string failure;
        std::string mode;   // the camera mode it was started in ("1920x1080p30"); empty for displays/windows
        bool live = false;
        int64_t lastJpegAtMs = 0;
        int64_t jpegIntervalMs = 66;
        // ARE THE FRAMES ARRIVING EVENLY? Measured where they land, per camera, so a late camera (its own timestamps
        // jump too) reads differently from a late app (they do not). The first frame after a start is not a gap.
        int64_t startedAtMs = 0;   // the first frame of this run
        int64_t arrivedAtMs = 0;   // the newest frame's arrival
        int64_t capturedAtUs = -1; // the newest frame's own timestamp (-1: the backend gives none)
        uint32_t gaps120 = 0;
        uint32_t gaps250 = 0;
        int64_t maxGapMs = 0;
        int64_t maxConvertMs = 0;
        uint32_t arrivals = 0;
    };

    struct Worker final : QObject {
        explicit Worker(std::weak_ptr<State> state) : state_(std::move(state)) {}

        void Start(const std::string& id, const std::string& mode, const std::string& name)
        {
            StopCapture(id);
            // Settings > Privacy & Sensors: a camera is opened only with the operator's grant. The device is
            // never created, so no frame and no OS camera indicator comes from this app.
            if (!SensorsPolicy::Instance().Camera()) {
                // Said in the log (and so in a problem report), once per camera until the grant is back on: a
                // refused camera otherwise reads only as "no pixels", which looks like a broken device.
                if (refusedLogged_.insert(id).second)
                    Logger::Instance().Warning("camera '" + (name.empty() ? id : name) +
                                                   "' was not opened: the camera is switched off in Settings > "
                                                   "Privacy & Sensors",
                                               "Camera");
                Fail(id, "the camera is switched off in Settings > Privacy & Sensors");
                return;
            }
            refusedLogged_.clear();   // granted again: a later refusal is news
            if (auto state = Promote(state_)) {
                std::lock_guard<std::mutex> lock(state->mutex);
                const auto it = state->frames.find(id);
                if (it != state->frames.end()) it->second.jpegIntervalMs = PreviewInterval(mode);
            }
            const std::optional<QCameraDevice> found = FindCamera(id, name);
            if (!found) {
                Fail(id, "camera is no longer available");
                return;
            }
            const QCameraDevice device = *found;

            const QCameraFormat format = SelectFormat(device, mode);
            auto* camera = new QCamera(device, this);
            if (!format.isNull()) camera->setCameraFormat(format);
            auto* session = new QMediaCaptureSession(this);
            auto* sink = new QVideoSink(this);
            session->setCamera(camera);
            session->setVideoSink(sink);
            std::weak_ptr<State> weak = state_;
            QObject::connect(sink, &QVideoSink::videoFrameChanged, this,
                [weak, id](const QVideoFrame& videoFrame) {
                    if (auto state = Promote(weak))
                        state->worker->PublishFrame(id, videoFrame);
                });
            QObject::connect(camera, &QCamera::errorOccurred, this,
                [weak, id, name](QCamera::Error, const QString& message) {
                    // Said in the log: otherwise a camera that failed reads only as "no pixels" downstream.
                    Logger::Instance().Warning("camera '" + (name.empty() ? id : name) + "' failed: " +
                                                   message.toStdString(),
                                               "Camera");
                    if (auto state = Promote(weak)) {
                        std::lock_guard<std::mutex> lock(state->mutex);
                        auto it = state->frames.find(id);
                        if (it != state->frames.end()) it->second.failure = message.toStdString();
                        state->active.erase(id);
                    }
                });
            captures_.emplace(id, Capture{camera, session, sink});
            camera->start();
        }

        // Closes the camera only. The frame table is NOT touched here: StopPreview clears it itself, at once, on
        // the caller's thread — and this runs LATER, on the worker. Clearing it here too erased the NEXT tap's
        // entry: a re-point is StopPreview + StartPreview back to back (EngineBridge's camera tap does that on
        // every open), so the queue ran Stop after StartPreview had made the fresh entry, then Start opened
        // the camera into a table with no row for it — every frame was dropped in PublishFrame, silently,
        // and the taken camera read "PAL tap gave no pixels" at 0 fps while the camera itself ran fine.
        void Stop(const std::string& id)
        {
            StopCapture(id);
        }

        void StopAll()
        {
            while (!captures_.empty()) Stop(captures_.begin()->first);
        }

        // Says once per source (and again after ~5 s, when a window's first frame is often still blank) what a
        // captured frame holds, so "the preview is black" can be told apart: a frame that really is black, one
        // that is fully transparent (alpha 0 draws as black), or one that never got to the pane.
        void LogFrameContent(const std::string& id, const std::string& how, const QImage& image)
        {
            const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now().time_since_epoch()).count();
            auto& seen = contentLogged_[id];
            if (seen.count >= 2 || (seen.count == 1 && nowMs - seen.atMs < 5000)) return;
            ++seen.count;
            seen.atMs = nowMs;
            uint64_t sum = 0, samples = 0;
            int maxLuma = 0, maxAlpha = 0;
            const int stepY = std::max(1, image.height() / 64), stepX = std::max(1, image.width() / 64);
            for (int y = 0; y < image.height(); y += stepY) {
                const uchar* row = image.constScanLine(y);
                for (int x = 0; x < image.width(); x += stepX) {
                    const uchar* p = row + x * 4;
                    const int luma = (p[0] * 54 + p[1] * 183 + p[2] * 19) >> 8;
                    sum += static_cast<uint64_t>(luma);
                    ++samples;
                    maxLuma = std::max(maxLuma, luma);
                    maxAlpha = std::max(maxAlpha, static_cast<int>(p[3]));
                }
            }
            Logger::Instance().Info(std::format("capture frame '{}': {}x{} via {} meanLuma={:.1f} maxLuma={} maxAlpha={}",
                                                id, image.width(), image.height(), how,
                                                samples ? double(sum) / double(samples) : 0.0, maxLuma, maxAlpha),
                                    "Capture");
        }

        void PublishFrame(const std::string& id, const QVideoFrame& videoFrame)
        {
            auto state = Promote(state_);
            if (!state || !videoFrame.isValid()) return;
            const auto stamp = [] {
                return std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::steady_clock::now().time_since_epoch()).count();
            };
            const int64_t arrived = stamp();
            const QImage image = videoFrame.toImage().convertToFormat(QImage::Format_RGBA8888);
            PublishImage(id, image, "qt format " + std::to_string(static_cast<int>(videoFrame.pixelFormat())),
                         arrived, videoFrame.startTime(), stamp() - arrived);
        }

        // A picture the program made itself (a window grabbed with PrintWindow): RGBA8888, handed on exactly as
        // a decoded camera/screen frame is.
        void PublishImage(const std::string& id, const QImage& image, const std::string& how, int64_t arrived,
                          qint64 capturedUs, int64_t convertMs)
        {
            auto state = Promote(state_);
            if (!state || image.isNull()) return;
            LogFrameContent(id, how, image);
            NoteArrival(*state, id, arrived, capturedUs, convertMs);
            Frame next;
            next.width = static_cast<uint32_t>(image.width());
            next.height = static_cast<uint32_t>(image.height());
            const int64_t now = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now().time_since_epoch()).count();
            bool encodeJpeg = false;
            {
                // Only the bookkeeping under the lock: the interface thread reads this table (PreviewFailure,
                // PreviewFrameSeq) and must never wait behind a frame copy.
                std::lock_guard<std::mutex> lock(state->mutex);
                auto it = state->frames.find(id);
                if (it == state->frames.end()) return;
                next.sequence = it->second.sequence + 1;
                next.live = it->second.live;
                if (!next.live && now - it->second.lastJpegAtMs >= it->second.jpegIntervalMs) {
                    encodeJpeg = true;
                    it->second.lastJpegAtMs = now;
                }
            }
            if (next.live)   // one copy out of the QImage, OUTSIDE the lock; everything after shares this buffer
                next.rgba = std::make_shared<const std::vector<uint8_t>>(
                    image.constBits(), image.constBits() + image.sizeInBytes());
            if (encodeJpeg) {
                QByteArray jpeg;
                QBuffer buffer(&jpeg);
                if (buffer.open(QIODevice::WriteOnly)) image.save(&buffer, "JPEG", 85);
                next.jpeg.assign(jpeg.begin(), jpeg.end());
            }
            std::lock_guard<std::mutex> lock(state->mutex);
            auto it = state->frames.find(id);
            if (it == state->frames.end()) return;
            it->second.width = next.width;
            it->second.height = next.height;
            it->second.sequence = next.sequence;
            if (it->second.live) {
                if (next.rgba && !next.rgba->empty()) it->second.rgba = std::move(next.rgba);
                it->second.jpeg.clear();
            }
            else if (!next.jpeg.empty()) it->second.jpeg = std::move(next.jpeg);
        }

        void LogArrivals(const std::string& id)
        {
            auto state = Promote(state_);
            if (!state) return;
            std::string line;
            {
                std::lock_guard<std::mutex> lock(state->mutex);
                auto it = state->frames.find(id);
                if (it == state->frames.end() || it->second.arrivals < 2) return;
                const Frame& f = it->second;
                const double seconds = std::max<int64_t>(1, f.arrivedAtMs - f.startedAtMs) / 1000.0;
                line = "camera frames: " + std::to_string(f.arrivals) + " at "
                       + std::to_string(static_cast<int>((f.arrivals - 1) / seconds * 10 + 0.5) / 10.0).substr(0, 4)
                       + " fps, gaps over 120 ms: " + std::to_string(f.gaps120) + ", over 250 ms: "
                       + std::to_string(f.gaps250) + ", longest " + std::to_string(f.maxGapMs)
                       + " ms, slowest conversion " + std::to_string(f.maxConvertMs) + " ms";
            }
            Logger::Instance().Info(line, "Camera");
        }

    private:
        struct Capture { QCamera* camera; QMediaCaptureSession* session; QVideoSink* sink; };
        struct ContentLog { int count = 0; int64_t atMs = 0; };
        std::unordered_map<std::string, ContentLog> contentLogged_;   // LogFrameContent: touched on the worker thread only

        static void NoteArrival(State& state, const std::string& id, int64_t arrivedMs, qint64 capturedUs,
                                int64_t convertMs)
        {
            int64_t gap = 0, sourceGap = -1;
            {
                std::lock_guard<std::mutex> lock(state.mutex);
                auto it = state.frames.find(id);
                if (it == state.frames.end()) return;
                Frame& f = it->second;
                if (f.arrivedAtMs > 0) {
                    gap = arrivedMs - f.arrivedAtMs;
                    if (capturedUs >= 0 && f.capturedAtUs >= 0) sourceGap = (capturedUs - f.capturedAtUs) / 1000;
                    if (gap > 120) ++f.gaps120;
                    if (gap > 250) ++f.gaps250;
                    f.maxGapMs = std::max(f.maxGapMs, gap);
                } else {
                    f.startedAtMs = arrivedMs;
                }
                f.arrivedAtMs = arrivedMs;
                f.capturedAtUs = capturedUs;
                f.maxConvertMs = std::max(f.maxConvertMs, convertMs);
                ++f.arrivals;
            }
            if (gap > 250)
                Logger::Instance().Info("camera frame late: " + std::to_string(gap) + " ms after the one before (camera "
                                            "timestamps " + (sourceGap < 0 ? std::string("unknown")
                                                                           : std::to_string(sourceGap) + " ms")
                                            + ", conversion " + std::to_string(convertMs) + " ms)",
                                        "Camera");
        }

        void StopCapture(const std::string& id)
        {
            LogArrivals(id);
            auto it = captures_.find(id);
            if (it != captures_.end()) {
                it->second.camera->stop();
                it->second.session->setVideoSink(nullptr);
                it->second.session->setCamera(nullptr);
                delete it->second.session;
                delete it->second.sink;
                delete it->second.camera;
                captures_.erase(it);
            }
        }

        static QCameraFormat SelectFormat(const QCameraDevice& device, const std::string& mode)
        {
            static const std::regex pattern(R"((\d+)x(\d+)p([0-9]+(?:\.[0-9]+)?))");
            std::smatch match;
            int width = 0, height = 0;
            double fps = 0.0;
            if (std::regex_search(mode, match, pattern)) {
                try {
                    width = std::stoi(match[1].str());
                    height = std::stoi(match[2].str());
                    fps = std::stod(match[3].str());
                } catch (const std::exception&) {
                    width = height = 0;
                    fps = 0.0;
                }
            }
            QCameraFormat best;
            double bestScore = std::numeric_limits<double>::max();
            for (const QCameraFormat& candidate : device.videoFormats()) {
                const QSize size = candidate.resolution();
                if (width > 0 && (size.width() != width || size.height() != height)) continue;
                if (fps > 0.0 && (fps < candidate.minFrameRate() || fps > candidate.maxFrameRate())) continue;
                const double score = fps > 0.0
                    ? std::abs(static_cast<double>(candidate.maxFrameRate()) - fps) : 0.0;
                if (score < bestScore) { best = candidate; bestScore = score; }
            }
            return best;
        }

        static int64_t PreviewInterval(const std::string& mode)
        {
            static const std::regex pattern(R"((\d+)x(\d+)p([0-9]+(?:\.[0-9]+)?))");
            std::smatch match;
            if (!std::regex_search(mode, match, pattern)) return 66;
            double fps = 0.0;
            try {
                fps = std::stod(match[3].str());
            } catch (const std::exception&) {
                return 66;
            }
            if (!(fps > 0.0) || !std::isfinite(fps)) return 66;
            const double previewFps = std::min(fps, 30.0);
            return std::max<int64_t>(16, static_cast<int64_t>(std::ceil(1000.0 / previewFps)));
        }

        void Fail(const std::string& id, std::string message)
        {
            if (auto state = Promote(state_)) {
                std::lock_guard<std::mutex> lock(state->mutex);
                auto it = state->frames.find(id);
                if (it != state->frames.end()) it->second.failure = std::move(message);
                state->active.erase(id);
            }
        }

        std::weak_ptr<State> state_;
        std::unordered_map<std::string, Capture> captures_;
        std::unordered_set<std::string> refusedLogged_;   // cameras whose privacy refusal is already in the log
    };

    struct ScreenController final : QObject {
        explicit ScreenController(std::weak_ptr<State> state, QGuiApplication* app)
            : QObject(app), state_(std::move(state)), app_(app) {}

    private:
        // One running capture: a display OR a window (exactly one of the two is set).
        struct Capture {
            QScreenCapture* screen = nullptr;
            QWindowCapture* window = nullptr;
            QMediaCaptureSession* session = nullptr;
            QVideoSink* sink = nullptr;
            // A window grabbed with PrintWindow instead of QWindowCapture (Windows, see StartWindowPrinted).
            QTimer* printTimer = nullptr;
            std::shared_ptr<std::atomic_bool> printBusy;
        };

    public:
        // A display (the QtScreens key on Windows, a CoreGraphics UUID, an X11 output name) or an open window ("win:<id>").
        Result<void> Start(const std::string& monitorId)
        {
            return IsWindowSource(monitorId) ? StartWindow(monitorId) : StartScreen(monitorId);
        }

        // Follow the display while on air, a pane's 15 fps otherwise (SetPreviewLive).
        void SetLive(const std::string& id, bool live)
        {
            const auto it = captures_.find(id);
            if (it == captures_.end()) return;
            const qreal fps = live ? kLiveCaptureFps : kPaneCaptureFps;
            if (it->second.screen) it->second.screen->setMaximumFrameRate(fps);
            if (it->second.window) it->second.window->setMaximumFrameRate(fps);
            if (it->second.printTimer) it->second.printTimer->setInterval(static_cast<int>(1000.0 / fps));
        }

    private:
        Result<void> StartScreen(const std::string& monitorId)
        {
            QScreen* screen = TargetScreen(app_.data(), monitorId);
            if (!screen) {
                // An empty screen list is a headless session, not a stale id: say so, so the UI can show
                // "no display" instead of "that display is gone".
                if (!app_ || app_->screens().isEmpty()) {
                    Fail(monitorId, "no display is connected (headless session)");
                    return Error::Make(Err::Unsupported, "Video",
                                       "no display is connected: screen capture needs a display");
                }
                Fail(monitorId, "display id does not match a Qt screen on this session");
                return Error::Make(Err::NotFound, "Video", "display is no longer available: " + monitorId);
            }
            const auto existing = captures_.find(monitorId);
            if (existing != captures_.end() && existing->second.screen
                && existing->second.screen->screen() == screen && existing->second.screen->isActive())
                return Ok();
            StopCapture(monitorId);
            if (!Promote(state_)) return Error::Make(Err::InvalidState, "Video", "screen preview service is closing");
            ChooseScreenCaptureBackend();
            auto* capture = new QScreenCapture(this);
            QObject::connect(capture, &QScreenCapture::errorOccurred, this,
                [this, monitorId](QScreenCapture::Error, const QString& message) {
                    Fail(monitorId, message.toStdString());
                });
            capture->setScreen(screen);
            capture->setMaximumFrameRate(LiveRate(monitorId));
            Capture entry;
            entry.screen = capture;
            return Begin(monitorId, entry, [capture] { capture->start(); },
                         [capture] { return capture->error() != QScreenCapture::NoError
                                         ? capture->errorString() : QString(); });
        }


        Result<void> StartWindow(const std::string& windowId)
        {
            const std::optional<QCapturableWindow> window = FindCapturableWindow(windowId);
            if (!window) {
                Fail(windowId, "the window was closed");
                return Error::Make(Err::NotFound, "Video", "window is no longer open: " + windowId);
            }
            // Qt's window capture on Windows here is GDI BitBlt only, which a GPU-composited window (Chromium,
            // Electron) answers with zeros: grab the window with PrintWindow instead (WinUtil.hpp: GrabWindowBgra).
            if (kPrintWindowCapture)
                return StartWindowPrinted(windowId);
            const auto existing = captures_.find(windowId);
            if (existing != captures_.end() && existing->second.window && existing->second.window->isActive())
                return Ok();
            StopCapture(windowId);
            if (!Promote(state_)) return Error::Make(Err::InvalidState, "Video", "window preview service is closing");
            auto* capture = new QWindowCapture(this);
            QObject::connect(capture, &QWindowCapture::errorOccurred, this,
                [this, windowId](QWindowCapture::Error, const QString& message) {
                    Fail(windowId, message.toStdString());
                });
            capture->setWindow(*window);
            capture->setMaximumFrameRate(LiveRate(windowId));
            Capture entry;
            entry.window = capture;
            return Begin(windowId, entry, [capture] { capture->start(); },
                         [capture] { return capture->error() != QWindowCapture::NoError
                                         ? capture->errorString() : QString(); });
        }

#if defined(Q_OS_WIN)
        static constexpr bool kPrintWindowCapture = true;
#else
        static constexpr bool kPrintWindowCapture = false;
#endif

        // A window as a timer-driven PrintWindow grab. The grab itself runs on the worker thread (never the
        // interface thread: a window that has stopped answering would hold PrintWindow), one at a time per window
        // (a tick that finds the last grab still running is skipped), then goes out as any other frame.
        Result<void> StartWindowPrinted(const std::string& windowId)
        {
#if defined(Q_OS_WIN)
            const auto existing = captures_.find(windowId);
            if (existing != captures_.end() && existing->second.printTimer && existing->second.printTimer->isActive())
                return Ok();
            StopCapture(windowId);
            if (!Promote(state_)) return Error::Make(Err::InvalidState, "Video", "window preview service is closing");
            const unsigned long long hwnd = std::strtoull(windowId.c_str() + std::strlen(kWindowPrefix), nullptr, 10);
            Capture entry;
            entry.printBusy = std::make_shared<std::atomic_bool>(false);
            entry.printTimer = new QTimer(this);
            entry.printTimer->setTimerType(Qt::PreciseTimer);
            entry.printTimer->setInterval(static_cast<int>(1000.0 / LiveRate(windowId)));
            std::weak_ptr<State> weak = state_;
            const auto busy = entry.printBusy;
            QObject::connect(entry.printTimer, &QTimer::timeout, this, [weak, busy, windowId, hwnd] {
                auto state = Promote(weak);
                if (!state || !state->worker || busy->exchange(true)) return;
                QPointer<Worker> worker = state->worker;
                QMetaObject::invokeMethod(worker.data(), [weak, busy, worker, windowId, hwnd] {
                    struct Done { std::atomic_bool& flag; ~Done() { flag = false; } } done{*busy};
                    if (!Promote(weak) || !worker) return;
                    const auto stamp = [] {
                        return std::chrono::duration_cast<std::chrono::milliseconds>(
                            std::chrono::steady_clock::now().time_since_epoch()).count();
                    };
                    const int64_t arrived = stamp();
                    int w = 0, h = 0;
                    std::vector<unsigned char> bgra;
                    if (!win::GrabWindowBgra(hwnd, w, h, bgra)) return;   // minimised or gone: the pane keeps its last frame
                    // BGRA bytes are an RGB32 / ARGB32 image; the pipeline wants RGBA8888.
                    const QImage grabbed(bgra.data(), w, h, w * 4, QImage::Format_ARGB32);
                    const QImage rgba = grabbed.convertToFormat(QImage::Format_RGBA8888);
                    worker->PublishImage(windowId, rgba, "PrintWindow", arrived, -1, stamp() - arrived);
                }, Qt::QueuedConnection);
            });
            captures_.emplace(windowId, entry);
            entry.printTimer->start();
            return Ok();
#else
            return Error::Make(Err::Unsupported, "Video", "window capture by PrintWindow is Windows only: " + windowId);
#endif
        }

        qreal LiveRate(const std::string& id) const
        {
            if (auto state = Promote(state_)) {
                std::lock_guard<std::mutex> lock(state->mutex);
                const auto it = state->frames.find(id);
                if (it != state->frames.end() && it->second.live) return kLiveCaptureFps;
            }
            return kPaneCaptureFps;
        }

        // The part both kinds share: a session and a sink, frames handed to the worker thread, and a start
        // that is undone in full if the capture reports an error straight away.
        template <class StartFn, class ErrorFn>
        Result<void> Begin(const std::string& id, Capture entry, StartFn start, ErrorFn startError)
        {
            entry.session = new QMediaCaptureSession(this);
            entry.sink = new QVideoSink(this);
            if (entry.screen) entry.session->setScreenCapture(entry.screen);
            if (entry.window) entry.session->setWindowCapture(entry.window);
            entry.session->setVideoSink(entry.sink);
            std::weak_ptr<State> weak = state_;
            QObject::connect(entry.sink, &QVideoSink::videoFrameChanged, this,
                [weak, id](const QVideoFrame& frame) {
                    if (auto shared = Promote(weak); shared && shared->worker) {
                        QPointer<Worker> worker = shared->worker;
                        const QVideoFrame copied = frame;
                        QMetaObject::invokeMethod(worker.data(), [weak, worker, id, copied] {
                            if (auto live = Promote(weak); live && worker)
                                worker->PublishFrame(id, copied);
                        }, Qt::QueuedConnection);
                    }
                });
            captures_.emplace(id, entry);
            start();
            const QString why = startError();
            if (!why.isEmpty()) {
                StopCapture(id);
                Fail(id, why.toStdString());
                return Error::Make(Err::Unsupported, "Video", why.toStdString());
            }
            return Ok();
        }

    public:
        // Closes the capture only. The frame table is NOT touched here: StopScreenPreview clears it itself, at once,
        // and this runs LATER. Clearing it here too erased the NEXT tap's entry whenever a stop and a start came back
        // to back (double-clicking a bus card: its preview stops, the take starts) — the capture then ran with no row
        // to publish into, and the source was on air with no picture. The camera Worker::Stop has the same rule.
        void Stop(const std::string& monitorId)
        {
            StopCapture(monitorId);
        }

        void StopAll()
        {
            while (!captures_.empty()) StopCapture(captures_.begin()->first);
        }

    private:
        void StopCapture(const std::string& id)
        {
            const auto it = captures_.find(id);
            if (it == captures_.end()) return;
            Capture& c = it->second;
            if (c.screen) c.screen->stop();
            if (c.window) c.window->stop();
            if (c.printTimer) c.printTimer->stop();   // a grab already queued on the worker finds the source gone
            if (c.session) {
                c.session->setScreenCapture(nullptr);
                c.session->setWindowCapture(nullptr);
                c.session->setVideoSink(nullptr);
            }
            delete c.session;
            delete c.sink;
            delete c.screen;
            delete c.window;
            delete c.printTimer;
            captures_.erase(it);
        }

        void Fail(const std::string& id, const std::string& message)
        {
            if (auto state = Promote(state_)) {
                std::lock_guard<std::mutex> lock(state->mutex);
                auto it = state->frames.find(id);
                if (it != state->frames.end()) it->second.failure = message;
                state->active.erase(id);
            }
        }

        std::weak_ptr<State> state_;
        QPointer<QGuiApplication> app_;
        std::unordered_map<std::string, Capture> captures_;
    };

    mutable std::mutex mutex;
    std::unordered_map<std::string, Frame> frames;
    std::unordered_set<std::string> active;
    QThread thread;
    Worker* worker = nullptr;
    QPointer<ScreenController> screenController;
};

namespace {

AudioDeviceInfo Describe(const QAudioDevice& device, bool input, bool isDefault)
{
    const QAudioFormat format = device.preferredFormat();
    return {device.id().toStdString(), device.description().toStdString(), input,
            isDefault, static_cast<uint32_t>(std::max(0, format.sampleRate())),
            static_cast<uint32_t>(std::max(0, format.channelCount()))};
}

Result<AudioDeviceInfo> DefaultAudio(bool input)
{
    const QAudioDevice device = input ? QMediaDevices::defaultAudioInput()
                                      : QMediaDevices::defaultAudioOutput();
    if (device.isNull())
        return Error::Make(Err::NotFound, "Audio", input
            ? "no default audio input device is available"
            : "no default audio output device is available");
    return Describe(device, input, true);
}

#if defined(Q_OS_MACOS)
std::string MacDisplayUuid(CGDirectDisplayID display)
{
    CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
    if (!uuid) return {};
    CFStringRef text = CFUUIDCreateString(kCFAllocatorDefault, uuid);
    std::array<char, 128> utf8{};
    const bool converted = text && CFStringGetCString(text, utf8.data(),
        static_cast<CFIndex>(utf8.size()), kCFStringEncodingUTF8);
    if (text) CFRelease(text);
    CFRelease(uuid);
    return converted ? std::string(utf8.data()) : std::string{};
}
#endif

QScreen* TargetScreen(QGuiApplication* app, const std::string& monitorId)
{
#if defined(Q_OS_MACOS)
    // The PAL's stable id is the CoreGraphics UUID. QScreen::name() is a
    // user-facing label on macOS, so resolve through matching logical bounds.
    uint32_t count = 0;
    if (CGGetActiveDisplayList(0, nullptr, &count) == kCGErrorSuccess && count > 0) {
        std::vector<CGDirectDisplayID> displays(count);
        if (CGGetActiveDisplayList(count, displays.data(), &count) == kCGErrorSuccess) {
            for (uint32_t i = 0; i < count; ++i) {
                const CGDirectDisplayID display = displays[i];
                if (MacDisplayUuid(display) != monitorId) continue;
                const CGRect bounds = CGDisplayBounds(display);
                const QRect geometry(static_cast<int>(std::lround(bounds.origin.x)),
                                     static_cast<int>(std::lround(bounds.origin.y)),
                                     static_cast<int>(std::lround(bounds.size.width)),
                                     static_cast<int>(std::lround(bounds.size.height)));
                for (QScreen* screen : app->screens())
                    if (screen->geometry() == geometry) return screen;
                return nullptr;
            }
        }
    }
#endif
    // The display key the output windows and the engine's display list use (QtScreens.hpp), which a plain
    // QScreen::name() also matches (Linux's connector ids, a key saved by name alone).
    if (QScreen* screen = qtscreens::Find(QString::fromStdString(monitorId))) return screen;
    for (QScreen* screen : app->screens())
        if (screen->name().toStdString() == monitorId) return screen;
    return nullptr;
}

} // namespace

std::vector<AudioDeviceInfo> QtAudioDevices::Enumerate() const
{
    std::vector<AudioDeviceInfo> out;
    const QAudioDevice defaultInput = QMediaDevices::defaultAudioInput();
    const QAudioDevice defaultOutput = QMediaDevices::defaultAudioOutput();
    for (const QAudioDevice& device : QMediaDevices::audioInputs())
        out.push_back(Describe(device, true, device.id() == defaultInput.id()));
    for (const QAudioDevice& device : QMediaDevices::audioOutputs())
        out.push_back(Describe(device, false, device.id() == defaultOutput.id()));
    return out;
}

Result<AudioDeviceInfo> QtAudioDevices::DefaultOutput() const
{
    return DefaultAudio(false);
}

Result<AudioDeviceInfo> QtAudioDevices::DefaultInput() const
{
    return DefaultAudio(true);
}

std::string QtAudioDevices::Fingerprint() const
{
    std::vector<std::string> ids;
    for (const AudioDeviceInfo& device : Enumerate())
        ids.push_back(std::string(device.isInput ? "in:" : "out:")
                      + (device.isDefault ? "default:" : "device:") + device.id);
    std::sort(ids.begin(), ids.end());
    std::string result;
    for (const std::string& id : ids) {
        if (!result.empty()) result.push_back('|');
        result += id;
    }
    return result;
}

std::vector<VideoDeviceInfo> QtVideoDevices::Enumerate() const
{
    std::vector<VideoDeviceInfo> out;
    for (const QCameraDevice& device : QMediaDevices::videoInputs()) {
        VideoDeviceInfo info;
        info.id = device.id().toStdString();
        info.name = device.description().toStdString();
        info.isCamera = true;
        for (const QCameraFormat& format : device.videoFormats()) {
            const QSize size = format.resolution();
            if (size.width() <= 0 || size.height() <= 0) continue;
            const auto dimensions = std::pair{static_cast<uint32_t>(size.width()),
                                              static_cast<uint32_t>(size.height())};
            auto it = std::find_if(info.modes.begin(), info.modes.end(),
                [&](const VideoModeInfo& mode) {
                    return mode.width == dimensions.first && mode.height == dimensions.second;
                });
            if (it == info.modes.end()) {
                info.modes.push_back({dimensions.first, dimensions.second, {}});
                it = std::prev(info.modes.end());
            }
            const double reportedMaxRate = static_cast<double>(format.maxFrameRate());
            const uint32_t maxRate = std::isfinite(reportedMaxRate) && reportedMaxRate > 0.0
                && reportedMaxRate <= static_cast<double>(std::numeric_limits<uint32_t>::max())
                ? static_cast<uint32_t>(reportedMaxRate) : 0u;
            if (maxRate > 0 && std::find(it->fpsRates.begin(), it->fpsRates.end(), maxRate)
                                   == it->fpsRates.end())
                it->fpsRates.push_back(maxRate);
            info.maxFps = std::max(info.maxFps, maxRate);
        }
        std::sort(info.modes.begin(), info.modes.end(), [](const auto& a, const auto& b) {
            return a.width == b.width ? a.height < b.height : a.width < b.width;
        });
        out.push_back(std::move(info));
    }
    return out;
}

std::string QtVideoDevices::Fingerprint() const
{
    std::vector<std::string> ids;
    for (const VideoDeviceInfo& device : Enumerate()) ids.push_back(device.id);
    std::sort(ids.begin(), ids.end());
    std::string result;
    for (const std::string& id : ids) {
        if (!result.empty()) result.push_back('|');
        result += id;
    }
    return result;
}

QtVideoDevices::QtVideoDevices() : state_(std::make_shared<State>())
{
    state_->worker = new State::Worker(state_);
    state_->worker->moveToThread(&state_->thread);
    state_->thread.start();
}

QtVideoDevices::~QtVideoDevices()
{
    if (!state_) return;
    auto* app = qobject_cast<QGuiApplication*>(QCoreApplication::instance());
    if (app && !QCoreApplication::closingDown()) {
        const auto cleanupScreens = [state = state_] {
            if (state->screenController) {
                state->screenController->StopAll();
                delete state->screenController;
                state->screenController = nullptr;
            }
        };
        if (app->thread()->isCurrentThread()) cleanupScreens();
        else (void)QMetaObject::invokeMethod(app, cleanupScreens, Qt::BlockingQueuedConnection);
    }
    if (state_->worker) {
        State::Worker* worker = state_->worker;
        if (QThread::currentThread() == &state_->thread) {
            worker->StopAll();
            delete worker;
        } else {
            (void)QMetaObject::invokeMethod(worker, [worker] {
                worker->StopAll();
                delete worker;
            }, Qt::BlockingQueuedConnection);
        }
        state_->worker = nullptr;
        state_->thread.quit();
        if (QThread::currentThread() != &state_->thread) state_->thread.wait();
    }
}

Result<void> QtVideoDevices::StartPreview(const std::string& deviceId, const std::string& mode,
                                           const std::string& deviceName)
{
    if (IsNdiDeviceName(deviceName))
        return Error::Make(Err::Unsupported, "Video",
                           "NDI sources are served by the NDI pipeline, not the camera preview tap");
    if (!QCoreApplication::instance())
        return Error::Make(Err::Unsupported, "Video", "camera capture requires a Qt application");
    {
        // Already running in this mode and not failed: leave it be. Restarting would reset the live flag
        // and cost the camera's warm-up (a second or more on most webcams).
        std::lock_guard<std::mutex> lock(state_->mutex);
        const auto it = state_->frames.find(deviceId);
        if (state_->active.contains(deviceId) && it != state_->frames.end()
            && it->second.mode == mode && it->second.failure.empty())
            return Ok();
    }
    if (!FindCamera(deviceId, deviceName))
        return Error::Make(Err::NotFound, "Video", "camera is no longer available: " + deviceId);
    {
        std::lock_guard<std::mutex> lock(state_->mutex);
        State::Frame fresh;
        fresh.mode = mode;
        state_->frames[deviceId] = std::move(fresh);
        state_->active.insert(deviceId);
    }
    const auto state = state_;
    if (!QMetaObject::invokeMethod(state_->worker, [state, deviceId, mode, deviceName] {
            if (state->worker) state->worker->Start(deviceId, mode, deviceName);
        }, Qt::QueuedConnection)) {
        std::lock_guard<std::mutex> lock(state_->mutex);
        state_->active.erase(deviceId);
        state_->frames.erase(deviceId);
        return Error::Make(Err::InvalidState, "Video", "camera worker is not available");
    }
    return Ok();
}

Result<void> QtVideoDevices::StopPreview(const std::string& deviceId)
{
    if (!state_ || !state_->worker) return Ok();
    const auto state = state_;
    if (!QMetaObject::invokeMethod(state_->worker, [state, deviceId] {
            if (state->worker) state->worker->Stop(deviceId);
        }, Qt::QueuedConnection))
        return Error::Make(Err::InvalidState, "Video", "camera worker is not available");
    state_->worker->LogArrivals(deviceId);   // before the row goes: how evenly this run's frames arrived
    {
        std::lock_guard<std::mutex> lock(state_->mutex);
        state_->active.erase(deviceId);
        state_->frames.erase(deviceId);
    }
    return Ok();
}

std::vector<uint8_t> QtVideoDevices::PreviewFrame(const std::string& deviceId)
{
    std::lock_guard<std::mutex> lock(state_->mutex);
    const auto it = state_->frames.find(deviceId);
    return it == state_->frames.end() ? std::vector<uint8_t>{} : it->second.jpeg;
}

std::string QtVideoDevices::PreviewFailure(const std::string& deviceId) const
{
    std::lock_guard<std::mutex> lock(state_->mutex);
    const auto it = state_->frames.find(deviceId);
    return it == state_->frames.end() ? std::string{} : it->second.failure;
}

Result<void> QtVideoDevices::StartScreenPreview(const std::string& monitorId)
{
    auto* app = qobject_cast<QGuiApplication*>(QCoreApplication::instance());
    if (!app || QCoreApplication::closingDown())
        return Error::Make(Err::Unsupported, "Video", "screen capture requires a running GUI application");
    // X11 captures the targeted monitor itself. On Wayland there is no way to name a monitor: Qt's FFmpeg
    // backend asks the xdg-desktop-portal, which shows its own "choose what to share" dialog (the desktop
    // decides, as for every Wayland app) and streams the choice over PipeWire; if the session has no portal
    // the start fails and the error reaches the UI through PreviewFailure.
    // Windows captures the targeted display or window itself (Qt's FFmpeg backend: Windows Graphics Capture
    // where the OS has it, else GDI).
    bool backendSupported = QGuiApplication::platformName() == QStringLiteral("windows")
        || QGuiApplication::platformName() == QStringLiteral("xcb")
        || QGuiApplication::platformName().startsWith(QStringLiteral("wayland"));
#if defined(Q_OS_MACOS)
    const QString mediaBackend = qEnvironmentVariable("QT_MEDIA_BACKEND").toLower();
    backendSupported = QGuiApplication::platformName() == QStringLiteral("cocoa")
        && (mediaBackend.isEmpty() || mediaBackend == QStringLiteral("ffmpeg"));
#endif
    if (!backendSupported)
        return Error::Make(Err::Unsupported, "Video",
            "targeted screen capture is unavailable with the active Qt platform/media backend");
    if (monitorId.empty())
        return Error::Make(Err::InvalidArgument, "Video", "a monitor id is required for screen capture");
    // Headless (a CI run, an SSH box, no compositor): there is nothing to capture. Answer now with the real
    // reason instead of queueing a start that can only fail.
    if (app->screens().isEmpty())
        return Error::Make(Err::Unsupported, "Video",
                           "no display is connected: screen capture needs a display");
    // A WINDOW THAT IS GONE is answered now, as the old adapter did: the start is otherwise queued and the
    // caller would wait on a tile that never fills. The listing reads ids only (no titles), so it needs no
    // window-title grant, and it may run on any thread.
    if (monitorId.rfind(kWindowPrefix, 0) == 0) {
        bool open = false;
        for (const QCapturableWindow& window : QWindowCapture::capturableWindows())
            if (window.isValid() && WindowSourceId(window) == monitorId) { open = true; break; }
        if (!open)
            return Error::Make(Err::NotFound, "Video", "no open window has the id " + monitorId);
    }
    {
        std::lock_guard<std::mutex> lock(state_->mutex);
        state_->frames[monitorId] = State::Frame{};
        state_->active.insert(monitorId);
    }
    const std::weak_ptr<State> weak = state_;
    const bool queued = QMetaObject::invokeMethod(app, [weak, app, monitorId] {
        auto state = Promote(weak);
        if (!state || QCoreApplication::closingDown()) return;
        if (!state->screenController)
            state->screenController = new State::ScreenController(state, app);
        const auto started = state->screenController->Start(monitorId);
        if (!started.ok()) {
            // Start() normally publishes the detailed failure itself. Keep a
            // fallback for failures that occur before it can identify a screen.
            std::lock_guard<std::mutex> lock(state->mutex);
            auto it = state->frames.find(monitorId);
            if (it != state->frames.end() && it->second.failure.empty())
                it->second.failure = started.error().message;
            state->active.erase(monitorId);
        }
    }, Qt::QueuedConnection);
    if (!queued) {
        std::lock_guard<std::mutex> lock(state_->mutex);
        state_->frames.erase(monitorId);
        state_->active.erase(monitorId);
        return Error::Make(Err::InvalidState, "Video", "screen capture could not be queued");
    }
    return Ok();
}

Result<void> QtVideoDevices::StopScreenPreview(const std::string& monitorId)
{
    if (!state_) return Ok();
    {
        std::lock_guard<std::mutex> lock(state_->mutex);
        state_->active.erase(monitorId);
        state_->frames.erase(monitorId);
    }
    auto* app = qobject_cast<QGuiApplication*>(QCoreApplication::instance());
    if (!app || QCoreApplication::closingDown()) return Ok();
    const std::weak_ptr<State> weak = state_;
    if (!QMetaObject::invokeMethod(app, [weak, monitorId] {
            if (auto state = Promote(weak); state && state->screenController)
                state->screenController->Stop(monitorId);
        }, Qt::QueuedConnection))
        return Error::Make(Err::InvalidState, "Video", "screen capture stop could not be queued");
    return Ok();
}

std::vector<std::string> QtVideoDevices::ActivePreviews() const
{
    std::lock_guard<std::mutex> lock(state_->mutex);
    return {state_->active.begin(), state_->active.end()};
}

IVideo::SharedFrame QtVideoDevices::PreviewFrameShared(const std::string& deviceId)
{
    // A reference, taken under the lock — the 8 MB buffer itself is never copied here.
    std::unique_lock<std::mutex> lock(state_->mutex);
    const auto it = state_->frames.find(deviceId);
    if (it == state_->frames.end() || !it->second.rgba) {
        // Said in the log (at most every 5 s per run): "PAL tap gave no pixels" downstream cannot tell a tap that
        // is gone from one that is running as a pane (live off) or has not delivered yet.
        static std::atomic<int64_t> lastWarnMs{0};
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        int64_t last = lastWarnMs.load(std::memory_order_relaxed);
        if (nowMs - last > 5000 && lastWarnMs.compare_exchange_strong(last, nowMs)) {
            const std::string why = it == state_->frames.end()
                ? std::string("no entry (the tap is not running)")
                : "entry live=" + std::string(it->second.live ? "yes" : "no") + " seq=" + std::to_string(it->second.sequence)
                  + " active=" + (state_->active.count(deviceId) ? "yes" : "no")
                  + (it->second.failure.empty() ? std::string() : " failure=" + it->second.failure);
            lock.unlock();
            Logger::Instance().Info("preview pixels asked for '" + deviceId + "' and there are none: " + why, "Capture");
        }
        return {};
    }
    SharedFrame out;
    out.width = it->second.width;
    out.height = it->second.height;
    out.seq = it->second.sequence;
    out.rgba = it->second.rgba;
    return out;
}

IVideo::DecodedFrame QtVideoDevices::PreviewFramePixels(const std::string& deviceId)
{
    // The copy this contract promises happens OUTSIDE the lock: the capture worker publishes the next
    // frame under the same mutex, and copying 8 MB while holding it stalled the camera.
    const SharedFrame shared = PreviewFrameShared(deviceId);
    if (shared.empty()) return {};
    return {shared.width, shared.height, *shared.rgba, shared.seq};
}

uint64_t QtVideoDevices::PreviewFrameSeq(const std::string& deviceId)
{
    std::lock_guard<std::mutex> lock(state_->mutex);
    const auto it = state_->frames.find(deviceId);
    return it == state_->frames.end() ? 0 : it->second.sequence;
}

void QtVideoDevices::SetPreviewLive(const std::string& deviceId, bool live)
{
    {
        std::lock_guard<std::mutex> lock(state_->mutex);
        auto it = state_->frames.find(deviceId);
        if (it == state_->frames.end()) return;
        it->second.live = live;
        if (live) it->second.jpeg.clear();
        else {
            it->second.rgba.reset();
            it->second.width = it->second.height = 0;
        }
    }
    // A display or window capture follows the screen while on air and drops to a pane's rate otherwise.
    auto* app = qobject_cast<QGuiApplication*>(QCoreApplication::instance());
    if (!app || QCoreApplication::closingDown()) return;
    const std::weak_ptr<State> weak = state_;
    (void)QMetaObject::invokeMethod(app, [weak, deviceId, live] {
        if (auto state = Promote(weak); state && state->screenController)
            state->screenController->SetLive(deviceId, live);
    }, Qt::QueuedConnection);
}

std::vector<WindowInfo> QtVideoDevices::EnumerateWindows() const
{
    std::vector<WindowInfo> out;
    // A title can name a person ("Chat with Anna"), so the list is built only with the operator's grant: off
    // means the picker offers displays only, and no title is read at all (Settings > Privacy & Sensors).
    if (!SensorsPolicy::Instance().WindowTitles()) return out;
    if (!qobject_cast<QGuiApplication*>(QCoreApplication::instance())) return out;
    // This app's own windows are left out (capturing our own output would feed it back into itself). Their
    // handles are read on the interface thread, where the windows live; the listing itself may run anywhere.
    const std::unordered_set<std::string> own = OnGuiThreadOr([] {
        std::unordered_set<std::string> ids;
        for (QWindow* window : QGuiApplication::topLevelWindows())
            if (window && window->handle()) ids.insert(kWindowPrefix + std::to_string(window->winId()));
        return ids;
    }, std::unordered_set<std::string>{});
    for (const QCapturableWindow& window : QWindowCapture::capturableWindows()) {
        if (!window.isValid()) continue;
        WindowInfo info;
        info.id = WindowSourceId(window);
        info.title = window.description().trimmed().toStdString();
        if (info.id.empty() || info.title.empty() || own.contains(info.id)) continue;
        out.push_back(std::move(info));
    }
    std::sort(out.begin(), out.end(), [](const WindowInfo& a, const WindowInfo& b) { return a.title < b.title; });
    return out;
}

} // namespace bps::platform
