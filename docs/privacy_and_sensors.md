# Privacy & Sensors — design

Status: implemented, with one handoff. The settings keys (`privacy.*`), `SensorsPolicy`, the gates in the Windows,
Linux and macOS backends, `HwinfoProbe`, the window-title read and the health writer, and
`qml/screens/settings/PrivacyScreen.qml` are in the tree. `qml/Main.qml` is owned by another session, so its one
`case "privacy":` line is still to be added (the rail entry and the page exist).

The app reads hardware and device data to keep a show running. Most of it is machine load. Some of it is
about the operator: window titles, the clipboard, keys, the microphone, the camera. This screen puts every
read in one place, with one rule: **what the operator switches off, the app does not read.**

Deep sensor access (CPU temperature, fan speeds, EC registers) is **not offered**. It needs a kernel driver
or administrator rights, it can crash a machine, and antivirus software flags it. The screen says so, once,
in a "Not offered" block — instead of hiding the option.

## Where it lives

Settings has a rail (`qml/components/NavRail.qml`). This is a new section, **Privacy & Sensors**, key
`privacy`, second in the list, right after General:

```
General · Privacy & Sensors · Smart Config · Styles · Appearance & Actions · Audio & Video · Routing · Recording · Plugins
```

It is the second entry because it is about the app itself, not about a device or a show.

Two links point to it:

- Smart Config, next to the hardware gauges: a row **Sensors & permissions →**.
- Any gauge or status that shows **Not shared** opens this section with that row highlighted
  (for example the GPU dial in `SmartConfigScreen.qml`).

It is not a modal and has no "accept" button: every row is independent and applies at once.

## Layout

```
Privacy & Sensors
┌──────────────────────────────────────────────────────────────────────────────┐
│ WHAT THIS APP READS                                                          │
│ Nothing here leaves this computer. No account, no upload, no analytics.      │
├──────────────────────────────────────────────────────────────────────────────┤
│ Always on                                                                    │
│  ● Machine load            CPU, RAM, disk, threads      → adaptive quality   │
│  ● Displays                resolution, refresh, scale   → outputs, capture   │
│                                                                              │
│ You choose                                                                   │
│  GPU load and temperature  busy %, VRAM, °C        [ Allowed ▾ ]      ( on ) │
│  Vendor GPU driver data    NVML / Level Zero / ADLX [ Off ▾ ]        ( off ) │
│  Battery and power source  charge %, AC state       [ Allowed ▾ ]    ( on ) │
│  Window titles in pickers  titles of open windows   [ Allowed ▾ ]    ( on ) │
│  Clipboard images          images on the clipboard  [ Off ▾ ]        ( off ) │
│  Global keys and mouse     key presses, no text     [ Blocked by macOS ▾ ]──┐│
│  Microphone                when a mic is routed     [ Off ▾ ]        ( off ) ││
│  Camera                    when a camera is routed  [ Off ▾ ]        ( off ) ││
│  Problem report data       health.csv, crash dumps  [ Allowed ▾ ]    ( on ) ││
│                                                                             ││
│ Asked each time                                                              ││
│  Screen or window to capture   the picker asks when you pick                 ││
│  Inbound firewall rule         Windows: an administrator answers             ││
├──────────────────────────────────────────────────────────────────────────────┤
│ RIGHTS THIS APP CANNOT GIVE ITSELF                                           │
│  Screen Recording   Blocked by macOS      [ Open System Settings ]            │
│  Accessibility      Allowed                                             ✓     │
├──────────────────────────────────────────────────────────────────────────────┤
│ Not offered: CPU temperature, fan speeds, EC/SMC registers — they need a     │
│ kernel driver or administrator rights.                                       │
│                                    [ Problem report… ]  [ Reset these to defaults ]
└──────────────────────────────────────────────────────────────────────────────┘
```

Every row has: a name, **the exact data** in one line, **what uses it**, a state chip, and the toggle.
A row with a toggle on but no OS right shows the chip **Blocked by OS**, and the toggle stays off.

### State chips

| Chip | Meaning | What the row offers |
|---|---|---|
| Allowed | On, and every right it needs is granted | Toggle off |
| Off | The operator switched it off (the default for personal data) | Toggle on |
| Blocked by macOS / Windows / Linux | The OS refuses it, not the app | **Open System Settings** (or the command to run) |
| Needs administrator | Only an elevated action can allow it | **Ask for administrator** |
| Not available on this PC | No such hardware or no such API | Nothing, with the reason |

## What each toggle covers

### Always on — no toggle

These are not personal data, and no show can run without them. They are listed so they are not invisible.

| Data | Exactly what | Why it cannot be off |
|---|---|---|
| Machine load | CPU time counters, free RAM, free disk, thread count | Adaptive quality drops tiers on a slow machine; without it the app guesses |
| Displays | Resolution, refresh rate, scale, HDR flag, connector or model name | Outputs open on a display and capture names one |

### You choose

Defaults follow one rule: **machine counters on, anything about a person off.**

| Row | Key (group `privacy`) | Default | What it reads | What stops when off |
|---|---|---|---|---|
| GPU load and temperature | `privacy.gpuSensors` | **on** | GPU busy %, VRAM used, die temperature, clocks — from the OS only | GPU dial shows **Not shared**; adaptive tiers use VRAM size only |
| Vendor GPU driver data | `privacy.gpuVendorData` | **off** | The same fields, from NVML / Level Zero / ADLX when that driver is installed. It can wake a sleeping laptop GPU and takes ~100 ms the first time | Stays on OS counters (often less detail on Intel and AMD) |
| Battery and power source | `privacy.battery` | **on** | Charge %, charging, on battery | No battery dial, no "low battery" notice |
| Window titles in pickers | `privacy.windowTitles` | **on** | Titles of the open windows **while the picker is open only**. They are not stored, not logged, and not read at any other time | Only displays are offered as capture sources |
| Clipboard images | `privacy.clipboardImages` | **off** | Images on the clipboard when you paste | Paste takes text only |
| Global keys and mouse | `privacy.globalInput` | **off** | Key presses and pointer moves **to trigger shortcuts**. It never stores text or takes screenshots | Shortcuts work only when the app's window has focus |
| Microphone | `privacy.microphone` | **off** | Audio from a microphone, only while a mic input is routed | No mic can be routed; the row says why |
| Camera | `privacy.camera` | **off** | Frames from a camera, only while it is routed | No camera can be routed |
| Problem report data | `privacy.problemReports` | **on** | `logs/health.csv`, `logs/problems.log`, crash dumps — **local files** | The health counter stops; the export button still works on what is there |

"Off" means the app does not read the data. It does not mean "reads and hides it": the PAL field stays
unknown (`-1`) and the reader returns before it touches the device. The UI then shows **Not shared**,
never `0 %`, so a switched-off gauge cannot be mistaken for an idle machine.

The two GPU rows map to one call: `GpuQuery` (OS only) when `privacy.gpuVendorData` is off, the default
query when it is on. The battery row also gates the "low battery" notice, which today reads `/sys`,
`GetSystemPowerStatus` and IOKit.

### Asked each time — no toggle

| Action | Who asks |
|---|---|
| Which screen or window to capture | The picker. On Wayland the desktop's own portal asks and the compositor decides — the app never picks a display silently |
| An inbound firewall rule (NDI receive, stream receiver) | Windows asks for an administrator (UAC). The app may ask once per install and must not retry on its own |

## Rights the app cannot give itself

The app can **ask**; the operator or an administrator **grants**. The screen never pretends otherwise.

### Windows

| Right | Who grants it | Where | What the app shows when it is missing |
|---|---|---|---|
| Inbound firewall rule | An administrator (UAC) | Windows Security → Firewall → Allow an app, or the elevated prompt the app raises | **Needs administrator** + the button that raises the prompt once |
| Microphone for desktop apps | The operator, machine-wide | Settings → Privacy & security → Microphone → *Let desktop apps access your microphone* | **Blocked by Windows**, with the page opened by `ms-settings:privacy-microphone` |
| Camera for desktop apps | The operator, machine-wide | Same page, Camera | Same, `ms-settings:privacy-camera` |

Windows has no per-app consent dialog for camera and microphone in a Win32 program. The switch in Settings
is the only control, and the app cannot flip it.

### macOS

| Right | Who grants it | Where | Notes |
|---|---|---|---|
| Screen Recording | The operator | System Settings → Privacy & Security → Screen Recording | Takes effect after the app is relaunched: the row says "restart to apply" |
| Microphone | The operator, on the first request | The system dialog, then the Microphone page | The first read must treat "not decided yet" as blocked, not as allowed |
| Camera | The operator, on the first request | The system dialog, then the Camera page | Same |
| Local Network | The operator | The system dialog on the first NDI or stream use (macOS 15 and later) | Without it, NDI discovery finds no one |

The app cannot add itself to any of these lists. It can open the pane and it must handle "blocked" as a
normal state, not as an error to retry.

### Linux

| Right | Who grants it | How | Consequence |
|---|---|---|---|
| Screen capture on Wayland | The desktop's portal | The picker the portal shows | The app cannot name a display; it captures what the operator picks |
| Camera and microphone devices | The administrator | The `video` and `audio` groups, or the portal | Without it, the device does not open |
| Intel GPU counters | The administrator | `perf_event_paranoid` of 2 or less, or `CAP_PERFMON` | Without it, Intel GPU load stays unknown |
| CPU package power | root | RAPL counters are root-only since kernel 5.10 | **Not offered**; the row says "needs root" |
| Firewall rule | root | `nft`/`ufw` through polkit | Without it, the inbound port stays closed |

### Not offered at all

| Data | Why not |
|---|---|
| CPU temperature, fan speeds, voltages | Need a kernel driver (WinRing0, PawnIO, MSR access). Antivirus flags it, a bug can stop the machine, and it is a permanent admin hole |
| EC / SMC registers | Same, plus they differ per laptop model |
| Installed RAM module details on Linux | Needs root for SMBIOS; the total is enough for adaptive quality |
| Anything that leaves the machine | No analytics, no account, no upload. The problem report is a file the operator exports by hand |

## Behaviour rules

1. **Off means not read.** The gate sits where the read happens (the platform backend), not in the UI.
2. **No silent fallback.** A blocked right never falls back to another way of reading the same data.
3. **Apply at once.** A toggle changes behaviour on the next sample, with no restart. The only exception is
   macOS Screen Recording, which needs a relaunch; the row says so.
4. **Not shared, not zero.** A gauge with no data says **Not shared**.
5. **One startup line.** `privacy: gpu=on vendor=off battery=on mic=off camera=off input=off clipboard=off`
   is logged once. Values are never logged.
6. **Ask on the first route, in setup.** Microphone and camera are off by default. The first route that needs
   one shows a prompt with **Allow** and **Not now**; the answer sets the key and is remembered for every show.
   A route made while the show is on air never opens a dialog: the app refuses the device and shows a notice
   ("Microphone is off. Allow it in Settings → Privacy & Sensors"). No dialog can block a take.
7. **Reset is local.** "Reset these to defaults" changes only the `privacy.*` keys.

## Settings keys

All keys are declared in `AppSettings.cpp` (the settings-key guard fails the build on a key QML uses but the
engine does not know). One group, `privacy`:

| Key | Type | Default |
|---|---|---|
| `privacy.gpuSensors` | Bool | true |
| `privacy.gpuVendorData` | Bool | false |
| `privacy.battery` | Bool | true |
| `privacy.windowTitles` | Bool | true |
| `privacy.clipboardImages` | Bool | false |
| `privacy.globalInput` | Bool | false |
| `privacy.microphone` | Bool | false |
| `privacy.camera` | Bool | false |
| `privacy.problemReports` | Bool | true |

## What the engine needs (when this is built)

Small, because the reading code already exists:

1. `SensorsPolicy` — reads the eight keys once at boot and on a change; a `privacy.*` write publishes an
   event. No new thread.
2. Each backend checks the policy **before** the read it gates:
   - `LinuxPlatform::Sample`, `MacOSPlatform::Sample`, `WindowsPlatform::Sample`: battery, GPU counters.
   - `HwinfoProbe::Fill`: takes the policy (or is not called) so `GpuQuery::os_only()` is used when vendor
     data is off.
   - `QtMediaDevices`: microphone and camera open only with consent; the clipboard image path and the
     global input path check their own row.
   - `PhysicalDisplayProvider`/`QtVideoDevices::EnumerateWindows`: empty window list when
     `privacy.windowTitles` is off.
3. `FieldReportService` stops writing `health.csv` and crash dumps when `privacy.problemReports` is off.
4. The screen itself is one QML page, `qml/screens/settings/PrivacyScreen.qml`, in the `NavRail` list and the
   `Main.qml` section switch — the same shape as `GeneralScreen`. `Main.qml` is owned by another session.

## Decisions

The two questions this design left open are now settled. Both follow the same idea: read as late and as little
as the feature needs, and never surprise the operator during a service.

### 1. Window titles: on by default

`privacy.windowTitles` is **on**.

A window title can name a person ("Chat with Anna — Slack"). So the read is bounded: the app reads titles
**only while the capture picker is open**, then drops them. They are not stored, not written to the log, not
kept in a recent list, and not read in the background. The row says this.

The alternative — off by default — would leave Window Capture empty until the operator finds this page, and an
empty picker looks broken, not private. The bound is what makes the default safe.

### 2. Microphone and camera: prompt on the first route

The prompt comes **on the first route that needs the device**, not at show start.

- The operator needs the device as soon as it is routed, to check levels and see the preview. That happens in
  setup, before the service.
- A prompt at show start would arrive at go-live — the worst moment to stop and answer a dialog — and it could
  block a take.
- The first route is also the first time the app touches the device, which is what the consent is about.

Two limits make this safe:

1. The answer is global and remembered. The prompt appears once, not once per show.
2. A route made **while the show is on air** never opens a dialog. The app refuses the device and shows a
   notice that says where to allow it. The operator can fix it in Settings without the take being blocked.

If the operator picks **Not now**, the row stays off and the notice explains that the output has no sound (or
no picture) until it is allowed.
