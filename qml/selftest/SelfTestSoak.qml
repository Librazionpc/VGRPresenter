import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// The long-run soak and service-day stress, the live swap scenario and popup fit: state and helpers.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestReadingWalk, before SelfTestBusAndSpeakers): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestReadingWalk {
    id: selftest

    // ids other files use
    property alias selfTestTableWalkJump: selfTestTableWalkJump
    property alias twAfterPick: twAfterPick

    // ---- the soak scenario (see twSoak) ----
    property double soakStart: 0
    property double soakLastTick: 0
    property int soakPresses: 0
    property int soakPicks: 0
    property int soakTicks: 0
    property int soakLagCount: 0
    property real soakLagSum: 0
    property real soakLagMax: 0
    property int soakLag100: 0
    property int soakModeFlips: 0
    property var soakPane: null   // found once: SelfTest.findItem walks the whole item tree, which is itself a cost
    property int soakBlackouts: 0
    // ---- the service-day stress (twSoakStress): recording + cameras + a media-library audio file, beside the soak ----
    property var stressCameras: []
    property string stressAudioPath: ""
    property string stressAudioName: ""
    property int stressCamIdx: 0
    property int stressTakes: 0
    property int stressRecStarts: 0
    property int stressRecStops: 0
    property double stressLastRev: 0
    property double stressLastMediaFrames: 0
    // ---- CAMERA FRAME GAPS AND AUDIO HOLES (the camera + audio-bus stress) ------------------------------------------
    // A fast sampler counts each camera frame the service reports (inputRev) and times the gap between two of them, so a
    // skipped frame is a number: gaps over 120 ms (a 20 fps camera makes one every 50), over 250 ms, and the longest. The
    // audio side is read from the taps' own counters: frames a reader asked for that were not there (starved) and frames
    // the ring had no room for (dropped), summed over every tap, reported as deltas since the scenario began.
    property double avLastRev: -1
    property double avLastT: 0
    property int avFrames: 0
    property int avGap120: 0
    property int avGap250: 0
    property double avMaxGap: 0
    property double avCamOnMs: 0
    property double avStarved0: -1
    property double avDropped0: -1
    function avSumTaps(field) {
        const list = EngineBridge.inputLevels
        let sum = 0
        for (let i = 0; i < list.length; ++i)
            sum += Number(list[i][field]) || 0
        return sum
    }
    Timer {
        id: avSampler
        interval: 8
        repeat: true
        running: selftest.twSoakStress && selftest.soakTicks > 0
        onTriggered: {
            const now = EngineBridge.perfNow()
            const live = String(LiveOutputService.inputLabel) !== "" && LiveOutputService.inputKind === "camera"
            if (!live) { selftest.avLastRev = -1; return }
            const rev = Number(LiveOutputService.inputRev)
            if (selftest.avLastRev < 0) { selftest.avLastRev = rev; selftest.avLastT = now; return }
            if (rev === selftest.avLastRev) return
            const gap = now - selftest.avLastT
            selftest.avLastRev = rev
            selftest.avLastT = now
            selftest.avFrames++
            selftest.avCamOnMs += gap
            if (gap > 120) selftest.avGap120++
            if (gap > 250) selftest.avGap250++
            if (gap > selftest.avMaxGap) selftest.avMaxGap = gap
        }
    }
    function avSummary() {
        if (selftest.avStarved0 < 0) { selftest.avStarved0 = selftest.avSumTaps("framesStarved"); selftest.avDropped0 = selftest.avSumTaps("framesDropped") }
        return "camFrames=" + selftest.avFrames + " camFps=" + (selftest.avCamOnMs > 0 ? (selftest.avFrames * 1000 / selftest.avCamOnMs).toFixed(1) : "0")
             + " camGaps120=" + selftest.avGap120 + " camGaps250=" + selftest.avGap250 + " camMaxGap=" + selftest.avMaxGap.toFixed(0)
             + " audioStarved=" + (selftest.avSumTaps("framesStarved") - selftest.avStarved0)
             + " audioDropped=" + (selftest.avSumTaps("framesDropped") - selftest.avDropped0)
    }
    function stressStart() {
        selftest.avStarved0 = selftest.avSumTaps("framesStarved"); selftest.avDropped0 = selftest.avSumTaps("framesDropped")
        // Cameras: every camera row of the roster. Audio: the first audio file the media library holds.
        const cams = []
        for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
            const row = VideoSourceListModel.getSource(i)
            const label = String(row && row.sublabel ? row.sublabel : "").trim()
            if (String(row.kind || "") === "camera" && label !== "")
                cams.push(label)
        }
        selftest.stressCameras = cams
        const files = MediaLibraryService.items("", "")
        for (let i = 0; i < files.length; ++i) {
            if (String(files[i].kind || "") === "audio") {
                selftest.stressAudioPath = String(files[i].path || "")
                selftest.stressAudioName = String(files[i].name || "audio")
                break
            }
        }
        // Recording: switch on the first Recording output (it is off in a plain roster) and start the primary one.
        for (let r = 0; r < OutputListModel.rowCount(); ++r) {
            const o = OutputListModel.getOutput(r)
            if (o && String(o.kind || "").toUpperCase() === "REC" && !o.enabled) {
                OutputListModel.setEnabled(r, true)
                selftest.stressRecRow = r
                break
            }
        }
        const ok = RecordingService.startPrimaryRecording()
        selftest.stressRecStarts += ok ? 1 : 0
        console.log("[SELFTEST-STRESS] start cameras=" + JSON.stringify(cams) + " audio=" + JSON.stringify(selftest.stressAudioName)
                    + " recording=" + ok)
    }
    property int stressRecRow: -1
    property real stressRecMeterMax: 0
    function stressTick(t) {
        // One cycle is 280 beats (~3 min): camera A, the audio file, camera B, then text alone again — so the recording
        // sees every kind of program feed, and the feed changes while it is writing.
        const beat = t % 280
        const cams = selftest.stressCameras
        if (beat === 20 && cams.length > 0) {
            LiveOutputService.takeInput(cams[selftest.stressCamIdx % cams.length], "camera", "")
            selftest.stressCamIdx++; selftest.stressTakes++
        } else if (beat === 90 && selftest.stressAudioPath !== "") {
            LiveOutputService.takeMedia(selftest.stressAudioPath, selftest.stressAudioName)
            selftest.stressTakes++
        } else if (beat === 150 && cams.length > 0) {
            LiveOutputService.takeInput(cams[selftest.stressCamIdx % cams.length], "camera", "")
            selftest.stressCamIdx++; selftest.stressTakes++
        } else if (beat === 220) {
            LiveOutputService.clearInput()
            LiveOutputService.clearMedia()
        }
        // The recording is closed and reopened every ~12 min (a file that finalises, then another that starts), paused
        // and resumed once in between.
        if (t % 1000 === 500) {
            RecordingService.stopRecording(); selftest.stressRecStops++
        } else if (t % 1000 === 505) {
            if (RecordingService.startPrimaryRecording()) selftest.stressRecStarts++
        } else if (t % 1000 === 250 && RecordingService.recording) {
            RecordingService.pauseRecording()
        } else if (t % 1000 === 254) {
            RecordingService.resumeRecording()
        }
        if (t % 21 === 0) {
            const rev = Number(LiveOutputService.inputRev)
            const frames = Number(LiveOutputService.mediaFramesDecoded())
            // THE RECORDING TILE'S METER (OutputLevelSource, the one rule every tile reads): it must move while the file plays.
            const recTile = selftest.stressRecRow >= 0 ? SelfTest.findItem("selfTestMonitorTile" + selftest.stressRecRow) : null
            const recLv = recTile && recTile.levelSource ? recTile.levelSource.levels : [0, 0]
            selftest.stressRecMeterMax = Math.max(selftest.stressRecMeterMax, Number(recLv[0]) || 0, Number(recLv[1]) || 0)
            console.log("[SELFTEST-STRESS] t=" + t + " recording=" + RecordingService.recording
                        + " recTileMeter=" + Number(recLv[0]).toFixed(2) + "/" + Number(recLv[1]).toFixed(2)
                        + " recTileMeterMax=" + selftest.stressRecMeterMax.toFixed(2)
                        + " recSrc[gate=" + (recTile && recTile.levelSource ? recTile.levelSource.mediaGateOpen : "?")
                        + " sound=" + (recTile && recTile.levelSource ? recTile.levelSource.mediaSoundHere : "?")
                        + " buses=" + (recTile && recTile.levelSource ? recTile.levelSource.audioBuses.length : "?")
                        + " mediaOnAir=" + LiveOutputService.mediaOnAir + " state=" + LiveOutputService.mediaState + "]"
                        + " tile0=" + (function () {
                            const t0 = SelfTest.findItem("selfTestMonitorTile0")
                            const l = t0 && t0.levelSource ? t0.levelSource.levels : [0, 0]
                            return Number(l[0]).toFixed(2) + "/" + Number(l[1]).toFixed(2)
                        })()
                        + " paused=" + RecordingService.paused
                        + " input=" + JSON.stringify(String(LiveOutputService.inputLabel))
                        + " inputFrames=" + (rev - selftest.stressLastRev)
                        + " mediaFrames=" + (frames - selftest.stressLastMediaFrames)
                        + " takes=" + selftest.stressTakes + " recStarts=" + selftest.stressRecStarts
                        + " recStops=" + selftest.stressRecStops + " " + selftest.avSummary())
            selftest.stressLastRev = rev
            selftest.stressLastMediaFrames = frames
        }
    }
    Timer {
        id: twSoakLag
        interval: 25
        repeat: true
        onTriggered: {
            const now = Date.now()
            const lag = Math.max(0, now - selftest.soakLastTick - 25)
            selftest.soakLastTick = now
            selftest.soakLagCount++
            selftest.soakLagSum += lag
            if (lag > selftest.soakLagMax) selftest.soakLagMax = lag
            if (lag >= 100) selftest.soakLag100++
        }
    }
    // The way a person finds something: open the search, type, wait for the results, click the right one.
    property string soakSearchKind: ""
    function soakSearch(query, kind) {
        selftest.soakSearchKind = kind
        quickSearch.openSearch()
        quickSearch.query = query
        quickSearch.refresh()
        twSoakSearchPick.restart()
    }
    Timer {
        id: twSoakSearchPick
        interval: 1800
        onTriggered: {
            const r = quickSearch.results.find((result) => result.kind === selftest.soakSearchKind)
            if (!r) {
                quickSearch.close()
                console.log("[SELFTEST-SOAK] search found no " + selftest.soakSearchKind + " result")
                return
            }
            quickSearch.choose(r)
            twSoakSearchTake.restart()
        }
    }
    Timer {
        id: twSoakSearchTake
        interval: 2500
        onTriggered: {
            if (selftest.soakSearchKind === "show") {
                // A show is stepped slide by slide: stage its first slide, put it on air, walk with the wall's ›.
                const showCenter = SelfTest.findItem("selfTestShowCenter")
                selftest.setReadingScrollMode(false, "soak")
                if (showCenter)
                    showCenter.stageFirstSlide()
                LiveOutputService.goLive()
            } else {
                const bible = SelfTest.findItem("selfTestScripturePane")
                selftest.setReadingScrollMode(true, "soak")
                if (bible)
                    bible.playPicked()
            }
        }
    }
    Timer {
        id: twSoakRun
        interval: 700
        repeat: true
        onTriggered: {
            const elapsed = Date.now() - selftest.soakStart
            const t = ++selftest.soakTicks
            if (elapsed >= selftest.twSoakMinutes * 60000) {
                console.log("[SELFTEST-SOAK] done minutes=" + selftest.twSoakMinutes + " presses=" + selftest.soakPresses
                            + " picks=" + selftest.soakPicks)
                if (selftest.twSoakStress) {
                    LiveOutputService.clearInput(); LiveOutputService.clearMedia()
                    if (RecordingService.recording) RecordingService.stopRecording()
                    if (selftest.stressRecRow >= 0) OutputListModel.setEnabled(selftest.stressRecRow, false)   // as the roster was
                    console.log("[SELFTEST-STRESS] done takes=" + selftest.stressTakes + " recStarts=" + selftest.stressRecStarts
                                + " recStops=" + selftest.stressRecStops + " " + selftest.avSummary())
                }
                twSoakRun.stop(); twSoakLag.stop()
                SelfTest.quit()
                return
            }
            if (selftest.twSoakStress)
                selftest.stressTick(t)
            if (selftest.twSoakHold) {
                if (t % 21 === 0)
                    console.log("[SELFTEST-SOAK] hold t=" + Math.round(elapsed / 1000) + " live=" + LiveOutputService.live)
                return
            }
            if (!selftest.soakPane)
                selftest.soakPane = selftest.twPane()
            const pane = selftest.soakPane
            // A new pick roughly every 14 s, on a different row each time (the mixed soak rotates the way it picks).
            const mixStage = selftest.twSoakMix ? selftest.soakPicks % 3 : 0
            if (t % 20 === 0 && selftest.twSoakMix && mixStage !== 0) {
                selftest.soakPicks++
                if (mixStage === 1)
                    selftest.soakSearch("John 3:16", "bible")
                else
                    selftest.soakSearch("teach me to wait", "show")
            } else if (t % 20 === 0 && pane) {
                if (selftest.twSoakMix)
                    selftest.setReadingScrollMode(true, "soak")
                pane.selfTestDoubleClickRow(1 + (selftest.soakPicks % 7))
                selftest.soakPicks++
            } else if (LiveOutputService.scrollMode) {
                if (LiveOutputService.lineStep(1))
                    selftest.soakPresses++
                else if (pane) {                      // the walk ran out of text: pick again
                    pane.selfTestDoubleClickRow(1 + (selftest.soakPicks % 7))
                    selftest.soakPicks++
                }
            } else if (selftest.twSoakMix) {            // Slide mode (a show on air): the wall's ›
                if (LiveOutputService.next())
                    selftest.soakPresses++
            }
            if (selftest.twSoakMix && t % 430 === 0) {  // ~5 minutes: collect, then log what is left
                gc()
                console.log("[SELFTEST-SOAK] gc at t=" + Math.round(elapsed / 1000))
            }
            // Slide <-> Scroll every ~50 s (back after 5 beats), blackout on/off every ~70 s, clear + go live every ~3 min.
            if (t % 70 === 0) { selftest.setReadingScrollMode(false, "soak"); selftest.soakModeFlips++ }
            if (t % 70 === 5) selftest.setReadingScrollMode(true, "soak")
            if (t % 100 === 40) { SelfTest.clickItem("selfTestWallBlackout"); selftest.soakBlackouts++ }
            if (t % 100 === 44) SelfTest.clickItem("selfTestWallBlackout")
            if (t % 260 === 130) { LiveOutputService.stop() }
            if (t % 260 === 135) { LiveOutputService.goLive() }
            if (t % 21 === 0) {    // every ~15 s
                console.log("[SELFTEST-SOAK] t=" + Math.round(elapsed / 1000) + " presses=" + selftest.soakPresses
                            + " picks=" + selftest.soakPicks + " flips=" + selftest.soakModeFlips
                            + " blackouts=" + selftest.soakBlackouts + " live=" + LiveOutputService.live
                            + " scroll=" + LiveOutputService.scrollMode
                            + " lagAvg=" + (selftest.soakLagCount > 0 ? (selftest.soakLagSum / selftest.soakLagCount).toFixed(1) : "0")
                            + " lagMax=" + Math.round(selftest.soakLagMax) + " lag100=" + selftest.soakLag100)
                selftest.soakLagCount = 0; selftest.soakLagSum = 0; selftest.soakLagMax = 0; selftest.soakLag100 = 0
            }
        }
    }
    Timer {
        id: twEndPress
        interval: 190       // faster than a glide, as a held arrow or a wheel presses
        repeat: true
        onTriggered: {
            const moved = LiveOutputService.lineStep(1)
            selftest.twPress += 1
            selftest.twEndRefused = moved ? 0 : selftest.twEndRefused + 1
            if (selftest.twEndRefused < 3 && selftest.twPress < 250)
                return
            stop()
            twEndSettle.restart()
        }
    }
    Timer {
        id: twEndSettle
        interval: 2000      // the last glide lands, the list follows
        onTriggered: {
            const pane = selftest.twPane()
            console.log("[SELFTEST-TABLEWALK] end presses=" + selftest.twPress
                        + " refused=" + selftest.twEndRefused
                        + " passageChar=" + LiveOutputService.readingPassageChar()
                        + " textLen=" + String(LiveOutputService.readingFlowText ?? "").length
                        + " abs=" + Number(LiveOutputService.readingAbsoluteLine).toFixed(2))
            if (pane)
                console.log("[SELFTEST-TABLEWALK] end list " + pane.selfTestListState())
            if (selftest.twEndMark)   // the service only: nothing is saved in the settings
                LiveOutputService.setKeptMarks([{ before: "Brother ", words: "Bosworth", after: " speaks", color: "#ffc208" },
                                                { before: "for ", words: "a minute", after: " and", color: "#22c55e" }])
            selftest.twGrab("end")
            console.log("[SELFTEST-TABLEWALK] end label=" + LiveOutputService.walkReference
                        + " set=" + LiveOutputService.readingSetName + " live=" + LiveOutputService.live)
            twEndLate.restart()
        }
    }
    Timer {
        id: twEndLate
        interval: 6000
        onTriggered: {
            console.log("[SELFTEST-TABLEWALK] endlate label=" + LiveOutputService.walkReference)
            selftest.twGrab("endlate")
            const wall = selftest.twTileLines(selftest.twPress)
            for (let w = 0; w < wall.length; ++w)
                console.log(wall[w])
            console.log(selftest.twPaneLine(selftest.twPress))
            selfTestTableWalkDone.restart()
        }
    }
    Timer {
        id: twAfterPick
        interval: 9000
        onTriggered: {
            if (selftest.twClick || selftest.twSlideClick) {
                twClickCheck.restart()
                return
            }
            if (selftest.twSoak) {
                selftest.soakStart = Date.now()
                selftest.soakLastTick = Date.now()
                if (selftest.twSoakStress)
                    selftest.stressStart()
                twSoakLag.restart()
                twSoakRun.restart()
                return
            }
            if (selftest.twPointer) {
                twPointerCheck.restart()
                return
            }
            if (selftest.twEnd) {
                selftest.setReadingScrollMode(true, "tablewalk-end")
                selftest.twPress = 0
                selftest.twEndRefused = 0
                twEndPress.restart()
                return
            }
            if (selftest.twFit) {
                twFitShots.n = 0
                const fitPane = selftest.twPane()
                if (fitPane) fitPane.selfTestDoubleClickRow(2)
                twFitShots.restart()
                return
            }
            selftest.twGrab("afterpick")      // the tiles, right after the pick has settled
            const listPane = selftest.twPane()
            if (listPane)
                EngineBridge.log("info", "TWGRAB", "list afterpick " + listPane.selfTestListState())
            EngineBridge.log("info", "TWGRAB", "phase=pick3done")
            if (selftest.twSwap) {
                twSwapOpen.restart()
                return
            }
            // The same double-click in SLIDE mode, for the timing breakdown (PickCost lines in engine.log).
            if (selftest.setReadingScrollMode(false, "tablewalk-slide")) {
                twSlidePick.restart()
                return
            }
            selfTestTableWalkPress.restart()
        }
    }
    // ---- swap scenario: Table live -> Bible live -> off air (VGR_TABLEWALK_QUERY="live:swap:...") ----
    property double twSwapBeat: 0
    property int twSwapTries: 0
    Timer {
        id: twSwapHeartbeat
        interval: 250
        repeat: true
        running: selftest.twSwap
        onTriggered: {
            const now = Date.now()
            if (selftest.twSwapBeat > 0 && now - selftest.twSwapBeat > 1500)
                console.log("[SELFTEST-SWAP] GUI GAP " + (now - selftest.twSwapBeat) + " ms")
            selftest.twSwapBeat = now
        }
    }
    Timer {
        id: twSwapOpen
        interval: 2000
        onTriggered: {
            console.log("[SELFTEST-SWAP] table live settled; opening a Bible pick")
            quickSearch.openSearch()
            quickSearch.query = "Genesis 1:2"
            quickSearch.refresh()
            selftest.twSwapTries = 0
            twSwapPick.restart()
        }
    }
    Timer {
        id: twSwapPick
        interval: 2500
        repeat: true
        onTriggered: {
            const r = quickSearch.results.find((result) => result.kind === "bible")
            if (!r && ++selftest.twSwapTries < 10)
                return
            twSwapPick.stop()
            if (!r) {
                console.log("[SELFTEST-SWAP] FAIL no bible result")
                SelfTest.quit()
                return
            }
            console.log("[SELFTEST-SWAP] choosing bible result " + JSON.stringify(String(r.title)))
            quickSearch.choose(r)
            twSwapPlay.restart()
        }
    }
    Timer {
        id: twSwapPlay
        interval: 6000
        onTriggered: {
            const pane = SelfTest.findItem("selfTestScripturePane")
            console.log("[SELFTEST-SWAP] bible pane=" + (pane ? "yes" : "no")
                        + " selected=" + (pane ? JSON.stringify(pane.selected) : "[]"))
            if (pane)
                pane.playPicked()
            twSwapStop.restart()
        }
    }
    Timer {
        id: twSwapStop
        interval: 6000
        onTriggered: {
            console.log("[SELFTEST-SWAP] bible on air; going off air now (live=" + LiveOutputService.live + ")")
            const t0 = Date.now()
            LiveOutputService.stop()
            console.log("[SELFTEST-SWAP] stop() returned after " + (Date.now() - t0) + " ms")
            twSwapDone.restart()
        }
    }
    Timer {
        id: twSwapDone
        interval: 45000
        onTriggered: {
            console.log("[SELFTEST-SWAP] done")
            SelfTest.quit()
        }
    }
    Timer {
        id: twSlidePick
        interval: 3000
        onTriggered: {
            const pane = selftest.twPane()
            if (pane) {
                EngineBridge.log("info", "TWGRAB", "phase=slidepick")
                pane.stageSubpart(5, 0)
            }
            twSlideDone.restart()
        }
    }
    Timer {
        id: twSlideDone
        interval: 4000
        onTriggered: {
            EngineBridge.log("info", "TWGRAB", "phase=slidepickdone")
            selftest.setReadingScrollMode(true, "tablewalk")
            selfTestTableWalkPress.restart()
        }
    }
    function twGrab(phase) {
        // (engine.log marker: an outside tool photographs the NDI output at this same moment)
        EngineBridge.log("info", "TWGRAB", "phase=" + phase)
        const count = OutputListModel.rowCount()
        for (let i = 0; i < count; ++i) {
            const ok = SelfTest.grab("selfTestMonitorTile" + i, "tw_" + phase + "_" + i + ".png")
            console.log("[SELFTEST-TABLEWALK] grab phase=" + phase + " tile=" + i + " ok=" + ok)
        }
        // ...and the whole wall (name strips, frames, meters) — how the tiles LOOK as a set.
        SelfTest.grab("selfTestMonitorWall", "tw_" + phase + "_wall.png")
    }
    Timer {
        id: selfTestTableWalkJump
        interval: 2500
        repeat: true
        onTriggered: {
            const pane = selftest.twPane()
            if (!pane) {
                console.log("[SELFTEST-TABLEWALK] FAIL no-pane-at-jump")
                SelfTest.quit()
                return
            }
            const n = (selftest.twJump === undefined) ? 0 : selftest.twJump
            selftest.twJump = n + 1
            if (n > 0) {
                // Photograph the state the previous tick staged.
                console.log("[SELFTEST-TABLEWALK] jump=" + n
                            + " stageSerial=" + LiveOutputService.readingStageSerial
                            + " page=" + LiveOutputService.readingPage
                            + " ref=" + JSON.stringify(String(pane.referenceText)))
                selftest.twGrab("jump" + n)
            }
            if (n <= 2) {
                if (n === 2)
                    pane.playPicked()        // the double-click's own body
                else
                    pane.stepAndPlay(1)      // the ‹ › arrow's own body
            } else {
                selfTestTableWalkJump.stop()
                selfTestTableWalkMode.restart()
            }
        }
    }
    Timer {
        id: selfTestTableWalkMode
        interval: 2000
        repeat: true
        property int step: 0
        onTriggered: {
            const raw = (function () {
                const staged = LiveOutputService.stagedSlideRaw
                if (staged && Object.keys(staged).length > 0)
                    return staged
                return LiveOutputService.onAirSlideRaw || {}
            })()
            const flow = (raw && raw.flowText !== undefined) ? String(raw.flowText) : ""
            const step = selfTestTableWalkMode.step
            if (step === 1 || step === 3) {
                console.log("[SELFTEST-TABLEWALK] mode="
                            + (LiveOutputService.scrollMode ? "scroll" : "slide")
                            + " step=" + step
                            + " slideFlow=" + flow.length
                            + " readingFlow=" + String(LiveOutputService.readingFlowText ?? "").length)
            }
            if (step === 0) {
                selftest.setReadingScrollMode(false, "tablewalk-mode")
                selfTestTableWalkMode.step = 1
                return
            }
            if (step === 1) {
                selftest.setReadingScrollMode(true, "tablewalk-mode")
                selfTestTableWalkMode.step = 2
                return
            }
            if (step === 2) {
                // The Scroll photograph is step 3's, one beat after the restage.
                selfTestTableWalkMode.step = 3
                return
            }
            selfTestTableWalkMode.stop()
            selfTestTableWalkDone.restart()
        }
    }
    Timer {
        id: selfTestTableWalkDone
        interval: 1500
        onTriggered: {
            console.log("[SELFTEST-TABLEWALK] done presses=" + selftest.twPress)
            SelfTest.quit()
        }
    }
    function twStyleView(styleId) {
        const starts = LiveOutputService.readingRunLineStarts(styleId)
        const flow = String(LiveOutputService.readingFlowText ?? "")
        const ch = LiveOutputService.readingChar
        if (starts.length === 0 || !(ch >= 0))
            return { lines: 0, line: -1, char: -1, pchar: -1, span: 0, words: "" }
        const line = LiveOutputService.readingLineForStyle(styleId, ch)
        const idx = Math.max(0, Math.min(starts.length - 1, Math.floor(line)))
        const at = Number(starts[idx])
        // where this run's text begins in the pick (both terms are the reference
        // grid's own numbers, so their difference is the run's origin)
        const base = LiveOutputService.readingPassageChar() - LiveOutputService.readingCharOffset()
        let span = 0
        for (let i = 0; i + 1 < starts.length; ++i)
            span = Math.max(span, Number(starts[i + 1]) - Number(starts[i]))
        return { lines: starts.length, line: line, char: at,
                 pchar: (base >= 0 ? base + at : -1), span: span,
                 words: flow.slice(at, at + 30) }
    }
    // What a walking surface DRAWS for the reference label: the service's walk label, not the text the slide was composed
    // with (a label change recomposes nothing; DesignPreview.walkLabel). The tile check compares the drawn picture.
    function twWithWalkLabel(slide) {
        const label = String(LiveOutputService.walkReference ?? "")
        if (label === "" || !slide || !slide.blocks || !LiveOutputService.scrollMode)
            return slide
        // What the surface DRAWS: a `ref` block shows the walk's label; a label composed from the citation's parts has
        // its paragraph numbers swapped (DesignPreview.swapWalkNumbers) — compared as drawn, on both sides.
        const from = String(LiveOutputService.walkSwapFrom ?? "")
        const to = from !== "" ? String(LiveOutputService.walkSwapTo ?? "") : ""
        const swap = (t) => {
            t = String(t ?? "")
            if (from === "" || to === "") return t
            if (t.indexOf(from) >= 0) return t.split(from).join(to)
            const sp = to.lastIndexOf(" ")
            if (sp <= 0 || t.indexOf(to.slice(0, sp + 1)) < 0) return t
            const esc = to.slice(0, sp + 1).replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
            return t.replace(new RegExp(esc + "[0-9][0-9\\-–,:]*", "g"), to)
        }
        const blocks = slide.blocks.map((b) => String(b.bind ?? "") === "ref" ? Object.assign({}, b, { text: label })
            : (b.text !== undefined ? Object.assign({}, b, { text: swap(b.text) }) : b))
        return Object.assign({}, slide, { blocks: blocks })
    }
    function twTileLines(press) {
        const wall = SelfTest.findItem("selfTestMonitorWall")
        if (!wall)
            return ["[SELFTEST-TABLEWALK] press=" + press + " wall=missing"]
        const stagedRaw = LiveOutputService.stagedSlideRaw
        const raw = (stagedRaw && Object.keys(stagedRaw).length > 0)
            ? stagedRaw : LiveOutputService.onAirSlideRaw
        const flow = String(LiveOutputService.readingFlowText ?? "")
        const out = []
        const count = OutputListModel.rowCount()
        for (let i = 0; i < count; ++i) {
            const tile = selftest.bsFindTile(wall, i)
            if (!tile) {
                out.push("[SELFTEST-TABLEWALK] press=" + press + " tile=" + i + " missing=yes")
                continue
            }
            // A switched-off output and a sound-only one (SPEAKER) draw no walk by design: reported, not judged
            // (run_table_walk_test.sh skips `off=yes`). They read "stale" and "off the passage" on every press.
            const outRow = OutputListModel.getOutput(i)
            if (outRow && (outRow.isEnabled === false || String(outRow.kind).toUpperCase() === "SPEAKER")) {
                out.push("[SELFTEST-TABLEWALK] press=" + press + " tile=" + i + " off=yes")
                continue
            }
            const fresh = LiveOutputService.previewWithStyle(
                (raw && typeof raw === "object") ? raw : {}, String(tile.styleId))
            // A TILE THE ENGINE'S FRAME DRAWS (OutputMonitorTile.frameDrawsTile, while live) holds only the composition's facts, not its
            // blocks: the picture it shows is the engine's own frame, which the output-level checks (ReadingBreaks, the NDI grab) judge.
            // Judged here by what the engine composes for that style, with `frameTile=true` saying so.
            const frameTile = tile.onAirSlide && tile.onAirSlide.factsOnly === true
            const tileSlide = frameTile ? fresh : tile.onAirSlide
            const tileText = selftest.lsCompText(tileSlide)
            const freshText = selftest.lsCompText(fresh)
            const view = selftest.twStyleView(String(tile.styleId))
            out.push("[SELFTEST-TABLEWALK] press=" + press + " tile=" + i
                     + " frameTile=" + frameTile
                     + " stale=" + (selftest.lsCompSig(selftest.twWithWalkLabel(tileSlide)) !== selftest.lsCompSig(selftest.twWithWalkLabel(fresh)))
                     + " flow=" + (tileText !== "" && flow.indexOf(tileText) >= 0)
                     + " rawRef=" + JSON.stringify(String((raw && raw.ref) ?? "")) + " stagedEmpty=" + !(stagedRaw && Object.keys(stagedRaw).length > 0)
                     + " freshBlocks=" + JSON.stringify(((fresh || {}).blocks || []).map((b) => (b.bind ?? "") + ":" + String(b.text ?? "").slice(0, 14)))
                     + " tileBlocks=" + JSON.stringify(((tileSlide || {}).blocks || []).map((b) => (b.bind ?? "") + ":" + String(b.text ?? "").slice(0, 14)))
                     + " tileText=" + JSON.stringify(tileText.slice(0, 28))
                     + " freshText=" + JSON.stringify(freshText.slice(0, 28))
                     + " style=" + String(tile.styleId).slice(0, 8)
                     + " glines=" + view.lines
                     + " drawn=" + Number(tile.readingDrawnLines) + " at=" + String(tile.readingDrawnAt)
                     + " expected=" + Number(tile.readingExpectedLines)
                     + " gline=" + Number(view.line).toFixed(2)
                     + " gchar=" + view.char
                     + " gpchar=" + view.pchar
                     + " gspan=" + view.span
                     + " gwords=" + JSON.stringify(view.words))
        }
        return out
    }

    // ---- Popup-modal fit self-test (VGR_MODALFIT_TEST=1 only) ----------------
    function modalFitCard(rootName) {
        const named = SelfTest.findItem(rootName + "_card")   // ModalCard names its own card
        if (named)
            return named
        const root = SelfTest.findItem(rootName)
        if (!root || root.width === undefined)
            return null
        let best = null
        const kids = root.children
        for (let i = 0; i < kids.length; ++i) {
            const c = kids[i]
            if (!c || c.width === undefined || !c.visible || c.opacity === 0)
                continue
            if (c.width >= root.width * 0.95 && c.height >= root.height * 0.95)
                continue
            if (!best || c.width * c.height > best.width * best.height)
                best = c
        }
        if (best)
            return best
        const r = modalFitRect(root)
        const smaller = r.w < window.width * 0.98 || r.h < window.height * 0.98
        return smaller ? root : null
    }
    function modalFitRect(item) {
        const p0 = item.mapToItem(null, 0, 0)
        const p1 = item.mapToItem(null, item.width, item.height)
        return { x: p0.x, y: p0.y, w: p1.x - p0.x, h: p1.y - p0.y }
    }
    function reportUiScales() {
        const rows = []
        const add = (name, item) => rows.push(name + "=" + (item && item.scale !== undefined ? item.scale.toFixed(3) : "?"))
        // The layers that carry the design canvas itself.
        add("screens", showScreen)
        add("edit", editScreen)
        add("header", appHeader)
        add("menubar", appMenuBar)
        add("drag", dragLayerItem)
        add("settings", settingsShell)
        add("quicksearch", SelfTest.findItem("selfTestQuickSearch_card"))
        add("import", SelfTest.findItem("selfTestImportDialog_card"))
        add("newshow", SelfTest.findItem("selfTestNewShowDialog_card"))
        console.log("[SELFTEST-UISCALE] uiScale=" + window.uiScale.toFixed(3) + " " + rows.join(" "))
    }
    function reportScrim(label, item) {
        if (!item) {
            console.log("[SELFTEST-SCRIMS] " + label + " MISSING covers=false")
            return
        }
        const r = modalFitRect(item)
        const covers = Math.abs(r.x) <= 1 && Math.abs(r.y) <= 1
                    && Math.abs(r.w - window.width) <= 1 && Math.abs(r.h - window.height) <= 1
        console.log("[SELFTEST-SCRIMS] " + label
                    + " rect=" + Math.round(r.w) + "x" + Math.round(r.h)
                    + " at " + Math.round(r.x) + "," + Math.round(r.y)
                    + " scale=" + (item.scale !== undefined ? item.scale.toFixed(2) : "?")
                    + " covers=" + covers)
    }
    function reportScrims() {
        reportScrim("settings", settingsScrim)
        reportScrim("quicksearch", quickSearch)
        reportScrim("import", importDialog)
        reportScrim("newshow", newShowDialog)
    }

    function reportScreenCoverage() {
        const r = modalFitRect(showScreen)
        const fits = r.x >= -0.5 && r.y >= -0.5
                     && r.x + r.w <= window.width + 0.5 && r.y + r.h <= window.height + 0.5
        const covers = Math.abs(r.x) <= 1
                    && Math.abs(r.x + r.w - window.width) <= 1
                    && Math.abs(r.y + r.h - window.height) <= 1.5
                    && Math.abs(r.y - window.headerExtra) <= 1.5
        console.log("[SELFTEST-MODALFIT] main-screen"
                    + " window=" + window.width + "x" + window.height
                    + " card=" + Math.round(r.w) + "x" + Math.round(r.h)
                    + " at " + Math.round(r.x) + "," + Math.round(r.y)
                    + " fits=" + fits + " covers=" + covers)
        SelfTest.grab("selfTestMainScreen", "modal_fit_main-screen.png")
    }

    function reportDesktop() {
        const fills = window.width >= window.desktopWidth - 32 - 0.5
                    && window.height >= window.desktopHeight - 64 - 0.5
        console.log("[SELFTEST-DESKTOP] desktop=" + Math.round(window.desktopWidth) + "x" + Math.round(window.desktopHeight)
                    + " engine=" + Math.round(window.realDisplayWidth) + "x" + Math.round(window.realDisplayHeight)
                    + " dpr=" + window.pixelRatio
                    + " window=" + Math.round(window.width) + "x" + Math.round(window.height)
                    + " uiScale=" + window.uiScale.toFixed(3)
                    + " fills=" + fills)
    }

    function reportCardTree(name) {
        const card = SelfTest.findItem(name + "_card")
        if (!card) {
            console.log("[SELFTEST-CARD] " + name + " no card blank=false")
            return
        }
        const out = []
        const kids = card.children
        for (let i = 0; i < kids.length; ++i) {
            const c = kids[i]
            if (!c || c.width === undefined)
                continue
            out.push(i + ":y" + Math.round(c.y) + ",h" + Math.round(c.height) + ",w" + Math.round(c.width))
        }
        const flick = card.children[1]
        const contentH = Math.round(flick.contentHeight)
        const flickH = Math.round(flick.height)
        console.log("[SELFTEST-CARD] " + name + " card=" + Math.round(card.width) + "x" + Math.round(card.height)
                    + " roomW=" + Math.round(card.roomWidth) + " roomH=" + Math.round(card.roomHeight)
                    + " scale=" + card.scale.toFixed(3) + " rootW=" + Math.round(card.parent.width)
                    + " rootH=" + Math.round(card.parent.height)
                    + " flickH=" + flickH + " contentH=" + contentH
                    + " contentColH=" + (flick.children[0] ? Math.round(flick.children[0].height) : -1)
                    // "?" means the property did not come back readable through the
                    // driver's item handle — the footer's real box is in kids= above.
                    + " footerH=" + (isFinite(card.footerHeight) ? Math.round(card.footerHeight) : "?")
                    + " blank=" + (contentH > 1 && flickH < 1)
                    + " kids=[" + out.join(" ") + "]")
    }
    function reportDropdown(where, avName) {
        const menu = SelfTest.findItem("selfTestAddSourceSourceField_menu")
        const av = SelfTest.findItem(avName)
        const modal = SelfTest.findItem("selfTestAddSourceDialog")
        const sameLayer = menu && modal && menu.parent === modal.parent
        console.log("[SELFTEST-DROP] " + where + " menu=" + (menu ? (Math.round(menu.width) + "x" + Math.round(menu.height)
                                                 + " at " + Math.round(menu.x) + "," + Math.round(menu.y)
                                                 + " z=" + menu.z + " scale=" + menu.scale.toFixed(3)
                                                 + " visible=" + menu.visible) : "MISSING")
                    + " modalZ=" + (modal ? modal.z : "?")
                    + " sameLayer=" + sameLayer
                    + " options=" + (av ? av.videoSourceOptions("camera").length : "?")
                    + " engineCams=" + (av ? av.engineVideoDevices.length : "?")
                    + " layer=" + (sameLayer && menu.z > modal.z))
    }

    function reportToast() {
        const card = SelfTest.findItem("selfTestToastCard")
        if (!card) {
            console.log("[SELFTEST-TOAST] toast MISSING fits=false")
            return
        }
        const r = modalFitRect(card)
        const wantW = 320 * window.uiScale
        const inside = r.x >= -0.5 && r.y >= -0.5
                       && r.x + r.w <= window.width + 0.5 && r.y + r.h <= window.height + 0.5
        const scaled = Math.abs(r.w - wantW) <= 1.5
        console.log("[SELFTEST-TOAST] window=" + window.width + "x" + window.height
                    + " card=" + Math.round(r.w) + "x" + Math.round(r.h)
                    + " at " + Math.round(r.x) + "," + Math.round(r.y)
                    + " want=" + Math.round(wantW)
                    + " rightGap=" + Math.round(window.width - (r.x + r.w))
                    + " bottomGap=" + Math.round(window.height - (r.y + r.h))
                    + " fits=" + (inside && scaled))
    }

    function reportToastDedup() {
        const items = NotificationCenter.items
        const cards = items.length
        const count = cards === 1 ? (items[0].groupCount || 1) : 0
        console.log("[SELFTEST-TOASTDEDUP] pushed=6 cards=" + cards
                    + " groupCount=" + count
                    + " dedupe=" + (cards === 1 && count === 6))
    }
    property bool toastActionRan: false
    function reportToastAction() {
        const button = SelfTest.findItem("selfTestToastAction")
        const present = button !== null && button.visible && button.width > 0
        selftest.toastActionRan = false
        if (present)
            SelfTest.clickItem("selfTestToastAction")
        let by = present ? "click" : "none"
        if (!selftest.toastActionRan) {
            NotificationCenter.runAction("ui.selftest.toastAction")
            by = present ? "click+runAction" : "runAction"
        }
        console.log("[SELFTEST-TOASTACTION] button=" + present
                    + " ran=" + selftest.toastActionRan + " by=" + by)
    }
    function reportToastCrux() {
        const card = SelfTest.findItem("selfTestToastCard")
        const label = SelfTest.findItem("selfTestToastMessage")
        if (!card || !label) {
            console.log("[SELFTEST-TOASTCRUX] card=" + !!card + " label=" + !!label
                        + " emphasis=false")
            return
        }
        const spans = card.cruxSpans()
        const html = label.text
        let bolded = 0
        for (let i = 0; i < spans.length; ++i)
            if (html.indexOf("<b>" + card.escapeHtml(spans[i]) + "</b>") !== -1)
                ++bolded
        const stripped = html.replace(/<\/?b>/g, "")
        const rich = label.textFormat === Text.RichText
        const kept = card.escapeHtml(card.message) === stripped
        console.log("[SELFTEST-TOASTCRUX] spans=" + spans.length
                    + " bolded=" + bolded
                    + " rich=" + rich
                    + " textKept=" + kept
                    + " emphasis=" + (spans.length > 0 && bolded === spans.length
                                      && rich && kept))
        SelfTest.grab("selfTestToastCard", "toast_crux.png")
    }
    function reportAvBoard() {
        const b = SelfTest.findItem("selfTestAvBoard")
        if (!b) {
            console.log("[SELFTEST-AVBOARD] board MISSING")
            return
        }
        const right = b.videoX + b.vidColW
        console.log("[SELFTEST-AVBOARD] board=" + Math.round(b.width)
                    + " audio=0.." + Math.round(b.colW)
                    + " bus=" + Math.round(b.busX) + ".." + Math.round(b.busX + b.busColW)
                    + " video=" + Math.round(b.videoX) + ".." + Math.round(right)
                    + " overflow=" + Math.round(Math.max(0, right - b.width)) + "px"
                    + " fits=" + (right <= b.width + 1))
    }
    property int edgeBus: -1            // the bus this step created itself (if any)
    property int edgeRoutesBefore: -1
    function reportEdgeRemoval() {
        const board = SelfTest.findItem("selfTestAvBoard")
        const screen = SelfTest.findItem("audioVideoScreen")
        if (!board || !screen || typeof screen.removeAudioFixingRoutes !== "function") {
            console.log("[SELFTEST-EDGE] board=" + !!board + " screen=" + !!screen
                        + " connected=false clean=false")
            return
        }
        // A bus of this step's own only when the board has none at all; it is
        // removed again below, and only if it is still the row this step added.
        let bus = 0
        if (BusListModel.rowCount() === 0) {
            BusListModel.addBus("SelfTest Edge Bus", "audio")
            bus = BusListModel.rowCount() - 1
            selftest.edgeBus = bus
        }
        const row = AudioInputListModel.rowCount()
        AudioInputListModel.addInput()
        BusListModel.connectAudioRoute(bus, row)
        const drawn = function () {
            return board.connectorPairs().some(function (p) {
                return p.kind === "audio" && p.busIndex === bus && p.srcIndex === row })
        }
        selftest.edgeRoutesBefore = BusListModel.getBus(bus).routedAudioInputs.length - 1
        const lineBefore = drawn()
        screen.removeAudioFixingRoutes(row)          // the card's own Delete path
        const lineAfter = drawn()
        const rowGone = AudioInputListModel.rowCount() === row
        const routesNow = BusListModel.getBus(bus).routedAudioInputs.length
        const routesRestored = selftest.edgeRoutesBefore >= 0
                                && routesNow === selftest.edgeRoutesBefore
        if (selftest.edgeBus >= 0 && selftest.edgeBus < BusListModel.rowCount()
                && BusListModel.getBus(selftest.edgeBus).name === "SelfTest Edge Bus")
            BusListModel.removeBus(selftest.edgeBus)
        selftest.edgeBus = -1
        console.log("[SELFTEST-EDGE] connected=true lineBefore=" + lineBefore
                    + " lineAfter=" + lineAfter + " rowGone=" + rowGone
                    + " routesBefore=" + selftest.edgeRoutesBefore
                    + " routesNow=" + routesNow
                    + " clean=" + (lineBefore && !lineAfter && rowGone && routesRestored))
    }
    function reportModalFit(label, rootName) {
        selftest.reportFit(label, modalFitCard(rootName), rootName)
    }
}
