# `platform/` — the PAL and its backends

The engine never talks to the operating system. It asks these interfaces; the classes
behind them change per platform. `docs/platform/qt_first_platform.md` is the why,
this file is the map.

```
platform/
├── include/platform/         the interfaces — the only ossature the engine sees
│   ├── IFilesystem.hpp IPaths.hpp ILocale.hpp ILibrary.hpp IThreading.hpp ITimer.hpp
│   ├── IMonitor.hpp IVideo.hpp IAudio.hpp IInput.hpp ISocket.hpp INetwork.hpp
│   ├── IProcess.hpp IPower.hpp IClipboard.hpp IEnvironment.hpp IDialogs.hpp
│   ├── IPlatform.hpp PlatformAccessors.hpp PlatformAccessor.hpp PlatformServices.hpp
│   ├── qt/                   Qt-backed services (one implementation, every OS)
│   ├── windows/              Win32 device & display adapters
│   ├── linux/                Linux device & display adapters
│   ├── macos/                Apple frameworks + shared service composition
│   └── common/               Qt-free helpers (Timer, Socket)
├── qt/                       Qt services + QtMediaDevices camera discovery/preview
│                             (+ QtMonitor, the Windows display list — see below)
├── windows/                  Win32 adapters
├── linux/                    Linux adapters
├── macos/                    Apple framework adapters and platform composition
├── common/                   Timer.cpp, Socket.cpp (one BSD-socket class, Winsock behind #ifdef)
├── Platform.cpp              the only OS-specific symbol the core links
└── PlatformAccessor.cpp      lazily installs the default backend
```

## Who serves what

Generic OS services are **Qt, once, on every platform**:

| PAL | Backend | File |
|---|---|---|
| `IFilesystem` | `QtFilesystem` | `qt/QtFilesystem.cpp` |
| `IPaths` | `QtPaths` | `qt/QtPaths.cpp` |
| `ILocale` | `QtLocale` | `qt/QtLocale.cpp` |
| `ILibrary` | `QtLibrary` | `qt/QtLibrary.cpp` |
| `IThreading` (counts, ids) | `QtThreading` → native for naming/affinity/priority | `qt/QtThreading.cpp` |
| `ITimer` | `TimerImpl` (`std::chrono`, no event loop needed; `RequestFineTimers` = `timeBeginPeriod` on Windows) | `common/Timer.cpp` |

Device, display and desktop services use native adapters where Qt cannot satisfy the
PAL's threading, permission or real-time contracts. Linux and macOS use shared Qt
Multimedia audio capture/render, media decode taps and camera discovery/preview.
Linux/X11 also uses Qt Multimedia for targeted display capture; Wayland capture and
macOS screen capture remain unavailable.

| PAL | Windows | Linux | macOS |
|---|---|---|---|
| `IMonitor` | `qt/QtMonitor.cpp` (QScreen, keyed like the HDMI output windows by `qt/QtScreens.cpp`); no Windows code (old `\\.\DISPLAYn` names in saved rosters are rewritten once on load) | `qt/QtMonitor.cpp` (the QScreen connector key, e.g. `eDP-1`) | `qt/QtMonitor.cpp` (QScreen; was CoreGraphics display UUIDs, so a saved macOS display id changes once) |
| `IVideo` | `QtVideoDevices` (Qt Multimedia: cameras, displays and windows through `QScreenCapture` / `QWindowCapture`) | `QtVideoDevices`; camera and X11 screen preview | `QtVideoDevices`; camera preview, no screen capture |
| `IAudio` | `QtAudioDevices` (Qt Multimedia, as on macOS/Linux) | `QtAudioDevices` (Qt Multimedia capture, render, discovery) | `QtAudioDevices` (Qt Multimedia capture, render, discovery) |
| `IInput` | `qt/QtComposed.cpp` `QtInput` (`QInputDevice`) — the same class, no native lister, on every OS (no gamepads: a presentation app has no use for one) | same | same |
| `IPower` | `windows/WindowsPower.cpp` | `linux/LinuxPower.cpp` | IOKit power sources |
| `IClipboard` | `qt/QtClipboard.cpp` (QClipboard, GUI thread) | same | same |
| `IEnvironment` | `QtEnvironment` (OS, host, user, locale, time zone, cores) over `windows/WindowsEnvironment.cpp` (CPU, GPU, RAM, build) | `QtEnvironment` over `linux/LinuxEnvironment.cpp` (CPU, GPU, RAM, kernel build) | `QtEnvironment` over `MacOSEnvironment` (sysctl, uname) |
| `IDialogs` | `qt/QtDialogs.cpp`: the system's own picker through Qt's platform theme; when there is none, Qt's own drawn dialog (Qt Quick Dialogs, installed by `qml/services/DrawnDialogs.cpp`) | same (portal / GTK / KDE dialog, else Qt's drawn one; zenity is gone) | same (NSOpenPanel / NSAlert) |
| `IFrameSource` (stills, video posters, cover art) | `qt/QtFrameSource.cpp`; HEIC / AVIF / JPEG XR / RAW through the app's `qwicimage` plugin | `qt/QtFrameSource.cpp` | `qt/QtFrameSource.cpp` |
| `INotifications` | `QtNotifications` (the tray icon's message) — the same class, no fallback, on every OS | same (freedesktop notifications; notify-send is gone) | same (Notification Center) |
| `ISocket` | `common/Socket.cpp` (one BSD-socket class; Winsock spellings behind `#ifdef _WIN32`) — an engine I/O thread has no event loop, so not `QTcpSocket` | same | same |
| `INetwork` | `QtNetwork` (`QNetworkInterface` / `QNetworkInformation`; gateway and DNS are not read) with `windows/WindowsFirewall.cpp` as its `IFirewall` (the NDI rule: netsh + UAC) | `QtNetwork` with `linux/LinuxFirewall.cpp` (tells whether ufw / firewalld runs) | `QtNetwork` alone (no firewall adapter) |
| `IProcess` | `qt/QtProcess.cpp` (QProcess on one worker thread) | same | same |

`MacOSPlatform` composes the shared Qt services (displays, input, network, process, dialogs, notifications)
with Apple frameworks for threading, the battery and the CPU / RAM facts, and the shared socket. Qt Multimedia supplies microphone capture, program
and routed output rendering, decoded media audio taps, and camera preview. NDI
audio arrives through the PAL's push method. Output loopback metering and screen
capture remain unavailable on macOS and are not advertised.

## Adding a Qt service (the pattern to copy)

1. Put the class in `include/platform/qt/QtServices.hpp` (or its own header for
   anything as big as the filesystem), implementation in `qt/`.
2. Alias it in `include/platform/PlatformServices.hpp`.
3. Compose it in `windows/WindowsPlatform.hpp` / `linux/LinuxPlatform.hpp`; keep the
   native adapter member only where the Qt class delegates to it.
4. Delete the per-OS duplicates in the same change — a service has one owner.
5. Add it to `CMakeLists.txt` (`BPS_QT_PLATFORM_SOURCES` or the applicable platform source list) and to the contract suite in
   `tests/unit/tests_platform*.cpp`.
6. `tools/check_platform_boundary.mjs` must stay green: no OS or Qt header outside
   `platform/`, no OS header in `qml/`.

## House rules

* Qt classes here run on whatever thread calls the PAL, so they must not touch
  widgets, windows or `QScreen`. `QtMonitor` is the exception by construction: it
  reads `QScreen` only on the interface thread. It serves the display list on Windows and Linux
  (macOS keeps its native monitor class). A Linux display's id is its connector in ONE canonical form
  (`QtScreens.hpp`, `ConnectorName`), so a roster saved as `/sys` writes it ("card0-HDMI-A-1"), as the
  kernel does ("HDMI-A-1") or as X11/Wayland does ("HDMI-1") all mean the same display.
* `QtFilesystem` watches with a **250 ms fingerprint poll** on one thread of its own, and reports the watched
  path. A file's fingerprint is its write time; a DIRECTORY's is its listing folded into one number (each
  entry's name, size, write time and kind, from one `QDir::entryInfoList`), so a file rewritten inside a watched
  folder is reported on every OS — the folder's own timestamp does not move for that. A tick therefore costs one
  listing per watched folder, not one call per file, which is what makes 250 ms affordable. A vendor event
  backend (efsw) was tried and removed: it cost a 1.3 MB tree, and no shipped code path watches a folder by
  default (the library watch needs `cams.roots`, the config watch needs a config file). `QFileSystemWatcher` is
  still out: it needs an event loop on the calling thread, and the engine has none there.
* The Linux and macOS backends fill the sensors they cannot read alone through **hwinfo**
  (`third_party/hwinfo`, MIT, C++23): GPU engine load, and a battery the native read missed. It fills only a gap
  (`gpuPct` / `batteryPercent` still `-1`); a value the backend read stays. The CMake block falls back to
  `platform/sensors/HwinfoProbeStub.cpp` — a working build, no sensor — when the tree is absent, CMake is older
  than 3.22, or a compile test shows the compiler has no C++23 `<expected>` / `<format>` (GCC 13+, Clang 17+,
  Apple Clang 16+ pass). A plain configure says `hwinfo: off — <reason>`; `-DBPS_WITH_HWINFO=OFF` is the quiet
  way to ask for the stub, and `-DBPS_WITH_HWINFO=ON` on an unfit toolchain stops configure with that reason
  instead of dropping the sensor silently.
* Every service is thread-safe and returns `Result<T>`; callbacks fire outside locks.
