import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Search ranking, show document jobs, quit, go-live latency and the output roster: state and helpers.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestAudioAndSearch, before SelfTestPanes): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestAudioAndSearch {
    id: selftest

    // ids other files use
    property alias selfTestScrollStart: selfTestScrollStart
    property alias selfTestRankRead: selfTestRankRead
    property alias selfTestRankDiagWait: selfTestRankDiagWait

    function layoutProbeLine(tag, ms) {
        const now = selftest.layoutProbeSnapshot()
        const prev = selftest.layoutProbePrev
        const d = (key) => (prev === null || prev[key] < 0 || now[key] < 0) ? 0 : now[key] - prev[key]
        selftest.layoutProbePrev = now
        const list = (name, rowsKey, builtKey, droppedKey) =>
            " " + name + "Rows=" + now[rowsKey]
            + " " + name + "Built=+" + d(builtKey) + " " + name + "Dropped=+" + d(droppedKey)
        const ref = (name, rowsKey, builtKey, droppedKey, evalsKey) =>
            " ref" + name + "Rows=" + now[rowsKey]
            + " ref" + name + "Built=+" + d(builtKey) + " ref" + name + "Dropped=+" + d(droppedKey)
            + " ref" + name + "Evals=+" + d(evalsKey)
        return "phase=" + tag + " ms=" + ms
               + " stallMax=" + Math.round(selftest.layoutProbeStallMax)
               + " stallSum=" + Math.round(selftest.layoutProbeStallSum)
               + list("shows", "showsRows", "showsBuilt", "showsDropped")
               + list("media", "mediaRows", "mediaBuilt", "mediaDropped")
               + list("overlay", "overlayRows", "overlayBuilt", "overlayDropped")
               + list("template", "templateRows", "templateBuilt", "templateDropped")
               + list("verse", "verseRows", "verseBuilt", "verseDropped")
               + " hitBuilt=+" + d("hitBuilt") + " hitDropped=+" + d("hitDropped")
               + ref("Verse", "refVerseRows", "refVerseBuilt", "refVerseDropped", "refVerseEvals")
               + ref("Book", "refBookRows", "refBookBuilt", "refBookDropped", "refBookEvals")
               + ref("Chapter", "refChapterRows", "refChapterBuilt", "refChapterDropped", "refChapterEvals")
               + ref("Source", "refSourceRows", "refSourceBuilt", "refSourceDropped", "refSourceEvals")
               + " cardFitSolves=+" + d("cardFitSolves")
               + ((selftest.layoutProbePendingStep && selftest.layoutProbePendingStep.scroll !== undefined)
                  ? selftest.layoutProbeScrollFields() : "")
               + selftest.layoutProbeScrolledFields(prev, now, selftest.layoutProbePendingStep)
    }

    function layoutProbeScrolledFields(prev, now, step) {
        if (!step || step.scroll === undefined)
            return ""
        const d = (key) => (prev === null || prev[key] === undefined || prev[key] < 0 || now[key] < 0)
                            ? 0 : now[key] - prev[key]
        const rows = (key) => (now[key] !== undefined && now[key] >= 0) ? now[key] : -1
        return " scrollRows=" + rows(step.rows)
               + " scrollBuilt=+" + d(step.built) + " scrollDropped=+" + d(step.dropped)
               + " scrollEvals=+" + d(step.evals)
    }

    // ---- the scroll phase's machinery (see the scroll steps in layoutProbeSteps) ----
    // The scrolled list's name, its frame meter's running totals, and where the scroll started.
    property string scrollListName: ""
    property var scrollStep: null
    property bool scrollFound: false
    property bool scrollArmed: false
    property bool scrollLogArmed: false
    property int scrollTries: 0
    property bool scrollMeterOn: false
    property int scrollFrames: 0
    property double scrollMs: 0        // the frame times the meter saw, summed (ms)
    property double scrollWorstMs: 0
    property int scrollJank33: 0       // frames longer than two 60 Hz frames — the ones a user sees
    property int scrollJank50: 0
    property double scrollSeconds: 0   // the meter's own window, from FrameAnimation.elapsedTime (seconds)
    property double scrollWallMs: 0    // …and the wall clock the same run took, so a scroll the app
                                       // produced NO frames during (meter window 0) still reads as
                                       // the elapsed time it was, not as an instant one
    property double scrollT0: 0
    property double scrollStartY: 0
    // The counter snapshot taken when the scroll started, so the scroll's own record can report
    // its deltas without depending on when the step timer happened to fire (see LogScroll).
    property var scrollPrevCounts: null

    function scrollMeterReset() {
        selftest.scrollFrames = 0
        selftest.scrollMs = 0
        selftest.scrollWorstMs = 0
        selftest.scrollJank33 = 0
        selftest.scrollJank50 = 0
        selftest.scrollSeconds = 0
        selftest.scrollWallMs = 0
    }

    function layoutProbeFlushScroll() {
        if (selftest.scrollStep === null)
            return
        selftest.scrollSeconds = selfTestScrollMeter.elapsedTime
        selftest.scrollWallMs = selftest.scrollT0 > 0 ? Date.now() - selftest.scrollT0 : 0
        selftest.scrollLogArmed = false
        selftest.scrollArmed = false
        selftest.layoutProbeLogScroll()
    }

    function layoutProbeStartScroll() {
        if (selftest.scrollArmed || selftest.scrollStep === null)
            return   // this step's scroll is already running, or already reported
        const item = SelfTest.findItem(selftest.scrollListName)
        const found = item !== null && item !== undefined
        if (!found && ++selftest.scrollTries < 6)
            return   // 6 × 150 ms, still inside the step: a pane switch can block the thread for ~hundreds of ms here
        selfTestScrollStart.stop()
        selftest.scrollMeterReset()
        selftest.scrollPrevCounts = selftest.layoutProbeSnapshot()
        selftest.scrollFound = found
        if (!selftest.scrollFound) {
            selftest.layoutProbeLogScroll()
            return
        }
        selftest.scrollStartY = item.contentY
        const maxY = Math.max(0, (item.contentHeight || 0) - (item.height || 0))
        if (maxY <= 1) {
            selftest.layoutProbeLogScroll()
            return
        }
        selfTestScrollAnim.stop()
        selfTestScrollAnim.target = item
        selfTestScrollAnim.from = selftest.scrollStartY
        selfTestScrollAnim.to = maxY
        selftest.scrollArmed = true
        selftest.scrollLogArmed = true
        selfTestScrollAnim.start()
    }

    function layoutProbeScrollFields() {
        const item = selftest.scrollFound ? SelfTest.findItem(selftest.scrollListName) : null
        const contentPx = item ? Math.round(item.contentHeight) : -1
        const viewPx = item ? Math.round(item.height) : -1
        const scrolled = item ? Math.round(item.contentY - selftest.scrollStartY) : 0
        const seconds = selftest.scrollSeconds
        const fps = (seconds > 0 && selftest.scrollFrames > 0) ? (selftest.scrollFrames / seconds) : 0
        const avg = selftest.scrollFrames > 0 ? (selftest.scrollMs / selftest.scrollFrames) : 0
        const items = (item && item.count !== undefined) ? item.count : -1
        return " scrollList=" + selftest.scrollListName
               + " listFound=" + (selftest.scrollFound ? 1 : 0)
               + " scrollItems=" + items
               + " contentPx=" + contentPx + " viewPx=" + viewPx
               + " scrollPx=" + scrolled + " scrollMs=" + Math.round(seconds * 1000)
               + " scrollWallMs=" + Math.round(selftest.scrollWallMs)
               + " frames=" + selftest.scrollFrames
               + " fps=" + (Math.round(fps * 10) / 10)
               + " avgFrameMs=" + (Math.round(avg * 10) / 10)
               + " worstFrameMs=" + (Math.round(selftest.scrollWorstMs * 10) / 10)
               + " jank33=" + selftest.scrollJank33 + " jank50=" + selftest.scrollJank50
    }

    function layoutProbeLogScroll() {
        const step = selftest.scrollStep
        const now = selftest.layoutProbeSnapshot()
        EngineBridge.log("info", "LayoutProbe",
                         "phase=" + (step ? step.tag : "scroll-unknown")
                         + " scrollStart=1"
                         + selftest.layoutProbeScrollFields()
                         + selftest.layoutProbeScrolledFields(selftest.scrollPrevCounts, now, step))
        // The next step's line must measure its own step, not what the scroll left behind.
        selftest.layoutProbePrev = now
        if (selftest.layoutProbePendingStep === step)
            selftest.scrollStep = null
    }
    FrameAnimation {
        id: selfTestScrollMeter
        running: selftest.scrollMeterOn
        onTriggered: {
            if (selfTestScrollMeter.currentFrame <= 1)
                return
            const dt = selfTestScrollMeter.frameTime * 1000
            selftest.scrollFrames++
            selftest.scrollMs += dt
            if (dt > selftest.scrollWorstMs)
                selftest.scrollWorstMs = dt
            if (dt > 33)
                selftest.scrollJank33++
            if (dt > 50)
                selftest.scrollJank50++
        }
    }
    // The scroll itself: contentY, start to end, at a constant speed (linear). A wheel drag with
    // no flick inertia — reproducible run to run, which is what makes two runs comparable.
    NumberAnimation {
        id: selfTestScrollAnim
        property: "contentY"
        duration: 700
        easing.type: Easing.Linear
        onStarted: {
            selftest.scrollT0 = Date.now()
            selftest.scrollMeterOn = true
        }
        onStopped: {
            selftest.scrollMeterOn = false
            selftest.scrollWallMs = selftest.scrollT0 > 0 ? Date.now() - selftest.scrollT0 : 0
            selftest.scrollSeconds = selfTestScrollMeter.elapsedTime
            if (selftest.scrollLogArmed) {
                selftest.scrollLogArmed = false
                selftest.scrollArmed = false
                selftest.layoutProbeLogScroll()
            }
        }
    }
    // A short beat between the pane switch and the scroll: the switch's own first frames are the
    // step before this one's cost, and a scroll started inside them would report both.
    Timer {
        id: selfTestScrollStart
        interval: 150
        repeat: true
        onTriggered: selftest.layoutProbeStartScroll()
    }

    // ---- app-wide search ranking (VGR_RANK_TEST=1) --------------------------
    readonly property string rankQuery: "compelling that you recieve"
    // The diagnostic's own async search request counter (see the read timer below).
    property int diagSearchToken: 0
    // The hover stage's own state (see rankStartHover): which row the real cursor
    // was parked on, and what its preview read.
    property var rankHover: ({ index: -1, kind: "-", chars: -1 })
    readonly property string rankHoverQuery: "holy ghost"
    property bool rankHoverResearched: false
    property int rankHoverTries: 0
    function rankWords() {
        const source = quickSearch.highlightSource !== "" ? quickSearch.highlightSource : selftest.rankQuery
        return source.toLowerCase().match(/[a-z0-9]+/g) || []
    }
    // "<kind>(<words carried>/<query words>) <title>" per row, in display order.
    function rankDescribe(results) {
        const words = selftest.rankWords()
        const out = []
        for (let i = 0; i < results.length && i < 8; ++i) {
            const r = results[i]
            const hay = [r.title, r.subtitle, r.text, r.fullText]
                            .map((v) => String(v ?? "")).join(" ").toLowerCase()
            let hits = 0
            for (const w of words)
                if (new RegExp("\\b" + w + "\\b").test(hay)) hits++
            out.push(r.kind + "(" + hits + "/" + words.length + ") match"
                     + quickSearch.matchRating(r) + "% " + String(r.title).substring(0, 40))
        }
        return out
    }
    Timer {
        id: selfTestRankRead
        interval: 9000
        onTriggered: {
            const rows = selftest.rankDescribe(quickSearch.results)
            console.log("[SELFTEST-RANK] query=" + selftest.rankQuery + " resolved="
                        + quickSearch.highlightSource + " rows=" + quickSearch.results.length)
            console.log("[SELFTEST-RANK] diag query='" + quickSearch.query + "' pending="
                        + quickSearch.searchPending + " bibleLoading=" + SearchService.bibleLoading
                        + " bibles=" + SearchService.bibles.length)
            for (let i = 0; i < rows.length; ++i)
                console.log("[SELFTEST-RANK] row" + i + "=" + rows[i])
            const first = quickSearch.results.length > 0 ? quickSearch.results[0] : null
            console.log("[SELFTEST-RANK] result top=" + (first ? first.kind : "-")
                        + " topTitle=" + (first ? String(first.title).substring(0, 60) : "-"))
            selftest.rankStartHover()
        }
    }
    function rankPickRow(wantBible) {
        const results = quickSearch.listed   // (rows are named by their place on screen)
        for (let i = 0; i < results.length; ++i) {
            const r = results[i]
            const located = (r.kind === "bible" || r.kind === "table")
                             && r.bookId !== undefined && r.bookId !== ""
            if (located && (!wantBible || r.kind === "bible"))
                return i
        }
        return -1
    }
    function rankStartHover() {
        let pick = selftest.rankPickRow(true)
        if (pick < 0 && !selftest.rankHoverResearched) {
            selftest.rankHoverResearched = true
            selftest.rankHoverTries = 0
            quickSearch.query = selftest.rankHoverQuery
            quickSearch.refresh()
            selfTestRankHoverQuery.restart()   // then wait for the ROWS, not a clock
            return
        }
        if (pick < 0)
            pick = selftest.rankPickRow(false)   // no Bible in this setup: any located row
        selftest.rankHover = ({ index: pick, kind: pick >= 0 ? String(quickSearch.listed[pick].kind) : "-",
                              chars: -1 })
        if (pick < 0) {
            const rs = quickSearch.listed
            let shape = ""
            for (let i = 0; i < rs.length && i < 4; ++i)
                shape += " [" + i + ":" + rs[i].kind + " book='" + String(rs[i].bookId ?? "")
                         + " full=" + String(rs[i].fullText ?? "").length + "]"
            console.log("[SELFTEST-RANK] hover none — no located row came back for '"
                        + selftest.rankHoverQuery + "' either (rows=" + rs.length + shape
                        + " bibles=" + SearchService.bibles.length + ")")
            selftest.rankDiagCall()
            return
        }
        const c = SelfTest.itemCenter("selfTestQuickRow" + pick)
        SelfTest.move(c.x, c.y)   // a genuine OS hover, the same shape the cursor test uses
        selfTestRankHover.restart()
    }
    // Reads the hovered row's own preview off its item — a length, not a boolean, so
    // the log says WHICH answer the row took (a snippet is tens of characters).
    function rankHoverProbe(tag) {
        const item = SelfTest.findItem("selfTestQuickRow" + selftest.rankHover.index)
        const text = item ? String(item.fullText ?? "") : ""
        const landed = quickSearch.current === selftest.rankHover.index
        // The row's own seed, so the log says whether the preview came from the
        // published read or from the passage the search already handed the row.
        const seeded = String(quickSearch.listed[selftest.rankHover.index].fullText ?? "").length
        console.log("[SELFTEST-RANK] hover " + tag + " row=" + selftest.rankHover.index
                    + " kind=" + selftest.rankHover.kind + " landed=" + landed
                    + " chars=" + text.length + " seeded=" + seeded
                    + " filled=" + (text.length > 0))
        return text.length
    }
    function rankDiagCall() {
        selftest.diagSearchToken++
        SearchService.searchAsync(selftest.rankQuery, 4, selftest.diagSearchToken, false)
        selfTestRankDiagWait.restart()
    }
    Timer {
        id: selfTestRankHoverQuery
        interval: 1000
        repeat: true
        onTriggered: {
            if (quickSearch.searchPending)
                return                              // the answer is not in yet
            if (++selftest.rankHoverTries < 8) {
                selfTestRankHoverQuery.stop()
                selftest.rankStartHover()
                return
            }
            selfTestRankHoverQuery.stop()
            console.log("[SELFTEST-RANK] hover none — '" + selftest.rankHoverQuery
                        + "' returned no rows within " + selftest.rankHoverTries + "s")
            selftest.rankDiagCall()
        }
    }
    Timer {
        id: selfTestRankHover
        interval: 4000
        onTriggered: {
            selftest.rankHoverProbe("probe1")
            selfTestRankHoverAgain.restart()
        }
    }
    Timer {
        id: selfTestRankHoverAgain
        interval: 3000
        onTriggered: {
            const chars = selftest.rankHoverProbe("probe2")
            console.log("[SELFTEST-RANK] hover result filled=" + (chars > 0))
            selftest.rankDiagCall()
        }
    }
    Timer {
        id: selfTestRankDiagWait
        interval: 5000
        onTriggered: {
            console.log("[SELFTEST-RANK] serviceRows=timeout (no answer within 5s)")
            SelfTest.quit()
        }
    }

    // ---- The show document JOBS: save / open / peek / timer / copy ----------
    property var showIo: ({ savePath: "showio_probe\u2019s.vgr", copyPath: "showio_probe\u2019s_recovery.vgr",
                            saveToken: 0, openToken: 0, timerToken: 0, copyToken: 0,
                            saveOk: false, openOk: false, peekOk: false, timerSeen: false,
                            timerPeekPending: false })
    function showIoLog(step, text) { console.log("[SELFTEST-SHOWIO] step=" + step + " " + text) }
    function showIoBegin() {
        // Two slides, then straight to the save: a new show is dirty until it has a file.
        ShowService.newShowDocument("ShowIO probe")
        ShowService.addSlide({ title: "Probe one" })
        ShowService.addSlide({ title: "Probe two" })
        selftest.showIo.saveToken = ShowService.saveCurrentShow(selftest.showIo.savePath)
    }
    function showIoSaveLanded(ok) {
        selftest.showIo.saveOk = ok
        const show = ShowService.currentShow
        selftest.showIoLog("save", "ok=" + ok + " path='" + String(ShowService.showPath) + "'"
                         + " dirty=" + ShowService.showDirty
                         + " file=" + SettingsService.fileExists(selftest.showIo.savePath)
                         + " slides=" + (show.slides ? show.slides.length : -1))
        selftest.showIo.openToken = ShowService.openShowFile(selftest.showIo.savePath)
    }
    function showIoOpenLanded(ok, slides) {
        selftest.showIo.openOk = ok
        selftest.showIoLog("open", "ok=" + ok + " slides=" + slides)
        const first = ShowService.peekShow(selftest.showIo.savePath)
        selftest.showIoLog("peek1", "ok=" + first.ok + " pending=" + (first.pending === true))
        selfTestShowIoPeek.restart()
    }
    function showIoPeekLanded() {
        const rev = ShowService.peekRevision
        const second = ShowService.peekShow(selftest.showIo.savePath)
        const slides = second.show ? second.show.slides : []
        selftest.showIo.peekOk = second.ok === true && slides.length > 0
        selftest.showIoLog("peek2", "ok=" + second.ok + " slides=" + slides.length + " revision=" + rev)
        selftest.showIo.timerToken = ShowService.setNextTimer(selftest.showIo.savePath, 5)
    }
    function showIoTimerLanded(ok) {
        selftest.showIoLog("timer", "ok=" + ok)
        const after = ShowService.peekShow(selftest.showIo.savePath)
        selftest.showIo.timerPeekPending = (after.pending === true)
        selftest.showIoLog("peek3", "ok=" + after.ok + " pending=" + (after.pending === true))
        selfTestShowIoPeekAgain.restart()
    }
    function showIoTimerReadLanded() {
        const last = ShowService.peekShow(selftest.showIo.savePath)
        const slides = last.show ? last.show.slides : []
        const applied = slides.length > 0 && slides.every((s) => Math.round(s.nextTimer ?? 0) === 5)
        selftest.showIo.timerSeen = applied
        selftest.showIoLog("peek4", "ok=" + last.ok + " slides=" + slides.length + " timerApplied=" + applied)
        selftest.showIo.copyToken = ShowService.saveShowCopy(selftest.showIo.copyPath)
    }
    function showIoCopyLanded(ok) {
        selftest.showIoLog("copy", "ok=" + ok + " file=" + SettingsService.fileExists(selftest.showIo.copyPath))
        selftest.showIoLog("result", "save=" + selftest.showIo.saveOk + " open=" + selftest.showIo.openOk
                         + " peek=" + selftest.showIo.peekOk + " timer=" + selftest.showIo.timerSeen
                         + " timerPeekPending=" + selftest.showIo.timerPeekPending + " copy=" + ok)
        selfTestShowIoQuit.restart()
    }
    Timer { id: selfTestShowIoPeek; interval: 2500; onTriggered: selftest.showIoPeekLanded() }
    Timer { id: selfTestShowIoPeekAgain; interval: 2500; onTriggered: selftest.showIoTimerReadLanded() }
    Timer { id: selfTestShowIoQuit; interval: 500; onTriggered: SelfTest.quit() }

    // ---- The QUIT path: unsaved show + a live output + the window close ------
    property var quitProbe: ({ seedToken: 0, seeded: false, armed: false, refused: false,
                               dialogUp: false, saveClicked: false, live: false })
    function quitLog(step, text) { console.log("[SELFTEST-QUIT] step=" + step + " " + text) }
    function quitBegin() {
        ShowService.newShowDocument("Quit probe")
        ShowService.addSlide({ title: "Saved one" })
        ShowService.addSlide({ title: "Saved two" })
        selftest.quitProbe.seedToken = ShowService.saveCurrentShow("quit_probe.vgr")
        selftest.quitLog("seed", "token=" + selftest.quitProbe.seedToken)
    }
    function quitSeeded(ok) {
        selftest.quitProbe.seeded = ok
        selftest.quitLog("seeded", "ok=" + ok + " file=" + SettingsService.fileExists("quit_probe.vgr"))
        // Unsaved again, and an output that is really live when the teardown starts.
        ShowService.addSlide({ title: "Unsaved" })
        LiveOutputService.goLive()
        selftest.quitProbe.live = LiveOutputService.live
        selftest.quitProbe.armed = true
        selftest.quitLog("armed", "hasShow=" + ShowService.hasShow + " dirty=" + ShowService.showDirty
                       + " live=" + LiveOutputService.live + " path='" + ShowService.showPath + "'")
        selfTestQuitClose.restart()
    }
    function quitClose() {
        // The real path: Window.close() runs the window's onClosing guard, which is
        // where "save changes?" lives (see onClosing in this file).
        window.close()
        selftest.quitProbe.refused = window.visible === true && window.closeConfirmed === false
        selftest.quitProbe.dialogUp = unsavedDialog.shown === true
        selftest.quitLog("close1", "visible=" + window.visible + " refused=" + selftest.quitProbe.refused
                       + " dialog=" + selftest.quitProbe.dialogUp)
        selfTestQuitAnswer.restart()
    }
    function quitAnswer() {
        selftest.quitProbe.saveClicked = SelfTest.itemVisible("unsavedChangesDialog_save")
        selftest.quitLog("answer", "how=click saveButton=" + selftest.quitProbe.saveClicked
                       + " saving=" + unsavedDialog.saving)
        SelfTest.clickItem("unsavedChangesDialog_save")
        selfTestQuitAnswered.restart()
    }
    function quitAnswered() {
        if (unsavedDialog.shown) {
            selftest.quitLog("fallback", "how=confirm (the click did not land) saving=" + unsavedDialog.saving)
            unsavedDialog.confirm()
            selfTestQuitConfirmed.restart()
            return
        }
        selftest.quitLog("closed", "the dialog is gone — the answer's save landed and closed the window")
    }
    function quitConfirmed() {
        selftest.quitLog("after", "dialogVisible=" + unsavedDialog.shown
                       + " closeConfirmed=" + window.closeConfirmed + " visible=" + window.visible)
    }
    Timer { id: selfTestQuitClose; interval: 900; onTriggered: selftest.quitClose() }
    Timer { id: selfTestQuitAnswer; interval: 900; onTriggered: selftest.quitAnswer() }
    Timer { id: selfTestQuitAnswered; interval: 1500; onTriggered: selftest.quitAnswered() }
    Timer { id: selfTestQuitConfirmed; interval: 1500; onTriggered: selftest.quitConfirmed() }

    // ---- GO LIVE latency as the load grows -----------------------------------
    property var liveLat: ({ step: 0, firstFrameMs: -1 })
    function liveLatLog(step, text) { console.log("[SELFTEST-LIVELAT] step=" + step + " " + text) }
    function liveLatDriveMs() {
        const v = typeof SelfTestLiveLatDriveMs !== "undefined"
                ? parseInt(String(SelfTestLiveLatDriveMs), 10) : 0
        return v > 0 ? v : 150
    }
    function liveLatWindowMs() {
        const v = typeof SelfTestLiveLatWindowMs !== "undefined"
                ? parseInt(String(SelfTestLiveLatWindowMs), 10) : 0
        return v > 0 ? v : 8000
    }
    function liveLatLadder() {
        const raw = String(typeof SelfTestLiveLatLadder !== "undefined" ? SelfTestLiveLatLadder : "")
        const rungs = []
        raw.split(",").forEach((part) => {
            const bits = part.split(":")
            const slides = parseInt(bits[0], 10)
            if (slides > 1)   // a one-slide rung has nothing to advance (see below)
                rungs.push({ slides: slides, blocks: parseInt(bits[1], 10) || 1,
                             outputs: parseInt(bits[2], 10) || 1 })
            else if (slides > 0)
                console.log("[SELFTEST-LIVELAT] skip rung " + part
                            + " — a one-slide rung cannot be advanced, so its cadence"
                            + " would read as the static heartbeat, not the loop's cost")
        })
        return rungs.length > 0 ? rungs
                                : [ { slides: 2, blocks: 2, outputs: 1 },
                                    { slides: 8, blocks: 3, outputs: 1 },
                                    { slides: 20, blocks: 5, outputs: 1 },
                                    { slides: 20, blocks: 5, outputs: 4 } ]
    }
    // ---- the OUTPUT dimension: the roster is the operator's, not this run's -----
    function liveLatStyledRows() {
        let n = 0
        for (let i = 0; i < OutputListModel.rowCount(); ++i) {
            const row = OutputListModel.getOutput(i)
            if (row.isEnabled === true && String(row.styleId).length > 0)
                ++n
        }
        return n
    }
    function liveLatStyleSource() {
        for (let i = 0; i < OutputListModel.rowCount(); ++i) {
            const row = OutputListModel.getOutput(i)
            if (row.isEnabled === true && String(row.styleId).length > 0)
                return i
        }
        return -1
    }
    function liveLatEnsureOutputs(want) {
        const st = selftest.liveLat
        if (st.baseRows === undefined) {
            st.baseRows = OutputListModel.rowCount()
            st.added = []
        }
        while (st.added.length > 0 && selftest.liveLatStyledRows() > want)
            selftest.liveLatDropAdded()
        while (want > 1 && selftest.liveLatStyledRows() < want && st.added.length < 8) {
            const src = selftest.liveLatStyleSource()
            if (src < 0)
                break   // no styled row to copy: an added row would render nothing
            OutputListModel.duplicateOutput(src)
            const name = "LiveLat out " + (st.added.length + 1)
            OutputListModel.renameOutput(src + 1, name)
            st.added.push(name)
        }
        return selftest.liveLatStyledRows()
    }
    function liveLatDropAdded() {
        const st = selftest.liveLat
        const name = st.added.pop()
        if (name === undefined)
            return
        for (let i = OutputListModel.rowCount() - 1; i >= 0; --i) {
            if (OutputListModel.getOutput(i).name === name) {
                OutputListModel.removeOutput(i)
                return
            }
        }
    }
    function liveLatRestoreOutputs() {
        const st = selftest.liveLat
        if (st.baseRows === undefined)
            return
        while (st.added.length > 0)
            selftest.liveLatDropAdded()
        while (OutputListModel.rowCount() > st.baseRows)   // belt and braces
            OutputListModel.removeOutput(OutputListModel.rowCount() - 1)
        selftest.liveLatLog("restored", "rows=" + OutputListModel.rowCount()
                          + " styled=" + selftest.liveLatStyledRows())
    }
    function liveLatRun() {
        const st = selftest.liveLat
        if (!EngineBridge.booted && st.step === 0) {
            selftest.liveLatLog("wait", "the engine has not finished booting")
            selfTestLiveLat.restart()
            return
        }
        const rungs = selftest.liveLatLadder()
        if (st.planned === undefined) {
            // The ladder it is actually going to drive (the harness reads this
            // count rather than parsing the env string it may have been given).
            st.planned = true
            selftest.liveLatLog("plan", "rungs=" + rungs.length
                              + " driveMs=" + selftest.liveLatDriveMs()
                              + " windowMs=" + selftest.liveLatWindowMs())
        }
        if (st.step >= rungs.length) {
            selftest.liveLatRestoreOutputs()
            selftest.liveLatLog("done", "cycles=" + rungs.length)
            selfTestLiveLatQuit.restart()
            return
        }
        const rung = rungs[st.step]
        st.step++
        ShowService.newShowDocument("LiveLat " + rung.slides)
        for (let i = 0; i < rung.slides; ++i) {
            const slideId = ShowService.addSlide({ title: "Lat " + (i + 1) })
            for (let b = 0; b < rung.blocks; ++b) {
                ShowService.addBlock(slideId, { kind: "text", text: "block " + b,
                                                x: 60 + b * 40, y: 60 + b * 30,
                                                width: 700, height: 90 })
            }
        }
        st.slides = rung.slides
        st.blocks = rung.slides * rung.blocks
        const liveOuts = selftest.liveLatEnsureOutputs(rung.outputs)
        st.outputs = liveOuts
        st.timeoutMs = 5000 + rung.slides * 500
        st.firstFrameMs = -1
        st.frames = 0
        st.changes = 0
        st.basePreview = LiveOutputService.previewFramesNow()
        st.t0 = Date.now()
        LiveOutputService.goLive()
        const press = Date.now() - st.t0
        selftest.liveLatLog("cycle", "n=" + st.step + " slides=" + st.slides
                          + " blocks=" + st.blocks + " outputs=" + st.outputs
                          + " driveMs=" + selftest.liveLatDriveMs()
                          + " windowMs=" + selftest.liveLatWindowMs()
                          + " goLiveCall=" + press + "ms live=" + LiveOutputService.live)
        selfTestLiveLatPoll.start()
    }
    function liveLatPoll() {
        const st = selftest.liveLat
        if (LiveOutputService.previewFramesNow() > st.basePreview) {
            selftest.liveLatFirstFrame()
            return
        }
        if (Date.now() - st.t0 > st.timeoutMs) {
            selfTestLiveLatPoll.stop()
            selftest.liveLatLog("noframe", "n=" + st.step + " slides=" + st.slides
                              + " blocks=" + st.blocks + " outputs=" + st.outputs
                              + " waitedMs=" + (Date.now() - st.t0)
                              + " live=" + LiveOutputService.live
                              + " frames=" + LiveOutputService.framesSentNow())
            selftest.liveLatLog("measured", "n=" + st.step + " slides=" + st.slides
                              + " blocks=" + st.blocks + " outputs=" + st.outputs
                              + " firstFrameMs=-1 frames=0"
                              + " changes=0 windowMs=0 fps=0.00 live=" + LiveOutputService.live
                              + " mode=none")
            selftest.liveLatStop()
        }
    }
    function liveLatTakeOverlay() {
        const designs = OverlayLibraryService.designs()
        for (let i = 0; i < designs.length; ++i) {
            const d = designs[i]
            const id = String(d.id !== undefined ? d.id : (d.ref !== undefined ? d.ref : ""))
            if (id.length > 0) {
                LiveOutputService.takeOverlay(id, String(d.name !== undefined ? d.name : ""))
                return id
            }
        }
        return ""
    }
    function liveLatFirstFrame() {
        const st = selftest.liveLat
        selfTestLiveLatPoll.stop()
        st.firstFrameMs = Date.now() - st.t0
        st.overlayId = selftest.liveLatTakeOverlay()
        st.mode = st.overlayId.length > 0 ? "overlay" : "slides"
        st.baseFrames = LiveOutputService.framesSentNow()
        st.sampleStart = Date.now()
        st.changes = 0
        selftest.liveLatLog("firstframe", "n=" + st.step + " firstFrameMs=" + st.firstFrameMs)
        selftest.liveLatLog("mode", "n=" + st.step + " mode=" + st.mode
                          + (st.mode === "overlay" ? " overlay='" + st.overlayId + "'"
                                                    : " (no overlay design to take)"))
        if (st.mode === "slides") {
            selfTestLiveLatDrive.interval = selftest.liveLatDriveMs()
            selfTestLiveLatDrive.start()
        }
        selfTestLiveLatWindow.interval = selftest.liveLatWindowMs()
        selfTestLiveLatWindow.start()
    }
    function liveLatDrive() {
        const st = selftest.liveLat
        ++st.changes
        if (!LiveOutputService.next())
            LiveOutputService.jumpTo(0)
    }
    function liveLatWindow() {
        const st = selftest.liveLat
        selfTestLiveLatDrive.stop()
        const elapsed = Math.max(1, Date.now() - st.sampleStart)
        const frames = LiveOutputService.framesSentNow() - st.baseFrames
        st.frames = frames
        selftest.liveLatLog("measured", "n=" + st.step + " slides=" + st.slides
                          + " blocks=" + st.blocks + " outputs=" + st.outputs
                          + " firstFrameMs=" + Math.round(st.firstFrameMs)
                          + " frames=" + frames + " changes=" + st.changes
                          + " windowMs=" + elapsed
                          + " fps=" + (frames * 1000 / elapsed).toFixed(2)
                          + " live=" + LiveOutputService.live
                          + " mode=" + (st.mode !== undefined ? st.mode : "none"))
        selftest.liveLatStop()
    }
    function liveLatStop() {
        selfTestLiveLatPoll.stop()
        selfTestLiveLatDrive.stop()
        selfTestLiveLatWindow.stop()
        LiveOutputService.clearAllOverlays()   // this run took it; this run takes it back
        LiveOutputService.stop()
        selftest.liveLatLog("stopped", "n=" + selftest.liveLat.step)
        selfTestLiveLatNext.restart()
    }
    Timer {
        id: selfTestLiveLat
        running: typeof SelfTestLiveLat !== "undefined" && SelfTestLiveLat
        interval: 18000   // boot, then the engine's stores
        onTriggered: selftest.liveLatRun()
    }
    Timer { id: selfTestLiveLatPoll; interval: 25; repeat: true; onTriggered: selftest.liveLatPoll() }
    Timer { id: selfTestLiveLatDrive; repeat: true; onTriggered: selftest.liveLatDrive() }
    Timer { id: selfTestLiveLatWindow; onTriggered: selftest.liveLatWindow() }
    Timer { id: selfTestLiveLatNext; interval: 800; onTriggered: selftest.liveLatRun() }
    Timer { id: selfTestLiveLatQuit; interval: 500; onTriggered: SelfTest.quit() }
}
