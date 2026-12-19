import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Audio mix, bus lights and meters, the search locks and marks, the layout probe: state and helpers.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestBusAndSpeakers, before SelfTestShowAndLive): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestBusAndSpeakers {
    id: selftest

    // ids other files use
    property alias selfTestBusLight: selfTestBusLight

    // ---- Per-source mix on the Edit bus and Edit Speakers cards (VGR_MIX_TEST=1, with VGR_SELFTEST) --------
    // Opens both cards on the machine's own routing, picks a source, sets a side and a delay, photographs each
    // (mix_*.png) and CANCELS, so nothing is left changed. Look for "[SELFTEST-MIX]".
    property int mixStep: 0
    function mixLog(what) {
        console.log("[SELFTEST-MIX] " + what + " loaded=" + MixService.loaded + " sources="
                    + MixService.sources.map((s) => s.name + "(" + s.kind + " L=" + s.left + " R=" + s.right
                                              + " " + s.delayMs + "ms " + Math.round(s.level) + "%)").join(", "))
    }
    function mixCancelTop() {
        Hotkeys.cancel()   // Esc: the card on top closes
    }
    function mixAdvance() {
        const step = selftest.mixStep++
        if (step === 0) {
            window.openSettings("av")
        } else if (step === 1) {
            const screen = SelfTest.findItem("audioVideoScreen")
            let bus = -1, most = -1
            for (let b = 0; b < BusListModel.rowCount(); ++b) {
                const info = BusListModel.getBus(b)
                // (a bus with a microphone on it first: its source has channels to show)
                const n = info.routedAudioInputs.length * 10 + info.routedVideoSources.length
                if (n > most) { most = n; bus = b }
            }
            console.log("[SELFTEST-MIX] screen=" + (screen !== null) + " bus=" + bus + " routed=" + most)
            SelfTest.grabWindow("", "mix_board.png")
            if (screen && bus >= 0)
                screen.openEditBus(bus)
        } else if (step === 2) {
            selftest.mixLog("bus")
            SelfTest.grabWindow("", "mix_bus.png")
            SelfTest.clickItem("selfTestMixRow_0")
        } else if (step === 3) {
            SelfTest.grabWindow("", "mix_bus_source.png")
            const search = SelfTest.findItem("selfTestHeaderSearch")
            console.log("[SELFTEST-MIX] tool row in Settings shown=" + (search !== null && search.visible))
            SelfTest.clickItem("selfTestMixSide_0_0")
            if (MixService.sources.length > 0)
                MixService.setDelayMs(MixService.sources[0].id, 150)
            if (MixService.sources.length > 0 && MixService.sources[0].kind === "audio") {
                const id = MixService.sources[0].id
                console.log("[SELFTEST-MIX] channel 1 before=" + MixService.channelGain(id, 0)
                            + " card=" + AudioInputListModel.channelGain(MixService.rosterRow(id), 0))
                MixService.setChannelGain(id, 0, 0.5)
                console.log("[SELFTEST-MIX] channel 1 set here, the source's own card reads="
                            + AudioInputListModel.channelGain(MixService.rosterRow(id), 0))
            }
        } else if (step === 4) {
            selftest.mixLog("bus set")
            SelfTest.grabWindow("", "mix_bus_set.png")
            const dialog = SelfTest.findItem("selfTestBusDialog")
            if (dialog) dialog.cancelled()
            console.log("[SELFTEST-MIX] after Cancel, input 1 channel 1=" + AudioInputListModel.channelGain(0, 0))
        } else if (step === 5) {
            window.openSettings("routing")
        } else if (step === 6) {
            const dialog = SelfTest.findItem("selfTestSpeakerDialog")
            console.log("[SELFTEST-MIX] speakers dialog=" + (dialog !== null))
            if (dialog) dialog.openSettings()
        } else if (step === 7) {
            selftest.mixLog("speakers")
            SelfTest.grabWindow("", "mix_speakers.png")
            SelfTest.clickItem("selfTestMixRow_0")
        } else if (step === 8) {
            SelfTest.grabWindow("", "mix_speakers_source.png")
            const dialog = SelfTest.findItem("selfTestSpeakerDialog")
            if (dialog) dialog.cancelled()
        } else if (step === 9) {
            window.openSettings("general")
        } else if (step === 10) {
            SelfTest.grabWindow("", "mix_settings.png")
            settingsScrim.visible = false
        } else if (step === 11) {
            const search = SelfTest.findItem("selfTestHeaderSearch")
            console.log("[SELFTEST-MIX] tool row after Settings shown=" + (search !== null && search.visible))
            SelfTest.grabWindow("", "mix_main.png")
        } else if (step === 12) {
            window.openSettings("styles")
        } else if (step === 13 || step === 15) {
            const styles = SelfTest.findItem("stylesScreen")
            const family = step === 13 ? "scripture" : "table"
            for (const f of ["shows", "scripture", "table"])
                if (step === 13)
                    console.log("[SELFTEST-MIX] templates offered for " + f + ": "
                                + TemplateLibraryService.choices(f).map((t) => t.name + " [" + t.category + "]").join(", "))
            if (styles) {
                if (step === 13)
                    styles.openEditStyle(0)
                styles.openFamilyTemplatePicker(family)
            }
        } else if (step === 14 || step === 16) {
            SelfTest.grabWindow("", step === 14 ? "tpl_styles_scripture.png" : "tpl_styles_table.png")
            selftest.mixCancelTop()
            if (step === 16)
                selftest.mixCancelTop()
        } else if (step === 17) {
            settingsScrim.visible = false
            SelfTest.clickItem("selfTestTab_scripture")
        } else if (step === 18) {
            const pane = SelfTest.findItem("selfTestScripturePane")
            console.log("[SELFTEST-MIX] scripture tab: saved=" + SettingsService.value("scripture.template")
                        + " in use=" + ScriptureService.templateId()
                        + " table tab: saved=" + SettingsService.value("table.template")
                        + " in use=" + TheTableService.templateId()
                        + " style scripture=" + OutputListModel.activeStyleTemplateId("scripture")
                        + " style table=" + OutputListModel.activeStyleTemplateId("table"))
            console.log("[SELFTEST-MIX] a Song template for Scripture accepted="
                        + TemplateLibraryService.accept("tpl-big_bold", "scripture")
                        + " a Scripture one for The Table accepted="
                        + TemplateLibraryService.accept("tpl-scripture_2", "table"))
            if (pane)
                pane.openTemplateMenu()
        } else if (step === 19) {
            SelfTest.grabWindow("", "tpl_scripture_tab.png")
            selftest.mixCancelTop()
        } else {
            console.log("[SELFTEST-MIX] done")
            SelfTest.quit()
        }
    }
    Timer {
        interval: 2500
        repeat: true
        running: typeof SelfTestMix !== "undefined" && SelfTestMix
        onTriggered: selftest.mixAdvance()
    }

    // ---- Bus status light (VGR_BUSLIGHT_TEST=1) ------------------------------
    property int busLightStep: 0
    property int busLightTries: 0
    property var busLightLines: []
    property int busLightGreen: 0
    property int busLightRouted: 0
    property int busLightAgree: 0       // routed buses whose light matches their sources' real health
    property int busLightLiveVideo: 0   // routed video sources that are alive on this machine right now
    property var busLightHold: ({ bus: -1, label: "", kind: "" })
    property var busLightCandidates: []
    property string busLightDelivery: ""
    property var busLightAudioHold: ({ bus: -1, label: "" })
    property string busLightAudioDelivery: ""
    property string busLightAudioStatus: ""
    // The card's own status AT THE MOMENT the delivery was read, so the two can
    // be compared as one fact (see busLightFinish).
    property string busLightHoldStatus: ""
    function busLightFinish(err) {
        selfTestBusLight.stop()
        for (let i = 0; i < selftest.busLightLines.length; ++i)
            console.log("[SELFTEST-BUSLIGHT] " + selftest.busLightLines[i])
        const videoDelivery = selftest.busLightHold.bus < 0 ? "n/a"
            : (selftest.busLightDelivery === "" ? "<none>" : selftest.busLightDelivery)
        const audioDelivery = selftest.busLightAudioHold.bus < 0 ? "n/a"
            : (selftest.busLightAudioDelivery === "" ? "<none>" : selftest.busLightAudioDelivery)
        const videoWanted = selftest.busLightDelivery === "starved" ? "starved" : "connected"
        const videoConsistent = selftest.busLightHold.bus < 0
            || selftest.busLightHoldStatus === videoWanted
        const audioOk = selftest.busLightAudioHold.bus >= 0
            && selftest.busLightAudioDelivery === "ok"
            && selftest.busLightAudioStatus === "connected"
        const ok = err === "" && selftest.busLightRouted > 0
                   && selftest.busLightAgree === selftest.busLightRouted
                   && videoConsistent && audioOk
        console.log("[SELFTEST-BUSLIGHT] result routed=" + selftest.busLightRouted
                    + " green=" + selftest.busLightGreen
                    + " agree=" + selftest.busLightAgree
                    + " liveVideo=" + selftest.busLightLiveVideo
                    + " delivery=" + videoDelivery
                    + " heldBus=" + selftest.busLightHold.bus
                    + " heldStatus=" + (selftest.busLightHoldStatus === "" ? "<none>" : selftest.busLightHoldStatus)
                    + " audio=" + audioDelivery
                    + " audioBus=" + selftest.busLightAudioHold.bus
                    + " audioStatus=" + (selftest.busLightAudioStatus === "" ? "<none>" : selftest.busLightAudioStatus)
                    + " busStatus=" + (ok ? "PASS" : "FAIL")
                    + " buses=" + BusListModel.rowCount() + " err=" + err)
        SelfTest.quit()
    }
    Timer {
        id: selfTestBusLight
        running: false
        interval: 2500
        repeat: true
        onTriggered: {
            if (selftest.busLightStep === 0) {
                SelfTest.activate()
                const pane = SelfTest.findItem("selfTestMediaPane")
                if (!pane) {
                    if (++selftest.busLightTries > 8) {
                        selftest.busLightFinish("pane-missing")
                        return
                    }
                    return
                }
                if (!pane.visible) {
                    SelfTest.clickItem("selfTestTab_media")
                    const bar = SelfTest.findItem("selfTestLibraryTabBar")
                    const tabs = bar && bar.tabs ? bar.tabs : []
                    for (let i = 0; i < tabs.length; ++i)
                        if (tabs[i].pane === "media") { bar.currentTab = i; break }
                    return
                }
                pane.showAllBuses = true       // every bus on this machine, whatever its Media list holds
                pane.selection = "inputs"      // the BUSES
                selftest.busLightStep = 1
                selftest.busLightTries = 0
                return
            }
            if (++selftest.busLightTries < 3)
                return
            selftest.busLightTries = 0
            if (selftest.busLightStep === 2) {
                selftest.busLightReadDelivery()
                return
            }
            selftest.busLightCandidates = []
            const n = BusListModel.rowCount()
            for (let i = 0; i < n; ++i) {
                const card = SelfTest.findItem("selfTestBusCard_" + i)
                if (!card) {
                    selftest.busLightLines.push("bus=" + i + " card=missing")
                    continue
                }
                const b = BusListModel.getBus(i)
                const name = (b && b.name !== undefined) ? String(b.name) : ("#" + i)
                const type = String(card.busType || "")
                const videos = (b && b.routedVideoSources !== undefined) ? b.routedVideoSources : []
                const audios = (b && b.routedAudioInputs !== undefined) ? b.routedAudioInputs : []
                const routedVideo = type === "audio" ? 0 : videos.length
                const routedAudio = type === "video" ? 0 : audios.length
                const routed = routedVideo + routedAudio
                const video = String(card.busVideoLabel || "")
                const vkind = card.busVideoSource && card.busVideoSource.kind !== undefined
                    ? String(card.busVideoSource.kind) : ""
                const audioLabel = routedAudio > 0
                    ? String((AudioInputListModel.getInput(audios[0]) || {}).sublabel || "") : ""
                const audioKind = routedAudio > 0
                    ? String((AudioInputListModel.getInput(audios[0]) || {}).kind || "") : ""
                const status = String(card.busStatus || "")
                if (routed > 0) selftest.busLightRouted++
                if (routed > 0 && status === "connected") selftest.busLightGreen++
                // THE LIGHT MUST TELL THE TRUTH, not be green: a bus whose display is unplugged or whose NDI
                // sender is not running reads offline by design. It agrees when it is green exactly while
                // every routed source is alive.
                if (routed > 0) {
                    const videoOk = routedVideo === 0 || video === ""
                        || LiveOutputService.inputHealthy(video, vkind) === true
                    const audioOk2 = routedAudio === 0
                        || LiveOutputService.inputHealthy(audioLabel, "audio") === true
                    if ((status === "connected") === (videoOk && audioOk2))
                        selftest.busLightAgree++
                    if (routedVideo > 0 && video !== "" && videoOk)
                        selftest.busLightLiveVideo++
                }
                if (routedVideo > 0 && video !== "")
                    selftest.busLightCandidates.push({ bus: i, busId: Number(b && b.id !== undefined ? b.id : -1),
                                                     label: video, kind: vkind })
                selftest.busLightLines.push("bus=" + i + " name=\"" + name + "\" type=" + type
                    + " routed=" + routed + " status=" + status
                    + " video=\"" + video + "\"(" + vkind + ")"
                    + " videoAlive=" + (video !== ""
                        ? LiveOutputService.inputHealthy(video, vkind) : "n/a")
                    + " audio=\"" + audioLabel + "\"(" + audioKind + ")"
                    + " audioAlive=" + (routedAudio > 0
                        ? LiveOutputService.inputHealthy(audioLabel, "audio") : "n/a"))
            }
            const ghostKind = "screen"
            const ghost = "selftest-buslight-ghost-window"
            const ghostAlive = LiveOutputService.inputAvailable(ghost, ghostKind)
            // Asked with the WRONG kind, a routed source must still read as it really is. Only a source that is
            // alive when asked with its own kind can show that: an offline NDI sender reads not-available
            // whatever kind it is asked with (the light telling the truth), so it proves nothing here. With no
            // live routed video source the check is reported, not judged ("n/a").
            let wrongKindSource = null
            for (let c = 0; c < selftest.busLightCandidates.length && !wrongKindSource; ++c) {
                const cand = selftest.busLightCandidates[c]
                if (LiveOutputService.inputHealthy(cand.label, cand.kind) === true) wrongKindSource = cand
            }
            const wrongKind = wrongKindSource && wrongKindSource.kind === "window" ? "camera" : "window"
            const wrongKindAlive = wrongKindSource
                ? LiveOutputService.inputHealthy(wrongKindSource.label, wrongKind) : "n/a"
            selftest.busLightLines.push("ping label=\"" + ghost + "\" kind=" + ghostKind
                + " alive=" + ghostAlive)
            selftest.busLightLines.push("wrongkind label=\"" + (wrongKindSource ? wrongKindSource.label : "")
                + "\" kind=" + wrongKind + " alive=" + wrongKindAlive)
            // ---- THE LIVE HALF, MEASURED ON A REAL TAP ----------------------
            const pane = SelfTest.findItem("selfTestMediaPane")
            if (pane) {
                const wants = selftest.busLightCandidates.slice()
                wants.sort((a, b) => (a.kind === "camera" ? 0 : 1) - (b.kind === "camera" ? 0 : 1))
                for (let c = 0; c < wants.length; ++c) {
                    const cand = wants[c]
                    try {
                        pane.toggleBusMonitorPreview(cand.bus)
                        if (Number(pane.busMonitorVideoBusId) !== cand.busId)
                            pane.toggleBusMonitorPreview(cand.bus)   // the pane's own undo
                        if (Number(pane.busMonitorVideoBusId) === cand.busId) {
                            selftest.busLightHold = cand
                            selftest.busLightLines.push("held bus=" + cand.bus + " label=\""
                                + cand.label + "\" kind=" + cand.kind + " via=cardMonitor"
                                + " rev=" + LiveOutputService.inputRev)
                            break
                        }
                    } catch (e) {
                        selftest.busLightLines.push("holdattempt bus=" + cand.bus + " threw: " + e)
                    }
                }
                if (selftest.busLightHold.bus < 0)
                    selftest.busLightDelivery = "nothold"
                for (let i = 0; i < n; ++i) {
                    const card = SelfTest.findItem("selfTestBusCard_" + i)
                    if (!card || String(card.busType || "") !== "audio")
                        continue
                    const b = BusListModel.getBus(i)
                    const rows = (b && b.routedAudioInputs !== undefined) ? b.routedAudioInputs : []
                    if (rows.length === 0)
                        continue
                    const data = AudioInputListModel.getInput(rows[0])
                    const label = data && data.sublabel !== undefined ? String(data.sublabel).trim() : ""
                    if (label === "")
                        continue
                    try {
                        pane.toggleBusMonitorPreview(i)
                        selftest.busLightAudioHold = { bus: i, label: label }
                        selftest.busLightLines.push("held audio bus=" + i + " label=\"" + label
                            + "\" via=busMonitor")
                    } catch (e) {
                        selftest.busLightLines.push("audiohold bus=" + i + " threw: " + e)
                    }
                    break
                }
            }
            selftest.busLightStep = 2
        }
    }
    // Phase 2: read what the HELD tap is actually delivering, then put the tap back.
    function busLightReadDelivery() {
        const held = selftest.busLightHold
        if (held.bus < 0) {
            selftest.busLightReadAudio()
            selftest.busLightFinishDelivery()
            return
        }
        if (selftest.busLightDelivery !== "") {
            // The hold never settled (see the ensure above): report that as the
            // verdict rather than reading a tap nobody holds.
            selftest.busLightLines.push("delivery label=\"" + held.label
                + "\" verdict=<none> hold=" + selftest.busLightDelivery)
            selftest.busLightReadAudio()
            selftest.busLightFinishDelivery()
            return
        }
        const delivery = String(LiveOutputService.inputDelivery(held.label, held.kind))
        const card = SelfTest.findItem("selfTestBusCard_" + held.bus)
        const status = card ? String(card.busStatus || "") : ""
        selftest.busLightDelivery = delivery
        selftest.busLightHoldStatus = status
        const heldCards = LiveOutputService.cardPreviews.indexOf(held.label) >= 0
        const devId = String(EngineBridge.resolvedPreviewDeviceId(held.label) || "")
        const producing = LiveOutputService.inputProducing(held.label)
        const failure = String(LiveOutputService.inputFailure(held.label, held.kind) || "")
        selftest.busLightLines.push("delivery label=\"" + held.label + "\" kind=" + held.kind
            + " verdict=" + (delivery === "" ? "<none>" : delivery)
            + " producing=" + producing
            + " failure=\"" + failure + "\""
            + " cardPreviews=" + heldCards + " devId=\"" + devId + "\""
            + " stateWin=" + (card && card.stateWinImage
                              ? (card.stateWinImage.visible + "/status" + card.stateWinImage.status) : "n/a")
            + " producing=" + producing
            + " pulled=" + EngineBridge.previewPullAgeMs(held.label) + "ms"
            + " lastFrame=" + EngineBridge.previewDeliveryAgeMs(held.label) + "ms"
            + " heldBusStatus=" + (status === "" ? "<none>" : status))
        const pane = SelfTest.findItem("selfTestMediaPane")
        if (pane) {
            try { pane.toggleBusMonitorPreview(held.bus) }
            catch (e) { selftest.busLightLines.push("release threw: " + e) }
        }
        selftest.busLightLines.push("released bus=" + held.bus)
        selftest.busLightReadAudio()
        selftest.busLightFinishDelivery()
    }
    // The AUDIO half is read whether or not a video tap was held: a machine whose video sources are all
    // offline (an unplugged display, no NDI sender running) used to skip straight to the end and never read
    // the audio tap it HAD held, so the run reported audio=<none> with a meter that was delivering.
    function busLightReadAudio() {
        const ahold = selftest.busLightAudioHold
        if (ahold.bus >= 0) {
            const agot = String(LiveOutputService.inputDelivery(ahold.label, "audio"))
            selftest.busLightAudioDelivery = agot
            const acard = SelfTest.findItem("selfTestBusCard_" + ahold.bus)
            selftest.busLightAudioStatus = acard ? String(acard.busStatus || "") : ""
            selftest.busLightLines.push("delivery audio label=\"" + ahold.label
                + "\" verdict=" + (agot === "" ? "<none>" : agot)
                + " busStatus=" + (selftest.busLightAudioStatus === ""
                                   ? "<none>" : selftest.busLightAudioStatus))
            const apane = SelfTest.findItem("selfTestMediaPane")
            if (apane) {
                try { apane.toggleBusMonitorPreview(ahold.bus) }
                catch (e) { selftest.busLightLines.push("audio release threw: " + e) }
            }
            selftest.busLightLines.push("released audio bus=" + ahold.bus)
        } else {
            selftest.busLightAudioDelivery = "n/a"
            selftest.busLightLines.push("audio half skipped — no audio-only bus with a routed input")
        }
    }
    function busLightFinishDelivery() {
        // The PNG LAST, with the tap released: what the operator's pane looks like
        // once nothing is being pulled (and with the middles empty).
        selftest.busLightLines.push("grab bus_light_pane.png requested="
            + SelfTest.grab("selfTestMediaPane", "bus_light_pane.png"))
        selftest.busLightStep = 3
        selfTestBusLight.stop()   // one reading per run, from here on
    }

    // ---- Media rows' own audio meters (VGR_MEDIAMETER_TEST=1) ----------------
    property int mediaMeterPhase: 0
    property int mediaMeterLiveRow: -1
    property int mediaMeterSilentRow: -1
    property real mediaMeterLiveMax: 0
    property real mediaMeterSilentMax: 0
    property real mediaMeterLiveDialogMax: 0
    property real mediaMeterSilentDialogMax: 0
    property bool mediaMeterDialogSeen: false
    property int mediaMeterSamples: 0
    property int mediaMeterFilePick: 0
    property string mediaMeterFile: ""
    property string mediaMeterEndFile: ""
    // A file that is NOT there, with the stored level the reported row carries.
    readonly property string mediaMeterMissingFile: "selftest-meter-missing.mp4"
    readonly property real mediaMeterMissingLevel: 4
    // Real files with real audio, longest first: each OS's own stock sounds, which every machine of
    // that OS has, and the platform's media decoder reads a WAV/AIFF with no codec pack.
    readonly property var mediaMeterFiles: [
        "C:/Windows/Media/Ring05.wav",
        "C:/Windows/Media/Ring08.wav",
        "C:/Windows/Media/Ring09.wav",
        "C:/Windows/Media/Alarm05.wav",
        "C:/Windows/Media/Alarm06.wav",
        "C:/Windows/Media/Alarm01.wav",
        // ...and the same on the other platforms: macOS's system sounds, and the sample ALSA ships.
        "/System/Library/Sounds/Glass.aiff",
        "/System/Library/Sounds/Ping.aiff",
        "/usr/share/sounds/alsa/Front_Center.wav",
        "/usr/share/sounds/freedesktop/stereo/complete.oga"
    ]
    // The runner's own pick first (it checks the file exists), then the list —
    // so the script may name any file and the scenario still runs on its own.
    function mediaMeterFileList() {
        const named = typeof SelfTestMediaMeterFile !== "undefined"
                      ? String(SelfTestMediaMeterFile || "").trim() : ""
        const out = []
        if (named !== "")
            out.push(named)
        for (let i = 0; i < selftest.mediaMeterFiles.length; ++i)
            if (out.indexOf(selftest.mediaMeterFiles[i]) < 0)
                out.push(selftest.mediaMeterFiles[i])
        return out
    }
    function mediaMeterScreen() {
        let it = SelfTest.findItem("selfTestAvBoard")
        for (let hop = 0; it && hop < 6; ++hop) {
            if (typeof it.videoChannelLevels === "function")
                return it
            it = it.parent
        }
        return null
    }
    // The bar's own number (-1 while the item is not built yet), and the
    // dialog-side helper's version of it (null when the screen is unreachable).
    function mediaMeterBar(row) {
        const item = SelfTest.findItem("selfTestVideoRowMeter_" + row)
        return item ? Number(item.value) : -1
    }
    function mediaMeterDialog(row, sublabel, level) {
        const screen = selftest.mediaMeterScreen()
        if (!screen)
            return null
        const channels = screen.videoChannelLevels(row, sublabel, "media", false, level)
        return Math.max(channels[0], channels[1]) * 100
    }

    // ---- click-to-open timing (VGR_OPEN_TEST=1) ------------------------------
    property real openTestT0: 0
    property int openTestTries: 0

    // ---- exact-word lock (VGR_EXACT_TEST=1) ---------------------------------
    readonly property string exactProbeWord: "frien"
    readonly property string exactRealWord: "friend"
    property int exactFilteredLocked: -1
    property string exactToggleBy: ""
    function exactSermonRows() {
        return quickSearch.results.filter((r) => r.kind === "table")
    }
    function exactPhraseRe() {
        const words = String(quickSearch.query).trim().toLowerCase().split(/\s+/).filter((w) => w !== "")
        const esc = words.map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
        return new RegExp("\\b" + esc.join("[\\s,;:.!?“”'\\-—]+\\b") + "\\b", "i")
    }
    function exactRowText(r) {
        if (typeof TheTableService !== "undefined" && r.bookId !== undefined && Number(r.verse) > 0)
            return TheTableService.paragraphPair(r.bookId, r.chapter, r.verse, r.spanned === true ? 2 : 1)
        return r.text || ""
    }
    function exactViolations(rows) {
        const re = selftest.exactPhraseRe()
        let bad = 0
        for (const r of rows)
            if (!re.test(selftest.exactRowText(r)))
                bad++
        return bad
    }
    // The diagnostic tail of every log line: what the check actually looked for
    // and the first row's own text (so a surprising count is never a mystery).
    function exactDiag(rows) {
        const r0 = rows.length > 0 ? rows[0] : null
        return " q=" + JSON.stringify(quickSearch.query)
               + " re=" + selftest.exactPhraseRe().source
               + " row0=" + (r0 ? (r0.bookId + ":" + r0.chapter + ":" + r0.verse
                                  + "=" + String(selftest.exactRowText(r0)).substring(0, 60)) : "-")
    }
    property string exactSentenceWord: "my wife"
    property string exactTypoWord: "compeling"   // the user's own typo for "compelling"
    property string exactOrderWord: "compelling that you recieve the holy ghost now"
    property string exactHint: ""
    property var exactSentence: ({ rows: -1, bad: -1 })
    property bool exactDone: false
    property bool exactDone2: false
    property bool exactDone3: false
    property int exactPhase: 0    // 0 = loose "frien", 1 = locked "frien",
                                  // 2 = locked "friend", 3 = locked "my wife"
    property int exactTries: 0
    // ---- VGR_SEARCH_PROBE="<query>": the ranked sermon rows for one query, loose then locked (see main.cpp) ----------
    property int probeStep: 0
    function probeDump(tag) {
        const rows = quickSearch.results.filter((r) => r.kind === "table")
        console.log("[SELFTEST-SEARCHPROBE] " + tag + " exact=" + (quickSearch.exact === true) + " tableRows=" + rows.length
                    + " all=" + quickSearch.results.length)
        for (let i = 0; i < quickSearch.results.length && i < 40; ++i) {   // every kind, in the order listed
            const a = quickSearch.results[i]
            if (a.kind === "show")
                console.log("[SELFTEST-SEARCHPROBE]   row " + (i + 1) + " show '" + a.title + "' · " + a.subtitle + " pill="
                            + (a.folderOnly === true ? "IN FOLDER" : quickSearch.matchDisplay(a) + "%"))
        }
        console.log("[SELFTEST-SEARCHPROBE]   kinds " + quickSearch.results.map((r) => r.kind).join(","))
        const listedKinds = () => quickSearch.listed.map((r) => r.kind).join(",")
        console.log("[SELFTEST-SEARCHPROBE]   section all listed=" + quickSearch.listed.length + " " + listedKinds())
        quickSearch.stepSegment(1)
        console.log("[SELFTEST-SEARCHPROBE]   section " + quickSearch.segment + " listed=" + quickSearch.listed.length)
        quickSearch.pickSegment("table")
        console.log("[SELFTEST-SEARCHPROBE]   section table listed=" + quickSearch.listed.length + " onlyTable="
                    + quickSearch.listed.every((r) => r.kind === "table"))
        SelfTest.grabWindow("", "searchprobe_" + tag + "_table.png")
        quickSearch.pickSegment("setting")
        console.log("[SELFTEST-SEARCHPROBE]   section setting listed=" + quickSearch.listed.length)
        quickSearch.pickSegment("all")
        const shelf = ShowService.searchLibrary(quickSearch.query !== "" ? quickSearch.query : quickSearch.highlightSource)
        console.log("[SELFTEST-SEARCHPROBE]   shows-tab " + shelf.length + ": "   // the Shows tab's own list, top first
                    + shelf.slice(0, 6).map((s) => "'" + s.name + "' (" + s.category + ")").join(" | "))
        SelfTest.grabWindow("", "searchprobe_" + tag + ".png")
        for (let i = 0; i < rows.length && i < 8; ++i) {
            const r = rows[i]
            const text = (typeof TheTableService !== "undefined" && r.bookId !== undefined && Number(r.verse) > 0)
                ? TheTableService.paragraphPair(r.bookId, r.chapter, r.verse, r.spanned === true ? 2 : 1) : (r.text || "")
            console.log("[SELFTEST-SEARCHPROBE]   #" + (i + 1) + " " + r.title + " score=" + r.score + " spanned=" + r.spanned
                        + " | " + String(text).replace(/\s+/g, " ").substring(0, 260))
        }
    }
    property int exactPaneLoose: -1

    // ---- chapter lock (VGR_SCOPELOCK_TEST=1) --------------------------------
    readonly property string scopeWord: "faith"
    readonly property string scopeScriptureWord: "beginning"
    property var scopeLoose: ({ rows: -1, outside: -1, places: -1 })
    property var scopeLocked: ({ rows: -1, outside: -1, places: -1 })
    property string scopeBy: ""
    property string scopeOpen: ""
    property var scopeScriptureLoose: ({ rows: -1, outside: -1, places: -1 })
    property var scopeScriptureLocked: ({ rows: -1, outside: -1, places: -1 })
    property string scopeScriptureBy: ""
    property string scopeScriptureOpen: ""
    function scopeMeasure(rows, bookId, chapter) {
        const places = ({})
        let outside = 0
        for (const r of rows) {
            places[String(r.bookId) + ":" + String(r.chapter)] = true
            if (String(r.bookId) !== String(bookId) || Number(r.chapter) !== Number(chapter))
                outside++
        }
        return { rows: rows.length, outside: outside, places: Object.keys(places).length }
    }
    function scopeReport(tag, m, by, scopeText) {
        console.log("[SELFTEST-SCOPE] " + tag + " by=" + by + " scope=" + scopeText
                    + " rows=" + m.rows + " outside=" + m.outside + " places=" + m.places)
    }

    // ---- a mark on a verse (VGR_MARK_TEST=1) --------------------------------
    readonly property string markNoteText: "selftest mark note (removed again)"
    property var markMs: ({ on: -1, off: -1, note: -1, noteOff: -1 })
    property int markVerse: 0
    property string markWhere: ""
    property string markSkip: ""
    property string markDetail: ""
    function markPickVerse() {
        const s = SelfTest.findItem("selfTestScripturePane")
        if (!s || !s.book || s.chapterVerses.length === 0)
            return 0
        for (const v of s.chapterVerses) {
            const m = s.markFor(v.number)
            if (!m.highlight && !m.note)
                return v.number
        }
        return 0
    }
    function markReport(restored) {
        console.log("[SELFTEST-MARK] result where=" + selftest.markWhere
                    + " skip='" + selftest.markSkip + "' verse=" + selftest.markVerse
                    + " highlightOnMs=" + selftest.markMs.on
                    + " highlightOffMs=" + selftest.markMs.off
                    + " noteAddMs=" + selftest.markMs.note
                    + " noteRemoveMs=" + selftest.markMs.noteOff
                    + " restored=" + restored + " detail='" + selftest.markDetail + "'")
    }

    // ---- the list is divided BEFORE it is clicked (VGR_PRESPLIT_TEST=1) -----
    property var preSplitOpenRow: null
    property bool preSplitRowReady: false
    property var preSplitFacts: ({ rows: -1, split: -1, hadPick: false, openMs: -1 })
    property var preSplitRestore: ({})
    property double preSplitOpenAt: 0
    property int preSplitTries: 0
    property int preSplitClickTries: 0
    property int preSplitWaitTicks: 0
    function preSplitRowName(row) {
        if (!row)
            return ""
        return "selfTestVerseRow_" + Number(row.number)
                + (row.continuation === true ? "-" + Number(row.partIndex) : "")
    }
    function preSplitRestoreSettings() {
        if (selftest.preSplitRestore.split === undefined || selftest.preSplitRestore.words === undefined)
            return
        SettingsService.setValue("table.splitLongVerses", selftest.preSplitRestore.split)
        SettingsService.setValue("table.wordsPerSlide", selftest.preSplitRestore.words)
    }
    // ---- THE LAYOUT PROBE SCENARIO (VGR_LAYOUT_TEST, tools/selftest/run_layout_probe.sh) ----
    property var layoutProbeSteps: [
        { pane: "shows",     tag: "switch-shows-cold" },
        { pane: "media",     tag: "switch-media-cold" },
        { pane: "overlays",  tag: "switch-overlays-cold" },
        { pane: "templates", tag: "switch-templates-cold" },
        { pane: "table",     tag: "switch-table-cold" },
        { pane: "scripture", tag: "switch-scripture-cold" },
        { pane: "shows",     tag: "switch-shows-back" },
        { pane: "overlays",  tag: "samewidth-overlays-1" },
        { pane: "templates", tag: "samewidth-templates-1" },
        { pane: "overlays",  tag: "samewidth-overlays-2" },
        { pane: "templates", tag: "samewidth-templates-2" },
        { pane: "table",     tag: "crosswidth-table-1" },
        { pane: "templates", tag: "crosswidth-templates-1" },
        { pane: "table",     tag: "crosswidth-table-2" },
        { pane: "templates", tag: "crosswidth-templates-2" },
        { pane: "shows",     query: "",  tag: "shows-filter-open" },
        { pane: "shows",     query: "s", tag: "shows-filter-s" },
        { pane: "shows",     query: "se", tag: "shows-filter-se" },
        { pane: "shows",     query: "",  tag: "shows-filter-clear" },
        { pane: "overlays",  query: "",  tag: "overlay-filter-open" },
        { pane: "overlays",  query: "c", tag: "overlay-filter-c" },
        { pane: "templates", query: "s", tag: "template-filter-s" },
        { pane: "overlays",  query: "",  tag: "overlay-filter-clear" },
        // The PASSAGE list's filter: the tab bar's query narrows the book list, and the
        // pane's OWN box runs the citation search whose hits fill the hit rows.
        { pane: "table",     query: "",      tag: "passage-filter-open" },
        { pane: "table",     query: "faith", tag: "passage-filter-faith" },
        { pane: "table",     query: "",      tag: "passage-filter-clear" },
        { body: "table",     text: "faith",  search: true, tag: "passage-search-faith" },
        { body: "table",     text: "faith",  search: true, tag: "passage-search-settle" },
        { body: "table",     text: "",       search: true, tag: "passage-search-clear" },
        { pane: "shows",     scroll: "selfTestShowsList",            rows: "showsRows",    built: "showsBuilt",    dropped: "showsDropped",    evals: "showsEvals",    tag: "scroll-shows-rows" },
        { pane: "table",     scroll: "selfTestVersesList-table",     rows: "refVerseRows", built: "refVerseBuilt", dropped: "refVerseDropped", evals: "refVerseEvals", tag: "scroll-table-verses" },
        { pane: "scripture", scroll: "selfTestVersesList-scripture", rows: "refVerseRows", built: "refVerseBuilt", dropped: "refVerseDropped", evals: "refVerseEvals", tag: "scroll-scripture-verses" },
        { pane: "scripture", scroll: "selfTestBooksList-scripture",  rows: "refBookRows",  built: "refBookBuilt",  dropped: "refBookDropped",  evals: "refBookEvals",  tag: "scroll-scripture-books" },
        { pane: "scripture", scroll: "selfTestChaptersList-scripture", rows: "refChapterRows", built: "refChapterBuilt", dropped: "refChapterDropped", evals: "refChapterEvals", tag: "scroll-scripture-chapters" },
        { pane: "templates", scroll: "selfTestDesignGrid-template",  rows: "templateRows", built: "templateBuilt", dropped: "templateDropped", evals: "cardFitSolves", tag: "scroll-templates-grid" },
        { pane: "overlays",  scroll: "selfTestDesignGrid-overlay",   rows: "overlayRows",  built: "overlayBuilt",  dropped: "overlayDropped",  evals: "cardFitSolves", tag: "scroll-overlays-grid" },
        { pane: "shows",     tag: "switch-shows-warm" },
        { pane: "templates", tag: "switch-templates-warm" },
        { pane: "table",     tag: "switch-table-warm" }
    ]
    property int layoutProbeStep: 0
    property double layoutProbeT0: 0
    property string layoutProbePending: ""
    // The worst overshoot of a 16 ms timer on the interface thread this step, and the sum of
    // them: the freeze itself, not the work that caused it.
    property double layoutProbeStallMax: 0
    property double layoutProbeStallSum: 0
    property double layoutProbeBeat: 0
    // The counters as they stood at the END of the previous step, so each line is a delta.
    property var layoutProbePrev: null
    // The step whose line has not been written yet, so the line can report the fields its own
    // list carries (the scroll steps name them in the step itself — see layoutProbeSteps).
    property var layoutProbePendingStep: null

    function layoutProbePanes() {
        return { media: SelfTest.findItem("selfTestMediaPane"),
                 overlays: SelfTest.findItem("selfTestOverlaysPane"),
                 templates: SelfTest.findItem("selfTestTemplatesPane"),
                 table: SelfTest.findItem("selfTestTablePane"),
                 scripture: SelfTest.findItem("selfTestScripturePane"),
                 shows: SelfTest.findItem("selfTestShowsRows") }
    }
    function layoutProbeRefSum(prop) {
        const panes = selftest.layoutProbePanes()
        let total = 0
        for (const key of ["table", "scripture"]) {
            const item = panes[key]
            const value = item ? item[prop] : undefined
            if (typeof value === "number" && value >= 0)
                total += value
        }
        return total
    }
    function layoutProbeRefEvals(key) {
        const panes = selftest.layoutProbePanes()
        let total = 0
        for (const tag of ["table", "scripture"]) {
            const item = panes[tag]
            const value = (item && item.probeEvals) ? item.probeEvals[key] : undefined
            if (typeof value === "number" && value >= 0)
                total += value
        }
        return total
    }
    function layoutProbeEvalsOf(item, key) {
        const value = (item && item.probeEvals) ? item.probeEvals[key] : undefined
        return (typeof value === "number" && value >= 0) ? value : -1
    }
    function layoutProbeRefLen(prop) {
        const panes = selftest.layoutProbePanes()
        let total = 0
        for (const key of ["table", "scripture"]) {
            const item = panes[key]
            const value = item ? item[prop] : undefined
            if (value !== undefined && value !== null && value.length !== undefined)
                total += value.length
        }
        return total
    }
    function layoutProbeRefChapters() {
        const panes = selftest.layoutProbePanes()
        let total = 0
        for (const key of ["table", "scripture"]) {
            const item = panes[key]
            const chapters = item && item.book ? item.book.chapters : undefined
            if (chapters && chapters.length !== undefined)
                total += chapters.length
        }
        return total
    }
    function layoutProbeSnapshot() {
        const p = selftest.layoutProbePanes()
        const num = (o, name) => (o && o[name] !== undefined) ? o[name] : -1
        const len = (o, name) => (o && o[name] !== undefined) ? o[name].length : -1
        return {
            showsRows: len(p.shows, "shownShows"),
            showsBuilt: num(p.shows, "showsRowBuilds"), showsDropped: num(p.shows, "showsRowDrops"),
            showsEvals: selftest.layoutProbeEvalsOf(p.shows, "rows"),
            mediaRows: len(p.media, "gridItems"),
            mediaBuilt: num(p.media, "gridRowBuilds"), mediaDropped: num(p.media, "gridRowDrops"),
            overlayRows: len(p.overlays, "gridItems"),
            overlayBuilt: num(p.overlays, "gridRowBuilds"), overlayDropped: num(p.overlays, "gridRowDrops"),
            templateRows: len(p.templates, "gridItems"),
            templateBuilt: num(p.templates, "gridRowBuilds"), templateDropped: num(p.templates, "gridRowDrops"),
            verseRows: len(p.table, "mainRows"),
            verseBuilt: num(p.table, "verseRowBuilds"), verseDropped: num(p.table, "verseRowDrops"),
            hitBuilt: num(p.table, "hitRowBuilds"), hitDropped: num(p.table, "hitRowDrops"),
            // The reference panes' OWN rows (both tabs summed) — the lists the scroll phase
            // scrolls, and the ones the operator's report names (scripture, the table).
            refVerseRows: selftest.layoutProbeRefLen("mainRows"),
            refVerseBuilt: selftest.layoutProbeRefSum("verseRowBuilds"),
            refVerseDropped: selftest.layoutProbeRefSum("verseRowDrops"),
            refVerseEvals: selftest.layoutProbeRefEvals("verse"),
            refBookRows: selftest.layoutProbeRefLen("visibleBooks"),
            refBookBuilt: selftest.layoutProbeRefSum("bookRowBuilds"),
            refBookDropped: selftest.layoutProbeRefSum("bookRowDrops"),
            refBookEvals: selftest.layoutProbeRefEvals("book"),
            refChapterRows: selftest.layoutProbeRefChapters(),
            refChapterBuilt: selftest.layoutProbeRefSum("chapterRowBuilds"),
            refChapterDropped: selftest.layoutProbeRefSum("chapterRowDrops"),
            refChapterEvals: selftest.layoutProbeRefEvals("chapter"),
            refSourceRows: selftest.layoutProbeRefLen("sources"),
            refSourceBuilt: selftest.layoutProbeRefSum("sourceRowBuilds"),
            refSourceDropped: selftest.layoutProbeRefSum("sourceRowDrops"),
            refSourceEvals: selftest.layoutProbeRefEvals("source"),
            cardFitSolves: Math.max(0, num(p.overlays, "gridFitSolves"))
                           + Math.max(0, num(p.templates, "gridFitSolves"))
        }
    }
}
