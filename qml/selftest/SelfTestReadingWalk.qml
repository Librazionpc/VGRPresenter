import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Reading steps, the show timer and the start of the real-passage table walk: state and helpers.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (this is the first, before SelfTestSoak): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
Item {
    id: selftest

    // ids other files use
    property alias twClickCheck: twClickCheck
    property alias twPointerCheck: twPointerCheck
    property alias twFitShots: twFitShots
    property alias selfTestTableWalkPress: selfTestTableWalkPress
    property alias selfTestLineStepTick: selfTestLineStepTick
    property alias selfTestLineStepSample: selfTestLineStepSample
    property alias selfTestShowTimerWait: selfTestShowTimerWait
    property alias selfTestTableWalkRewind: selfTestTableWalkRewind

    // ---- SCROLL MODE / SLIDE MODE: the switch every reading walk lives behind --
    function setReadingScrollMode(want, scenario) {
        const on = !!want
        let by = "already"
        // Set on the service, never by clicking the wall's toggle: SelfTest.clickItem sends a real OS click, which
        // arrives AFTER this returns — so the old "click, and set it directly if the click has not landed yet" flipped
        // the mode twice whenever the click did land (the soak then sat in Slide mode with no presses, and read as fast).
        if (LiveOutputService.scrollMode !== on) {
            by = "service"
            LiveOutputService.scrollMode = on
        }
        console.log("[SELFTEST-READING] scenario=" + scenario
                    + " mode=" + (on ? "scroll" : "slide") + " by=" + by
                    + " now=" + (LiveOutputService.scrollMode ? "scroll" : "slide"))
        return LiveOutputService.scrollMode === on
    }

    // ---- Reading-step self-test (VGR_LINESTEP_TEST=1 only) --------------------
    //  1. the position in the PICK (`abs`, see readingAbsoluteLine) grows by
    //  2. THE WALL IS ON THE PAGE THE WALK IS ON. Every monitor tile's own
    //  3. NO SKIPPING: the position is sampled every 16 ms through the glide, and
    property int selfTestLineStepPress: 0
    property bool selfTestLineStepBack: false
    property int selfTestLineStepBackPress: 0
    property var selfTestLineStepSlides: []
    // The per-frame sampler's state (see the sample timer below).
    property int selfTestLineStepDir: 1
    property real selfTestLsPrevAbs: -1
    property real selfTestLsGlideWorst: 0
    property int selfTestLsGlideSkips: 0
    property string selfTestLsGlideSkipAt: ""
    // A sample that arrives LATE says the interface thread was busy, not that the glide
    // jumped a line: with 137 ms spent inside one tell, two 16 ms samples straddle the
    // whole 190 ms glide and the difference is a full line either way. Those are counted
    // as late, and only an on-time sample can report a skipped frame.
    property real selfTestLsPrevAt: 0
    property int selfTestLsGlideLate: 0
    function lsCompText(comp) {
        const bs = (comp && comp.blocks) ? comp.blocks : []
        let best = ""
        for (let i = 0; i < bs.length; ++i) {
            const b = bs[i]
            if (!b || (b.kind !== undefined && b.kind !== "text"))
                continue
            const t = String(b.text ?? "")
            if (t.length > best.length)
                best = t
        }
        return best
    }
    function lsTileText(tile) {
        return selftest.lsCompText(tile ? tile.onAirSlide : null)
    }
    function lsCompSig(comp) {
        const bs = (comp && comp.blocks) ? comp.blocks : []
        let s = ""
        for (let i = 0; i < bs.length; ++i)
            s += String(bs[i].text ?? "") + "\u0001"
        return s
    }
    function lsTileShowsPage(tile) {
        const text = selftest.lsTileText(tile)
        if (text === "")
            return -1
        for (let k = 0; k < selfTestLineStepSlides.length; ++k) {
            const body = String(selfTestLineStepSlides[k].body ?? "")
            if (body !== "" && text.indexOf(body.slice(0, 24)) === 0)
                return k
        }
        return -1
    }
    function lsWallLines(press) {
        const wall = SelfTest.findItem("selfTestMonitorWall")
        if (!wall)
            return ["[SELFTEST-LINESTEP] press=" + press + " wall=missing"]
        const flow = String(LiveOutputService.readingFlowText ?? "")
        const lines = []
        const count = OutputListModel.rowCount()
        for (let i = 0; i < count; ++i) {
            const tile = selftest.bsFindTile(wall, i)
            if (!tile) {
                lines.push("[SELFTEST-LINESTEP] press=" + press + " tile=" + i + " missing=yes")
                continue
            }
            // A SWITCHED-OFF output draws nothing by design: reported, never judged (the operator's own
            // disabled outputs read as "a tile is not drawing the passage" on every press).
            const out = OutputListModel.getOutput(i)
            if (out && out.isEnabled === false) {
                lines.push("[SELFTEST-LINESTEP] press=" + press + " tile=" + i + " off=yes")
                continue
            }
            const text = selftest.lsTileText(tile)
            lines.push("[SELFTEST-LINESTEP] press=" + press + " tile=" + i
                       + " shows=" + selftest.lsTileShowsPage(tile)
                       + " flow=" + (text !== "" && flow.indexOf(text) >= 0)
                       + " tileLen=" + text.length
                       + " flowLen=" + flow.length
                       + " flowHead=" + JSON.stringify(flow.slice(0, 24))
                       + " text=" + JSON.stringify(text.slice(0, 20)))
        }
        return lines
    }
    // 0.02 lines per millisecond, so even a sample delayed by 50 ms by a busy
    Timer {
        id: selfTestLineStepSample
        running: (typeof SelfTestLineStep !== "undefined" && SelfTestLineStep)
                 || (typeof SelfTestTableWalk !== "undefined" && SelfTestTableWalk)
        interval: 16
        repeat: true
        onTriggered: {
            const now = Date.now()
            const abs = Number(LiveOutputService.readingAbsoluteLine)
            if (selfTestLsPrevAbs >= 0) {
                const d = abs - selfTestLsPrevAbs
                const backward = d * selfTestLineStepDir < -0.001
                // Three timer intervals: up to two missed ticks is still an on-time sample.
                const late = selfTestLsPrevAt > 0 && (now - selfTestLsPrevAt) > 48
                if (late)
                    ++selfTestLsGlideLate
                else if (Math.abs(d) > selfTestLsGlideWorst)
                    selfTestLsGlideWorst = Math.abs(d)
                if (!late && (backward || Math.abs(d) > 1.0)) {
                    ++selfTestLsGlideSkips
                    if (selfTestLsGlideSkips <= 6)
                        selfTestLsGlideSkipAt += (selfTestLsGlideSkipAt === "" ? "" : " | ") + "frame " + selfTestLineStepPress
                            + " moved " + d.toFixed(3) + " to " + abs.toFixed(2) + " dt=" + (now - selfTestLsPrevAt)
                            + " dir=" + selfTestLineStepDir + " t=" + (now % 100000)
                }
            }
            selfTestLsPrevAbs = abs
            selfTestLsPrevAt = now
        }
    }
    Timer {
        id: selfTestLineStepTick
        // 1.0 and never restart.
        interval: 700
        repeat: true
        onTriggered: {
            const dir = selfTestLineStepBack ? -1 : 1
            selfTestLineStepDir = dir
            const before = Number(LiveOutputService.readingScroll)
            const absBefore = Number(LiveOutputService.readingAbsoluteLine)
            const flowBefore = String(LiveOutputService.readingFlowText || "").length
            const pageBefore = Number(LiveOutputService.readingPage)
            const moved = LiveOutputService.lineStep(dir)
            const after = Number(LiveOutputService.readingScroll)
            const absAfter = Number(LiveOutputService.readingAbsoluteLine)
            const flowAfter = String(LiveOutputService.readingFlowText || "").length
            const blocks = (LiveOutputService.stagedSlide && LiveOutputService.stagedSlide.blocks)
                ? LiveOutputService.stagedSlide.blocks.length : -1
            // The glide that just finished shipping is logged WITH the press that
            // follows it: worst single-frame move and how many frames skipped.
            console.log("[SELFTEST-LINESTEP] press=" + selfTestLineStepPress
                        + " dir=" + dir
                        + " mode=" + (LiveOutputService.scrollMode ? "scroll" : "slide")
                        + " moved=" + moved
                        + " from=" + before.toFixed(2)
                        + " to=" + after.toFixed(2)
                        + " abs=" + absAfter.toFixed(2)
                        + " absFrom=" + absBefore.toFixed(2)
                        + " page=" + LiveOutputService.readingPage
                        + " pageBefore=" + pageBefore
                        + " passage=" + flowAfter
                        + " passageBefore=" + flowBefore
                        + " blocks=" + blocks
                        + " glideWorst=" + selfTestLsGlideWorst.toFixed(3)
                        + " glideSkips=" + selfTestLsGlideSkips
                        + " glideLate=" + selfTestLsGlideLate
                        + (selfTestLsGlideSkipAt !== "" ? " glideSkipAt=" + JSON.stringify(selfTestLsGlideSkipAt) : ""))
            const wall = selftest.lsWallLines(selfTestLineStepPress)
            for (let w = 0; w < wall.length; ++w)
                console.log(wall[w])
            selfTestLsGlideWorst = 0
            selfTestLsGlideSkips = 0
            selfTestLsGlideSkipAt = ""
            ++selfTestLineStepPress
            if (selfTestLineStepBack)
                ++selfTestLineStepBackPress
            if (!selfTestLineStepBack && selfTestLineStepPress > 33) {
                // the end of the pick: now walk the same boundaries back up
                selfTestLineStepBack = true
            } else if (selfTestLineStepBack && selfTestLineStepBackPress > 11) {
                selfTestLineStepTick.stop()
                selfTestLineStepSample.stop()
                selfTestLineStepDone.restart()
            }
        }
    }
    Timer {
        id: selfTestLineStepDone
        interval: 1200
        onTriggered: {
            console.log("[SELFTEST-LINESTEP] done")
            SelfTest.quit()
        }
    }

    // ---- SHOW TIMER / LOAD self-test (VGR_SHOWTIMER_TEST=1) ------------------
    // 1. opens the named show through the SAME path a list click takes (centerItem)
    // 2. writes a 2 s NEXT TIMER to every slide and re-reads the show
    // 3. stageSlideSet + goLive (the staged-pick + GO LIVE path), then presses the wall timer
    // 4. samples onAirIndex and grabs the centre pane and the wall before/after each advance
    // Last line: [SELFTEST-SHOWTIMER] result=PASS|FAIL advances=N loadMs=… takeMs=…
    readonly property string stShowName: (typeof SelfTestShowTimerName !== "undefined" && String(SelfTestShowTimerName) !== "")
                                         ? String(SelfTestShowTimerName) : "25-0308"
    property var stShow: null
    property int stStep: 0
    property int stLoadMs: -1
    property int stTakeMs: -1
    property int stAdvances: 0
    property int stLastIndex: -1
    property string stLastTitle: ""
    property int stFirstAdvanceMs: -1
    property real stStart: 0
    property int stTicks: 0
    property bool stAnyTimer: false

    Timer {
        id: selfTestShowTimerWait
        interval: 1000
        repeat: false
        onTriggered: {
            // re-open the show so the centre reads the 2 s timers that were just written
            showScreen.centerItem = null
            showScreen.centerItem = { type: "show", ref: selftest.stShow.path, name: selftest.stShow.name,
                                      category: selftest.stShow.category ?? "", layout: "" }
            selftest.stStep = 2
        }
    }

    // ---- REAL-PASSAGE reading walk (VGR_TABLEWALK_TEST=1 only) ---------------
    // "live:" puts the pick on air; "bible:" selects a Scripture result instead of an
    // earlier Table match. The prefixes can be combined for the real-output Bible walk.
    // A trailing "~back" turns the walk round after press 30: presses 31..36 step BACK, then the tiles
    // are photographed (tw_back6_*.png) — the check that every style follows a back-step like Main.
    readonly property string twQueryFull: (typeof SelfTestTableWalkQuery !== "undefined")
                                      ? String(SelfTestTableWalkQuery) : "47-1100X"
    readonly property bool twBack: selftest.twQueryFull.endsWith("~back")
    readonly property bool twEndMark: selftest.twQueryFull.endsWith("~endmark")   // ~end, then two highlights at rest
    readonly property bool twEnd: selftest.twEndMark || selftest.twQueryFull.endsWith("~end")   // press down until the walk refuses (AGENTS.md)
    property int twEndRefused: 0
    // "~click": after the double-click pick is on air, ONE plain click on another row must move the output
    // (preferences.singleClickLive) — logs `clicklive before=… after=…` and quits.
    readonly property bool twClick: selftest.twQueryFull.endsWith("~click")
    // "~slideclick" (use live:): the wall is put in SLIDE mode, then ONE plain click picks another row — the mode must
    // still be Slide afterwards (it used to flip back to Scroll). Logs `slideclick t=<ms> mode=...` and quits.
    readonly property bool twSlideClick: selftest.twQueryFull.endsWith("~slideclick")
    // "~preview": a SINGLE click on a row (nothing staged) must size the pane's preview exactly as the
    // double-click does — logs `previewfit single=… double=…`.
    readonly property bool twPreview: selftest.twQueryFull.endsWith("~preview")
    // "~modetag": the centre page's Slide/Scroll tag gets two real clicks; each must flip the mode.
    readonly property bool twModeTag: selftest.twQueryFull.endsWith("~modetag")
    // "~browse": the centre page's OWN scroll — nothing staged, picks the paragraph, opens the page in Scroll mode and
    // scrolls it; the page must show the passage, follow it with the list and the label, and leave the walk alone.
    readonly property bool twBrowse: selftest.twQueryFull.endsWith("~browse")
    // "~checks": (1) a template picked in the pane changes the PREVIEW only — the slides sent to the outputs keep the
    // output template; (2) the wall's pause / play round-trips the NDI row's state. Logs `checks …`.
    readonly property bool twChecks: selftest.twQueryFull.endsWith("~checks")
    // "~titlefix": real keystrokes into the tab search box: a misspelt sermon-title word is corrected in the box, typing on
    // goes on the word, and Backspace is not re-corrected. Logs `titlefix <step> box='…' matches=n first='…'`.
    readonly property bool twTitleFix: selftest.twQueryFull.endsWith("~titlefix")
    // "~cross" (Table query): real keystrokes into the tab search — a Bible reference typed in The Table and a sermon typed
    // in Scripture open the other tab; names both know are offered below the list. Logs `cross <step> …`.
    readonly property bool twCross: selftest.twQueryFull.endsWith("~cross")
    // "~quick" (Table query): words typed in a tab's search box, letter by letter, that the tab does not answer go to the
    // app-wide search — after a pause, or on Enter with nothing picked. Logs `quick <step> …`.
    readonly property bool twQuick: selftest.twQueryFull.endsWith("~quick")
    // "~blur" (Table query): clicks handed to the window — a click outside the tab search box must take the keyboard from
    // it, and the pane's own Enter / the type-anywhere keys work from there. Logs `blur <step> …`.
    readonly property bool twBlur: selftest.twQueryFull.endsWith("~blur")
    // "~dyndbl" (Table query): a double click on the first dynamic show must put it on the Show page and in the project,
    // NOT open the editor (what the test added to the project is taken out again). Logs `dyndbl …`.
    readonly property bool twDynDouble: selftest.twQueryFull.endsWith("~dyndbl")
    // "~editui" (Table query): photographs every face of the Edit screen (build/editui_*.png): a template and a new show,
    // each right-panel tab, the + menus, the right-click menu, the pickers. The show it makes is deleted again.
    readonly property bool twEditUi: selftest.twQueryFull.endsWith("~editui")
    // "~dynamic" (use bible:): the centre preview open over a Scripture pick, then Functions, a REAL click on the first
    // dynamic show, and back to Scripture — the verse list must stay where it was. Logs `dynamic <step> …`.
    readonly property bool twDynamic: selftest.twQueryFull.endsWith("~dynamic")
    // "~fit" (use live:): after the first double-click is on air, double-click ANOTHER row and photograph the tiles every
    // ~200 ms for ~1.4 s (tw_fit<N>_<tile>.png): the passage must never flash small or blank-then-jump — it is at its real
    // size from the first frame it appears.
    // "~pointer" / "~pointerslide" (use "live:"): the centre page's Pointer, driven with the real mouse (see twPointerCheck).
    // A plain move marks nothing; a double-click keeps a highlight and a second one takes it off; with Pointer on, a drag
    // keeps a stretch. The saved highlights are set aside for the run and put back at the end.
    readonly property bool twPointerSlide: selftest.twQueryFull.endsWith("~pointerslide")
    readonly property bool twPointer: selftest.twQueryFull.endsWith("~pointer") || selftest.twPointerSlide
    Timer {
        id: twPointerCheck
        interval: 1600
        repeat: true
        property int stage: 0
        property int tries: 0
        property int failed: 0
        property bool opened: false
        property string saved: "[]"       // the profile's own highlights, put back at the end
        property string before: "[]"      // the kept list before the drag
        function page() { return SelfTest.findItem("selfTestCenterPreview") }
        function kept() { return String(SettingsService.values["reading.keptMarks"] ?? "[]") }
        function count() { return JSON.parse(twPointerCheck.kept()).length }
        function report(tag) {
            const button = SelfTest.findItem("selfTestCenterPreviewPointer")
            console.log("[SELFTEST-POINTER] " + tag + " button=" + (button ? button.visible : "missing")
                        + " mode=" + (LiveOutputService.scrollMode ? "scroll" : "slide")
                        + " moving=" + JSON.stringify(LiveOutputService.readingPointerWords)
                        + " kept=" + twPointerCheck.kept())
            SelfTest.grab("selfTestCenterPreview", "ptr_" + tag + "_page.png")
            selftest.twGrab("ptr" + tag)
        }
        function check(name, ok) {
            if (!ok)
                twPointerCheck.failed++
            console.log("[SELFTEST-POINTER] " + (ok ? "ok " : "FAIL ") + name)
        }
        // (the real mouse, at fractions of the way across and down the page)
        function spot(across, down) {
            const c = SelfTest.itemCenter("selfTestCenterPreview")
            const d = twPointerCheck.page()
            return Qt.point(c.x + (across - 0.5) * d.width, c.y + (down - 0.5) * d.height)
        }
        function mouseTo(down) {
            SelfTest.activate()
            for (let i = 0; i < 4; ++i) {
                const p = twPointerCheck.spot(0.36 + 0.05 * i, down)
                SelfTest.move(p.x, p.y)
            }
        }
        // (two real clicks on one spot, a hand's gap apart — back to back they are not a double-click; "tries" walks
        // across the line, so a gap between words is passed over)
        property var secondClick: Timer {
            property point at
            interval: 90
            onTriggered: SelfTest.click(at.x, at.y)
        }
        function doubleClick() {
            const p = twPointerCheck.spot(0.36 + 0.05 * twPointerCheck.tries, 0.42)
            SelfTest.click(p.x, p.y)
            twPointerCheck.secondClick.at = p
            twPointerCheck.secondClick.restart()
        }
        // (press on one word, drag to another, release. A Slide page's letters are large and its gaps wide, so there the
        // drag starts where the double-click found a word)
        function drag(downFrom, downTo) {
            const slide = selftest.twPointerSlide
            const a = twPointerCheck.spot(slide ? 0.36 + 0.05 * twPointerCheck.tries : 0.3, slide ? 0.42 : downFrom)
            const b = twPointerCheck.spot(slide ? 0.36 : 0.6, downTo)
            SelfTest.activate()
            SelfTest.move(a.x, a.y)
            SelfTest.press(a.x, a.y)
            for (let i = 1; i <= 6; ++i)
                SelfTest.move(a.x + (b.x - a.x) * i / 6, a.y + (b.y - a.y) * i / 6)
            SelfTest.release(b.x, b.y)
        }
        onTriggered: {
            const pane = selftest.twPane()
            if (!pane) { console.log("[SELFTEST-POINTER] FAIL no-pane"); stop(); SelfTest.quit(); return }
            const s = twPointerCheck.stage++
            if (s === 0) {
                twPointerCheck.saved = twPointerCheck.kept()
                SettingsService.setValue("reading.keptMarks", "[]")
                if (!pane.centerPreviewOpen) { twPointerCheck.opened = true; pane.toggleCenterPreview() }
            } else if (s === 2) {
                twPointerCheck.report("0off")
                twPointerCheck.mouseTo(0.42)
            } else if (s === 4) {
                twPointerCheck.report("1hover")
                twPointerCheck.check("a plain move marks nothing",
                                     twPointerCheck.count() === 0 && LiveOutputService.readingPointerWords === "")
                twPointerCheck.doubleClick()
            } else if (s === 5) {
                if (twPointerCheck.count() === 0 && twPointerCheck.tries < 4) {
                    twPointerCheck.tries++
                    twPointerCheck.stage = s        // (the same step again, a little further along)
                    twPointerCheck.doubleClick()
                    return
                }
                twPointerCheck.report("2double")
                twPointerCheck.check("a double-click keeps a highlight", twPointerCheck.count() === 1)
                SelfTest.grabWindow("", "ptr_window.png")
                EngineBridge.log("info", "TWGRAB", "phase=pointer")
            } else if (s === 8) {
                twPointerCheck.doubleClick()        // (the same word again)
            } else if (s === 9) {
                twPointerCheck.check("a second double-click takes it off", twPointerCheck.count() === 0)
            } else if (s === 10) {
                twPointerCheck.doubleClick()        // (and back on)
            } else if (s === 11) {
                if (LiveOutputService.scrollMode) { LiveOutputService.lineStep(1); LiveOutputService.lineStep(1) }
            } else if (s === 13) {
                twPointerCheck.report("3scrolled")
                twPointerCheck.check("the highlight stays through a scroll", twPointerCheck.count() === 1)
                twPointerCheck.before = twPointerCheck.kept()
                twPointerCheck.drag(0.35, 0.62)
            } else if (s === 14) {
                twPointerCheck.report("4dragged")
                twPointerCheck.check("a drag keeps a stretch", twPointerCheck.kept() !== twPointerCheck.before)
                EngineBridge.log("info", "TWGRAB", "phase=drag")
                twPointerCheck.before = twPointerCheck.kept()
                twPointerCheck.mouseTo(0.15)
            } else if (s === 16) {
                twPointerCheck.report("5moved")
                twPointerCheck.check("moving away changes nothing", twPointerCheck.kept() === twPointerCheck.before)
                SelfTest.activate()
                SelfTest.clickItem("selfTestCenterPreviewPointer")
            } else if (s === 17) {
                twPointerCheck.report("6off")
                twPointerCheck.check("Pointer off keeps the highlights", twPointerCheck.kept() === twPointerCheck.before)
                console.log("[SELFTEST-POINTER] done failed=" + twPointerCheck.failed)
                SettingsService.setValue("reading.keptMarks", twPointerCheck.saved)
                if (twPointerCheck.opened)
                    pane.toggleCenterPreview()
            } else if (s === 18) {
                stop()
                if (selftest.twPointerSlide && selftest.twFitSaved) {   // put the dev profile back
                    SettingsService.setValue("table.scrollWalk", String(selftest.twFitSaved.t ?? "scroll"))
                    SettingsService.setValue("scripture.scrollWalk", String(selftest.twFitSaved.s ?? "scroll"))
                }
                SelfTest.quit()
            }
        }
    }
    readonly property bool twFitSlide: selftest.twQueryFull.endsWith("~fitslide")   // probe: Slide-mode fit (see AGENTS.md, ~fitslide)
    property var twFitSaved: null   // probe: Slide-mode fit (see AGENTS.md, ~fitslide)
    readonly property bool twFit: selftest.twQueryFull.endsWith("~fit") || selftest.twFitSlide
    // "~soak<minutes>" (use live:): the LONG-RUN LOAD TEST (tools/selftest/run_soak_test.sh). After the first pick it keeps
    // working like a busy Sunday for <minutes> — a ‹ › press every 700 ms, a new pick every ~14 s, Slide/Scroll flips,
    // blackout on/off, clear and go-live again — while a 25 ms timer measures how late the interface thread runs it.
    // Logs `[SELFTEST-SOAK] t=.. presses=.. picks=.. lagAvg=.. lagMax=.. lag100=..` every 15 s and quits at the end.
    // "~soakmix<minutes>" is the MIXED soak: every pick rotates through the three ways a person really picks — a row in the
    // Table pane, a Scripture reference found through the SEARCH dialog (type, wait, click the result), and a SHOW found the
    // same way and stepped slide by slide — and the interface thread's memory is collected (gc) every five minutes so the
    // report can tell a leak from garbage waiting to be collected.
    // "~soakhold<minutes>": the picture is picked and then LEFT ALONE (no press, no pick) — a lower third that sits on the
    // screen. tools/selftest/run_ndi_still_test.sh uses it to prove a still picture still reaches a real NDI receiver.
    // "~soakstress<minutes>" is the SERVICE-DAY STRESS: the mixed soak (Bible / sermon / song, in turn) with the rest of a
    // real Sunday running at the same time — a recording of the program from the start, the cameras taken and switched,
    // an audio file from the media library played out through the outputs — see stressTick below.
    readonly property var twSoakMatch: /~soak(mix|hold|stress)?([0-9]*)$/.exec(selftest.twQueryFull)
    readonly property bool twSoak: selftest.twSoakMatch !== null
    readonly property bool twSoakStress: selftest.twSoak && selftest.twSoakMatch[1] === "stress"
    readonly property bool twSoakMix: selftest.twSoak && (selftest.twSoakMatch[1] === "mix" || selftest.twSoakStress)
    readonly property bool twSoakHold: selftest.twSoak && selftest.twSoakMatch[1] === "hold"
    readonly property int twSoakMinutes: selftest.twSoak ? (parseInt(selftest.twSoakMatch[2]) || 5) : 0
    // "~pickrow<N>" (use live:): the double-click pick lands on row N instead of row 0 (the passage start). With row 0 a
    // report of "the outputs were told the passage start" is the right answer, so run_scroll_frames.sh uses a row further
    // in to prove a pick is not reset to the start.
    readonly property var twPickRowMatch: /~pickrow([0-9]+)(enter)?$/.exec(selftest.twQueryFull)   // "~pickrow<N>enter": select the row and press Enter instead of a double-click
    readonly property bool twPickEnter: selftest.twPickRowMatch !== null && selftest.twPickRowMatch[2] === "enter"   // probe: Slide-mode fit (see AGENTS.md, ~fitslide)
    readonly property int twPickRow: selftest.twPickRowMatch !== null ? parseInt(selftest.twPickRowMatch[1]) : 0
    readonly property string twQueryRaw: selftest.twPickRowMatch !== null ? selftest.twQueryFull.slice(0, selftest.twQueryFull.length - selftest.twPickRowMatch[0].length)
                                        : selftest.twSoak ? selftest.twQueryFull.slice(0, selftest.twQueryFull.length - selftest.twSoakMatch[0].length)
                                        : selftest.twBack ? selftest.twQueryFull.slice(0, -5)
                                        : selftest.twEnd ? selftest.twQueryFull.slice(0, selftest.twEndMark ? -8 : -4)
                                        : selftest.twClick ? selftest.twQueryFull.slice(0, -6)
                                        : selftest.twSlideClick ? selftest.twQueryFull.slice(0, -11)
                                        : selftest.twPreview ? selftest.twQueryFull.slice(0, -8)
                                        : selftest.twModeTag ? selftest.twQueryFull.slice(0, -8)
                                        : selftest.twBrowse ? selftest.twQueryFull.slice(0, -7)
                                        : selftest.twChecks ? selftest.twQueryFull.slice(0, -8)
                                        : selftest.twTitleFix ? selftest.twQueryFull.slice(0, -9)
                                        : selftest.twDynamic ? selftest.twQueryFull.slice(0, -8)
                                        : selftest.twCross ? selftest.twQueryFull.slice(0, -6)
                                        : selftest.twQuick ? selftest.twQueryFull.slice(0, -6)
                                        : selftest.twBlur ? selftest.twQueryFull.slice(0, -5)
                                        : selftest.twDynDouble ? selftest.twQueryFull.slice(0, -7)
                                        : selftest.twEditUi ? selftest.twQueryFull.slice(0, -7)
                                        : selftest.twPointer ? selftest.twQueryFull.slice(0, selftest.twPointerSlide ? -13 : -8)
        : selftest.twFit ?selftest.twQueryFull.slice(0, selftest.twFitSlide ? -9 : -4) : selftest.twQueryFull
    readonly property bool twGoLive: selftest.twQueryRaw.indexOf("live:") === 0
    // "live:swap:<table query>" = after the Table pick is on air, change to a Bible pick, show it, and
    // go off air (the user's stall report), timing every step with a GUI-gap heartbeat.
    readonly property string twAfterLive: selftest.twGoLive ? selftest.twQueryRaw.slice(5) : selftest.twQueryRaw
    readonly property bool twSwap: selftest.twAfterLive.indexOf("swap:") === 0
    readonly property string twSearchQuery: selftest.twSwap ? selftest.twAfterLive.slice(5) : selftest.twAfterLive
    readonly property bool twExpectBible: selftest.twSearchQuery.indexOf("bible:") === 0
    readonly property string twQuery: selftest.twExpectBible
                                    ? selftest.twSearchQuery.slice(6) : selftest.twSearchQuery
    property int twTries: 0
    property int twPress: 0
    property int twJump: 0
    // The rewind's own counter (see selfTestTableWalkRewind), declared for the same
    // reason: an undeclared property on the root throws on every write.
    property int twRewound: 0
    property var twExpectedBibleRef: null
    property int twBibleSettleTries: 0
    function twRefPara(text) {
        // The Table's reference carries the paragraph it is showing ("47-1100X -
        // Fellowship 2"): the trailing number IS the value the report was about.
        const m = String(text).match(/(\d+)\s*$/)
        return m ? Number(m[1]) : -1
    }
    // The reference pane the picked result opened: Scripture when a Bible chapter was chosen,
    // else The Table (the walk is the same for both).
    function twPane() {
        const bible = SelfTest.findItem("selfTestScripturePane")
        if (selftest.twExpectBible)
            return bible
        if (bible && bible.visible && bible.book)
            return bible
        return SelfTest.findItem("selfTestTablePane")
    }
    function twPaneLine(press) {
        const pane = selftest.twPane()
        if (!pane)
            return "[SELFTEST-TABLEWALK] press=" + press + " pane=missing"
        return "[SELFTEST-TABLEWALK] press=" + press + " pane=yes"
            + " page=" + LiveOutputService.readingPage
            + " char=" + LiveOutputService.readingCharOffset()
            + " refTop=" + JSON.stringify(selftest.twStyleView(String(OutputListModel.activeStyleId)).words)
            + " ref=" + JSON.stringify(String(pane.referenceText))
            + " para=" + selftest.twRefPara(pane.referenceText)
            + " outRef=" + JSON.stringify(String(((((LiveOutputService.live ? LiveOutputService.onAirSlideRaw : LiveOutputService.stagedSlideRaw) || {}).blocks || []).filter((b) => b.bind === "ref")[0] || {}).text ?? ""))
            + " selected=" + JSON.stringify(pane.selected)
            + " previewIndex=" + pane.previewSlideIndex
            + " ownerRef=" + JSON.stringify(String(pane.lineStepOwnerRef))
    }
    Timer {
        id: selfTestTableWalkRewind
        interval: 120
        repeat: true
        onTriggered: {
            if (selftest.twRewound < 400 && LiveOutputService.lineStep(-1)) {
                ++selftest.twRewound
                return
            }
            selfTestTableWalkRewind.stop()
            console.log("[SELFTEST-TABLEWALK] rewound=" + selftest.twRewound
                        + " page=" + LiveOutputService.readingPage
                        + " abs=" + Number(LiveOutputService.readingAbsoluteLine).toFixed(2)
                        + " lines=" + LiveOutputService.readingRunLineStarts(String(OutputListModel.activeStyleId)).length)
            // The last back-step is still gliding to rest (0.26 -> 0.00 in the last run): that tail runs BACKWARD, and
            // the sampler reads every backward sample as a skipped frame while the walk presses forward. Count nothing
            // until the position has stopped moving, then start the first press from a settled page.
            selftest.twSettleAbs = -1
            selftest.twSettleN = 0
            selfTestTableWalkSettle.restart()
        }
    }
    property real twSettleAbs: -1
    property int twSettleN: 0
    Timer {
        id: selfTestTableWalkSettle
        interval: 100
        repeat: true
        onTriggered: {
            const abs = Number(LiveOutputService.readingAbsoluteLine)
            const still = selftest.twSettleAbs >= 0 && Math.abs(abs - selftest.twSettleAbs) < 0.0005
            selftest.twSettleAbs = abs
            if (!still && ++selftest.twSettleN < 30)
                return
            stop()
            console.log("[SELFTEST-TABLEWALK] settled abs=" + abs.toFixed(3) + " after " + (selftest.twSettleN * 100) + " ms")
            selftest.selfTestLsPrevAbs = -1
            selftest.selfTestLsGlideWorst = 0
            selftest.selfTestLsGlideSkips = 0
            selftest.selfTestLsGlideSkipAt = ""
            selfTestTableWalkPress.restart()
        }
    }
    Timer {
        id: selfTestTableWalkPress
        // Past the glide's 600ms cap, so the position each press reports is the
        // settled one the previous press left on screen.
        interval: 700
        repeat: true
        onTriggered: {
            const press = selftest.twPress
            selftest.twPress = press + 1
            selftest.selfTestLineStepPress = press
            try {
                const absFrom = Number(LiveOutputService.readingAbsoluteLine)
                if (selftest.twBack && press === 37) {
                    selftest.twGrab("back6")
                    selfTestTableWalkPress.stop()
                    return
                }
                const moved = LiveOutputService.lineStep(selftest.twBack && press >= 31 && press <= 36 ? -1 : 1)
                if (selftest.twBack && press === 36) {
                    selftest.twMidN = 0
                    twMidGrab.restart()   // frames DURING the back-glide: every tile, same instants
                }
                const abs = Number(LiveOutputService.readingAbsoluteLine)
                const page = LiveOutputService.readingPage
                console.log("[SELFTEST-TABLEWALK] press=" + press
                            + " moved=" + moved
                            + " mode=" + (LiveOutputService.scrollMode ? "scroll" : "slide")
                            + " abs=" + abs.toFixed(2)
                            + " absFrom=" + absFrom.toFixed(2)
                            + " page=" + page
                            + " glideSkips=" + selftest.selfTestLsGlideSkips
                            + " glideLate=" + selftest.selfTestLsGlideLate
                            + " glideWorst=" + selftest.selfTestLsGlideWorst.toFixed(3)
                            + (selftest.selfTestLsGlideSkipAt !== "" ? " glideSkipAt=" + JSON.stringify(selftest.selfTestLsGlideSkipAt) : ""))
                const wall = selftest.twTileLines(press)
                for (let w = 0; w < wall.length; ++w)
                    console.log(wall[w])
                console.log(selftest.twPaneLine(press))
                if (press === 0 || press === 30)
                    selftest.twGrab("press" + press)
                if (press === 30) {
                    // Hold still so tiles and the NDI output can be photographed AT REST: the
                    // glide has ended 1.5 s from now, and the walk stays put for 14 s.
                    selfTestTableWalkPress.stop()
                    twHold.restart()
                }
            } catch (err) {
                console.log("[SELFTEST-TABLEWALK] log-error press=" + press + " " + err)
            }
            selftest.selfTestLsGlideWorst = 0
            selftest.selfTestLsGlideSkips = 0
            selftest.selfTestLsGlideSkipAt = ""
            if (selftest.twPress > 120) {
                selfTestTableWalkPress.stop()
                selftest.selfTestTableWalkJump.restart()
            }
        }
    }
    property int twMidN: 0
    Timer {
        id: twMidGrab
        interval: 45
        repeat: true
        onTriggered: {
            const n = selftest.twMidN++
            selftest.twGrab("mid" + n)
            if (n >= 3)
                twMidGrab.stop()
        }
    }
    Timer {
        id: twHold
        interval: 1500
        onTriggered: {
            selftest.twGrab("rest30")
            twResume.restart()
        }
    }
    Timer {
        id: twResume
        interval: 14000
        onTriggered: {
            // ON AIR (a "live:" query): do what a double-click on paragraph/verse 3 does, and let the
            // walk stay still while the output settles — the report was that NDI kept showing the
            // OLD start until the first step. TWGRAB phase=pick3 marks it in engine.log.
            if ((selftest.twFitSlide || selftest.twPointerSlide) && selftest.twFitSaved === null) {   // Slide mode BEFORE the first pick, so the fit pick is slide to slide (restored at the end)
                selftest.twFitSaved = { t: SettingsService.values["table.scrollWalk"], s: SettingsService.values["scripture.scrollWalk"] }
                SettingsService.setValue("table.scrollWalk", "slide"); SettingsService.setValue("scripture.scrollWalk", "slide")
                selftest.setReadingScrollMode(false, "fitslide")
            }
            if (selftest.twGoLive) {
                const pane = selftest.twPane()
                if (pane) {
                    EngineBridge.log("info", "TWGRAB", "phase=pick3")
                    if (selftest.twPickEnter) {   // select the row, then press Enter (playPicked)
                        const rowItem = pane.selfTestSelectRow ? pane.selfTestSelectRow(selftest.twPickRow) : false
                        console.log("[SELFTEST-TABLEWALK] enterpick row=" + selftest.twPickRow + " selected=" + rowItem
                                    + " sel=" + JSON.stringify(pane.selected))
                        pane.playPicked()
                    } else
                    if (!pane.selfTestDoubleClickRow(selftest.twPickRow))   // a row's real click + double-click
                        pane.stageSubpart(1, 0)
                    selftest.twAfterPick.restart()
                    return
                }
            }
            selfTestTableWalkPress.restart()
        }
    }
    Timer {
        id: twFitShots
        interval: 200
        repeat: true
        property int n: 0
        onTriggered: {
            selftest.twGrab("fit" + n)
            if (++n >= 8) {
                twFitShots.stop()
                if (selftest.twFitSlide && selftest.twFitSaved) {   // put the dev profile back
                    SettingsService.setValue("table.scrollWalk", String(selftest.twFitSaved.t ?? "scroll"))
                    SettingsService.setValue("scripture.scrollWalk", String(selftest.twFitSaved.s ?? "scroll"))
                }
                SelfTest.quit()
            }
        }
    }
    Timer {
        id: twClickCheck
        interval: 2500
        property string before: ""
        property int stage: 0
        property int elapsed: 0
        repeat: true
        onTriggered: {
            const pane = selftest.twPane()
            if (selftest.twSlideClick) {
                if (stage === 0) {
                    selftest.setReadingScrollMode(false, "slideclick")
                    console.log("[SELFTEST-TABLEWALK] slideclick start mode=" + (LiveOutputService.scrollMode ? "scroll" : "slide")
                                + " stepper=" + LiveOutputService.wallStepperId)
                    twClickCheck.interval = 400
                    stage = 1
                    return
                }
                if (stage === 1) {
                    console.log("[SELFTEST-TABLEWALK] slideclick clicked=" + (pane ? pane.selfTestClickRow(2) : false))
                    stage = 2
                    twClickCheck.elapsed = 0
                    return
                }
                twClickCheck.elapsed += twClickCheck.interval
                console.log("[SELFTEST-TABLEWALK] slideclick t=" + twClickCheck.elapsed + " mode="
                            + (LiveOutputService.scrollMode ? "scroll" : "slide") + " stepper=" + LiveOutputService.wallStepperId)
                if (twClickCheck.elapsed >= 4000) {
                    twClickCheck.stop()
                    SelfTest.quit()
                }
                return
            }
            if (stage === 0) {
                selftest.twGrab("clickpre")   // the tiles as the FIRST double-click left them: must already be at the real size
                before = String(LiveOutputService.readingPassageChar())
                console.log("[SELFTEST-TABLEWALK] clicklive live=" + LiveOutputService.live + " passageChar=" + before
                            + " singleClickLive=" + (pane ? pane.singleClickLive : "nopane"))
                console.log("[SELFTEST-TABLEWALK] clicklive clicked=" + (pane ? pane.selfTestClickRow(2) : false))
                stage = 1
                return
            }
            console.log("[SELFTEST-TABLEWALK] clicklive after=" + String(LiveOutputService.readingPassageChar())
                        + " moved=" + (String(LiveOutputService.readingPassageChar()) !== before)
                        + " ref=" + String(pane ? pane.lineStepOwnerRef : ""))
            twClickCheck.stop()
            SelfTest.quit()
        }
    }
}
