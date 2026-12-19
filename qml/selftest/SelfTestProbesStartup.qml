import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Running probes: metadata palette, item colour, start-up checks, settings insets, show timer, table walk.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestCaptureAndBuses, before SelfTestProbesTableWalk): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestCaptureAndBuses {
    id: selftest

    // ids other files use
    property alias twSlowType: twSlowType
    property alias twKeys: twKeys

    // ---- metadata palette: click and drag (VGR_METAPAL_TEST=1) ---------------
    property var metaAll: []
    property string metaClickToken: ""
    property string metaDragToken: ""
    property string metaClickKey: ""
    property string metaDragKey: ""
    property var metaKeysBefore: []
    property var metaDropAt: ({ x: 0, y: 0 })
    property var metaDragTo: ({ x: 0, y: 0 })
    property var metaUnderAt: ({ x: 0, y: 0 })
    property var metaPadAt: ({ x: 0, y: 0 })
    property string metaChipCursor: ""
    property string metaPanelCursor: ""
    property bool metaBlocked: false
    property bool metaClosedAfterOutside: false
    property bool metaPopupOk: false
    property bool metaDismissOk: false
    // Where the outside click landed (window coords), so a run that says the
    // panel stayed open can be told apart from one whose click missed the box.
    property var metaOutsideAt: ({ x: 0, y: 0 })
    // Where the dismiss click actually landed, in scene coordinates.
    property var metaClickAt: ({ x: 0, y: 0 })

    function metaChipName(token) { return "selfTestMetaChip_" + String(token).replace(/[{}]/g, "") }
    function metaCanvasKeys() {
        const out = []
        const walk = (item) => {
            if (!item)
                return
            const n = String(item.objectName || "")
            if (n.indexOf("canvasItem_") === 0)
                out.push(n.substring("canvasItem_".length))
            const kids = item.children
            if (kids)
                for (let i = 0; i < kids.length; ++i)
                    walk(kids[i])
        }
        walk(SelfTest.findItem("selfTestCanvas"))
        return out
    }
    function metaNewKey(exclude) {
        const skip = exclude || []
        const now = selftest.metaCanvasKeys()
        for (const k of now)
            if (selftest.metaKeysBefore.indexOf(k) < 0 && skip.indexOf(k) < 0)
                return k
        return ""
    }
    // The new item's own geometry and text, from the live delegate (which binds
    // x/y/width/height one-way to the item — DraggableCanvasText's note).
    function metaFacts(key) {
        const del = key === "" ? null : SelfTest.findItem("canvasItem_" + key)
        if (!del)
            return null
        const d = del.modelData
        if (!d)
            return null
        return { text: String(d.text), x: Number(d.x), y: Number(d.y),
                 w: Number(d.width), h: Number(d.height),
                 font: Number(d.meta && d.meta.fontSize !== undefined ? d.meta.fontSize : 0),
                 autoSize: String(d.meta && d.meta.autoSize ? d.meta.autoSize : ""),
                 bind: String(d.bind !== undefined && d.bind !== null ? d.bind : "") }
    }

    // ---- item colour/opacity reaches the canvas (VGR_ITEMCOLOR_TEST=1) -------
    property string itemColorRectKey: ""
    property string itemColorCircleKey: ""
    property string itemColorTextKey: ""
    property string itemColorRectBefore: ""
    property string itemColorRectSolidItem: ""
    property string itemColorRectSolidDelegate: ""
    property string itemColorRectFadedItem: ""
    property string itemColorRectFadedDelegate: ""
    property string itemColorCircleBefore: ""
    property string itemColorCircleSolidItem: ""
    property string itemColorCircleSolidDelegate: ""
    property string itemColorCircleFadedItem: ""
    property string itemColorCircleFadedDelegate: ""
    property string itemColorTextBefore: ""
    property string itemColorTextAfter: ""
    property int itemColorStep: 0
    property string itemColorCycleFirst: ""
    property string itemColorCycleSecond: ""

    // The colour every apply uses.
    readonly property string itemColorPaint: "#ffffff"

    function itemColorAlpha(hex) {
        const s = String(hex)
        if (s.length === 0 || s.charAt(0) !== "#")
            return -1
        return Qt.color(s).a
    }
    function itemColorHex(v) {
        if (v === undefined || v === null)
            return ""
        return String(v)
    }
    function itemColorItemOf(key) {
        return editScreen.canvasObjectByKey(key)
    }
    // The LIVE item's fill, or "" when the item is gone (the runner reports that
    // as FAIL item, not as a pass).
    function itemColorItemHex(key) {
        const it = selftest.itemColorItemOf(key)
        return it && it.style ? selftest.itemColorHex(it.style.backgroundColor) : ""
    }
    // What the delegate the operator looks at is drawing right now.
    function itemColorDelegateHex(key) {
        const d = SelfTest.findItem("canvasItem_" + key)
        if (!d)
            return "(no delegate)"
        return selftest.itemColorHex(d.styleBackgroundColor)
    }
    function itemColorOpenFor(key, target) {
        editScreen.handleCanvasSelect(key, 0)
        const rowTarget = editScreen.primarySelectedItemStyle ? "itemBackground" : "background"
        console.log("[SELFTEST-ITEMCOLOR] row key=" + key
                    + " selected=" + JSON.stringify(editScreen.selectedCanvasObjects)
                    + " styleNull=" + (editScreen.primarySelectedItemStyle === null)
                    + " primaryKind=" + (editScreen.primarySelectedItem ? editScreen.primarySelectedItem.kind : "(none)")
                    + " rowTarget=" + rowTarget
                    + " hint=" + target)
        editScreen.openBackgroundPicker(rowTarget)
        editScreen.selectedCanvasObjects = []
    }
    function itemColorApply(opacityPct) {
        const picker = SelfTest.findItem("selfTestBgPicker")
        if (!picker || !picker.open) {
            console.log("[SELFTEST-ITEMCOLOR] no open picker to apply with (open="
                        + (picker ? picker.open : "no instance") + ")")
            return false
        }
        console.log("[SELFTEST-ITEMCOLOR] apply title=" + picker.title + " target=" + editScreen.bgModalTarget)
        picker.customHex = selftest.itemColorPaint
        picker.liveKind = "color"
        picker.opacityPct = opacityPct
        try {
            picker.accept()
        } catch (e) {
            console.log("[SELFTEST-ITEMCOLOR] save threw: " + e)
            return false
        }
        return true
    }
    function itemColorRead(key) {
        return { item: selftest.itemColorItemHex(key),
                 delegate: selftest.itemColorDelegateHex(key) }
    }
    function itemColorCycleClick(label, key) {
        editScreen.handleCanvasSelect(key, 0, Qt.point(100, 90))
        const sel = editScreen.selectedCanvasObjects.slice()
        console.log("[SELFTEST-ITEMCOLOR] cycle " + label + " key=" + key
                    + " selected=" + JSON.stringify(sel))
        return sel.length > 0 ? sel[0] : ""
    }
    function itemColorClickProbe(label, objectName) {
        SelfTest.clickItem(objectName)
        const sel = editScreen.selectedCanvasObjects.slice()
        const kinds = sel.map((k) => {
            const it = selftest.itemColorItemOf(k)
            return it ? (it.kind + (it.meta && it.meta.shapeType ? "/" + it.meta.shapeType : "")) : "?"
        })
        console.log("[SELFTEST-ITEMCOLOR] click " + label + " -> selected=" + JSON.stringify(sel)
                    + " kinds=" + JSON.stringify(kinds))
        return sel
    }
    function itemColorOpenWith(key, target) {
        editScreen.handleCanvasSelect(key, 0)
        editScreen.openBackgroundPicker(target)
        editScreen.selectedCanvasObjects = []
    }

    // ---- The sermon-folder sweep's OWN notice, read off the screen ----
    property int tableFolderTick: 0
    property var tableFolderSeen: []      // one entry per notice, oldest first
    function tableFolderCollect() {
        const items = NotificationCenter.items
        for (let i = 0; i < items.length; ++i) {
            const e = items[i]
            if (String(e.topic).indexOf("table.") !== 0)
                continue
            if (selftest.tableFolderSeen.indexOf(e.message) !== -1)
                continue
            selftest.tableFolderSeen.push(e.message)
            console.log("[SELFTEST-TABLEFOLDER] notice " + selftest.tableFolderSeen.length
                        + " level=" + e.level + " title=" + e.title
                        + " message=" + e.message)
        }
    }

    Timer {
        id: selfTestForensicsPoll
        running: typeof SelfTestForensics !== "undefined" && SelfTestForensics
        interval: 700
        repeat: true
        onTriggered: {
            const note = window.crashToolingNoteText()
            const items = NotificationCenter.items
            for (let i = 0; i < items.length; ++i)
                if (items[i].message === note)
                    window.forensicsNoteSeen = true
            if (EngineBridge.crashToolingState === "checking" && window.forensicsTries++ < 20)
                return
            if (EngineBridge.crashToolingState === "incomplete"
                && !window.forensicsNoteSeen && window.forensicsNoteTries++ < 6)
                return
            selfTestForensicsPoll.stop()
            window.settingsSection = "general"
            settingsScrim.visible = true
            selfTestForensicsRead.restart()
        }
    }

    Timer {
        id: selfTestForensicsRead
        interval: 1200          // let the General screen lay out and bind
        onTriggered: {
            const pill = SelfTest.findItem("selfTestCrashToolingPill")
            const line = SelfTest.findItem("selfTestCrashToolingDetail")
            console.log("[SELFTEST-FORENSICS] state=" + EngineBridge.crashToolingState
                        + " problem=" + JSON.stringify(String(EngineBridge.crashToolingProblem))
                        + " pill=" + (pill ? JSON.stringify(String(pill.text)) : "MISSING")
                        + " detail=" + (line ? JSON.stringify(String(line.text)) : "MISSING")
                        + " recovered=" + window.crashRecoveryReported
                        + " noted=" + window.crashToolingNoted
                        + " inToast=" + window.forensicsNoteSeen)
            SelfTest.grab("selfTestCardStability", "forensics_card_" + EngineBridge.crashToolingState + ".png")
            // Let the grab's saveToFile() land before the process goes away.
            selfTestForensicsDone.restart()
        }
    }

    Timer {
        id: selfTestForensicsDone
        interval: 1200
        onTriggered: SelfTest.quit()
    }

    // ---- Settings-inset self-test (VGR_SELFTEST=1 only) ----------------------
    Timer {
        id: selfTestInsetsOpen
        running: typeof SelfTestInsets !== "undefined" && SelfTestInsets
        interval: 2500          // let the first QML frame land before the inset capture
        onTriggered: {
            window.settingsSection = "general"
            settingsScrim.visible = true
            selfTestInsetsGrab.restart()
        }
    }

    Timer {
        id: selfTestInsetsGrab
        interval: 1000          // let the General screen lay out and paint
        onTriggered: {
            const cards = ["selfTestCardAppearance", "selfTestCardStartup",
                           "selfTestCardPreferences", "selfTestCardBackups",
                           "selfTestCardNotifications", "selfTestCardProblemReport", "selfTestCardLibraries",
                           "selfTestCardReset"]
            console.log("[SELFTEST-INSETS] grabbing", cards.length, "section cards")
            for (let i = 0; i < cards.length; ++i)
                SelfTest.grab(cards[i], "insets_" + cards[i] + ".png")
            selfTestInsetsDone.restart()
        }
    }

    Timer {
        id: selfTestInsetsDone
        interval: 1500          // let every async grab's saveToFile() land
        onTriggered: {
            console.log("[SELFTEST-INSETS] done - cards grabbed to insets_*.png")
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestLineStepStage
        running: typeof SelfTestLineStep !== "undefined" && SelfTestLineStep
        interval: 2600          // let the first frame land
        onTriggered: {
            if (!selftest.setReadingScrollMode(true, "linestep"))
                console.log("[SELFTEST-LINESTEP] FAIL not-scroll — the walk needs Scroll mode")
            const words = ["alpha", "bravo", "charlie", "delta", "echo",
                           "foxtrot", "golf", "hotel", "india", "juliet"]
            const slides = []
            // 24 pages: more than the run's own window (4 pages each way), so the
            // walk makes the window SLIDE — see this scenario's header comment.
            for (let p = 0; p < 24; ++p) {
                let body = "p" + (p + 1) + " "
                for (let i = 0; i < 12; ++i)
                    body += words[(i + p) % words.length] + " "
                slides.push({ valid: true, title: "Probe " + (p + 1), body: body,
                              blocks: [], background: "" })
            }
            selfTestLineStepSlides = slides
            LiveOutputService.stageSlideSet("LineStep probe", slides, 0)
            console.log("[SELFTEST-LINESTEP] staged " + slides.length + " page(s)"
                        + " mode=" + (LiveOutputService.scrollMode ? "scroll" : "slide"))
            selfTestLineStepTick.restart()
            selfTestLineStepSample.restart()
        }
    }

    Timer {
        id: selfTestShowTimerStage
        running: typeof SelfTestShowTimer !== "undefined" && SelfTestShowTimer
        interval: 3200
        repeat: false
        onTriggered: {
            const shows = ShowService.libraryShows
            let found = null
            for (let i = 0; i < shows.length; ++i) {
                const s = shows[i]
                if (String(s.name ?? "") === selftest.stShowName
                        || String(s.path ?? "").indexOf(selftest.stShowName) >= 0) { found = s; break }
            }
            if (!found) {
                console.log("[SELFTEST-SHOWTIMER] FAIL noshow name='" + selftest.stShowName + "'")
                SelfTest.quit(); return
            }
            selftest.stShow = found
            selftest.stStart = Date.now()
            console.log("[SELFTEST-SHOWTIMER] opening '" + found.name + "' path=" + found.path)
            showScreen.centerItem = { type: "show", ref: found.path, name: found.name,
                                      category: found.category ?? "", layout: "" }
            selfTestShowTimerPoll.restart()
        }
    }

    Timer {
        id: selfTestShowTimerPoll
        interval: 120
        repeat: true
        onTriggered: {
            const sc = SelfTest.findItem("selfTestShowCenter")
            if (!sc)
                return
            if (selftest.stStep === 0) {
                if (sc.show === null || !sc.slides || sc.slides.length === 0)
                    return
                selftest.stLoadMs = Date.now() - selftest.stStart
                console.log("[SELFTEST-SHOWTIMER] loaded slides=" + sc.slides.length + " loadMs=" + selftest.stLoadMs)

                SelfTest.grab("selfTestShowCenter", "showtimer_center_loaded.png")
                ShowService.setNextTimer(String(selftest.stShow.path), 2)
                selftest.stStep = 1
                selfTestShowTimerWait.restart()
                return
            }
            if (selftest.stStep === 2) {
                if (sc.show === null || !sc.slides || sc.slides.length === 0)
                    return
                selftest.stAnyTimer = sc.slides.some((s) => (s.nextTimer ?? 0) > 0)
                console.log("[SELFTEST-SHOWTIMER] reloaded slides=" + sc.slides.length + " anyTimer=" + selftest.stAnyTimer)
                const t0 = Date.now()
                LiveOutputService.stageSlideSet(String(selftest.stShow.name), [sc.slides[0]], 0)
                LiveOutputService.goLive()
                selftest.stTakeMs = Date.now() - t0
                console.log("[SELFTEST-SHOWTIMER] staged+goLive takeMs=" + selftest.stTakeMs + " live=" + LiveOutputService.live)
                selftest.stStep = 3
                return
            }
            if (selftest.stStep === 3) {
                if (!LiveOutputService.live)
                    return
                selftest.stLastIndex = LiveOutputService.onAirIndex
                selftest.stLastTitle = String(LiveOutputService.onAirTitle)
                selftest.stStart = Date.now()
                selftest.stTicks = 0
                selftest.stAdvances = 0
                if (!LiveOutputService.autoAdvancing)
                    LiveOutputService.toggleAutoAdvance()
                console.log("[SELFTEST-SHOWTIMER] armed advancing=" + LiveOutputService.autoAdvancing
                            + " index=" + selftest.stLastIndex + " total=" + LiveOutputService.onAirTotal)
                SelfTest.grab("selfTestShowCenter", "showtimer_center_live.png")
                SelfTest.grab("selfTestMonitorWall", "showtimer_wall_0.png")
                selftest.stStep = 4
                selfTestShowTimerPoll.stop()
                selfTestShowTimerSample.restart()
                return
            }
        }
    }

    Timer {
        id: selfTestShowTimerSample
        interval: 250
        repeat: true
        onTriggered: {
            const idx = LiveOutputService.onAirIndex
            const title = String(LiveOutputService.onAirTitle)
            selftest.stTicks += 1
            if (selftest.stTicks === 8)
                SelfTest.grab("selfTestShowCenter", "showtimer_center_filled.png")
            // A single on-air pick steps by REPLACING the set with the next slide, so onAirIndex stays
            // 0..0; the change is the slide TITLE. Either signal counts as the show advancing.
            if (title !== selftest.stLastTitle || idx !== selftest.stLastIndex) {
                selftest.stAdvances += 1
                if (selftest.stFirstAdvanceMs < 0)
                    selftest.stFirstAdvanceMs = Date.now() - selftest.stStart
                console.log("[SELFTEST-SHOWTIMER] advance " + selftest.stAdvances + " index="
                            + selftest.stLastIndex + "->" + idx + " title='" + selftest.stLastTitle
                            + "'->'" + title + "' at " + (Date.now() - selftest.stStart) + " ms")
                selftest.stLastIndex = idx
                selftest.stLastTitle = title
                SelfTest.grab("selfTestMonitorWall", "showtimer_wall_" + selftest.stAdvances + ".png")
            }
            if (selftest.stTicks >= 32) {   // 8 s
                selfTestShowTimerSample.stop()
                const pass = selftest.stAdvances >= 1
                console.log("[SELFTEST-SHOWTIMER] result=" + (pass ? "PASS" : "FAIL")
                            + " advances=" + selftest.stAdvances
                            + " firstAdvanceMs=" + selftest.stFirstAdvanceMs
                            + " loadMs=" + selftest.stLoadMs
                            + " takeMs=" + selftest.stTakeMs
                            + " anyTimer=" + selftest.stAnyTimer)
                SelfTest.quit()
            }
        }
    }

    Timer {
        id: selfTestTableWalkOpen
        running: typeof SelfTestTableWalk !== "undefined" && SelfTestTableWalk
        interval: 70000
        onTriggered: {
            console.log("[SELFTEST-TABLEWALK] query=" + JSON.stringify(selftest.twQuery))
            quickSearch.openSearch()
            selfTestTableWalkQuery.restart()
        }
    }

    Timer {
        id: selfTestTableWalkQuery
        interval: 3000
        repeat: true
        onTriggered: {
            if (selftest.twTries === 0 || selftest.twTries % 5 === 0) {
                quickSearch.query = selftest.twQuery
                quickSearch.refresh()
            }
            ++selftest.twTries
            const r = selftest.twExpectBible
                ? quickSearch.results.find((result) => result.kind === "bible")
                : (quickSearch.results.length > 0 ? quickSearch.results[0] : null)
            if (r) {
                selfTestTableWalkQuery.stop()
                console.log("[SELFTEST-TABLEWALK] picking kind=" + r.kind + " verse=" + r.verse
                            + " title=" + JSON.stringify(String(r.title)))
                quickSearch.choose(r)
                selfTestTableWalkSettleProbe.restart()
            } else if (selftest.twTries >= 25 && !(quickSearch.searchPending && selftest.twTries < 200)) {
                // (a search still running is not "no results": on a busy or profiled machine the Table
                // can take minutes to load, so a pending search keeps waiting, up to 10 minutes)
                selfTestTableWalkQuery.stop()
                console.log("[SELFTEST-TABLEWALK] FAIL no-results after " + selftest.twTries
                            + " expectedKind=" + (selftest.twExpectBible ? "bible" : "any")
                            + " tries token=" + quickSearch.searchToken
                            + " pending=" + quickSearch.searchPending
                            + " kinds=" + JSON.stringify(quickSearch.results.slice(0, 5)
                                                         .map((result) => result.kind))
                            + " dialogVisible=" + quickSearch.visible)
                SelfTest.quit()
            }
        }
    }

    // The pane has a selection once the result is opened; taking it is the pane's
    // OWN play (the Enter key's body), which stages the whole chapter as the pick.
    Timer {
        id: selfTestTableWalkSettleProbe
        interval: 3000
        onTriggered: {
            const pane = selftest.twPane()
            if (selftest.twExpectBible && pane) {
                const ref = pane.adapter.resolve(selftest.twQuery, pane.sourceId)
                if (!ref.bookId) {
                    if (++selftest.twBibleSettleTries < 20) {
                        selfTestTableWalkSettleProbe.restart()
                        return
                    }
                    console.log("[SELFTEST-TABLEWALK] FAIL bible-reference-not-resolved query="
                                + JSON.stringify(selftest.twQuery))
                    SelfTest.quit()
                    return
                }
                if (selftest.twExpectedBibleRef === null) {
                    selftest.twExpectedBibleRef = ref
                    pane.goTo(ref)
                    selfTestTableWalkSettleProbe.restart()
                    return
                }
                if (!pane.book || pane.book.id !== ref.bookId
                        || pane.chapterNumber !== Number(ref.chapter)
                        || pane.chapterLoading || pane.selected.length === 0) {
                    if (++selftest.twBibleSettleTries < 20) {
                        selfTestTableWalkSettleProbe.restart()
                        return
                    }
                    console.log("[SELFTEST-TABLEWALK] FAIL bible-reference-not-open query="
                                + JSON.stringify(selftest.twQuery)
                                + " book=" + (pane.book ? pane.book.id : "-")
                                + " chapter=" + pane.chapterNumber)
                    SelfTest.quit()
                    return
                }
            }
            if (!pane || !pane.book || pane.selected.length === 0) {
                console.log("[SELFTEST-TABLEWALK] FAIL no-pick pane=" + (pane ? "yes" : "no")
                            + " book=" + (pane && pane.book ? pane.book.id : "-")
                            + " selected=" + (pane ? JSON.stringify(pane.selected) : "[]"))
                SelfTest.quit()
                return
            }
            if (!selftest.setReadingScrollMode(true, "tablewalk"))
                console.log("[SELFTEST-TABLEWALK] FAIL not-scroll — the walk needs Scroll mode")
            if (selftest.twBrowse) {
                selftest.twBrowseCheck.restart()   // the centre page's own scroll: nothing is staged
                return
            }
            if (selftest.twChecks) {
                selftest.twChecksRun.restart()
                return
            }
            if (selftest.twTitleFix) {
                selftest.twTitleFixRun.restart()
                return
            }
            if (selftest.twCross) {
                selftest.twCrossRun.restart()
                return
            }
            if (selftest.twQuick) {
                selftest.twQuickRun.restart()
                return
            }
            if (selftest.twBlur) {
                twBlurRun.restart()
                return
            }
            if (selftest.twDynDouble) {
                twDynDoubleRun.restart()
                return
            }
            if (selftest.twEditUi) {
                twEditUiRun.restart()
                return
            }                    if (selftest.twDynamic) {
                twDynamicRun.restart()
                return
            }
            pane.playPicked()
            if (selftest.twPreview) {
                twPreviewCheck.restart()   // single click vs double click: the pane preview's size (nothing live)
                return
            }
            if (selftest.twModeTag) {
                selftest.twModeTagCheck.restart()   // the centre page's Slide/Scroll tag, clicked for real
                return
            }
            if (selftest.twGoLive)
                LiveOutputService.goLive()
            selftest.twRewound = 0
            selfTestTableWalkRewind.restart()
        }
    }

    Timer {
        id: twPreviewCheck
        interval: 2500
        property int stage: 0
        property real single: 0
        repeat: true
        function previewFit() {
            const dp = SelfTest.findItem("selfTestPanePreviewtable")
            return dp ? Number(dp.readingFitSize) : -1
        }
        onTriggered: {
            const pane = selftest.twPane()
            if (!pane) { console.log("[SELFTEST-TABLEWALK] previewfit FAIL no-pane"); twPreviewCheck.stop(); SelfTest.quit(); return }
            if (stage === 0) {
                // NOTHING STAGED: the pick that opened the pane is cleared, so the click below is a bare selection
                LiveOutputService.stageSlideSet("", [], 0)
                stage = 1
                return
            }
            if (stage === 1) {
                console.log("[SELFTEST-TABLEWALK] previewfit live=" + LiveOutputService.live + " scroll=" + LiveOutputService.scrollMode
                            + " budgetFitBefore=" + LiveOutputService.readingBudgetFitActive
                            + " clicked=" + pane.selfTestClickRow(5))
                stage = 2
                return
            }
            if (stage === 2) {
                single = previewFit()
                console.log("[SELFTEST-TABLEWALK] previewfit single=" + single.toFixed(2)
                            + " budgetFit=" + LiveOutputService.readingBudgetFitActive)
                pane.selfTestDoubleClickRow(5)
                stage = 3
                return
            }
            const dbl = previewFit()
            console.log("[SELFTEST-TABLEWALK] previewfit double=" + dbl.toFixed(2) + " single=" + single.toFixed(2)
                        + " same=" + (Math.abs(dbl - single) < 0.6) + " budgetFit=" + LiveOutputService.readingBudgetFitActive)
            twPreviewCheck.stop()
            SelfTest.quit()
        }
    }

    Timer {   // (the ‹ › presses of "~dynamic", a few per tick)
        id: twDynamicSteps
        interval: 45
        repeat: true
        property int pending: 0
        onTriggered: {
            if (twDynamicSteps.pending <= 0) { twDynamicSteps.stop(); return }
            twDynamicRun.scripture.stepAndPlay(1)      // (the pane's own ‹ ›, so the list follows as in use)
            twDynamicSteps.pending -= 1
        }
    }

    Timer {
        id: twDynamicRun
        interval: 3200
        repeat: true
        property int stage: 0
        property var scripture: null
        function report(tag) {
            const pane = twDynamicRun.scripture
            const list = SelfTest.findItem("selfTestVersesList-" + (pane ? pane.paneTag : ""))
            console.log("[SELFTEST-TABLEWALK] dynamic " + tag
                        + " selected=" + (pane ? JSON.stringify(pane.selected) : "-")
                        + " contentY=" + (list ? Math.round(list.contentY) : -1)
                        + " originY=" + (list ? Math.round(list.originY) : -1)
                        + " firstVisibleRow=" + (list ? list.indexAt(10, list.contentY + 10) : -1)
                        + " height=" + (list ? Math.round(list.height) : -1)
                        + " contentH=" + (list ? Math.round(list.contentHeight) : -1)
                        + " paneVisible=" + (pane ? pane.visible : "-")
                        + " scroll=" + LiveOutputService.scrollMode + " serial=" + LiveOutputService.readingStageSerial)
        }
        onTriggered: {
            if (stage === 0) {
                twDynamicRun.scripture = selftest.twPane()
                const pane = twDynamicRun.scripture
                if (!pane) { console.log("[SELFTEST-TABLEWALK] dynamic FAIL no-pane"); twDynamicRun.stop(); SelfTest.quit(); return }
                if (!pane.centerPreviewOpen)
                    pane.toggleCenterPreview()
            } else if (stage === 1) {
                twDynamicRun.report("0-preview-open")
                // the passage LIVE in Scroll and walked down a good way, as in a service
                twDynamicRun.scripture.playPicked()
                LiveOutputService.goLive()
                twDynamicSteps.pending = 70
                twDynamicSteps.start()
            } else if (stage === 2) {
                twDynamicRun.report("0b-before-functions")
                SelfTest.activate()
                SelfTest.clickItem("selfTestTab_functions")
            } else if (stage === 3) {
                twDynamicRun.report("1-functions-tab")
                const list = SelfTest.findItem("selfTestDynamicShowsList")
                console.log("[SELFTEST-TABLEWALK] dynamic list=" + (list ? "count=" + list.count + " visible=" + list.visible : "none"))
                if (list) {
                    const c = SelfTest.itemCenter("selfTestDynamicShowsList")
                    SelfTest.click(c.x, c.y - list.height / 2 + 16)
                }
            } else if (stage === 4) {
                twDynamicRun.report("2-dynamic-clicked")
                SelfTest.clickItem("selfTestTab_scripture")   // (the operator is on Scripture, the show in the centre)
            } else if (stage === 5) {
                twDynamicRun.report("2b-on-scripture-before-take")
                // ...and its first slide, so the dynamic show goes ON AIR
                const show = SelfTest.findItem("selfTestShowCenter")
                if (show && show.playSlides && show.playSlides.length > 0) {
                    console.log("[SELFTEST-TABLEWALK] dynamic taking show slide 0 of " + show.playSlides.length)
                    show.takeSlideLive(0, show.playSlides[0], null)
                }
                if (!LiveOutputService.live) LiveOutputService.goLive()
                const centre = SelfTest.findItem("selfTestShowCenter")
                const c = SelfTest.itemCenter("selfTestShowCenter")
                if (centre) {
                    const x = c.x - centre.width / 2 + 135, y = c.y - centre.height / 2 + 130
                    console.log("[SELFTEST-TABLEWALK] dynamic clicking slide at " + Math.round(x) + "," + Math.round(y))
                    SelfTest.click(x, y)
                }
            } else if (stage === 6) {
                console.log("[SELFTEST-TABLEWALK] dynamic onAir='" + LiveOutputService.onAirTitle + "' live=" + LiveOutputService.live
                            + " staged='" + LiveOutputService.readingSetName + "' stagedRev=" + LiveOutputService.stagedRev
                            + " onAirRev=" + LiveOutputService.onAirRev)
                SelfTest.grabWindow("", "tw_dynamic.png")
                twDynamicRun.report("3-slide-on-air")
            } else if (stage === 7) {
                SelfTest.clickItem("selfTestTab_scripture")
            } else if (stage === 8) {
                twDynamicRun.report("4-back-on-scripture")
            } else if (stage === 9) {
                twDynamicRun.report("5-settled")
                const list = SelfTest.findItem("selfTestVersesList-" + twDynamicRun.scripture.paneTag)
                const row = list ? list.itemAtIndex(0) : null
                console.log("[SELFTEST-TABLEWALK] dynamic paneTag=" + twDynamicRun.scripture.paneTag
                            + " row0y=" + (row ? Math.round(row.y) : "none") + " listVisible=" + (list ? list.visible : "-")
                            + " listWidth=" + (list ? Math.round(list.width) : -1))
                SelfTest.grabWindow("", "tw_dynamic_end.png")
                SelfTest.grabWindow("", "tw_dynamic.png")
                SelfTest.grab("selfTestVersesList-" + twDynamicRun.scripture.paneTag, "tw_dynamic_list.png")
            } else if (stage === 12) {
                LiveOutputService.stop()
                twDynamicRun.stop()
                SelfTest.quit()
            }
            stage += 1
        }
    }

    Timer {   // (one key every 70 ms, as a hand types — "~quick")
        id: twSlowType
        interval: 70
        repeat: true
        property string pending: ""
        onTriggered: {
            if (twSlowType.pending === "") { twSlowType.stop(); return }
            SelfTest.type(twSlowType.pending.charAt(0))
            twSlowType.pending = twSlowType.pending.slice(1)
        }
    }

    Timer {
        id: twEditUiRun
        interval: 1500
        repeat: true
        property int stage: 0
        property var shot: []
        function items() { return editScreen.session.slideStore.current.items }
        function itemOf(kind) { return items().find((i) => i.kind === kind) }
        function pick(kind) { const i = itemOf(kind); if (i) editScreen.handleCanvasSelect(i.key, 0) }
        function grab(tag) { console.log("[SELFTEST-TABLEWALK] editui " + tag + " tab=" + editScreen.rightPanelTab); SelfTest.grabWindow("", "editui_" + tag + ".png") }
        readonly property var steps: [
            () => { SelfTest.grabWindow("", "editui_pic.png") },
            () => {
                const all = TemplateLibraryService.designs()
                const t = all.find((d) => d.name === "Lower Third White") || all[0]
                if (t && editScreen.openDesign("template", t.id)) window.currentView = "edit"
            },
            () => grab("01_template"),
            () => pick("text"),
            () => grab("02_template_items"),
            () => { editScreen.rightPanelTab = "text" },
            () => grab("03_text"),
            () => { editScreen.rightPanelTab = "slide" },
            () => grab("04_slide"),
            () => { editScreen.closeDesign(); editScreen.newShow("EditUiProbe", ""); window.currentView = "edit" },
            () => { editScreen.addTextItem(); editScreen.addMediaItem("image", { path: "editui_pic.png", name: "picture.png" }) },
            () => { editScreen.rightPanelTab = "items" },
            () => grab("05_show_items"),
            () => { editScreen.rightPanelTab = "media" },
            () => grab("06_media"),
            () => { editScreen.rightPanelTab = "slide" },
            () => grab("07_slide_show"),
            () => { pick("text"); editScreen.rightPanelTab = "items"; editScreen.addMenuOpen = true },
            () => grab("08_addmenu"),
            () => { editScreen.mediaMenuOpen = true },
            () => grab("09_addmenu_media"),
            () => { editScreen.addMenuOpen = false; editScreen.metadataPaletteOpen = true },
            () => grab("10_metadata"),
            () => { editScreen.metadataPaletteOpen = false; const i = itemOf("text"); const at = Qt.point(i.x + 5, i.y + 5); editScreen.openCanvasMenu(at.x, at.y, at) },
            () => grab("11_rightclick"),
            () => { SelfTest.tap(window.width * 0.4, window.height * 0.15) },
            // the + menu worked as a person works it: the chip, Media, Back, then Text adds an item
            // (taps delivered to the window itself: a real OS click can miss while the person is using the PC)
            () => { editScreen.addMenuOpen = false; const c = SelfTest.itemCenter("selfTestAddChip"); SelfTest.tap(c.x, c.y) },
            () => { console.log("[SELFTEST-TABLEWALK] editui addmenu open=" + editScreen.addMenuOpen); const c = SelfTest.itemCenter("selfTestAddKindChip_media"); SelfTest.tap(c.x, c.y) },
            () => { console.log("[SELFTEST-TABLEWALK] editui addmenu media step=" + editScreen.mediaMenuOpen + " open=" + editScreen.addMenuOpen); const c = SelfTest.itemCenter("selfTestAddKindChip_mediaBack"); SelfTest.tap(c.x, c.y) },
            () => { twEditUiRun.count = items().length; console.log("[SELFTEST-TABLEWALK] editui addmenu back media=" + editScreen.mediaMenuOpen + " open=" + editScreen.addMenuOpen); const c = SelfTest.itemCenter("selfTestAddKindChip_text"); SelfTest.tap(c.x, c.y) },
            () => { console.log("[SELFTEST-TABLEWALK] editui addmenu text added=" + (items().length - twEditUiRun.count) + " open=" + editScreen.addMenuOpen); const c = SelfTest.itemCenter("selfTestAddChip"); SelfTest.tap(c.x, c.y) },
            () => { SelfTest.tap(window.width * 0.4, window.height * 0.2) },
            () => { console.log("[SELFTEST-TABLEWALK] editui addmenu outside-press open=" + editScreen.addMenuOpen); editScreen.rightPanelTab = "text"; pick("text") },
            () => grab("13_text_show"),
            // the same screen at the smallest size the window can be dragged to, then put back
            () => { twEditUiRun.fullW = window.width; twEditUiRun.fullH = window.height; window.width = window.minimumWidth; window.height = window.minimumHeight },
            () => grab("14_min_text"),
            () => { editScreen.rightPanelTab = "slide" },
            () => grab("15_min_slide"),
            () => { editScreen.rightPanelTab = "items"; const c = SelfTest.itemCenter("selfTestAddChip"); SelfTest.tap(c.x, c.y) },
            () => grab("16_min_addmenu"),
            () => { editScreen.addMenuOpen = false; window.width = twEditUiRun.fullW; window.height = twEditUiRun.fullH },
            () => { editScreen.openBackgroundPicker("background") },
            () => grab("12_colorpicker"),
            () => {
                const path = ShowService.showPath
                console.log("[SELFTEST-TABLEWALK] editui probe show path='" + path + "'")
                if (path !== "" && path.indexOf("EditUiProbe") >= 0)
                    ShowService.deleteShow(path)
            }
        ]
        property int count: 0
        property int fullW: 0
        property int fullH: 0
        onTriggered: {
            if (stage >= steps.length) { twEditUiRun.stop(); SelfTest.quit(); return }
            try { steps[stage]() } catch (e) { console.log("[SELFTEST-TABLEWALK] editui step " + stage + " " + e) }
            stage += 1
        }
    }

    Timer {
        id: twDynDoubleRun
        interval: 2200
        repeat: true
        property int stage: 0
        property string openBefore: ""
        property var nodesBefore: []
        function report(tag) {
            const items = ProjectService.activeProject && ProjectService.activeProject.items ? ProjectService.activeProject.items : []
            const centre = SelfTest.findItem("selfTestShowCenter")
            console.log("[SELFTEST-TABLEWALK] dyndbl " + tag + " view=" + window.currentView
                        + " project='" + ProjectService.activeProjectId + "' items=" + items.length
                        + " last='" + (items.length > 0 ? items[items.length - 1].name : "") + "'"
                        + " centreSlides=" + (centre && centre.visible && centre.playSlides ? centre.playSlides.length : -1))
            SelfTest.grabWindow("", "dyndbl_" + tag + ".png")
        }
        onTriggered: {
            if (stage === 0) {
                const c = SelfTest.itemCenter("selfTestTab_functions"); SelfTest.tap(c.x, c.y)
            } else if (stage === 1) {
                SelfTest.findItem("selfTestFunctionsPane").section = "scenes"
            } else if (stage === 2) {
                const list = SelfTest.findItem("selfTestDynamicShowsList")
                twDynDoubleRun.openBefore = ProjectService.activeProjectId
                twDynDoubleRun.nodesBefore = ProjectService.tree.map((n) => n.id)
                report("before")
                const c = SelfTest.itemCenter("selfTestDynamicShowsList")
                SelfTest.doubleTap(c.x, c.y - list.height / 2 + 16)
            } else if (stage === 4) {
                report("after-double-click")
                // (put the project back as it was: only what this run added)
                const items = ProjectService.activeProject.items || []
                if (items.length > 0 && window.currentView === "show")
                    ProjectService.removeItem(items.length - 1)
            } else if (stage === 5) {
                report("restored")
                if (twDynDoubleRun.openBefore === "")
                    ProjectService.closeProject()
                // (a profile with no project gets one made for the drop: that one goes too)
                for (const n of ProjectService.tree)
                    if (twDynDoubleRun.nodesBefore.indexOf(n.id) < 0)
                        ProjectService.deleteNode(n.id)
                twDynDoubleRun.stop()
                SelfTest.quit()
            }
            stage += 1
        }
    }

    Timer {
        id: twBlurRun
        interval: 2200
        repeat: true
        property int stage: 0
        // [ report tag, what to do next ]: "tap:<objectName>", "centre" (the big preview), "keys:…"
        readonly property var steps: [
            ["", "tap:selfTestTab_scripture"], ["", "tap:selfTestSearchBox"], ["box-clicked", "centre"],
            ["clicked-preview", "keys:\n"], ["enter-after-preview", "tap:selfTestSearchBox"],
            ["", "tap:selfTestVerseRow_3"], ["clicked-verse", "keys:\n"], ["enter-after-verse", "keys:5"],
            ["typed-after-verse", "tap:selfTestSearchBox"], ["clicked-in-box", "tap:selfTestTab_table"],
            ["clicked-table-tab", "keys:faith"], ["typed-on-table", "centre"], ["clicked-preview-again", "end"]
        ]
        function report(tag) {
            const bar = SelfTest.findItem("selfTestLibraryTabBar")
            const box = SelfTest.findItem("selfTestSearchBox")
            const pane = bar.suggesters[bar.currentPane]
            console.log("[SELFTEST-TABLEWALK] blur " + tag + " tab=" + bar.currentPane + " editing=" + box.editing
                        + " held=" + box.holdsKeyboard + " box='" + box.text + "'"
                        + " selected=" + (pane ? JSON.stringify(pane.selected) : "-")
                        + " staged='" + LiveOutputService.readingSetName + "' serial=" + LiveOutputService.readingStageSerial)
            SelfTest.grabWindow("", "blur_" + tag + ".png")
        }
        onTriggered: {
            if (stage >= steps.length) { LiveOutputService.stop(); twBlurRun.stop(); SelfTest.quit(); return }
            const step = steps[stage]
            stage += 1
            if (step[0] !== "")
                twBlurRun.report(step[0])
            const todo = step[1]
            if (todo.startsWith("tap:")) { const c = SelfTest.itemCenter(todo.slice(4)); SelfTest.tap(c.x, c.y) }
            else if (todo === "centre") SelfTest.tap(window.width * 0.45, window.height * 0.3)
            else if (todo.startsWith("keys:")) { SelfTest.activate(); SelfTest.keys(todo.slice(5)) }
        }
    }

    Timer {   // (…the same through Windows key messages)
        id: twKeys
        interval: 90
        repeat: true
        property string pending: ""
        onTriggered: {
            if (twKeys.pending === "") { twKeys.stop(); return }
            SelfTest.keys(twKeys.pending.charAt(0))
            twKeys.pending = twKeys.pending.slice(1)
        }
    }
}
