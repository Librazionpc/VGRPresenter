import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Split drag, media-pane pills, new bus and speaker outputs: state and helpers.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestSoak, before SelfTestAudioAndSearch): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestSoak {
    id: selftest

    // ids other files use
    property alias selfTestModalFitLaunch: selfTestModalFitLaunch
    property alias selfTestNewBusTick: selfTestNewBusTick
    property alias selfTestSpeakersTick: selfTestSpeakersTick

    // Shared by the popup sweep and the screen check: measure one item against the
    // window and print the verdict line the script greps.
    function reportFit(label, card, grabName) {
        if (!card) {
            console.log("[SELFTEST-MODALFIT] " + label + " card=" + grabName + " MISSING fits=false")
            return
        }
        // Window coordinates, however deep the card sits (the AV dialogs are
        // nested inside the Settings card, which may itself be scaled down).
        const r = modalFitRect(card)
        const fits = r.x >= -0.5 && r.y >= -0.5
                     && r.x + r.w <= window.width + 0.5 && r.y + r.h <= window.height + 0.5
        console.log("[SELFTEST-MODALFIT] " + label
                    + " window=" + window.width + "x" + window.height
                    + " card=" + Math.round(r.w) + "x" + Math.round(r.h)
                    + " at " + Math.round(r.x) + "," + Math.round(r.y)
                    + " fits=" + fits)
        SelfTest.grab(grabName, "modal_fit_" + label + ".png")
    }

    readonly property var modalFitSweep: [
        {
            label: "main-screen", card: "",
            open: function () { },
            close: function () { },
            report: function () { reportScreenCoverage() }
        },
        {
            // The enforced scale: every layer must carry window.uiScale. Measured
            // at the smallest size, where a missing scale is visible as a mismatch.
            label: "ui-scale", card: "",
            open: function () { },
            close: function () { },
            report: function () { reportUiScales(); reportScrims() }
        },
        {
            label: "settings-shell", card: "selfTestSettingsShell",
            open: function () { window.settingsSection = "general"; settingsScrim.visible = true },
            close: function () { }
        },
        {
            label: "settings-av-page", card: "selfTestSettingsShell",
            open: function () { window.settingsSection = "av" },
            // Measured in the tick AFTER the page has been built.
            close: function () { reportAvBoard() }
        },
        {
            label: "av-edge-delete", card: "",
            open: function () { },
            close: function () { },
            report: function () { reportEdgeRemoval() }
        },
        {
            label: "av-add-audio", card: "selfTestAddSourceDialog", scrim: "selfTestAddSourceDialog",
            open: function () { SelfTest.clickItem("selfTestAvAddAudio") },
            close: function () { const s = SelfTest.findItem("audioVideoScreen"); if (s) s.addSourceShown = false }
        },
        {
            label: "av-add-video", card: "selfTestAddSourceDialog",
            open: function () { SelfTest.clickItem("selfTestAvAddVideo") },
            close: function () {
                reportCardTree("selfTestAddSourceDialog")
                const s = SelfTest.findItem("audioVideoScreen")
                if (s)
                    s.addSourceShown = false
            }
        },
        {
            label: "av-source-drop-open", card: "",
            open: function () { SelfTest.clickItem("selfTestAvAddVideo") },
            close: function () { }
        },
        {
            label: "av-source-drop", card: "selfTestAddSourceSourceField_menu",
            scrim: "selfTestAddSourceDialog",
            open: function () { SelfTest.clickItem("selfTestAddSourceSourceField_box") },
            waitFor: function () {
                const av = SelfTest.findItem("audioVideoScreen")
                return !av || av.engineVideoDevices.length > 0
            },
            report: function () {
                reportModalFit("av-source-drop", "selfTestAddSourceSourceField_menu")
                reportDropdown("av-source-drop", "audioVideoScreen")
            },
            close: function () {
                const m = SelfTest.findItem("selfTestAddSourceSourceField_menu")
                if (m)
                    m.visible = false
                const s = SelfTest.findItem("audioVideoScreen")
                if (s)
                    s.addSourceShown = false
            }
        },
        {
            label: "av-add-bus", card: "selfTestBusDialog", scrim: "selfTestBusDialog",
            open: function () { SelfTest.clickItem("selfTestAvAddBus") },
            close: function () { const s = SelfTest.findItem("audioVideoScreen"); if (s) s.busDialogOpen = false }
        },
        {
            // Outputs are made and configured on the Routing canvas (the old Settings · Outputs page is gone from
            // the menu), so that is the page and the dialog measured here.
            label: "settings-routing-page", card: "selfTestSettingsShell",
            open: function () { window.settingsSection = "routing" },
            close: function () { }
        },
        {
            label: "routing-add-output", card: "selfTestRoutingOutputDialog", scrim: "selfTestRoutingOutputDialog",
            open: function () { const s = SelfTest.findItem("routingScreen"); if (s) s.openAddOutput("HDMI") },
            close: function () {
                const s = SelfTest.findItem("routingScreen")
                if (s) {
                    s.outputDialogShown = false
                    s.editOutputRow = -1
                }
            }
        },
        {
            label: "settings-close", card: "",
            open: function () { settingsScrim.visible = false },
            close: function () { }
        },
        {
            label: "new-show", card: "selfTestNewShowDialog",
            open: function () { newShowDialog.open() },
            close: function () { newShowDialog.close() }
        },
        {
            label: "import", card: "selfTestImportDialog",
            open: function () { importDialog.open = true },
            close: function () { importDialog.open = false }
        },
        {
            label: "quick-search", card: "selfTestQuickSearch",
            open: function () { quickSearch.openSearch() },
            close: function () { quickSearch.close() }
        },
        {
            label: "category-name", card: "selfTestCategoryNameDialog", scrim: "selfTestCategoryNameDialog",
            open: function () { SelfTest.clickItem("selfTestShowsNewCategory") },
            close: function () { const d = SelfTest.findItem("selfTestCategoryNameDialog"); if (d) d.close() }
        },
        {
            label: "toast", card: "",
            open: function () {
                const text = "Not connected this time: WindowsClipboard.cpp - WindowsUI - Visual Studio Code — the inputs that use them read no signal until “Camera 1” is back (Settings · Audio & Video)."
                const crux = ["WindowsClipboard.cpp - WindowsUI - Visual Studio Code"]
                selftest.toastActionRan = false
                NotificationCenter.registerAction("ui.selftest.toastAction",
                                                   function() { selftest.toastActionRan = true })
                const action = { id: "ui.selftest.toastAction", label: qsTr("Open recovered show") }
                for (let i = 0; i < 6; ++i)
                    EventBus.notify(text, "warning", qsTr("Devices"), "ui.selftest.toast", crux, action)
            },
            close: function () { NotificationCenter.clear() },
            report: function () { reportToast(); reportToastDedup(); reportToastCrux(); reportToastAction() }
        },
        {
            label: "settings-av-design-size", card: "selfTestSettingsShell",
            open: function () {
                window.width = modalFitLaunchW
                window.height = modalFitLaunchH
                window.settingsSection = "av"
                settingsScrim.visible = true
            },
            close: function () { reportAvBoard() }
        }
    ]
    property int modalFitStep: -1
    property bool modalFitOpened: false
    property int modalFitWaitTries: 0
    readonly property int modalFitWaitMax: 12   // ~16 s at modalFitDelay's tick
    property real modalFitLaunchW: 1440
    property real modalFitLaunchH: 900

    function modalFitAdvance() {
        const steps = modalFitSweep
        if (modalFitStep < 0) {
            modalFitStep = 0
            modalFitOpened = false
        }
        if (modalFitStep >= steps.length) {
            settingsScrim.visible = false
            SelfTest.quit()
            return
        }
        const s = steps[modalFitStep]
        if (!modalFitOpened) {
            s.open()
            modalFitOpened = true
            modalFitWaitTries = 0
        } else {
            if (s.waitFor !== undefined && !s.waitFor()) {
                modalFitWaitTries++
                if (modalFitWaitTries <= modalFitWaitMax) {
                    modalFitDelay.restart()
                    return
                }
                console.log("[SELFTEST-MODALFIT] " + s.label
                            + " waitFor TIMED OUT after " + modalFitWaitTries + " ticks")
            }
            if (s.report)
                s.report()
            else if (s.card !== "")
                reportModalFit(s.label, s.card)
            if (s.scrim !== undefined)
                reportScrim(s.label + "-scrim", SelfTest.findItem(s.scrim))
            s.close()
            modalFitStep++
            modalFitOpened = false
        }
        modalFitDelay.restart()
    }

    Timer {
        id: selfTestModalFitLaunch
        interval: 1200          // let the card lay out at the launch size
        onTriggered: {
            // The one measurement the user never sees a problem with, kept as
            // the control: the card at its full 1080x640 design size.
            reportModalFit("settings-launch", "selfTestSettingsShell")
            reportDesktop()
            modalFitLaunchW = window.width          // remembered for the design-size step
            modalFitLaunchH = window.height
            window.width = window.minimumWidth      // the smallest the user can drag to
            window.height = window.minimumHeight
            modalFitStep = -1
            modalFitOpened = false
            modalFitDelay.restart()
        }
    }
    Timer {
        id: modalFitDelay
        interval: 1300          // one popup's open, or its measure+grabs+close, per tick
        onTriggered: modalFitAdvance()
    }

    // ---- sidebar split drag (VGR_SPLIT_TEST=1) -------------------------------
    property real splitBefore: -1

    // ---- Media pane L/R pills (VGR_PILL_TEST=1) ------------------------------
    property var pillCases: [{ name: "bus" }]
    property int pillCase: 0
    property int pillStep: 0        // 0 set up, 1 click, 2 read, 3 read the fallback
    property int pillRow: -1
    property int pillAddedBus: -1
    property int pillAddedVideo: -1
    property string pillBy: ""
    property string pillSetupBy: ""
    property int pillSetupTries: 0
    property int pillClickTries: 0
    property bool pillCleaning: false
    property var pillBefore: [1, 1]
    property var pillResults: ({})
    function pillOpenPane() {
        SelfTest.activate()
        const pane = SelfTest.findItem("selfTestMediaPane")
        if (!pane)
            return false
        if (!pane.visible) {
            selftest.pillSetupTries++
            if (selftest.pillSetupTries <= 2) {
                SelfTest.clickItem("selfTestTab_media")       // the real path
            } else {
                const bar = SelfTest.findItem("selfTestLibraryTabBar")
                const tabs = bar && bar.tabs ? bar.tabs : []
                for (let i = 0; i < tabs.length; ++i)
                    if (tabs[i].pane === "media") { bar.currentTab = i; break }
                selftest.pillSetupBy = "currentTab"
            }
            return false
        }
        pane.showAllBuses = true
        pane.selection = "inputs"
        return true
    }
    function pillModelName() { return selftest.pillCases[selftest.pillCase].name }
    function pillGain(side) { return BusListModel.channelGain(selftest.pillRow, side) }
    function pillSet(side, gain) { BusListModel.setChannelGain(selftest.pillRow, side, gain) }
    function pillItemName(side) {
        return "selfTestBusPill_" + selftest.pillRow + "_" + side
    }
    // One line per case, then the trims go back where they were.
    function pillReadCase() {
        const own = selftest.pillGain(0)
        const other = selftest.pillGain(1)
        const closed = Db.isChannelOff(own)
        const otherOpen = !Db.isChannelOff(other)
        console.log("[SELFTEST-PILL] " + selftest.pillModelName()
                    + " side0=" + own.toFixed(2) + " side1=" + other.toFixed(2)
                    + " closedOwnSide=" + closed + " otherSideOpen=" + otherOpen
                    + " by=" + selftest.pillBy)
        selftest.pillResults[selftest.pillModelName()] = closed && otherOpen
        selftest.pillSet(0, selftest.pillBefore[0])
        selftest.pillSet(1, selftest.pillBefore[1])
    }

    // ---- "New bus" needs its source (VGR_NEWBUS_TEST=1) ----------------------
    property int newBusStep: 0
    property int newBusTries: 0
    property int newBusBefore: 0
    property int newBusRow: -1
    property string newBusKind: ""
    property int newBusPickRow: -1
    property bool newBusBlocked: false
    property bool newBusCreated: false
    property bool newBusRouted: false
    property bool newBusTapsClean: true
    // The lights and the cancel path (the two things a passing Create flow does
    // NOT prove — see the notes where each is read).
    property int newBusLightChecked: 0
    property int newBusLightWrong: 0
    property bool newBusCancelClosed: false

    function newBusFinish() {
        selfTestNewBusTick.stop()
        // Only the row THIS run added, and only while it still carries the marker
        // name — a shifted roster can never cost the user a bus.
        if (selftest.newBusRow >= 0
                && BusListModel.getBus(selftest.newBusRow).name === "SelfTest NewBus Bus")
            BusListModel.removeBus(selftest.newBusRow)
        const ok = selftest.newBusBlocked && selftest.newBusCreated
                   && selftest.newBusRouted && selftest.newBusTapsClean
                   && selftest.newBusLightChecked > 0 && selftest.newBusLightWrong === 0
                   && selftest.newBusCancelClosed
                   && selftest.newBusEditPicker && selftest.newBusEditCancelClosed
        console.log("[SELFTEST-NEWBUS] blockedEmpty=" + selftest.newBusBlocked
                    + " created=" + selftest.newBusCreated
                    + " routed=" + selftest.newBusRouted
                    + " noTapOpened=" + selftest.newBusTapsClean
                    + " lights=" + (selftest.newBusLightChecked - selftest.newBusLightWrong)
                    + "/" + selftest.newBusLightChecked
                    + " cancelClosed=" + selftest.newBusCancelClosed
                    + " editRing=" + selftest.newBusEditPicker + "/" + selftest.newBusEditCancelClosed
                    + " pick=" + selftest.newBusKind + "#" + selftest.newBusPickRow)
        console.log("[SELFTEST-NEWBUS] result " + (ok ? "PASS" : "FAIL"))
        SelfTest.quit()
    }

    // ---- what each SOURCE CARD's light claims ------------------------------
    function newBusCheckLights() {
        let state = ""
        selftest.newBusLightChecked = 0
        selftest.newBusLightWrong = 0
        const read = (kind, row, label, sourceKind, name) => {
            const card = SelfTest.findItem("newBusPicker_row_" + kind + "_" + row)
            const light = card ? String(card.lightState) : "missing"
            const alive = LiveOutputService.inputAvailable(label, sourceKind)
            const starved = LiveOutputService.inputDelivery(label, sourceKind) === "starved"
            const wanted = label === "" ? "none"
                         : (!alive ? "offline" : (starved ? "starved" : "connected"))
            selftest.newBusLightChecked++
            if (light !== wanted)
                selftest.newBusLightWrong++
            state += (state === "" ? "" : " ") + name + "=" + light
                     + (light === wanted ? "" : "(wanted " + wanted + ")")
        }
        for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
            const v = VideoSourceListModel.getSource(i)
            const kind = v.kind !== undefined ? String(v.kind) : ""
            if (["camera", "screen", "ndi"].indexOf(kind) < 0)
                continue
            read("video", i, v.sublabel !== undefined ? String(v.sublabel).trim() : "",
                 kind, String(v.name !== undefined ? v.name : kind).replace(/ /g, "_"))
        }
        for (let i = 0; i < AudioInputListModel.rowCount(); ++i) {
            const a = AudioInputListModel.getInput(i)
            read("audio", i, a.sublabel !== undefined ? String(a.sublabel).trim() : "",
                 "audio", String(a.name !== undefined ? a.name : "audio").replace(/ /g, "_"))
        }
        console.log("[SELFTEST-NEWBUS] lights " + state
                    + " mismatched=" + selftest.newBusLightWrong
                    + "/" + selftest.newBusLightChecked)
    }

    // The pane must be SHOWING its Inputs section before the FAB's centre means
    // anything (the same reason the pill scenario opens it first).
    function newBusOpenPane() {
        SelfTest.activate()
        const pane = SelfTest.findItem("selfTestMediaPane")
        if (!pane)
            return false
        if (!pane.visible) {
            selftest.newBusTries++
            if (selftest.newBusTries <= 2) {
                SelfTest.clickItem("selfTestTab_media")
            } else {
                const bar = SelfTest.findItem("selfTestLibraryTabBar")
                const tabs = bar && bar.tabs ? bar.tabs : []
                for (let i = 0; i < tabs.length; ++i)
                    if (tabs[i].pane === "media") { bar.currentTab = i; break }
            }
            return false
        }
        selftest.newBusTries = 0
        pane.selection = "inputs"
        return true
    }

    function newBusFirstPick() {
        for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
            const v = VideoSourceListModel.getSource(i)
            const kind = v.kind !== undefined ? String(v.kind) : ""
            if (["camera", "screen", "ndi"].indexOf(kind) >= 0
                    && v.sublabel !== undefined && String(v.sublabel).trim() !== "")
                return { kind: "video", row: i }
        }
        for (let i = 0; i < AudioInputListModel.rowCount(); ++i) {
            const a = AudioInputListModel.getInput(i)
            if (a.sublabel !== undefined && String(a.sublabel).trim() !== "")
                return { kind: "audio", row: i }
        }
        return null
    }

    function newBusAdvance() {
        if (selftest.newBusStep === 0) {
            if (!SelfTest.findItem("selfTestMediaPane")) {
                console.log("[SELFTEST-NEWBUS] pane=missing")
                selftest.newBusStep = 99
                selftest.newBusFinish()
                return
            }
            if (!selftest.newBusOpenPane())
                return
            selftest.newBusBefore = BusListModel.rowCount()
            selftest.newBusStep = 1
            return
        }
        if (selftest.newBusStep === 1) {
            if (!SelfTest.itemVisible("selfTestBusNew"))
                return
            SelfTest.clickItem("selfTestBusNew")     // the real button
            selftest.newBusStep = 2
            return
        }
        if (selftest.newBusStep === 2) {
            // The dialog's card is what the click is measured on; the fade is
            // 130 ms, so a tick is plenty. It opens on the buses to add; the
            // source step is one click further.
            if (SelfTest.itemVisible("newBusPicker_list")) {
                SelfTest.clickItem("newBusPicker_new")
                return
            }
            if (!SelfTest.itemVisible("newBusPicker_card")) {
                selftest.newBusTries++
                if (selftest.newBusTries < 3)
                    return
                console.log("[SELFTEST-NEWBUS] dialog=missing")
                selftest.newBusFinish()
                return
            }
            selftest.newBusTries = 0
            SelfTest.grab("newBusPicker_card", "newbus_dialog.png")
            console.log("[SELFTEST-NEWBUS] dialog=open grabbed=newbus_dialog.png")
            selftest.newBusCheckLights()
            selftest.newBusStep = 3
            return
        }
        if (selftest.newBusStep === 3) {
            // NOTHING picked: Create must make nothing, and say why.
            SelfTest.clickItem("newBusPicker_create")
            selftest.newBusStep = 4
            return
        }
        if (selftest.newBusStep === 4) {
            selftest.newBusBlocked = BusListModel.rowCount() === selftest.newBusBefore
            const problem = SelfTest.findItem("newBusPicker_problem")
            console.log("[SELFTEST-NEWBUS] createWithNoPick rows=" + BusListModel.rowCount()
                        + " (before " + selftest.newBusBefore + ")"
                        + " saidWhy=" + (problem !== null && problem.visible))
            const pick = selftest.newBusFirstPick()
            if (!pick) {
                console.log("[SELFTEST-NEWBUS] no source to pick")
                selftest.newBusFinish()
                return
            }
            selftest.newBusKind = pick.kind
            selftest.newBusPickRow = pick.row
            const name = "newBusPicker_row_" + pick.kind + "_" + pick.row
            if (!SelfTest.itemVisible(name)) {
                const c = SelfTest.findItem(name)
                console.log("[SELFTEST-NEWBUS] pick card probe " + name
                            + " found=" + (c !== null)
                            + " visible=" + (c !== null ? c.visible : "-")
                            + " w=" + (c !== null ? c.width : "-")
                            + " h=" + (c !== null ? c.height : "-")
                            + " itemVisible=" + SelfTest.itemVisible(name))
                selftest.newBusFinish()
                return
            }
            SelfTest.clickItem(name)
            selftest.newBusStep = 5
            return
        }
        if (selftest.newBusStep === 5) {
            const create = SelfTest.findItem("newBusPicker_create")
            console.log("[SELFTEST-NEWBUS] createLive=" + (create !== null && create.opacity === 1)
                        + " saidWhy=" + (SelfTest.findItem("newBusPicker_problem") !== null
                                          && SelfTest.findItem("newBusPicker_problem").visible))
            SelfTest.grab("newBusPicker_card", "newbus_dialog_picked.png")
            SelfTest.clickItem("newBusPicker_create")
            selftest.newBusStep = 6
            return
        }
        // ---- the created bus, read back out of the model ----------------
        if (BusListModel.rowCount() !== selftest.newBusBefore + 1) {
            console.log("[SELFTEST-NEWBUS] create=" + (BusListModel.rowCount() - selftest.newBusBefore)
                        + " row(s) (expected 1)")
            selftest.newBusFinish()
            return
        }
        selftest.newBusRow = BusListModel.rowCount() - 1
        selftest.newBusCreated = true
        const bus = BusListModel.getBus(selftest.newBusRow)
        selftest.newBusRouted = selftest.newBusKind === "audio"
            ? (bus.routedAudioInputs && bus.routedAudioInputs.length > 0)
            : (bus.routedVideoSources && bus.routedVideoSources.length > 0)
        const pane = SelfTest.findItem("selfTestMediaPane")
        const meters = pane && pane.meteredLabels ? pane.meteredLabels.length : 0
        selftest.newBusTapsClean = meters === 0 && LiveOutputService.inputLabel === ""
        console.log("[SELFTEST-NEWBUS] bus=" + selftest.newBusRow + " type=" + bus.type
                    + " name=\"" + bus.name + "\""
                    + " routed=" + selftest.newBusRouted
                    + " taps=" + meters + " outputTake=\"" + LiveOutputService.inputLabel + "\"")
        BusListModel.renameBus(selftest.newBusRow, "SelfTest NewBus Bus")
        selftest.newBusStep = 7
        return
    }

    // ---- the picker, cancelled -------------------------------------------
    function newBusCancelPhase() {
        if (selftest.newBusStep === 8) {
            if (selftest.newBusRow >= 0)
                return                      // wait for the cleanup tick to finish
            if (!SelfTest.itemVisible("selfTestBusNew"))
                return
            SelfTest.clickItem("selfTestBusNew")
            selftest.newBusStep = 9
            return
        }
        if (selftest.newBusStep === 9) {
            if (SelfTest.itemVisible("newBusPicker_list")) {
                SelfTest.clickItem("newBusPicker_new")
                return
            }
            if (!SelfTest.itemVisible("newBusPicker_card"))
                return
            SelfTest.clickItem("newBusPicker_cancel")
            selftest.newBusStep = 10
            return
        }
        // Open again must be CLOSED again, and the roster untouched.
        selftest.newBusCancelClosed = !SelfTest.itemVisible("newBusPicker_card")
                           && BusListModel.rowCount() === selftest.newBusBefore
        console.log("[SELFTEST-NEWBUS] cancel closed=" + selftest.newBusCancelClosed
                    + " buses=" + BusListModel.rowCount()
                    + " (before " + selftest.newBusBefore + ")")
        selftest.newBusStep = 11           // then the EDIT ring's own door
    }

    // ---- the Edit + ring's Bus chip uses the SAME picker -------------------
    property bool newBusEditPicker: false
    property int newBusMenuWaits: 0
    function newBusTapItem(name) {
        const c = SelfTest.itemCenter(name)
        if (c) SelfTest.tap(c.x, c.y)
    }
    property bool newBusEditCancelClosed: false

    function newBusEditPhase() {
        if (selftest.newBusStep === 11) {
            // The + ring is inert without an active slide (EditScreen.hasActiveSlide), and a selftest launch opens no
            // show: give the editor a one-slide scratch document, marked clean so the quit asks nothing.
            if (!editScreen.hasActiveSlide) {
                ShowService.newShowDocument("NewBus probe")
                ShowService.addSlide({ title: "NewBus probe" })
                editScreen.session.applyShow(ShowService.currentShow)
                ShowService.markShowClean()
            }
            window.currentView = "edit"
            selftest.newBusStep = 12
            return
        }
        if (selftest.newBusStep === 12) {
            if (!SelfTest.itemVisible("selfTestAddChip") || !editScreen.hasActiveSlide)
                return                    // the Edit screen (and its slide) is still coming up
            // Delivered to the window (tap), not by the OS pointer: the ring sits at the foot of the Edit screen,
            // where a real click at its mapped point landed outside the window (y 973 in an 896-tall window)
            // and the menu never opened. This scenario tests the bus dialogs, not pointer delivery.
            selftest.newBusTapItem("selfTestAddChip")       // the + ring
            selftest.newBusStep = 13
            return
        }
        if (selftest.newBusStep === 13) {
            if (!SelfTest.itemVisible("selfTestAddKindChip_bus")) {
                // The menu opens on its own fade. A real-mouse click that did not land (the pointer was
                // in use, a window was over the ring) never opens it: click the ring again every ~3 s and,
                // after ~11 s, say so and finish — the scenario must never wait forever.
                selftest.newBusMenuWaits++
                if (selftest.newBusMenuWaits % 3 === 0 && selftest.newBusMenuWaits < 12)
                    selftest.newBusTapItem("selfTestAddChip")
                if (selftest.newBusMenuWaits >= 12) {
                    console.log("[SELFTEST-NEWBUS] editRing menu never opened after " + selftest.newBusMenuWaits
                                + " ticks (the + ring click did not land)")
                    selftest.newBusFinish()
                }
                return
            }
            selftest.newBusTapItem("selfTestAddKindChip_bus")
            selftest.newBusStep = 14
            return
        }
        if (selftest.newBusStep === 14) {
            selftest.newBusEditPicker = !SelfTest.itemVisible("editBusPicker_card")
                                      && BusListModel.rowCount() === selftest.newBusBefore
            console.log("[SELFTEST-NEWBUS] editRing noCreate=" + selftest.newBusEditPicker)
            selftest.newBusStep = 15
            return
        }
        selftest.newBusEditCancelClosed = !SelfTest.itemVisible("editBusPicker_card")
                                        && BusListModel.rowCount() === selftest.newBusBefore
        console.log("[SELFTEST-NEWBUS] editRing cancelClosed=" + selftest.newBusEditCancelClosed
                    + " buses=" + BusListModel.rowCount())
        selftest.newBusFinish()
    }

    Timer {
        id: selfTestNewBusTick
        interval: 900           // one click, then read it back, per tick
        repeat: true
        onTriggered: {
            if (selftest.newBusStep === 7) {
                // The rename landed: take the row back out, then go and prove the
                // picker CLOSES (see newBusCancelPhase).
                if (selftest.newBusRow >= 0
                        && BusListModel.getBus(selftest.newBusRow).name === "SelfTest NewBus Bus")
                    BusListModel.removeBus(selftest.newBusRow)
                selftest.newBusRow = -1
                selftest.newBusStep = 8
                return
            }
            if (selftest.newBusStep >= 11) {
                selftest.newBusEditPhase()
                return
            }
            if (selftest.newBusStep >= 8) {
                selftest.newBusCancelPhase()
                return
            }
            selftest.newBusAdvance()
        }
    }

    // ---- Speaker outputs and the Add-output picker (VGR_SPEAKERS_TEST=1, with VGR_SELFTEST) ----------------
    // Opens Settings · Routing, photographs the picker (spk_picker.png), adds a SPEAKER output, picks the first
    // output device and wires a bus to it (spk_dialog.png), photographs the card on the board (spk_card.png),
    // then removes everything it made. Look for "[SELFTEST-SPEAKERS]" lines and "plays on its own audio endpoint"
    // in engine.log.
    property int spkStep: 0
    property int spkRow: -1
    property int spkBus: -1
    function spkAdvance() {
        const screen = SelfTest.findItem("routingScreen")
        if (selftest.spkStep === 0) {
            window.openSettings("routing")
            selftest.spkStep = 1
            return
        }
        if (!screen) {
            console.log("[SELFTEST-SPEAKERS] routingScreen=missing")
            return
        }
        if (selftest.spkStep === 1) {
            screen.addMenu = "output"
            selftest.spkStep = 2
            return
        }
        if (selftest.spkStep === 2) {
            SelfTest.grab("routingScreen", "spk_picker.png")
            SelfTest.grab("routingAddPicker", "spk_picker_card.png")
            SelfTest.grabWindow("", "spk_picker_window.png")
            const picker = SelfTest.findItem("routingAddPicker")
            console.log("[SELFTEST-SPEAKERS] picker=" + (picker !== null)
                        + " visible=" + (picker !== null && picker.visible)
                        + " x=" + (picker !== null ? picker.x : "-") + " y=" + (picker !== null ? picker.y : "-")
                        + " w=" + (picker !== null ? picker.width : "-") + " h=" + (picker !== null ? picker.height : "-")
                        + " addMenu=" + screen.addMenu)
            console.log("[SELFTEST-SPEAKERS] sections=" + screen.outputSections.map((s) => s.title + ":" + s.items.length).join(" | "))
            selftest.spkStep = 20
            return
        }
        // The Recording and Streaming popups: open each, photograph it with its preset list down; add the
        // Recording one (and take it out again), only look at the Streaming one.
        if (selftest.spkStep === 20 || selftest.spkStep === 23) {
            screen.addOutput({ kind: selftest.spkStep === 20 ? "REC" : "STREAM" })
            selftest.spkStep += 1
            return
        }
        if (selftest.spkStep === 21 || selftest.spkStep === 24) {
            console.log("[SELFTEST-SPEAKERS] popup kind=" + screen.outKind + " shown=" + screen.outputDialogShown
                        + " name=" + screen.outName + " preset=" + screen.outPresetId
                        + " presets=" + screen.presetsFor(screen.outKind).length)
            SelfTest.clickItem("selfTestOutputPreset_box")
            selftest.spkStep += 1
            return
        }
        if (selftest.spkStep === 22) {
            SelfTest.grabWindow("", "spk_popup_rec.png")
            const list = SelfTest.findItem("selfTestOutputPreset_menu")
            if (list)
                list.visible = false
            const before = OutputListModel.rowCount()
            const wanted = screen.outPresetId
            screen.submitOutput()
            const made = OutputListModel.getOutput(before)
            console.log("[SELFTEST-SPEAKERS] rec added=" + (OutputListModel.rowCount() === before + 1)
                        + " kind=" + String(made.kind) + " name=" + String(made.name)
                        + " samePreset=" + (String(made.presetId) === wanted))
            // The preset just taken must now be named as taken, and a duplicate must not carry it.
            console.log("[SELFTEST-SPEAKERS] guard holder=" + screen.presetHolder(wanted, -1)
                        + " pickedNext=" + (screen.presetsFor("REC").filter((p) => screen.presetHolder(p.presetId, -1) === "")
                                            .every((p) => p.presetId !== wanted)))
            OutputListModel.duplicateOutput(before)
            console.log("[SELFTEST-SPEAKERS] guard duplicate preset='"
                        + String(OutputListModel.getOutput(before + 1).presetId || "") + "'")
            OutputListModel.removeOutput(before + 1)
            if (String(made.presetId) === wanted)
                OutputListModel.removeOutput(before)
            selftest.spkStep = 23
            return
        }
        if (selftest.spkStep === 25) {
            SelfTest.grabWindow("", "spk_popup_stream.png")
            const list = SelfTest.findItem("selfTestOutputPreset_menu")
            if (list)
                list.visible = false
            screen.outputDialogShown = false
            selftest.spkRow = OutputListModel.rowCount()
            screen.addOutput({ kind: "SPEAKER", label: "Speaker" })
            selftest.spkStep = 3
            return
        }
        if (selftest.spkStep === 3) {
            const added = OutputListModel.getOutput(selftest.spkRow)
            console.log("[SELFTEST-SPEAKERS] added kind=" + String(added.kind) + " name=" + String(added.name)
                        + " onAirOnly=" + added.onAirOnly + " rows=" + OutputListModel.rowCount())
            const dialog = SelfTest.findItem("selfTestSpeakerDialog")
            console.log("[SELFTEST-SPEAKERS] dialog=" + (dialog !== null && dialog.shown === true)
                        + " forOutput=" + (dialog !== null && dialog.forOutput === true)
                        + " loaded=" + SpeakerService.loaded)
            let device = ""
            const list = EngineBridge.audioDevices
            for (let i = 0; i < list.length && device === ""; ++i)
                if (list[i].isInput !== true && list[i].id !== undefined && String(list[i].id) !== "")
                    device = String(list[i].id)
            if (dialog && device !== "")
                dialog.pickDevice(device)
            for (let b = 0; b < BusListModel.rowCount() && selftest.spkBus < 0; ++b) {
                const type = String(BusListModel.getBus(b).type)
                if (type === "audio" || type === "both")
                    selftest.spkBus = b
            }
            if (selftest.spkBus >= 0)
                RoutingService.assignBus(selftest.spkRow, "audio", selftest.spkBus)
            console.log("[SELFTEST-SPEAKERS] device=" + device + " bus=" + selftest.spkBus)
            SpeakerService.setLevel(50)
            // The delay, typed into its box the way the operator does it.
            const delayBox = SelfTest.findItem("selfTestDelayInput")
            if (delayBox) {
                delayBox.text = "250"
                delayBox.editingFinished()
            }
            console.log("[SELFTEST-SPEAKERS] delay box=" + (delayBox !== null) + " delayMs=" + SpeakerService.delayMs
                        + " shapesSound=" + (SpeakerService.delayMs > 0))
            selftest.spkStep = 4
            return
        }
        if (selftest.spkStep === 4) {
            SelfTest.grab("selfTestSpeakerDialog", "spk_dialog.png")
            console.log("[SELFTEST-SPEAKERS] saved device=" + String(OutputListModel.getOutput(selftest.spkRow).audioDevice)
                        + " level=" + SpeakerService.level + " loaded=" + SpeakerService.loaded)
            const dialog = SelfTest.findItem("selfTestSpeakerDialog")
            SelfTest.grabWindow("", "spk_dialog_window.png")
            const field = SelfTest.findItem("selfTestSpeakerDevice")
            console.log("[SELFTEST-SPEAKERS] field value=" + (field ? field.value : "-")
                        + " visible=" + (field ? field.visible : "-"))
            console.log("[SELFTEST-SPEAKERS] dialog label=" + (dialog ? dialog.deviceLabel : "-")
                        + " chosen=" + (dialog ? dialog.chosenDevice : "-")
                        + " options=" + (dialog ? dialog.deviceOptions.length : "-"))
            if (dialog)
                console.log("[SELFTEST-SPEAKERS] guard options="
                            + dialog.deviceOptions.map((o) => o.label + (o.disabled === true ? " [off]" : "")).join(" ; "))
            // A SECOND speaker output on the same device: the list refuses it, and forced in anyway it stays silent.
            const second = OutputListModel.rowCount()
            OutputListModel.addScreen("Speaker two", "SPEAKER", "", "", "none", false)
            const chosen = String(OutputListModel.getOutput(selftest.spkRow).audioDevice)
            console.log("[SELFTEST-SPEAKERS] guard forSecond holder=" + SpeakerService.devicesInUse(second, false)[chosen])
            OutputListModel.setAudioDevice(second, chosen)
            RoutingService.refresh()
            if (selftest.spkBus >= 0)
                RoutingService.assignBus(second, "audio", selftest.spkBus)
            if (dialog)
                dialog.finish()
            selftest.spkStep = 5
            return
        }
        if (selftest.spkStep === 5) {
            SelfTest.grab("routingScreen", "spk_card.png")
            const row = RoutingService.rows.find((r) => Number(r.row) === selftest.spkRow)
            console.log("[SELFTEST-SPEAKERS] card name=" + (row ? row.name : "missing")
                        + " audioDevice=" + (row ? row.audioDevice : "-")
                        + " wired=" + (row ? row.wired : "-")
                        + " speakerServiceBack=" + (SpeakerService.level))
            selftest.spkStep = 6
            return
        }
        const second = selftest.spkRow + 1
        if (second < OutputListModel.rowCount() && String(OutputListModel.getOutput(second).name) === "Speaker two") {
            RoutingService.assignBus(second, "audio", -1)
            OutputListModel.removeOutput(second)
        }
        if (selftest.spkBus >= 0)
            RoutingService.assignBus(selftest.spkRow, "audio", -1)
        if (selftest.spkRow >= 0 && String(OutputListModel.getOutput(selftest.spkRow).kind) === "SPEAKER")
            OutputListModel.removeOutput(selftest.spkRow)
        console.log("[SELFTEST-SPEAKERS] result done rows=" + OutputListModel.rowCount())
        SelfTest.quit()
    }
    Timer {
        id: selfTestSpeakersTick
        interval: 2500
        repeat: true
        onTriggered: selftest.spkAdvance()
    }
}
