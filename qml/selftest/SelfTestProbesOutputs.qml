import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Running probes: outputs, blackout, card previews, video, styles and routing.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestProbesLists, before SelfTests): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestProbesLists {
    id: selftest

    Timer {
        id: selfTestRouteMarquee
        running: typeof SelfTestRouteMarquee !== "undefined" && SelfTestRouteMarquee
        interval: 700
        repeat: true
        property int tries: 0
        onTriggered: {
            if (selftest.rmPhase === 0) {
                window.openSettings("routing")
                selftest.rmPhase = 1
                return
            }
            const screen = SelfTest.findItem("routingScreen")
            const flick = SelfTest.findItem("routingFlick")
            if (selftest.rmPhase === 1) {
                if ((!screen || !flick || flick.width < 50) && ++selfTestRouteMarquee.tries < 30)
                    return
                if (!flick) {
                    console.log("[SELFTEST-ROUTEMARQUEE] result board=missing")
                    selfTestRouteMarquee.stop()
                    SelfTest.quit()
                    return
                }
                SelfTest.activate()
                // From the empty canvas under the buses column, up and across the style cards.
                selftest.rmFrom = flick.mapToItem(null, 40, flick.height - 24)
                selftest.rmTo = flick.mapToItem(null, flick.width * 0.62, 90)
                console.log("[SELFTEST-ROUTEMARQUEE] board " + flick.width.toFixed(0) + "x" + flick.height.toFixed(0)
                            + " content " + flick.contentWidth.toFixed(0) + "x" + flick.contentHeight.toFixed(0)
                            + " from " + selftest.rmFrom.x.toFixed(0) + "," + selftest.rmFrom.y.toFixed(0)
                            + " cursorThere=" + SelfTest.cursorAt(selftest.rmFrom.x, selftest.rmFrom.y)
                            + " picked=" + screen.pickedCount)
                // What is under the press point, from the window down (topmost child at each level).
                let node = screen
                const chain = []
                // (like Qt's delivery: the topmost VISIBLE AND ENABLED child that contains the point; later
                // siblings win ties)
                const topAt = (item) => {
                    let best = null
                    for (const c of item.children) {
                        if (!c.visible || !c.enabled)
                            continue
                        const q = c.mapFromItem(null, selftest.rmFrom.x, selftest.rmFrom.y)
                        if (q.x < 0 || q.y < 0 || q.x >= c.width || q.y >= c.height)
                            continue
                        if (!best || c.z >= best.z)
                            best = c
                    }
                    return best
                }
                for (let depth = 0; node && depth < 40; ++depth) {
                    chain.push(String(node).replace(/\(0x[0-9a-f]+\)/, "") + (node.objectName ? "#" + node.objectName : "")
                               + (node.z ? " z" + node.z : ""))
                    node = topAt(node)
                }
                console.log("[SELFTEST-ROUTEMARQUEE] under press: " + chain.join(" > "))
                SelfTest.move(selftest.rmFrom.x, selftest.rmFrom.y)
                SelfTest.press(selftest.rmFrom.x, selftest.rmFrom.y)
                selftest.rmPhase = 2
                return
            }
            if (selftest.rmPhase === 2) {
                // In steps, like a hand: a single jump is not a drag to every handler.
                for (let i = 1; i <= 10; ++i)
                    SelfTest.move(selftest.rmFrom.x + (selftest.rmTo.x - selftest.rmFrom.x) * i / 10,
                                  selftest.rmFrom.y + (selftest.rmTo.y - selftest.rmFrom.y) * i / 10)
                selftest.rmPhase = 3
                return
            }
            if (selftest.rmPhase === 3) {
                SelfTest.grab("routingScreen", "route_marquee.png")
                console.log("[SELFTEST-ROUTEMARQUEE] mid-drag picked=" + screen.pickedCount
                            + " contentY=" + flick.contentY.toFixed(0) + " contentX=" + flick.contentX.toFixed(0)
                            + " moving=" + flick.moving)
                selftest.rmPhase = 4   // (the picture renders asynchronously: release on the next beat)
                return
            }
            if (selftest.rmPhase === 4) {
                SelfTest.release(selftest.rmTo.x, selftest.rmTo.y)
                selftest.rmPhase = 5
                return
            }
            if (selftest.rmPhase === 5) {
                console.log("[SELFTEST-ROUTEMARQUEE] result picked=" + screen.pickedCount
                            + " contentY=" + flick.contentY.toFixed(0) + " contentX=" + flick.contentX.toFixed(0))
                // THE ON/OFF ICON ANSWERS A PLAIN CLICK: an output that is off is clicked on, then off again.
                selftest.rmToggleRow = -1
                for (let r = 0; r < OutputListModel.rowCount(); ++r) {
                    const o = OutputListModel.getOutput(r)
                    if (o && o.isEnabled !== true && SelfTest.findItem("routingEnableToggle_out:" + r)) {
                        selftest.rmToggleRow = r
                        break
                    }
                }
                if (selftest.rmToggleRow < 0) {
                    console.log("[SELFTEST-ROUTEMARQUEE] toggle skipped=no output is off")
                    selfTestRouteMarquee.stop()
                    SelfTest.quit()
                    return
                }
                SelfTest.clickItem("routingEnableToggle_out:" + selftest.rmToggleRow)
                selftest.rmPhase = 6
                return
            }
            if (selftest.rmPhase === 6) {
                const on = OutputListModel.getOutput(selftest.rmToggleRow).isEnabled === true
                console.log("[SELFTEST-ROUTEMARQUEE] toggle row=" + selftest.rmToggleRow + " clickedOn=" + on)
                if (on)
                    SelfTest.clickItem("routingEnableToggle_out:" + selftest.rmToggleRow)   // put it back
                selftest.rmPhase = 7
                return
            }
            console.log("[SELFTEST-ROUTEMARQUEE] toggle row=" + selftest.rmToggleRow
                        + " restoredOff=" + (OutputListModel.getOutput(selftest.rmToggleRow).isEnabled !== true))
            selfTestRouteMarquee.stop()
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestOutsStart
        running: typeof SelfTestOutputsLayout !== "undefined" && SelfTestOutputsLayout
        interval: 9000            // boot, then the style roster adopts
        onTriggered: {
            window.openSettings("routing")
            selfTestOutsTick.start()
        }
    }

    Timer {
        id: selfTestOutsTick
        interval: 700
        repeat: true
        onTriggered: {
            if (selftest.outsPhase === 0) {
                const probe = SelfTest.findItem("routingScreen")
                if (!probe || OutputListModel.rowCount() < 1) {
                    if (selftest.outsTries++ > 20) {
                        console.log("[SELFTEST-OUTS] result missing=yes rows=0")
                        selfTestOutsTick.stop()
                        SelfTest.quit()
                    }
                    return
                }
                selftest.outsPhase = 1
                return
            }
            const found = selftest.outsSample()
            for (const line of found.lines)
                console.log(line)
            console.log("[SELFTEST-OUTS] result missing=no rows=" + found.rows
                        + " styled=" + found.styled + " described=" + found.described
                        + " reported=" + found.reported)
            selfTestOutsTick.stop()
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestOutsLiveStart
        running: typeof SelfTestOutputsLive !== "undefined" && SelfTestOutputsLive
        interval: 9000           // boot + first frame, like the other scenarios
        onTriggered: {
            const slide = {
                valid: true,
                title: "Outputs Live Probe",
                text: "outputs live probe",
                background: "",
                blocks: [ { kind: "text", text: "outputs live probe", x: 60, y: 60,
                            width: 630, height: 300, meta: { fontSize: 48 } } ]
            }
            LiveOutputService.goLiveWithSlides("Outputs Live Probe", [ slide ])
            window.openSettings("routing")
            selfTestOutsLiveRead.restart()
        }
    }

    Timer {
        id: selfTestOutsLiveRead
        interval: 4000           // the 1 Hz probe has published a state by now
        onTriggered: {
            selftest.outsLiveSample("live")
            settingsScrim.visible = false
            const dot = SelfTest.itemCenter("selfTestTileRuntime")
            selftest.outsHoverAt = dot
            // cursorAt, not move: going live just opened the output windows, and one can sit over this
            // window — the pointer then rests on THAT window and no hover ever reaches the tile. cursorAt
            // brings this window to the front first (and nudges the pointer as a resting hand does).
            SelfTest.cursorAt(dot.x, dot.y)
            selfTestOutsLiveHover.restart()
        }
    }

    Timer {
        id: selfTestOutsLiveHover
        interval: 900            // the tip's own 350 ms show delay + placement
        onTriggered: {
            selftest.outsHoverTip = String(TipService.text)
            console.log("[SELFTEST-OUTSLIVE] hover tip=" + JSON.stringify(selftest.outsHoverTip))
            console.log("[SELFTEST-OUTSLIVE] hover pointer=" + JSON.stringify(AppCursor.point)
                        + " windowHovered=" + AppCursor.windowHovered + " at=" + JSON.stringify(selftest.outsHoverAt)
                        + " blockers=" + AppCursor._blockers.length + " ["
                        + AppCursor._blockers.map((b) => String(b).slice(0, 50) + (b.visible === false ? "(hidden)" : "")).join(", ") + "]"
                        + " cursor=" + SelfTest.cursorAt(selftest.outsHoverAt.x, selftest.outsHoverAt.y))
            // Off the dot again (a tip must not outlive the hover), then the
            // blackout press, which is what the next phase reads.
            if (selftest.outsHoverAt)
                SelfTest.move(selftest.outsHoverAt.x, selftest.outsHoverAt.y + 140)
            SelfTest.clickItem("selfTestWallBlackout")
            selfTestOutsLiveBlackedOpen.restart()
        }
    }

    Timer {
        id: selfTestTileFactsStart
        running: typeof SelfTestTileFacts !== "undefined" && SelfTestTileFacts
        interval: 9000
        onTriggered: {
            selftest.tfReport("idle")
            selftest.tfGrab("idle")
            selfTestTileFactsMedia.restart()
        }
    }

    Timer {
        id: selfTestBlankLiveStart
        running: typeof SelfTestBlankLive !== "undefined" && SelfTestBlankLive
        interval: 9000           // boot + first frame, like the other scenarios
        onTriggered: {
            // A screen THIS MACHINE HAS NOW: a saved screen source counts only when the live screen
            // roster lists it (a saved display that is unplugged — the operator's second monitor —
            // takes nothing and read as "no capturable window"); else the primary display, which
            // the roster always keeps.
            const devs = EngineBridge.screenDevices || []
            const listed = (label) => devs.some((d) => String(d.label || "") === label
                                                       || String(d.alias || "") === label)
            for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
                const row = VideoSourceListModel.getSource(i)
                const label = String(row && row.sublabel ? row.sublabel : "").trim()
                if (String(row.kind || "") !== "screen" || label === "")
                    continue
                if (label === Qt.application.name || !listed(label))
                    continue
                selftest.blLabel = label
                break
            }
            if (selftest.blLabel === "") {
                const primary = devs.find((d) => d.primary === true && String(d.id || "").indexOf("win:") !== 0)
                if (primary)
                    selftest.blLabel = String(primary.label)
            }
            LiveOutputService.takeInput(selftest.blLabel, "screen", "")
            console.log("[SELFTEST-BLANKLIVE] take label=" + JSON.stringify(selftest.blLabel)
                        + " taken=" + JSON.stringify(String(LiveOutputService.inputLabel)))
            selfTestBlankLiveGo.restart()
        }
    }

    Timer {
        id: selfTestNdiLateStart
        running: typeof SelfTestNdiLate !== "undefined" && SelfTestNdiLate
        interval: 9000           // boot + first frame, like the other scenarios
        onTriggered: {
            // A BASELINE NDI ROW the session already feeds: without one there is
            // no "the one that works" to compare the new row against.
            let hasBase = false
            for (let i = 0; i < OutputListModel.rowCount(); ++i)
                if (String(OutputListModel.getOutput(i).kind) === "NDI")
                    hasBase = true
            if (!hasBase) {
                OutputListModel.addScreen(selftest.ndiLateBaseName, "NDI", "1920 × 1080", "30 Hz", "none")
                OutputListModel.setEnabled(selftest.ndiLateRowOf(selftest.ndiLateBaseName), true)
                selftest.ndiLateAddedBase = true
            }
            selftest.ndiLateReport("start")
            LiveOutputService.goLive()
            selfTestNdiLateBefore.restart()
        }
    }

    Timer {
        id: selfTestBlackoutStart
        running: typeof SelfTestBlackout !== "undefined" && SelfTestBlackout
        interval: 9000           // boot + first frame, like the other scenarios
        onTriggered: {
            for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
                const row = VideoSourceListModel.getSource(i)
                const label = String(row && row.sublabel ? row.sublabel : "").trim()
                if (String(row.kind || "") !== "camera" || label === "")
                    continue
                selftest.boLabel = label
                break
            }
            if (selftest.boLabel !== "")
                LiveOutputService.takeInput(selftest.boLabel, "camera", "")
            console.log("[SELFTEST-BLACKOUT] take label=" + JSON.stringify(selftest.boLabel)
                        + " taken=" + JSON.stringify(String(LiveOutputService.inputLabel)))
            const slide = {
                valid: true,
                title: "Blackout Probe",
                text: "blackout probe",
                background: "",
                blocks: [ { kind: "text", text: "blackout probe", x: 60, y: 60,
                            width: 630, height: 300, meta: { fontSize: 48 } } ]
            }
            LiveOutputService.goLiveWithSlides("Blackout Probe", [ slide ])
            console.log("[SELFTEST-BLACKOUT] live live=" + LiveOutputService.live)
            selfTestBlackoutPress.restart()
        }
    }

    Timer {
        id: selfTestBlackoutPress
        interval: 6000
        onTriggered: {
            selftest.boVisible = SelfTest.itemVisible("selfTestWallBlackout")
            SelfTest.clickItem("selfTestWallBlackout")
            selfTestBlackoutPressed.restart()
        }
    }

    Timer {
        id: selfTestBlackoutPressed
        interval: 2500
        onTriggered: {
            selftest.boPressed = LiveOutputService.blackedOut
            console.log("[SELFTEST-BLACKOUT] pressed visible=" + selftest.boVisible
                        + " blackedOut=" + selftest.boPressed
                        + " live=" + LiveOutputService.live)
            // The wall AS RENDERED with the blackout up — the control's lit row
            // and caption next to the tiles it just emptied (CWD is build/).
            SelfTest.grab("selfTestMonitorWall", "shot_blackout_wall.png")
            selfTestBlackoutEnd.restart()
        }
    }

    Timer {
        id: selfTestBlackoutEnd
        interval: 4000
        onTriggered: {
            // The same control, once lit: this press is the way OUT of a blackout
            // and must put the content back without restarting the session.
            SelfTest.clickItem("selfTestWallBlackout")
            selfTestBlackoutEnded.restart()
        }
    }

    Timer {
        id: selfTestVideoPerfStart
        running: typeof SelfTestVideoPerf !== "undefined" && SelfTestVideoPerf
        interval: 9000           // boot + the roster, like the other scenarios
        onTriggered: {
            selftest.vpLabel = ""
            for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
                const row = VideoSourceListModel.getSource(i)
                const label = String(row && row.sublabel ? row.sublabel : "").trim()
                if (String(row.kind || "") !== "camera" || label === "")
                    continue
                selftest.vpLabel = label
                break
            }
            if (selftest.vpLabel !== "")
                LiveOutputService.takeInput(selftest.vpLabel, "camera", "")
            const slide = {
                valid: true,
                title: "Video Perf Probe",
                text: "video perf probe",
                background: "",
                blocks: [ { kind: "text", text: "video perf probe", x: 60, y: 60,
                            width: 630, height: 300, meta: { fontSize: 48 } } ]
            }
            LiveOutputService.goLiveWithSlides("Video Perf Probe", [ slide ])
            console.log("[SELFTEST-VIDEOPERF] take label=" + JSON.stringify(selftest.vpLabel)
                        + " taken=" + JSON.stringify(String(LiveOutputService.inputLabel))
                        + " live=" + LiveOutputService.live
                        + " outputs=" + OutputListModel.rowCount())
            selftest.vpSamples = 0
            selftest.vpFrames = ({})
            selfTestVideoPerfWarm.restart()
        }
    }

    Timer {
        interval: 16
        repeat: true
        running: typeof SelfTestVideoFps !== "undefined" && SelfTestVideoFps
        onTriggered: {
            const t = Date.now()
            if (selftest.vfLastGui > 0) {
                const gap = t - selftest.vfLastGui
                selftest.vfGuiSum += gap
                selftest.vfGuiN += 1
                if (gap > selftest.vfGuiMax) selftest.vfGuiMax = gap
            }
            selftest.vfLastGui = t
        }
    }

    Timer {
        id: selfTestVideoFpsStart
        running: typeof SelfTestVideoFps !== "undefined" && SelfTestVideoFps
        interval: 9000
        onTriggered: {
            // VGR_VIDEOFPS_GPU=1: measure the GPU renderer; the user's own choice is put back at the end.
            if (typeof SelfTestVideoGpu !== "undefined" && SelfTestVideoGpu) {
                selftest.vfGpuBefore = SettingsService.value("preferences.hardwareAcceleration")
                SettingsService.setValue("preferences.hardwareAcceleration", true)
                console.log("[SELFTEST-VIDEOFPS] GPU renderer requested (was " + selftest.vfGpuBefore + ")")
            }
            let label = ""
            for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
                const row = VideoSourceListModel.getSource(i)
                const l = String(row && row.sublabel ? row.sublabel : "").trim()
                if (String(row.kind || "") === "camera" && l !== "") { label = l; break }
            }
            if (label !== "")
                LiveOutputService.takeInput(label, "camera", "")
            LiveOutputService.goLiveWithSlides("Video Rate Probe", [ {
                valid: true, title: "Video Rate Probe", text: "video rate probe", background: "",
                blocks: [ { kind: "text", text: "video rate probe", x: 60, y: 300, width: 630,
                            height: 70, meta: { fontSize: 28 } } ] } ])
            console.log("[SELFTEST-VIDEOFPS] camera=" + JSON.stringify(label) + " file="
                        + JSON.stringify(String(SelfTestVideoFpsFile)))
            selftest.vfPhase = "camera"
            selftest.vfSamples = 0
            selftest.vfPrev = ({})
            selfTestVideoFpsWarm.restart()
        }
    }

    Timer {
        id: selfTestCardPreviewStart
        running: typeof SelfTestCardPreview !== "undefined" && SelfTestCardPreview
        interval: 9000
        onTriggered: {
            for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
                const row = VideoSourceListModel.getSource(i)
                if (String(row.kind || "") === "camera" && String(row.sublabel || "").trim() !== "") {
                    selftest.cpCam = String(row.sublabel).trim(); break
                }
            }
            for (let i = 0; i < AudioInputListModel.rowCount(); ++i) {
                const row = AudioInputListModel.getInput(i)
                if (String(row.sublabel || "").trim() !== "") { selftest.cpMic = String(row.sublabel).trim(); break }
            }
            console.log("[SELFTEST-CARD] camera=" + JSON.stringify(selftest.cpCam) + " mic=" + JSON.stringify(selftest.cpMic))
            selftest.cpRev0 = Number(LiveOutputService.inputRev)
            // The real pane: open the Media tab, show the Buses, hold each bus card like a click would.
            SelfTest.clickItem("selfTestTab_media")
            selfTestCardPreviewHold.start()
        }
    }

    Timer {
        id: selfTestCardPreviewHold
        interval: 2000
        onTriggered: {
            const pane = SelfTest.findItem("selfTestMediaPane")
            console.log("[SELFTEST-CARD] pane=" + (pane ? "found" : "MISSING"))
            if (!pane) { SelfTest.quit(); return }
            pane.showAllBuses = true
            pane.selection = "inputs"
            const rows = pane.inputRows
            console.log("[SELFTEST-CARD] bus rows=" + JSON.stringify(rows))
            for (let i = 0; i < rows.length; ++i) {
                const b = BusListModel.getBus(Number(rows[i]))
                const vr = b.routedVideoSources || []
                let why = ""
                for (const r of vr) {
                    const c = VideoSourceListModel.getSource(r)
                    why += " [src " + r + " kind=" + c.kind + " label=" + JSON.stringify(c.sublabel)
                           + " healthy=" + LiveOutputService.inputHealthy(String(c.sublabel || "").trim(), String(c.kind || ""))
                           + " available=" + LiveOutputService.inputAvailable(String(c.sublabel || "").trim(), String(c.kind || "")) + "]"
                }
                console.log("[SELFTEST-CARD] bus " + rows[i] + " type=" + b.type + " muted=" + b.muted + " level=" + b.level
                            + " videoRoutes=" + vr.length + " audioRoutes=" + (b.routedAudioInputs || []).length + why)
                pane.toggleBusMonitorPreview(Number(rows[i]))
            }
            // The monitor tiles BEFORE going live: a media file taken to the output preview.
            // What a double-click on the Camera bus does: take its media source to the output preview.
            pane.toggleVideoSourcePreview(2)
            console.log("[SELFTEST-CARD] held: videoBusId=" + pane.busMonitorVideoBusId + " audioBusId=" + pane.busMonitorAudioBusId
                        + " previews=" + JSON.stringify(LiveOutputService.cardPreviews)
                        + " metered=" + JSON.stringify(pane.meteredLabels))
            selfTestCardPreviewSample.start()
        }
    }

    Timer {
        id: selfTestCardPreviewSample
        interval: 1000
        repeat: true
        onTriggered: {
            const list = EngineBridge.inputMeterList()
            let peaks = "none"
            for (let i = 0; i < list.length; ++i)
                if (String(list[i].label || "") === selftest.cpMic)
                    peaks = JSON.stringify(list[i].peaks) + " ch=" + list[i].channelCount
            console.log("[SELFTEST-CARD] t=" + selftest.cpTicks + " mediaRev=" + Number(LiveOutputService.mediaRev)
                        + " decoded=" + Number(LiveOutputService.mediaFramesDecoded())
                        + " busMeterPeaks=" + (function () {
                            const l = EngineBridge.inputMeterList(); const p = []
                            for (let i = 0; i < l.length; ++i) p.push(String(l[i].label).slice(-14) + ":" + JSON.stringify(l[i].peaks))
                            return p.join(" ") })()
                        + " gui=" + (selftest.vfGuiN > 0 ? (selftest.vfGuiSum / selftest.vfGuiN).toFixed(1) : "-") + "/" + selftest.vfGuiMax.toFixed(0)
                        + " producing=" + LiveOutputService.inputProducing(selftest.cpCam)
                        + " inputRev+=" + (Number(LiveOutputService.inputRev) - selftest.cpRev0)
                        + " meters=" + list.length + " micPeaks=" + peaks)
            if (selftest.cpTicks === 3) {
                const pane = SelfTest.findItem("selfTestMediaPane")
                const rows = pane ? pane.inputRows : []
                for (let i = 0; i < rows.length; ++i)
                    SelfTest.grab("selfTestBusCard_" + rows[i], "cp_card_" + rows[i] + ".png")
                selftest.selfTestTileFacts("pre")
                selfTestCardPreviewWindowsEarly.start()   // the real output windows, same moment
                console.log("[SELFTEST-CARD] tile state: mediaOnAir=" + LiveOutputService.mediaOnAir + " path=" + LiveOutputService.mediaPath
                            + " live=" + LiveOutputService.live + " inputLabel=" + JSON.stringify(LiveOutputService.inputLabel)
                            + " mediaIsAudio=" + LiveOutputService.mediaIsAudio + " name=" + LiveOutputService.mediaName)
            }
            if (++selftest.cpTicks >= 8) {
                selfTestCardPreviewSample.stop()
                // ---- GO LIVE PHASE --------------------------------------------------------------
                // THE SAME TAKE, NOW LIVE. A tile draws a media file with LiveMediaSurface on both
                // sides of GO LIVE, so the grabs taken here must show the same kind of picture as the
                // pre-live ones — a swap to the engine's frame would show up as a changed grab.
                console.log("[SELFTEST-CARD] pressing GO LIVE (live before=" + LiveOutputService.live + ")")
                LiveOutputService.goLive()
                selfTestCardPreviewLive.start()
            }
        }
    }

    Timer {
        running: typeof SelfTestBusList !== "undefined" && SelfTestBusList > 0
        interval: 5000
        onTriggered: selfTestBusList.restart()
    }
    Timer {
        running: typeof SelfTestBusFlow !== "undefined" && SelfTestBusFlow
        interval: 5000           // boot, then the scenario paces itself
        onTriggered: {
            EngineBridge.refreshDevices()
            selfTestBusFlow.restart()
        }
    }
    Timer {
        id: selfTestCaptureStart
        running: typeof SelfTestCapture !== "undefined" && SelfTestCapture
        interval: 9000           // boot + the roster, like the other scenarios
        onTriggered: {
            EngineBridge.refreshDevices()
            selfTestCaptureList.restart()
        }
    }
    Timer {
        id: selfTestInputRateStart
        running: typeof SelfTestInputRate !== "undefined" && SelfTestInputRate
        interval: 9000           // boot + the roster, like the other scenarios
        onTriggered: {
            for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
                const row = VideoSourceListModel.getSource(i)
                const label = String(row && row.sublabel ? row.sublabel : "").trim()
                if (String(row.kind || "") !== "camera" || label === "")
                    continue
                selftest.irLabel = label
                break
            }
            if (selftest.irLabel === "") {
                console.log("[SELFTEST-INPUTRATE] nomedia no camera in the roster")
                SelfTest.quit()
                return
            }
            LiveOutputService.takeInput(selftest.irLabel, "camera", "")
            console.log("[SELFTEST-INPUTRATE] take label=" + JSON.stringify(selftest.irLabel)
                        + " taken=" + JSON.stringify(String(LiveOutputService.inputLabel)))
            selfTestInputRateWarm.restart()
        }
    }

    Timer {
        id: selfTestStyleBgStart
        running: typeof SelfTestStyleBg !== "undefined" && SelfTestStyleBg
        interval: 12000          // boot + first QML frame, like the other scenarios
        onTriggered: {
            if (StyleListModel.rowCount() === 0)
                StyleListModel.addStyle()
            selftest.bsStyleRow = 0
            selftest.bsStyleId = String(StyleListModel.data(
                StyleListModel.index(0, 0), StyleListModel.IdRole))
            selftest.bsOriginalImage = String(StyleListModel.getStyle(0).backgroundImage)
            // The tile under test is the SHOW wall's first tile — the surface the
            // operator was looking at when they reported this.
            selftest.bsTileItem = selftest.bsFindTile(SelfTest.findItem("selfTestMonitorWall"), 0)
            selftest.bsTileIndex = (selftest.bsTileItem && selftest.bsTileItem.index !== undefined)
                ? Number(selftest.bsTileItem.index) : 0
            // The premise: THAT tile's output wears a style with NO background
            // image (the "selected the style when there was no bg image" state).
            const beforeStyle = OutputListModel.getOutput(selftest.bsTileIndex)
            selftest.bsOriginalStyleId = String(beforeStyle && beforeStyle.styleId !== undefined
                                              ? beforeStyle.styleId : "")
            OutputListModel.setStyle(selftest.bsTileIndex, selftest.bsStyleId)
            StyleListModel.setBackgroundImage(0, "")
            const probeColor = "#0f0e0d"
            const wasColor = String(StyleListModel.getStyle(selftest.bsStyleRow).backgroundColor)
            StyleListModel.setBackgroundColor(selftest.bsStyleRow, probeColor)
            const seenColor = String(OutputListModel.styleBackground(selftest.bsTileIndex).color)
            StyleListModel.setBackgroundColor(selftest.bsStyleRow, wasColor)
            console.log("[SELFTEST-STYLEBG] identity probe wrote=" + probeColor
                        + " modelSeen=" + seenColor
                        + " sameRoster=" + String(seenColor === probeColor)
                        + " rowForId=" + StyleListModel.rowForId(selftest.bsStyleId))
            const probePrevColor = "#123456"
            const wasPrevColor = String(StyleListModel.getStyle(selftest.bsStyleRow).backgroundColor)
            StyleListModel.setBackgroundColor(selftest.bsStyleRow, probePrevColor)
            const synthetic = {
                valid: true,
                title: "Probe 1:1",
                text: "probe",
                background: "",
                blocks: [ { kind: "text", text: "probe", x: 60, y: 60,
                            width: 600, height: 200, meta: { fontSize: 40 } } ]
            }
            let composed = {}
            try { composed = LiveOutputService.previewWithStyle(synthetic, selftest.bsStyleId) } catch (e) { composed = {} }
            StyleListModel.setBackgroundColor(selftest.bsStyleRow, wasPrevColor)
            const composedBg = String(composed.background !== undefined ? composed.background : "")
            selftest.bsPreviewSameRoster = (composedBg === probePrevColor)
            console.log("[SELFTEST-STYLEBG] preview composition probe wrote=" + probePrevColor
                        + " composedBg=" + JSON.stringify(composedBg)
                        + " blocks=" + String((composed.blocks || []).length)
                        + " sameRoster=" + String(selftest.bsPreviewSameRoster))
            const prevStyle = StyleListModel.getStyle(selftest.bsStyleRow)
            const prevFam = [ String(prevStyle.familyTemplateShows),
                              String(prevStyle.familyTemplateMedia),
                              String(prevStyle.familyTemplateScripture),
                              String(prevStyle.familyTemplateTable) ]
            const famKinds = [ "shows", "media", "scripture", "table" ]
            StyleListModel.setBackgroundColor(selftest.bsStyleRow, "")
            StyleListModel.setBackgroundImage(selftest.bsStyleRow, "")
            StyleListModel.setTemplateKey(selftest.bsStyleRow, "")
            for (let i = 0; i < famKinds.length; ++i)
                StyleListModel.setFamilyTemplateKey(selftest.bsStyleRow, famKinds[i], "")
            let unset = {}
            try { unset = LiveOutputService.previewWithStyle(synthetic, selftest.bsStyleId) } catch (e) { unset = {} }
            let unstyled = {}
            try { unstyled = LiveOutputService.previewWithStyle(synthetic, "") } catch (e) { unstyled = {} }
            StyleListModel.setBackgroundColor(selftest.bsStyleRow, String(prevStyle.backgroundColor))
            StyleListModel.setBackgroundImage(selftest.bsStyleRow, String(prevStyle.backgroundImage))
            StyleListModel.setTemplateKey(selftest.bsStyleRow, String(prevStyle.templateKey))
            for (let i = 0; i < famKinds.length; ++i)
                StyleListModel.setFamilyTemplateKey(selftest.bsStyleRow, famKinds[i], prevFam[i])
            const unsetBg = String(unset.background !== undefined ? unset.background : "")
            const unstyledBg = String(unstyled.background !== undefined ? unstyled.background : "")
            console.log("[SELFTEST-STYLEBG] unnamed background probe composedBg=" + JSON.stringify(unsetBg)
                        + " blocks=" + String((unset.blocks || []).length)
                        + " unpainted=" + String(unsetBg === ""))
            console.log("[SELFTEST-STYLEBG] unstyled default probe composedBg=" + JSON.stringify(unstyledBg)
                        + " blocks=" + String((unstyled.blocks || []).length)
                        + " unpainted=" + String(unstyledBg === ""))
            const bareSlide = { valid: true, title: "", text: "", background: "", blocks: [] }
            const titleOnly = { valid: true, title: "Blank", text: "", background: "", blocks: [] }
            const prevClear = StyleListModel.getStyle(selftest.bsStyleRow).clearBackgroundOnText === true
            StyleListModel.setClearBackgroundOnText(selftest.bsStyleRow, true)
            const cleared = LiveOutputService.previewWithStyle(synthetic, selftest.bsStyleId)
            const bare = LiveOutputService.previewWithStyle(bareSlide, selftest.bsStyleId)
            const titleOnlyOut = LiveOutputService.previewWithStyle(titleOnly, selftest.bsStyleId)
            StyleListModel.setClearBackgroundOnText(selftest.bsStyleRow, prevClear)
            const suppressed = String(cleared.suppressStyleImage === true)
            const keptBare = String(bare.suppressStyleImage === false)
            const keptTitleOnly = String(titleOnlyOut.suppressStyleImage === false)
            console.log("[SELFTEST-STYLEBG] style image rule contentSup=" + suppressed
                        + " blankCarrierSup=" + keptBare
                        + " titleOnlySup=" + keptTitleOnly
                        + " ok=" + String(suppressed === "true" && keptBare === "true"
                                          && keptTitleOnly === "true"))
            const mediaSlide = {
                valid: true, title: "", text: "", background: "",
                blocks: [ { kind: "camera", text: "", x: 40, y: 40,
                            width: 300, height: 200,
                            meta: { source: "Camera 1" } } ]
            }
            let frMedia = {}
            let frText = {}
            try { frMedia = LiveOutputService.previewWithStyle(mediaSlide, "") } catch (e) { frMedia = {} }
            try { frText = LiveOutputService.previewWithStyle(synthetic, "") } catch (e) { frText = {} }
            const frMediaOn = frMedia.framePriority === true
            const frTextOn = frText.framePriority === true
            console.log("[SELFTEST-STYLEBG] frame rule mediaSlide=" + String(frMediaOn)
                        + " textSlide=" + String(frTextOn)
                        + " ok=" + String(frMediaOn === true && frTextOn === false))
            console.log("[SELFTEST-STYLEBG] setup style=" + selftest.bsStyleId
                        + " outputs=" + OutputListModel.rowCount()
                        + " styles=" + StyleListModel.rowCount())
            selfTestStyleBgCleared.restart()
        }
    }

    Timer {
        id: selfTestStyleBgCleared
        interval: 1200
        onTriggered: {
            selftest.bsReport("cleared")
            selftest.bsImage = selftest.bsFindImage()
            if (selftest.bsImage === "") {
                console.log("[SELFTEST-STYLEBG] no usable image file on this machine — cannot exercise the image path")
                SelfTest.quit()
                return
            }
            StyleListModel.setBackgroundImage(0, selftest.bsImage)
            selfTestStyleBgAdded.restart()
        }
    }

    Timer {
        id: selfTestHeaderStart
        running: typeof SelfTestHeader !== "undefined" && SelfTestHeader
        interval: 6000              // boot + the first QML frame, like the other scenarios
        onTriggered: {
            SelfTest.activate()
            selftest.headerSizes = [
                { label: "launch",  w: Math.round(window.width), h: Math.round(window.height) },
                { label: "minimum", w: Math.round(window.minimumWidth), h: Math.round(window.minimumHeight) },
                { label: "mid",     w: Math.round((window.width + window.minimumWidth) / 2),
                                    h: Math.round((window.height + window.minimumHeight) / 2) }
            ]
            selftest.headerStep = 0
            selfTestHeaderStep.restart()
        }
    }

    Timer {
        id: selfTestMetaStart
        running: typeof SelfTestMetaPalette !== "undefined" && SelfTestMetaPalette
        interval: 9000              // boot, then a show to put on the canvas
        onTriggered: {
            SelfTest.activate()
            window.currentView = "edit"
            editScreen.newShow()
            selfTestMetaAddMenu.restart()
        }
    }

    Timer {
        id: selfTestMetaAddMenu
        interval: 2500              // the edit screen and its canvas
        onTriggered: {
            selftest.metaAll = MetadataFields.all
            if (selftest.metaAll.length < 2 || !SelfTest.findItem("selfTestCanvas")) {
                console.log("[SELFTEST-METAPAL] cannot run fields=" + selftest.metaAll.length
                            + " canvas=" + (SelfTest.findItem("selfTestCanvas") ? "yes" : "no"))
                SelfTest.quit()
                return
            }
            selftest.metaClickToken = String(selftest.metaAll[0].token)
            selftest.metaDragToken = String(selftest.metaAll[selftest.metaAll.length - 1].token)
            SelfTest.clickItem("selfTestAddChip")
            selfTestMetaMenuOpen.restart()
        }
    }

    Timer {
        id: selfTestMetaMenuOpen
        interval: 1200              // the + menu's open
        onTriggered: {
            if (!editScreen.addMenuOpen || !SelfTest.findItem("selfTestAddKindChip_metadata")) {
                console.log("[SELFTEST-METAPAL] the + menu did not open (open=" + editScreen.addMenuOpen
                            + ")")
                SelfTest.quit()
                return
            }
            SelfTest.clickItem("selfTestAddKindChip_metadata")
            selfTestMetaPaletteOpen.restart()
        }
    }

    Timer {
        id: selfTestMetaPaletteOpen
        interval: 1200
        onTriggered: {
            const pal = SelfTest.findItem("selfTestMetadataPalette")
            const open = editScreen.metadataPaletteOpen
            const clickChip = SelfTest.findItem(selftest.metaChipName(selftest.metaClickToken))
            const dragChip = SelfTest.findItem(selftest.metaChipName(selftest.metaDragToken))
            console.log("[SELFTEST-METAPAL] palette open=" + open
                        + " item=" + (pal ? "yes" : "no")
                        + " visible=" + (pal ? pal.visible : "?")
                        + " fields=" + selftest.metaAll.length
                        + " clickToken=" + selftest.metaClickToken
                        + " dragToken=" + selftest.metaDragToken)
            if (!open || !pal || !pal.visible || !clickChip || !dragChip) {
                console.log("[SELFTEST-METAPAL] palette unusable open=" + open
                            + " clickChip=" + (clickChip ? "yes" : "no")
                            + " dragChip=" + (dragChip ? "yes" : "no"))
                SelfTest.quit()
                return
            }
            // Hover it first: the palette is meant to explain itself, so the
            // field under the pointer publishes its own sentence.
            const c = SelfTest.itemCenter(selftest.metaChipName(selftest.metaClickToken))
            SelfTest.move(c.x, c.y)
            selfTestMetaHint.restart()
        }
    }

    Timer {
        id: selfTestMetaHint
        interval: 700
        onTriggered: {
            const want = String(selftest.metaAll[0].hint)
            const got = String(editScreen.metadataHint)
            console.log("[SELFTEST-METAPAL] hint got=" + JSON.stringify(got)
                        + " want=" + JSON.stringify(want) + " hintOk=" + (got === want))
            selftest.metaKeysBefore = selftest.metaCanvasKeys()
            SelfTest.clickItem(selftest.metaChipName(selftest.metaClickToken))
            selfTestMetaClick.restart()
        }
    }

    Timer {
        id: selfTestMetaClick
        interval: 1000
        onTriggered: {
            const key = selftest.metaNewKey()
            const f = selftest.metaFacts(key)
            selftest.metaClickKey = key
            console.log("[SELFTEST-METAPAL] click token=" + selftest.metaClickToken
                        + " newKey=" + JSON.stringify(key)
                        + " delegate=" + (f ? "yes" : "no")
                        + " text=" + JSON.stringify(f ? f.text : "")
                        + " at=" + (f ? Math.round(f.x) + "," + Math.round(f.y) : "?")
                        + " textOk=" + (!!f && f.text === selftest.metaClickToken)
                        + " box=" + (f ? Math.round(f.w) + "x" + Math.round(f.h) : "?")
                        + " font=" + (f ? String(f.font) : "?")
                        + " autoSize=" + JSON.stringify(f ? f.autoSize : "")
                        + " styledOk=" + (!!f && f.font === 40 && f.autoSize === "shrinkToFit")
                        + " bind=" + JSON.stringify(f ? f.bind : "")
                        + " wantBind=" + JSON.stringify(String(selftest.metaAll[0].bind === undefined ? "" : selftest.metaAll[0].bind))
                        + " bindOk=" + (!!f && f.bind === String(selftest.metaAll[0].bind === undefined ? "" : selftest.metaAll[0].bind)))
            if (!f) {
                SelfTest.quit()
                return
            }
            const canvas = SelfTest.findItem("selfTestCanvas")
            selftest.metaDropAt = { x: Math.round(canvas.width * 0.62),
                                  y: Math.round(canvas.height * 0.30) }
            const target = canvas.mapToItem(null, selftest.metaDropAt.x, selftest.metaDropAt.y)
            selftest.metaDragTo = { x: target.x, y: target.y }
            const chip = SelfTest.itemCenter(selftest.metaChipName(selftest.metaDragToken))
            SelfTest.move(8, 8)     // no WM_MOUSEMOVE fires if the cursor is already there
            SelfTest.press(chip.x, chip.y)
            SelfTest.move((chip.x + target.x) / 2, (chip.y + target.y) / 2)
            SelfTest.move(target.x, target.y)
            selfTestMetaDrop.restart()
        }
    }

    Timer {
        id: selfTestMetaDrop
        interval: 500               // a beat for the drag layer to carry it across
        onTriggered: {
            SelfTest.release(selftest.metaDragTo.x, selftest.metaDragTo.y)
            selftest.selfTestMetaRead.restart()
        }
    }
}
