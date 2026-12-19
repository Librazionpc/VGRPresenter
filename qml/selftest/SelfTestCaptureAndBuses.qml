import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Card previews, output windows, capture, the bus list and flow, the header: state and helpers.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestOutputStyles, before SelfTestProbesStartup): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestOutputStyles {
    id: selftest

    // ids other files use
    property alias selfTestCardPreviewWindowsEarly: selfTestCardPreviewWindowsEarly
    property alias selfTestCardPreviewLive: selfTestCardPreviewLive
    property alias selfTestBusList: selfTestBusList
    property alias selfTestBusFlow: selfTestBusFlow
    property alias selfTestCaptureList: selfTestCaptureList
    property alias selfTestInputRateWarm: selfTestInputRateWarm
    property alias selfTestStyleBgAdded: selfTestStyleBgAdded
    property alias selfTestHeaderStep: selfTestHeaderStep

    // ---- MEDIA-PANE CARD PREVIEW (VGR_CARDPREVIEW_TEST=1) ---------------------------------------------
    // What a card does when it is held: the camera card's live thumbnail (previewInput -> producing +
    // inputRev) and a microphone card's L/R meter (startInputMeter -> peaks). Logged once a second.
    property string cpCam: ""
    property string cpMic: ""
    property int cpTicks: 0
    property int cpRev0: 0
    // The GO LIVE phase of the card-preview scenario: grab the SAME tiles once the session is live.
    Timer {
        id: selfTestCardPreviewLive
        interval: 5000
        onTriggered: {
            console.log("[SELFTEST-CARD] live phase: live=" + LiveOutputService.live
                        + " mediaOnAir=" + LiveOutputService.mediaOnAir
                        + " name=" + LiveOutputService.mediaName
                        + " frameRev=" + Number(LiveOutputService.frameRev))
            selftest.selfTestTileFacts("live")
            selfTestCardPreviewStage.start()
        }
    }
    // THE OTHER TWO SURFACES THAT SHOW THE SAME FILE: the centre page (ShowCenter — what the Stage tab
    // puts on screen) and the library's own grid card. Both draw through the same shared surface as the
    // monitor tiles, so both grabs must show the file's picture, not a poster or a blank.
    Timer {
        id: selfTestCardPreviewStage
        interval: 1400
        // The folder this run put in the library for the card, and whether it was already there: it is
        // removed at the end either way, so the scenario is idempotent and leaves no trace.
        property string folder: ""
        property bool folderWasPresent: false
        onTriggered: {
            // The file needs a CARD for the grid surface to be testable at all, so its folder goes in
            // the library first (a no-op when the folder is already there).
            // The folder of the file the run was given (VGR_VIDEOFPS_FILE) — no machine's own path is
            // baked in. Without a file there is nothing to stage, so the phase ends cleanly.
            const given = typeof SelfTestVideoFpsFile !== "undefined" ? String(SelfTestVideoFpsFile) : ""
            const folder = given.replace(/[\\/][^\\/]*$/, "")
            if (folder === "" || folder === given) {
                console.log("[SELFTEST-CARD] stage phase: no VGR_VIDEOFPS_FILE — skipped")
                SelfTest.quit()
                return
            }
            const folders = MediaLibraryService.folders
            let present = false
            for (let i = 0; i < folders.length; ++i)
                if (String(folders[i].path) === folder)
                    present = true
            if (!present)
                MediaLibraryService.addFolderPath(folder)
            selfTestCardPreviewStage.folder = folder
            selfTestCardPreviewStage.folderWasPresent = present
            const pane = SelfTest.findItem("selfTestMediaPane")
            if (pane) {
                pane.selection = "all"          // the grid again (the take phase used the Buses list)
                // ASK FOR THE ROWS, never rely on onSelectionChanged: when the selection was already
                // "all" that handler does not fire, and the grid kept whatever it read before the
                // library's scan had published (it read nothing, so it drew the empty state).
                pane.reload()
            }
            console.log("[SELFTEST-CARD] stage phase: folder=" + folder + " present=" + present)
            selfTestCardPreviewStageGrab.start()
        }
    }
    Timer {
        id: selfTestCardPreviewStageGrab
        interval: 3200
        onTriggered: {
            // THE LIBRARY'S OWN PREVIEW: the card holding the file that is on air, grabbed as it is drawn
            // (no poster, no thumbnail — the shared surface's picture).
            const path = String(LiveOutputService.mediaPath)
            const card = SelfTest.findItem("selfTestMediaTile:" + path)
            SelfTest.grab("selfTestMediaPane", "cp_grid.png")
            console.log("[SELFTEST-CARD] grid phase: card=" + (card ? "found" : "MISSING")
                        + " cards=" + (SelfTest.findItem("selfTestMediaPane") ? "pane" : "-")
                        + " path=" + JSON.stringify(path))
            // THE USER'S OWN GESTURE: a click on the card, which is what puts the file on the centre page
            // (and what the splash above it waits for).
            if (card)
                SelfTest.clickItem("selfTestMediaTile:" + path)
            selfTestCardPreviewStageClick.start()
        }
    }
    Timer {
        id: selfTestCardPreviewStageClick
        interval: 2500
        onTriggered: {
            const sc = SelfTest.findItem("selfTestShowCenter")
            SelfTest.grab("selfTestMainScreen", "cp_stage.png")
            if (sc)
                SelfTest.grab("selfTestShowCenter", "cp_view.png")
            console.log("[SELFTEST-CARD] stage grabs: centre="
                        + (sc ? ("visible=" + sc.visible + " size=" + Math.round(sc.width) + "x"
                                 + Math.round(sc.height)) : "MISSING")
                        + " centerItem=" + JSON.stringify(showScreen.centerItem)
                        + " onAir=" + LiveOutputService.mediaOnAir)
            // The scenario's folder entry goes away again: it exists only to give this file a card, so the
            // library is left as it was found instead of carrying the test's folder from run to run.
            const usedFolder = selfTestCardPreviewStage.folder
            if (usedFolder !== "")
                MediaLibraryService.removeFolder(usedFolder)
            showScreen.centerItem = null
            selfTestCardPreviewWindows.start()
        }
    }
    // ---- THE OUTPUT WINDOWS BEFORE GO LIVE ----------------------------------------------------
    // Before the session is live no frame is flowing, so each window shows its OWN state — the media file
    // where its route is open, the checkerboard where nothing paints — which is what the tile grabs are
    // read against. (After GO LIVE every window draws the engine's frame, a different picture, so the
    // empty state has to be grabbed here as well as there.)
    Timer {
        id: selfTestCardPreviewWindowsEarly
        interval: 500
        onTriggered: {
            outputWindows.selfTestForceVisible = true
            selfTestCardPreviewWindowsEarlyGrab.start()
        }
    }
    Timer {
        id: selfTestCardPreviewWindowsEarlyGrab
        interval: 1000
        onTriggered: {
            const wins = SelfTest.windows()
            let grabbed = 0
            for (let i = 0; i < wins.length; ++i) {
                const name = String(wins[i].objectName ?? "")
                if (name.indexOf("outputWindow_") !== 0)
                    continue
                if (SelfTest.grabWindow(name, "cp_early_" + name + ".png"))
                    grabbed++
            }
            outputWindows.selfTestForceVisible = false
            console.log("[SELFTEST-CARD] early window phase: grabbed=" + grabbed
                        + " live=" + LiveOutputService.live
                        + " mediaOnAir=" + LiveOutputService.mediaOnAir)
        }
    }
    // ---- THE REAL OUTPUT WINDOWS, GRABBED THE SAME WAY -----------------------------------------
    // An output window is its own top-level QQuickWindow (OutputWindow.qml), so it is grabbed BY NAME
    // (SelfTest.grabWindow): the monitor tile had a pixel test while the real output it stands for had
    // none. Forced visible because a window is otherwise only up with an output live on a real screen,
    // and this machine has none — the grab is of the window's own content, which is what the tile test
    // reads too, so the empty state (checkerboard / black) can be compared surface to surface.
    Timer {
        id: selfTestCardPreviewWindows
        interval: 900
        onTriggered: {
            outputWindows.selfTestForceVisible = true
            selfTestCardPreviewWindowsGrab.start()
        }
    }
    Timer {
        id: selfTestCardPreviewWindowsGrab
        interval: 1400
        onTriggered: {
            const wins = SelfTest.windows()
            let grabbed = 0
            for (let i = 0; i < wins.length; ++i) {
                const name = String(wins[i].objectName ?? "")
                if (name.indexOf("outputWindow_") !== 0)
                    continue
                if (SelfTest.grabWindow(name, "cp_" + name + ".png"))
                    grabbed++
            }
            console.log("[SELFTEST-CARD] window phase: windows=" + wins.length
                        + " grabbed=" + grabbed
                        + " live=" + LiveOutputService.live
                        + " mediaOnAir=" + LiveOutputService.mediaOnAir
                        + " mediaName=" + LiveOutputService.mediaName)
            outputWindows.selfTestForceVisible = false
            // Give the folder removal time to reach the settings store before the process exits (a
            // 1.5 s quit left the test's folder in the user's library).
            selfTestCardPreviewQuit.start()
        }
    }
    Timer {
        id: selfTestCardPreviewQuit
        interval: 4000
        onTriggered: SelfTest.quit()
    }
    // ---- Program-feed rate for a held camera (VGR_INPUTRATE_TEST=1) ----------
    property string irLabel: ""
    property real irFirst: 0
    Timer {
        id: selfTestInputRateWarm
        interval: 4000           // the tap opens off-thread; give it frames first
        onTriggered: {
            selftest.irFirst = LiveOutputService.inputRev
            selfTestInputRateWindow.restart()
        }
    }
    Timer {
        id: selfTestInputRateWindow
        interval: 5000
        onTriggered: {
            const revs = LiveOutputService.inputRev - selftest.irFirst
            console.log("[SELFTEST-INPUTRATE] measured label=" + JSON.stringify(selftest.irLabel)
                        + " revs=" + revs + " fps=" + (revs / 5).toFixed(1)
                        + " live=" + LiveOutputService.inputLive)
            LiveOutputService.clearInput()
            console.log("[SELFTEST-INPUTRATE] done")
            SelfTest.quit()
        }
    }
    // ---- Display + window capture as a live input (VGR_CAPTURE_TEST=1; tools/selftest/run_capture_test.sh) ----
    property var capTargets: []          // [{ kind: "display"|"window", label }]
    property int capIndex: 0
    property real capFirst: 0
    function capNext() {
        if (selftest.capIndex >= selftest.capTargets.length) {
            LiveOutputService.clearInput()
            console.log("[SELFTEST-CAPTURE] done")
            SelfTest.quit()
            return
        }
        const t = selftest.capTargets[selftest.capIndex]
        LiveOutputService.takeInput(t.label, "screen", "")
        console.log("[SELFTEST-CAPTURE] take kind=" + t.kind + " label=" + JSON.stringify(t.label)
                    + " taken=" + JSON.stringify(String(LiveOutputService.inputLabel)))
        selfTestCaptureWarm.restart()
    }
    Timer {
        id: selfTestCaptureList
        interval: 4000           // refreshDevices enumerates off-thread; devicesChanged lands within this
        onTriggered: {
            const own = {}
            const tops = SelfTest.windows()
            for (let i = 0; i < tops.length; ++i)
                if (String(tops[i].title || "") !== "") own[String(tops[i].title)] = true
            let display = null, win = null, displays = 0, windows = 0, ownListed = 0
            const devs = EngineBridge.screenDevices || []
            for (let i = 0; i < devs.length; ++i) {
                const d = devs[i]
                const id = String(d.id || "")
                const label = String(d.label || "")
                if (id.indexOf("win:") === 0) {
                    ++windows
                    if (own[label]) { ++ownListed; continue }
                    if (!win && label !== "") win = { kind: "window", label: label }
                } else {
                    ++displays
                    if (!display && label !== "") display = { kind: "display", label: label }
                }
            }
            console.log("[SELFTEST-CAPTURE] list displays=" + displays + " windows=" + windows + " own=" + ownListed)
            selftest.capTargets = [display, win].filter(function (t) { return t !== null })
            selftest.capIndex = 0
            selftest.capNext()
        }
    }
    Timer {
        id: selfTestCaptureWarm
        interval: 4000           // the capture opens off-thread; let the first frames arrive
        onTriggered: {
            selftest.capFirst = LiveOutputService.inputRev
            selfTestCaptureWindow.restart()
        }
    }
    Timer {
        id: selfTestCaptureWindow
        interval: 5000
        onTriggered: {
            const t = selftest.capTargets[selftest.capIndex]
            const revs = LiveOutputService.inputRev - selftest.capFirst
            console.log("[SELFTEST-CAPTURE] measured kind=" + t.kind + " label=" + JSON.stringify(t.label)
                        + " revs=" + revs + " fps=" + (revs / 5).toFixed(1)
                        + " failure=" + JSON.stringify(String(EngineBridge.previewFailure(t.label) || "")))
            LiveOutputService.clearInput()
            ++selftest.capIndex
            selftest.capNext()
        }
    }
    // ---- The Media > Buses list (VGR_BUSLIST_TEST=1, =2, =3; tools/selftest/run_bus_list_test.sh) ----
    // Run 1 adds a bus through Add Bus. Run 2 is a NEW process: the bus must still be listed, and is then taken off
    // again through its menu, which must not delete it. Uses the first bus that is not in the list, and leaves it out.
    // Run 3 is the same rule on Settings · Routing. No delete is ever confirmed, and the bus goes back on or off the
    // board as it was found.
    property bool listWasOnBoard: false
    property string listMic: ""
    // The first microphone on a sound bus that is wired somewhere: what Routing's L/R and moving wires read.
    function listWiredMic() {
        const rows = Array.from(RoutingService.rows)
        for (let b = 0; b < BusListModel.rowCount(); ++b) {
            if (!rows.some((o) => Array.from(o.audioBuses || []).some((w) => Number(w) === b)))
                continue
            for (const r of (BusListModel.getBus(b).routedAudioInputs || [])) {
                const d = AudioInputListModel.getInput(r)
                if (d && d.kind === "device" && String(d.sublabel || "").trim() !== "")
                    return String(d.sublabel).trim()
            }
        }
        return ""
    }
    function listMicSnapshot() {
        return SoundLevels.snapshot(EngineBridge.inputLevels, selftest.listMic)
    }
    function listAction(bar, id) {
        const found = Array.from(bar.actions).filter((a) => a.id === id)
        return found.length > 0 ? found[0] : null
    }
    function listRoutingStep(step) {
        if (step === 0) {
            SelfTest.activate()
            selftest.listBusCount = BusListModel.rowCount()
            let row = -1
            for (let i = 0; i < selftest.listBusCount && row < 0; ++i)
                if (BusListModel.getBus(i).onBoard === true)
                    row = i
            selftest.listWasOnBoard = row >= 0
            if (row < 0 && selftest.listBusCount > 0) {
                row = 0
                BusListModel.setBusOnBoard(row, true)
            }
            selftest.listCheck(row >= 0, "there is a bus to put on the routing board")
            if (row < 0)
                return false
            selftest.listBusId = Number(BusListModel.getBus(row).id)
            SelfTest.clickItem("selfTestTab_media")   // the Buses cards, for the L/R check at the end
            const tabBar = SelfTest.findItem("selfTestLibraryTabBar")
            const tabs = tabBar && tabBar.tabs ? tabBar.tabs : []
            for (let i = 0; i < tabs.length; ++i)
                if (tabs[i].pane === "media") { tabBar.currentTab = i; break }
            const pane = SelfTest.findItem("selfTestMediaPane")
            if (pane)
                pane.selection = "inputs"
            window.openSettings("routing")
            return true
        }
        if (step === 10) {
            selftest.listCheck(selftest.listMic === "" || selftest.listMicSnapshot() === null,
                             "closing Settings stops listening to the microphone")
            return true
        }
        const screen = SelfTest.findItem("routingScreen")
        const menu = SelfTest.findItem("selfTestRouteCardMenu")
        const bar = SelfTest.findItem("selfTestRouteSelectionBar")
        const row = selftest.listRowOf(selftest.listBusId)
        if (!screen || !menu || !bar || row < 0) {
            selftest.listCheck(false, "Routing is open with the bus still there")
            return false
        }
        const key = screen.keyForBus(row)
        switch (step) {
        case 1:
            screen.openCardMenu(key, screen, 260, 190)
            return true
        case 2: {
            const labels = Array.from(menu.model).map((m) => String(m.label || "")).join(" | ")
            selftest.listCheck(labels.indexOf("Remove from routing") >= 0, "a bus card's menu offers Remove: " + labels)
            selftest.listCheck(labels.indexOf("Delete") < 0, "a bus card's menu has no Delete")
            SelfTest.grabWindow("", "buslist_3_1_routing_menu.png")
            menu.itemActivated("Remove from routing", { id: "unboard" })
            return true
        }
        case 3:
            selftest.listCheck(BusListModel.getBus(row).onBoard !== true, "Remove took the card off the board")
            selftest.listCheck(BusListModel.rowCount() === selftest.listBusCount, "...and no bus was deleted")
            BusListModel.setBusOnBoard(row, true)
            return true
        case 4:
            bar.selection.set([key])
            return true
        case 5: {
            const del = selftest.listAction(bar, "delete")
            selftest.listCheck(del !== null && del.enabled === false, "with only a bus selected, Delete is off")
            SelfTest.grabWindow("", "buslist_3_2_routing_selected.png")
            const style = Array.from(screen.routeKeys()).filter((k) => String(k).indexOf("style:") === 0)
            const out = Array.from(screen.routeKeys()).filter((k) => String(k).indexOf("out:") === 0)
            const other = style.concat(out.reverse())
            if (other.length === 0) {
                console.log("[SELFTEST-BUSLIST] skip mixed selection: no style or output on the board")
                selftest.listStep = 7
                return true
            }
            bar.selection.set([key, other[0]])
            return true
        }
        case 6: {
            const del = selftest.listAction(bar, "delete")
            selftest.listCheck(del !== null && del.enabled === true, "with a bus and another card selected, Delete is on")
            bar.triggered("delete", null)
            return true
        }
        case 7: {
            const ask = SelfTest.findItem("selfTestRouteDeleteConfirm")
            selftest.listCheck(ask !== null && ask.shown, "Delete asks first")
            selftest.listCheck(ask !== null && String(ask.message).indexOf("buses are not deleted") >= 0,
                             "...and says the selected buses are kept")
            selftest.listCheck(ask !== null && ask.styles.length + ask.outputs.length === 1,
                             "...and only the other card is up for deletion")
            SelfTest.grabWindow("", "buslist_3_3_routing_confirm.png")
            if (ask)
                ask.shown = false
            return true
        }
        case 8:
            bar.selection.clear()
            BusListModel.setBusOnBoard(row, selftest.listWasOnBoard)
            selftest.listCheck(BusListModel.rowCount() === selftest.listBusCount, "every bus is still there")
            return true
        case 9: {
            selftest.listMic = selftest.listWiredMic()
            if (selftest.listMic === "") {
                console.log("[SELFTEST-BUSLIST] skip meters: no microphone is on a wired sound bus")
            } else {
                const snap = selftest.listMicSnapshot()
                selftest.listCheck(snap !== null && snap.peaks !== undefined && snap.peaks.length > 0,
                                 "with Routing open, " + selftest.listMic + " is being read for its L/R"
                                 + (snap ? " peaks=" + JSON.stringify(snap.peaks) : ""))
                // A listed bus's card on the Media tab, which nobody has clicked, must show that same level.
                const pane = SelfTest.findItem("selfTestMediaPane")
                for (let b = 0; pane && b < BusListModel.rowCount(); ++b) {
                    const card = SelfTest.findItem("selfTestBusCard_" + b)
                    const want = SoundLevels.busLevels(EngineBridge.inputLevels, b)
                    if (!card || Math.max(want[0], want[1]) <= 0)
                        continue    // not listed, or nothing is arriving on it
                    selftest.listCheck(Math.max(card.busChannelLevels[0], card.busChannelLevels[1]) > 0,
                                     "...and the L/R on " + BusListModel.getBus(b).name + "'s card moves without a click "
                                     + JSON.stringify(Array.from(card.busChannelLevels)))
                }
            }
            SelfTest.grabWindow("", "buslist_3_4_routing_meters.png")
            SelfTest.keys("\u001b")
            return true
        }
        }
        return false
    }
    property int listStep: 0
    property int listBusId: -1
    property int listBusCount: 0
    property int listFailed: 0
    function listCheck(ok, what) {
        if (!ok)
            selftest.listFailed++
        console.log("[SELFTEST-BUSLIST] " + (ok ? "ok   " : "FAIL ") + what)
    }
    function listRowOf(id) {
        for (let i = 0; i < BusListModel.rowCount(); ++i)
            if (Number(BusListModel.getBus(i).id) === id)
                return i
        return -1
    }
    function listListed() {
        const out = []
        for (let i = 0; i < BusListModel.rowCount(); ++i)
            if (BusListModel.getBus(i).inMedia === true)
                out.push(i)
        return out
    }
    Timer {
        id: selfTestBusList
        interval: 3500
        repeat: true
        onTriggered: {
            const pane = SelfTest.findItem("selfTestMediaPane")
            const step = selftest.listStep++
            if (SelfTestBusList === 3) {
                if (selftest.listRoutingStep(step))
                    return
                stop()
                console.log("[SELFTEST-BUSLIST] done failed=" + selftest.listFailed)
                SelfTest.quit()
                return
            }
            if (step === 0) {
                SelfTest.activate()
                SelfTest.clickItem("selfTestTab_media")
                const bar = SelfTest.findItem("selfTestLibraryTabBar")
                const tabs = bar && bar.tabs ? bar.tabs : []
                for (let i = 0; i < tabs.length; ++i)
                    if (tabs[i].pane === "media") { bar.currentTab = i; break }
                if (pane)
                    pane.selection = "inputs"
                selftest.listBusCount = BusListModel.rowCount()
                return
            }
            const listed = selftest.listListed()
            if (step === 1) {
                selftest.listCheck(pane && JSON.stringify(Array.from(pane.inputRows)) === JSON.stringify(listed),
                                 "the pane shows exactly the added buses: " + JSON.stringify(listed)
                                 + " of " + selftest.listBusCount)
                SelfTest.grabWindow("", "buslist_" + SelfTestBusList + "_1_list.png")
                return
            }
            if (SelfTestBusList === 1) {
                if (step === 2) {
                    let row = -1
                    if (SelfTestBusListId >= 0)
                        row = listed.indexOf(selftest.listRowOf(SelfTestBusListId)) < 0 ? selftest.listRowOf(SelfTestBusListId) : -1
                    for (let i = 0; SelfTestBusListId < 0 && i < BusListModel.rowCount() && row < 0; ++i)
                        if (listed.indexOf(i) < 0)
                            row = i
                    selftest.listCheck(row >= 0, "there is a bus that is not in the list yet")
                    if (row < 0) { selftest.listStep = 99; return }
                    selftest.listBusId = Number(BusListModel.getBus(row).id)
                    SelfTest.clickItem("selfTestBusNew")
                    return
                }
                if (step === 3) {
                    selftest.listCheck(SelfTest.itemVisible("newBusPicker_list"), "Add Bus opens on the buses")
                    for (let i = 0; i < BusListModel.rowCount(); ++i)
                        selftest.listCheck((SelfTest.findItem("newBusPicker_bus_" + i) !== null) === (listed.indexOf(i) < 0),
                                         "\"" + BusListModel.getBus(i).name + "\" is offered only if it is not listed")
                    SelfTest.clickItem("newBusPicker_bus_" + selftest.listRowOf(selftest.listBusId))
                    return
                }
                if (step === 4) {
                    SelfTest.grabWindow("", "buslist_1_2_add.png")
                    SelfTest.clickItem("newBusPicker_add")
                    return
                }
                if (step === 5) {
                    const row = selftest.listRowOf(selftest.listBusId)
                    selftest.listCheck(listed.indexOf(row) >= 0, "Add put the bus in the list")
                    selftest.listCheck(pane && Array.from(pane.inputRows).indexOf(row) >= 0, "...and its card is shown")
                    selftest.listCheck(BusListModel.rowCount() === selftest.listBusCount, "...and no bus was created")
                    console.log("[SELFTEST-BUSLIST] added id=" + selftest.listBusId)
                    SelfTest.grabWindow("", "buslist_1_3_added.png")
                    return
                }
            } else {
                if (step === 2) {
                    // Only the bus run 1 added: taking off "the last one" took one of the operator's own out of their list.
                    const row = selftest.listRowOf(SelfTestBusListId)
                    const found = row >= 0 && listed.indexOf(row) >= 0
                    selftest.listCheck(found, "the added bus is still listed after a restart")
                    if (!found) { selftest.listStep = 99; return }
                    selftest.listBusId = Number(BusListModel.getBus(row).id)
                    pane.openBusMenu(SelfTest.findItem("selfTestMediaPane"), row, pane.width * 0.4, 70)
                    return
                }
                if (step === 3) {
                    const menu = SelfTest.findItem("selfTestBusCardMenu")
                    const labels = menu ? Array.from(menu.model).map((m) => String(m.label || "")).join(" | ") : ""
                    selftest.listCheck(labels.indexOf("Remove from this list") >= 0, "the menu offers Remove: " + labels)
                    selftest.listCheck(labels.indexOf("Delete") < 0, "the menu has no Delete")
                    SelfTest.grabWindow("", "buslist_2_2_menu.png")
                    if (menu)
                        menu.itemPicked(0, "unlist")
                    return
                }
                if (step === 4) {
                    const row = selftest.listRowOf(selftest.listBusId)
                    selftest.listCheck(row >= 0, "the removed bus still exists (Audio & Video still has it)")
                    selftest.listCheck(row >= 0 && listed.indexOf(row) < 0, "...and it is off the list")
                    selftest.listCheck(pane && Array.from(pane.inputRows).indexOf(row) < 0, "...and its card is gone")
                    selftest.listCheck(BusListModel.rowCount() === selftest.listBusCount, "...and no bus was deleted")
                    SelfTest.grabWindow("", "buslist_2_3_removed.png")
                    return
                }
            }
            stop()
            console.log("[SELFTEST-BUSLIST] done failed=" + selftest.listFailed)
            SelfTest.quit()
        }
    }

    // ---- Media > Buses, end to end (VGR_BUSFLOW_TEST=1; tools/selftest/run_bus_flow_test.sh) ----
    // What an operator does, with real clicks on this machine's own buses: look, click a bus (preview),
    // double-click it (take), GO LIVE, open New bus. Each step logs what the cards say and saves a screenshot.
    property int flowStep: 0
    property int flowTries: 0
    function flowBusRow(name) {
        for (let i = 0; i < BusListModel.rowCount(); ++i)
            if (String(BusListModel.getBus(i).name).toLowerCase() === name.toLowerCase())
                return i
        return -1
    }
    function flowReport(tag) {
        const parts = []
        for (let i = 0; i < BusListModel.rowCount(); ++i) {
            const card = SelfTest.findItem("selfTestBusCard_" + i)
            if (!card)
                continue
            const label = String(card.heldVideoLabel || "")
            const img = card.stateWinImage
            parts.push(String(BusListModel.getBus(i).name) + "{light=" + card.busStatus
                       + " src=" + JSON.stringify(label)
                       + (label !== "" && card.busType !== "audio"
                          ? " picture=" + (img.visible ? img.sourceSize.width + "x" + img.sourceSize.height : "off") : "")
                       + "}")
        }
        const rows = []
        for (let r = 0; r < VideoSourceListModel.rowCount(); ++r) {
            const v = VideoSourceListModel.getSource(r)
            const l = String(v.sublabel || "")
            rows.push(String(v.name) + "[" + v.kind + " " + JSON.stringify(l)
                      + " reachable=" + LiveOutputService.inputHealthy(l, String(v.kind))
                      + " delivery=" + JSON.stringify(String(LiveOutputService.inputDelivery(l, String(v.kind)))) + "]")
        }
        console.log("[SELFTEST-BUSFLOW] " + tag + " input=" + JSON.stringify(String(LiveOutputService.inputLabel))
                    + " live=" + LiveOutputService.live
                    + " cards=" + JSON.stringify(Array.from(LiveOutputService.cardPreviews)))
        console.log("[SELFTEST-BUSFLOW] " + tag + " buses " + parts.join(" "))
        console.log("[SELFTEST-BUSFLOW] " + tag + " sources " + rows.join(" "))
        if (tag === "03_table_taken")
            for (const o of RoutingService.rows)
                console.log("[SELFTEST-BUSFLOW] output " + o.name + " kind=" + o.kind + " enabled=" + o.enabled
                            + " videoBuses=" + JSON.stringify((o.videoBuses || []).map(
                                (b) => String((BusListModel.getBus(Number(b)) || {}).name))))
        SelfTest.grabWindow("", "busflow_" + tag + ".png")
    }
    function flowTold() {
        return NotificationCenter.items.some((n) => n.topic === "routing.input.unshown")
    }
    function flowPress(name, twice) {
        const row = selftest.flowBusRow(name)
        if (row < 0) {
            console.log("[SELFTEST-BUSFLOW] no bus called " + name)
            return
        }
        const p = SelfTest.itemCenter("selfTestBusCard_" + row)
        if (twice)
            SelfTest.doubleTap(p.x, p.y)
        else
            SelfTest.tap(p.x, p.y)
    }
    Timer {
        id: selfTestBusFlow
        interval: 6000
        repeat: true
        onTriggered: {
            switch (selftest.flowStep++) {
            case 0: {
                SelfTest.activate()
                SelfTest.clickItem("selfTestTab_media")
                const bar = SelfTest.findItem("selfTestLibraryTabBar")
                const tabs = bar && bar.tabs ? bar.tabs : []
                for (let i = 0; i < tabs.length; ++i)
                    if (tabs[i].pane === "media") { bar.currentTab = i; break }
                const pane = SelfTest.findItem("selfTestMediaPane")
                if (pane) {
                    pane.showAllBuses = true
                    pane.selection = "inputs"
                }
                break
            }
            case 1: break
            case 2: selftest.flowReport("01_idle"); selftest.flowPress("The Table", false); break
            case 3:
                selftest.flowReport("02_table_clicked")
                console.log("[SELFTEST-BUSFLOW] " + (selftest.flowTold() ? "ok   " : "FAIL ")
                            + "a click on a bus no output shows says so")
                NotificationCenter.clear()
                selftest.flowPress("The Table", true)
                break
            case 4:
                selftest.flowReport("03_table_taken")
                console.log("[SELFTEST-BUSFLOW] " + (selftest.flowTold() ? "ok   " : "FAIL ")
                            + "the double-click says so again")
                // Whatever the take said is gone, and a plain notice is in the way: GO LIVE must say it itself, first.
                NotificationCenter.clear()
                NotificationCenter.push("info", "Self-test", "a plain notice that was here first")
                LiveOutputService.goLive()
                break
            case 5: {
                // No wire yet: GO LIVE must have said so, no tile shows it, and each empty tile offers to. Press
                // "Show it here" on the first output's tile — that tile must fill — and take the wire off again.
                selftest.flowReport("04_table_live")
                console.log("[SELFTEST-BUSFLOW] " + (selftest.flowTold() ? "ok   " : "FAIL ") + "GO LIVE says no output is showing it")
                const front = NotificationCenter.current
                console.log("[SELFTEST-BUSFLOW] " + (front && front.topic === "routing.input.unshown" ? "ok   " : "FAIL ")
                            + "...and it is shown ahead of the plain notice")
                const tileName = String(OutputListModel.getOutput(0).name)
                const offered = SelfTest.itemVisible("selfTestTileConnect:" + tileName)
                console.log("[SELFTEST-BUSFLOW] " + (offered ? "ok   " : "FAIL ") + tileName + " offers Show it here")
                if (offered)
                    SelfTest.clickItem("selfTestTileConnect:" + tileName)
                break
            }
            case 6: {
                selftest.flowReport("04b_table_wired")
                const first = String(OutputListModel.getOutput(0).name)
                const allowed = OutputListModel.videoInputAllowedForName(first, LiveOutputService.inputLabel)
                console.log("[SELFTEST-BUSFLOW] " + (allowed ? "ok   " : "FAIL ") + first + " shows the live bus after the press")
                console.log("[SELFTEST-BUSFLOW] " + (SelfTest.itemVisible("selfTestTileConnect:" + first) ? "FAIL " : "ok   ")
                            + "the button is gone once connected")
                for (let b = 0; b < BusListModel.rowCount(); ++b)
                    RoutingService.unwireBus(0, "video", b)
                SelfTest.clickItem("selfTestBusNew")
                break
            }
            case 7: selftest.flowReport("05_newbus_open"); SelfTest.keys("\u001b"); break
            case 8: selftest.flowReport("06_newbus_closed"); selftest.flowPress("Camera", false); break
            case 9: selftest.flowReport("07_camera_clicked"); selftest.flowPress("Camera", true); break
            case 10: selftest.flowReport("08_camera_live"); LiveOutputService.stop(); LiveOutputService.clearInput(); break
            case 11: selftest.flowReport("09_stopped"); window.openSettings("av"); break
            case 12: selftest.flowReport("10_audio_video"); break
            default:
                stop()
                console.log("[SELFTEST-BUSFLOW] done")
                SelfTest.quit()
            }
        }
    }
    Timer {
        id: selfTestStyleBgAdded
        interval: 1200           // let the dataChanged pulse reach the tile
        onTriggered: {
            selftest.bsReport("added")
            selfTestStyleBgSettled.restart()
        }
    }
    Timer {
        id: selfTestStyleBgSettled
        interval: 1200
        onTriggered: {
            selftest.bsReport("settled")
            // Put the operator's style back (the run only borrowed it).
            StyleListModel.setBackgroundImage(0, selftest.bsOriginalImage)
            console.log("[SELFTEST-STYLEBG] restored style=" + selftest.bsStyleId
                        + " image=" + JSON.stringify(selftest.bsOriginalImage))
            // ...and the output's own style assignment, which the scenario
            // pointed at the style under test.
            OutputListModel.setStyle(selftest.bsTileIndex, selftest.bsOriginalStyleId)
            console.log("[SELFTEST-STYLEBG] restored output=" + selftest.bsTileIndex
                        + " style=" + JSON.stringify(selftest.bsOriginalStyleId))
            SelfTest.quit()
        }
    }

    // ---- header vs the caption buttons (VGR_HEADER_TEST=1) -------------------
    property var headerSizes: []
    property int headerStep: 0
    property int headerMeasured: 0
    property int headerBad: 0

    function headerRectIn(item, rootItem) {
        if (!item)
            return null
        const p0 = item.mapToItem(rootItem, 0, 0)
        const p1 = item.mapToItem(rootItem, item.width, item.height)
        return { x: Math.min(p0.x, p1.x), y: Math.min(p0.y, p1.y),
                 w: Math.abs(p1.x - p0.x), h: Math.abs(p1.y - p0.y) }
    }
    function headerOverlap(a, b) {
        return !!a && !!b && a.x < b.x + b.w && a.x + a.w > b.x
                        && a.y < b.y + b.h && a.y + a.h > b.y
    }
    // Every resize grip's rect in window pixels — the frame's Edge children.
    function headerGripRects() {
        const out = []
        const grips = SelfTest.findItem("selfTestFrameGrips")
        if (!grips || !grips.children)
            return out
        for (let i = 0; i < grips.children.length; ++i) {
            const r = selftest.headerRectIn(grips.children[i], null)
            if (r && r.w > 0 && r.h > 0)
                out.push(r)
        }
        return out
    }
    function headerReport(label) {
        const cluster = SelfTest.findItem("selfTestCaptionButtons")
        const goLive = SelfTest.findItem("selfTestGoLive")
        const settings = SelfTest.findItem("selfTestSettingsTile")
        const cD = selftest.headerRectIn(cluster, appHeader)
        const gD = selftest.headerRectIn(goLive, appHeader)
        const sD = selftest.headerRectIn(settings, appHeader)
        const cW = selftest.headerRectIn(cluster, null)
        ++selftest.headerMeasured
        if (!cD || !gD || !sD || !cW) {
            ++selftest.headerBad
            console.log("[SELFTEST-HEADER] " + label + " MISSING cluster=" + !!cD
                        + " goLive=" + !!gD + " settings=" + !!sD)
            return
        }
        const clearance = Math.round((cD.x - (gD.x + gD.w)) * 10) / 10
        const belowRow = gD.y >= cD.y + cD.h
        const tileOverlap = selftest.headerOverlap(cD, gD) || selftest.headerOverlap(cD, sD)
        const grips = selftest.headerGripRects()
        let gripHits = 0
        for (const g of grips)
            if (selftest.headerOverlap(g, cW))
                ++gripHits
        const probeX = cW.x + cW.w - 23 * window.uiScale
        const probeY = cW.y + 3
        const cursor = String(SelfTest.cursorAt(probeX, probeY))
        const cursorOk = cursor.indexOf("SIZE") < 0
        const clear = !tileOverlap && belowRow && gripHits === 0 && cursorOk
        if (!clear)
            ++selftest.headerBad
        console.log("[SELFTEST-HEADER] " + label
                    + " window=" + Math.round(window.width) + "x" + Math.round(window.height)
                    + " uiScale=" + window.uiScale.toFixed(3)
                    + " cluster=" + Math.round(cD.x) + "," + Math.round(cD.y)
                    + " " + Math.round(cD.w) + "x" + Math.round(cD.h)
                    + " tilesEnd=" + Math.round(gD.x + gD.w)
                    + " clearance=" + clearance
                    + " belowCaptionRow=" + belowRow
                    + " tileOverlap=" + tileOverlap
                    + " grips=" + grips.length + " gripHits=" + gripHits
                    + " clusterWin=" + Math.round(cW.x) + "," + Math.round(cW.y)
                    + "," + Math.round(cW.w) + "," + Math.round(cW.h)
                    + " probeCursor=" + cursor
                    + " clear=" + clear)
    }
    Timer {
        id: selfTestHeaderStep
        interval: 800               // two beats per size: resize, then measure
        repeat: true
        onTriggered: {
            const sizes = selftest.headerSizes
            const idx = Math.floor(selftest.headerStep / 2)
            const phase = selftest.headerStep % 2
            if (idx >= sizes.length) {
                stop()
                // Leave the window at the size the report is about, then grab it.
                window.width = sizes[1].w
                window.height = sizes[1].h
                selfTestHeaderGrab.restart()
                return
            }
            const s = sizes[idx]
            if (phase === 0) {
                // The launch size is measured where it already stands (the
                // control: the size at which nothing looks wrong).
                if (idx > 0) {
                    window.width = s.w
                    window.height = s.h
                }
            } else {
                selftest.headerReport(s.label)
            }
            ++selftest.headerStep
        }
    }
    Timer {
        id: selfTestHeaderGrab
        interval: 1200              // the smallest size, laid out
        onTriggered: {
            SelfTest.grab("", "header_clear_small.png")
            console.log("[SELFTEST-HEADER] summary sizes=" + selftest.headerSizes.length
                        + " measured=" + selftest.headerMeasured + " bad=" + selftest.headerBad
                        + " window=" + Math.round(window.width) + "x" + Math.round(window.height))
            selfTestHeaderDone.restart()
        }
    }
    Timer {
        id: selfTestHeaderDone
        interval: 2500              // the grab saves asynchronously
        onTriggered: SelfTest.quit()
    }
}
