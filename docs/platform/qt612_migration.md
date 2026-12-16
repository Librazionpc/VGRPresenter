# Moving to Qt 6.12 LTS, and replacing the Windows-only code with Qt

Written 2026-12-11. Goal: one code path on Windows, macOS and Linux, with native code only where Qt has no
answer. Companion to `qt_first_platform.md` (what is already Qt) and `src/PresentationEngine/platform/README.md`.

## 1. Which Qt

| | |
|---|---|
| We build with | **Qt 6.12.1** (`find_package(Qt6 6.12 …)`), MinGW, `C:/Qt/6.12.1/mingw_64` |
| 6.11 series | Not LTS. Its last patch, **6.11.3**, came out at the end of October 2026; no more fixes after that |
| Newest | **Qt 6.12 LTS**, released 30 Sep 2026. **6.12.1** (24 Nov 2026) is the current patch, with 500+ fixes. 6.12.2 is planned for January 2027 |
| Support | 6.12 gets **5 years** of maintenance and security fixes. Qt now ships an LTS every 2 years |
| Recommendation | Move to **6.12.1** (then 6.12.x patches). It is the version a shipped presenter app should sit on for years |

**This machine today:** CMake 3.30.5 (6.12 needs 3.25+, so it is fine), Qt's MinGW 13.1 in `C:/Qt/Tools`, MSYS2 g++ 15.2.

**Check before installing:** the release notes do not state which MinGW version 6.12 ships with, or the
lowest Windows/macOS versions it supports. Read both in the Qt Maintenance Tool / `doc.qt.io/qt-6.12/supported-platforms.html`
first. C: has ~3 GB free, and a Qt 6.12 kit with Multimedia is several GB, so install it on another drive
or free space first.

### What 6.11 and 6.12 add that matters to us

**Multimedia (sound, cameras, capture, recording)**
- 6.11: `QAudioSink` / `QAudioSource` can be started with a **callback** (`start(callback)`) that runs on
  the audio thread for real-time work. This is the piece that lets Qt replace hand-made low-latency
  WASAPI code.
- 6.12: `QAudioSink` / `QAudioSource` **`setNativePeriodFrameCount()`**: choose the device's buffer period
  (smaller = lower latency).
- 6.12: `QScreenCapture` / `QWindowCapture` gained **`maximumFrameRate`**. We can cap a captured screen at 30 fps
  instead of the refresh rate.
- 6.12: `QMediaCaptureSession::setNativeVideoSource()` + `GStreamerVideoSource`: feed a custom GStreamer
  pipeline into a capture session (Linux).
- 6.12: `QMediaMetaData::ThumbnailImage` is deprecated, so use `CoverArtImage` (we read cover art for audio posters
  in `QtFrameSource`).
- Already there since 6.5–6.8 and already used by us: `QMediaRecorder` + `QVideoFrameInput` /
  `QAudioBufferInput` (recording), `QMediaDevices` (device lists and hot-plug), `QCamera`,
  `QScreenCapture` (6.5), `QWindowCapture` (6.6), `QVideoSink`, `QMediaPlayer`. Screen and window capture
  need the FFmpeg backend, which is the default on Windows, macOS and Linux.

**Graphics**
- 6.12 QRhi: indirect drawing, `ShaderDrawParameters`, better Vulkan device-loss reports. On Windows,
  the shader disk cache is turned back on for current Intel drivers. We saw the Intel shader compiler in our
  memory profile, so this should help.
- 6.11/6.12 **Qt Canvas Painter** (supported in 6.12): a GPU 2D painter for Qt Quick and QRhi targets.
  `Canvas2D` (QML) is still a preview.
- Windows: each screen's colour space is read from its ICC profile; DirectWrite picks antialiasing per
  font size; refresh-rate changes are handled better (6.11).
- macOS: `QScreen::grabWindow()` uses ScreenCaptureKit (asks permission the first time).

**Core / QML / Controls**
- 6.12: a QML component created with a **missing `required property` is now an ERROR**, not a half-made
  object. **This can break our QML on upgrade**: run every self-test after moving.
- 6.12: `QtQuick.Controls.Native` style; `string.arg()` with several arguments; `Qt.escapeHtml()`;
  `Color` singleton; `AnimatedImage.loops`; `SortFilterProxyModel` filters (range / regexp / all-of /
  any-of); faster date/time parsing; `QSaveFile` applies permissions on commit.
- 6.11: **Qt TaskTree** (preview): declarative chains of async tasks. A possible later replacement for some
  of our `EngineWorker` chains, not part of this migration.
- 6.11/6.12: on Windows, `qt_add_executable()` makes the app manifest (Windows 10/11, long paths, UAC
  level) for us.

**Network**
- 6.11: per-request TCP keep-alive; `QNetworkAccessManager` now closes idle connections after 2 minutes.
- 6.12: TLS exporters (`QSslKeyingMaterial`), `QHostInfo::clearCache()`, OpenSSL 4 support.

**Build**
- CMake **3.25+** is required to use 6.12.

Sources: [What's new in Qt 6.12](https://doc.qt.io/qt-6/whatsnew612.html) ·
[Qt 6.12 LTS released](https://www.qt.io/blog/qt-6.12-released) ·
[Qt 6.12.1 released](https://www.qt.io/blog/qt-6.12.1-released) ·
[What's new in Qt 6.11](https://doc.qt.io/qt-6/whatsnew611.html) ·
[Qt latest releases](https://qt.io/qt-framework/latest-releases) ·
[Qt 6.11.3 released](https://www.qt.io/blog/qt-6.11.3-released) ·
[QScreenCapture](https://doc.qt.io/qt-6/qscreencapture.html) ·
[QWindowCapture (6.12)](https://doc.qt.io/qt-6.12/qwindowcapture.html)

## 2. What was Windows-only — status after the migration

About **5,500 lines** of code reached Windows directly when this was counted (2026-12-11). The Status
column records where each one ended up.

| Where | Lines | What it does (Windows API) | Qt replacement | Already done on Linux/macOS? | Status |
|---|---|---|---|---|---|
| `platform/windows/WindowsVideo.cpp` | 1602 | Camera list + preview (Media Foundation `IMFSourceReader`), screen and window preview (GDI `BitBlt` / `PrintWindow`, `EnumWindows`) | `QMediaDevices::videoInputs` + `QCamera`; `QScreenCapture` / `QWindowCapture` (+ 6.12 `maximumFrameRate`), all into a `QVideoSink` | **Yes**: `QtMediaDevices.cpp` already serves both | **Done** — file deleted; `QtVideoDevices` serves every OS |
| `modules/rendering/D3D11Backend.cpp` | 1229 | The GPU renderer on Direct3D 11 | `QtRhiBackend.cpp` (QRhi, D3D11/12, Metal, Vulkan, GL), a command-for-command port | **Yes**: the default elsewhere; `"rhi"` already runs on Windows for testing | **Done** — file deleted; QRhi is the GPU backend on every OS |
| `modules/media/WindowsFrameSource.cpp` | 373 | Pictures, video posters and thumbnails (Media Foundation, WIC) | `QtFrameSource.cpp` (`QImageReader`, `QMediaPlayer` + `QVideoSink`) | **Yes**: one `#ifdef` in `FrameSource.cpp` picks it | **Done** — file deleted; `QtFrameSource` on every OS |
| `qml/services/imageformats/wicimage.cpp` | 187 | Extra picture formats through WIC (HEIC etc.) | Qt Image Formats plug-in (`qtimageformats`: WebP, TIFF, HEIF where the OS has it) | No | **Kept** — the app's own image plug-in for formats only Windows codecs know |
| `platform/windows/WindowsPlatform.cpp` | 483 | Process / system CPU, GPU load (`Pdh*`), network bytes (`GetIfTable2`), window rectangles | No Qt API for CPU/GPU counters. Keep a small native piece per OS behind `IPlatform::SampleProcess` | Linux has its own | **Kept** — OS counters and the covered-window check |
| `platform/windows/WindowsMonitor.cpp` | 95 | List displays, names, modes | `QScreen` (`QtMonitor.cpp`) | Linux native | **Done** — file deleted; `QtMonitor` is the Windows display list, in the build on every OS |
| `platform/windows/WindowsDialogs.cpp` | 153 | File open/save (`IFileDialog`) | `QtDialogs.cpp` (Qt's platform theme, which shows the same native Windows dialog) | **Yes** on Linux | **Done** — file deleted; `QtDialogs` on every OS |
| `platform/windows/WindowsNotifications.cpp` | 72 | Toast by starting PowerShell | `QtComposed` already answers via the tray icon | Yes | **Done** — file deleted; `QtNotifications` alone |
| `platform/windows/WindowsInput.cpp` | 80 | Raw-input device list | `QInputDevice` (in `QtComposed`); native only for gamepads | Yes | **Done** — file deleted; `QtInput` alone |
| `platform/windows/WindowsEnvironment.cpp` | 105 | OS, user, locale, CPU model (registry) | `QSysInfo`, `QLocale`, `QTimeZone` (in `QtComposed`); native for CPU model / RAM | Yes | **Partly kept** — Qt answers OS/host/user/locale/time zone; native keeps build id, CPU model, GPU and RAM |
| `platform/windows/WindowsNetwork.cpp` | 269 | Adapters, gateway, DNS, firewall (runs `netsh`) | `QNetworkInterface`, `QNetworkInformation` (in `QtComposed`); native for gateway / DNS / firewall | Yes | **Done** — file deleted; `QtNetwork` alone on every OS (gateway and DNS servers are not read: nothing used them). The NDI firewall rule is `WindowsFirewall.cpp`, handed to `QtNetwork` as its `IFirewall` |
| `platform/windows/WindowsSocket.cpp` | 203 | WinSock sockets for engine threads | Not `QTcpSocket` (it needs an event loop per thread). The POSIX twin `common/PosixSocket.cpp` was the same BSD-socket code | Same split | **Done** — both deleted; one `common/Socket.cpp` on every OS, the Winsock spellings behind `#ifdef _WIN32` |
| `platform/windows/WindowsProcess.cpp` | 125 | Start / wait for processes | `QProcess` with `waitForFinished(timeout)` works without an event loop | Same split | **Done** — `WindowsProcess` and `PosixProcess` both deleted; one `QtProcess` on every OS |
| `platform/windows/WindowsThreading.cpp` | 109 | Thread name / priority / CPU pinning | `QThread::setPriority` (own threads only), `QThread::setObjectName` (names only Qt threads). Keep native for pinning | Same split | **Kept** — naming, priority and affinity have no Qt API |
| `platform/windows/WindowsPower.cpp` / `WindowsGpu.cpp` | 64 | Battery; GPU name (DXGI) | No Qt API. Keep, tiny | Same | **Kept, smaller** — battery, the VRAM (the adaptive runtime's tiers read it) and the list of every adapter (the encoder check). The GPU NAME is Qt's on every OS now: the main window's `QRhiDriverInfo::deviceName`, published by `QtEnvironment::SetRendererGpuName` once its scene graph is up (DXGI's strongest adapter only until then, or with Qt Quick's software backend). `WindowsGpu.cpp` itself is gone: the one DXGI read is `win::HardwareAdapters()` in `WinUtil.hpp`, shared with the screen-capture backend choice |
| `core/task_scheduler/TaskScheduler.cpp` | 3 sites | `timeBeginPeriod(1)` (1 ms timers) | `Qt::PreciseTimer` covers Qt timers. Keep for `std::` sleeps, behind the PAL | — | **Done** — behind the PAL: `ITimer::RequestFineTimers` (`platform/common/Timer.cpp`, a no-op off Windows), asked by the kernel when it installs the platform and released beside `TaskScheduler.Shutdown()`; the core has no OS header left |
| `qml/services/CrashHandler.cpp` | big | Minidumps (`MiniDumpWriteDump`), stack walk | No Qt API. Keep: each OS needs its own crash handler | Same record on every OS | **Kept, at parity** — Linux / macOS now write what Windows writes: the fault (signal, address, module), the traced call in flight, raw then named frames (an alternate signal stack catches a stack overflow), the OS core file in place of the minidump (only with problem-report data on, as the `.dmp`), a stack for an uncaught exception, and on a hang the interface thread's own stack plus every thread through `gdb` (Linux) / `lldb` (macOS). The opt-in live profiler (`BPS_LIVE_PROFILE`) runs everywhere. Debugger captures leave argument values out and start with a marker; Export report includes only marked ones |
| `src/main.cpp` | 19 sites | Splash window, one-copy-only mutex, bring the running copy forward, discrete-GPU hint, **GDI font registration**, virtual-desktop placement | One-copy-only: `QLocalServer` / `QLockFile`. Splash: a QML window. GPU hint must stay (exported symbols). **GDI fonts:** the renderer now draws text with Qt (`TextEngine.cpp`), so it was deleted in wave 2 | Mostly no | **Done as far as Qt can go** — GDI font registration deleted (all text is Qt's). What stays is native ON PURPOSE: the named mutex (a `QLockFile` was tried and judged a RUNNING copy's lock stale, so a second copy started; Windows frees a mutex the instant its process dies), the splash (a Win32 window on its OWN thread so it keeps animating while the GUI thread is busy booting — a Qt window can only live on the GUI thread, so a QML splash would freeze), the launch virtual desktop and the focus-less open (no Qt API), and the GPU hint (exported symbols). Linux / macOS already use `QLockFile` + `QLocalServer` and have no splash |
| `qml/services/SettingsService.cpp` | 2 sites | Launch at login (registry), "show in Explorer" | Already split per OS; fine as is | Yes | **Kept** |
| `src/SelfTestDriver.cpp`, `src/HeapProfile.cpp` | test tools | Real mouse / heap patching | Test-only; leave | — | **Kept** — test tools |
| **Audio** (`QtAudio.cpp`) | — | Already Qt Multimedia on all three OSes. **The other session** is moving the last Windows-special audio onto Qt | 6.11 callback start + 6.12 period size are the tools for low latency | Yes | **Done** — `WindowsAudio.cpp` deleted; `QtAudio` on every OS |

## 3. The plan, in waves (each one small enough to test with our self-tests)

### Status (2026-12-11)

* **Wave 0 — done.** Built on Qt 6.12.1 with MSYS2 g++ 15.2; `bps_unit_tests` 10,250 checks, 0 failures.
* **Wave 1 — code done; the build + self-tests are run by the streaming session.**
  * `CMakeLists.txt`: `platform_qt_media` (QtMediaDevices, QtFrameSource, QtRecordingContainer, QtDialogs,
    QtAudio) is built on every OS; `WindowsVideo`, `WindowsDialogs` and `WindowsFrameSource` are deleted
    (2,193 lines; they remain in git history); engine_core no longer links Media Foundation, WIC, GDI+,
    WinRT or cfgmgr32.
  * `QtVideoDevices` gained what the Windows adapter did and Qt's did not: window capture (`QWindowCapture`,
    ids `win:<hwnd>`, the app's own windows left out), opening a camera by NAME when its id changed,
    refusing NDI virtual cameras, and 6.12's `setMaximumFrameRate` (15 fps in a pane, 60 on air). The live
    frame copy moved out of the tap mutex the interface thread reads.
  * Pictures: `qwicimage` now carries every format only Windows' codecs know (HEIC/HEIF, AVIF, TIFF and
    TIFF-based RAW, JPEG XR, DDS, CR3, RAF, ORF, RW2) with the EXIF rotation, so `QtFrameSource` reads them
    through `QImageReader`.
  * GPU: `"gpu"` / `"auto"` / `"rhi"` are the QRhi backend on Windows too, and the hand-written D3D11
    backend is deleted (`d3d11-by-name` removed). Gate: `BPS_TEST_GUI=1 bps_unit_tests rhi-backend` on Windows.
  * New probe: `VGR_CAPTURE_TEST` / `tools/selftest/run_capture_test.sh` (a display and a window as the live
    input; `own=0`).
* **Wave 2 — done in code.** GDI font registration removed from `main.cpp` (all text is Qt's).
  Notifications and input are Qt alone on Windows (`QtNotifications` / `QtInput` with no native class;
  `WindowsNotifications` and `WindowsInput` deleted — nothing in the app read gamepads).
  `WindowsEnvironment` keeps only the build id, CPU model, GPU and RAM.
  **Displays: one list for the whole app.** The HDMI output roster's naming rule moved out of
  `OutputListModel` into `platform/qt/QtScreens` (model name, + serial or desktop place for identical
  twins), and `QtMonitor` — the engine's display list on Windows now — uses the same keys, as does display
  capture (`QtVideoDevices` finds a display by that key). So an output window's display, the capture list and
  the engine's hot-plug events name one display one way. The roster shows the model name ("DELL P2422H");
  rows saved under the old `\\.\DISPLAY1` names are rewritten on load (below). Self-test:
  `VGR_TWIN_SCREENS=1` for identical displays.
  **D3D11 renderer and the Win32 display list deleted.** `D3D11Backend.cpp` (1,229 lines) is gone and the
  engine no longer links d3d11 / d3dcompiler: every GPU request ("gpu", "auto", "rhi", and an old config's
  "directx11") is the QRhi backend, else the software rasterizer. `WindowsMonitor` is gone: displays are
  QtMonitor alone, and a display-capture row saved as "\\.\DISPLAY1" is rewritten to the display's own name
  when `session.videoRoster` loads (`qtscreens::FindByWindowsDeviceName`, a few lines of Win32 in QtScreens.cpp;
  a display that is unplugged then is rewritten on a later launch). Unit tests renamed: `gpu-backend` (also
  runs "directx11"), `gpu-stage-frame`; `d3d11-by-name` removed.
  **Processes and network.** `QtProcess` (QProcess, every QProcess on one `QtThread` worker) replaced
  `WindowsProcess` AND its POSIX twin `PosixProcess` on all three OSes. `WindowsNetwork` is deleted:
  `QtNetwork` answers alone (the gateway and DNS servers were never read by the app, so they are no longer
  looked up), and the one thing Qt cannot do — the NDI firewall rule — is a new PAL piece, `IFirewall`
  (`INetwork.hpp`): `WindowsFirewall.cpp` (`netsh` through `QProcess`, UAC for the add) on Windows,
  `LinuxFirewall.cpp` (says whether ufw / firewalld runs) on Linux, none on macOS.
  **Sockets: one file.** `WindowsSocket` and `PosixSocket` were the same BSD-socket code twice; they are
  `common/Socket.cpp` now (`BsdSocket` / `BsdListener` / `SocketFactory`), with Winsock's spellings —
  `SOCKET`, `closesocket`, `WSAPoll`, `WSAGetLastError`, the `WSAStartup` reference count — in one block
  behind `#ifdef _WIN32`. Still not `QTcpSocket`: the engine's I/O threads have no event loop.
  About 3,000 lines of Windows-only code are gone in waves 1–2. `QtProcess`, `QtScreens`, `QtMonitor` and
  `Socket.cpp` are in `CMakeLists.txt` on every OS.
  Decided to KEEP: the named-mutex single instance (a `QLockFile` judged a running copy stale;
  `QLocalServer` already raises the running copy on every OS).
* **Wave 3 — unchanged by design** (the OS facts below).
* **Wave 4 — code done: Linux and macOS onto the shared Qt classes.** Linux displays are `QtMonitor`
  (the old sysfs + DRM `LinuxMonitor`, 284 lines, is deleted; the id is the connector, `eDP-1`).
  macOS file pickers and alerts are `QtDialogs` (NSOpenPanel / NSAlert through Qt's platform theme) and
  its notifications are `QtNotifications`; `MacOSDialogs` and `MacOSNotifications` are deleted.
  **Then the last natives went too** (they only covered gaps nothing in the app reads): the macOS display
  list is `QtMonitor` (a saved macOS display id changes once, from a CoreGraphics UUID to the Qt key),
  macOS input and `LinuxInput` are `QtInput` alone (gamepads are not listed; nothing read one),
  `MacOSNetwork` and `LinuxNetwork` are `QtNetwork`, and the Linux zenity dialog (`LinuxDialogs`), the
  `notify-send` notification (`LinuxNotifications`), `LinuxExec` and `LinuxVideo.hpp` are deleted. So
  `QtInput` and `QtNotifications` take no native fallback any more. `LinuxEnvironment` and
  `MacOSEnvironment` keep only what Qt cannot say (CPU model, GPU, RAM, kernel build). In zenity's place,
  a desktop with no native dialog gets Qt's own DRAWN one (Qt Quick Dialogs; `DrawnDialogs` installs it into
  `QtDialogs`, and the Import screen's picker moved from `Qt.labs.platform` to `QtQuick.Dialogs`), the same on
  every OS with nothing to install. Gamepads were dropped altogether (a presentation app has no use for one).
  Per-OS code left on Linux / macOS: threading (names, priority, affinity), the battery, those environment
  facts, the live counters in `Sample()` and the Linux firewall check. Power stays native on purpose
  (hwinfo is optional and slower; it only fills gaps).
  Not built or run on Linux/macOS here: `platform-ci.yml` compiles all three and runs the contract tests.

**Wave 0: upgrade to Qt 6.12.1 with no code changes.**
Install the kit, point `CMAKE_PREFIX_PATH` / `QT_BIN` (`tools/dev_cycle.sh`) at it, and raise `find_package(Qt6 6.12 …)`.
Fix what breaks: required-property errors in QML, the `ThumbnailImage` deprecation. Then run the
full self-test set (`tools/selftest/run_all_tests.sh`), `run_scroll_frames.sh` (NDI), the recording test
(`platform / qt-recording`), and a soak. Re-check the recording-format quirk noted in `qt_first_platform.md`
(no format hint on `QVideoFrameInput`), because it was measured on 6.11.

**Wave 1: switch on what is already written (lowest risk, biggest cut).**
1. `FrameSource.cpp`: use `QtFrameSource` on Windows too; delete `WindowsFrameSource.cpp`. Check:
   Media-pane thumbnails, video posters, JPEG/WebP backgrounds.
2. `IVideo` on Windows → `QtMediaDevices` (as Linux/macOS); delete `WindowsVideo.cpp`. Check: camera
   take, screen take, window take, preview latency, and **CPU on a 4-core soak**. Media Foundation was kept
   "for latency", so measure it before deleting it. Use 6.12 `maximumFrameRate` to cap capture at 30.
3. GPU: run `bps_unit_tests rhi-backend` on Windows; if clean, make `"gpu"` = QRhi on Windows
   (one branch in `RenderEngine::SelectBackend`), keep D3D11 one release as a fallback, then delete it.
4. Dialogs: `QtDialogs` on Windows; delete `WindowsDialogs.cpp`.

**Wave 2: small services.** Build `QtMonitor` (the `QScreen` list) for Windows HDMI outputs, keeping only the
display-config ID native. Delete the PowerShell toast, the raw-input list and the registry environment
reads that `QtComposed` already answers. Swap the one-copy-only mutex in `main.cpp` for
`QLocalServer`, which also tells the running copy to come forward on every OS. Check whether the GDI font
registration is still used, and delete it if not.

**Wave 3: what stays native, kept small and named.** CPU / GPU counters, battery, VRAM, CPU pinning,
crash dumps, the discrete-GPU hint, `timeBeginPeriod`. These are OS facts Qt does not expose. Each lives
in `platform/<os>/` behind the PAL and is listed in `qt_first_platform.md`.

**Optional, later:** sockets and processes in the engine onto `QTcpSocket` / `QProcess`, by giving the
engine's I/O threads an event loop. This is real work for little gain: the POSIX/WinSock twins are already small.

### What this buys
- About **3,800 of the ~5,500 Windows-only lines go away** (video 1602, D3D11 1229, frame source 373,
  WIC 187, dialogs 153, plus the small services). The remaining ~1,700 are OS facts Qt does not offer.
- Cameras, screens, pictures and the GPU renderer run the **same code on all three OSes**, so a bug fixed on
  Windows is fixed on Mac and Linux too.
- 5 years of security fixes from the LTS.

### Risks to measure, not assume
- **Capture latency and CPU** (Qt Multimedia vs Media Foundation / GDI) on the low-end soak
  (`LOWEND_CORES=2 LOWEND_WS_MB=700`).
- **QRhi vs D3D11 frame cost** on the Intel + NVIDIA laptops, compared with `[gpu] frame match` and the soak's step p95.
- **QML errors from the 6.12 required-property rule**. The self-tests and `dev_cycle.sh`'s QML-error check catch them.
- **MinGW / CMake versions** the 6.12 kit needs (not stated in the release notes).
