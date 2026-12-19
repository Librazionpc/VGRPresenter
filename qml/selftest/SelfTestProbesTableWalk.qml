import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Running probes: the table walk, open and exact search, split drag, pills and buses.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestProbesStartup, before SelfTestProbesSearch): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestProbesStartup {
    id: selftest

    // ids other files use
    property alias twBrowseCheck: twBrowseCheck
    property alias twChecksRun: twChecksRun
    property alias twTitleFixRun: twTitleFixRun
    property alias twCrossRun: twCrossRun
    property alias twQuickRun: twQuickRun
    property alias twModeTagCheck: twModeTagCheck

    Timer {
        id: twQuickRun
        interval: 4200
        repeat: true
        property int stage: 0
        // [ report tag, what to do next ]
        readonly property var steps: [
            ["", "focus"], ["", "slow:propitiation"], ["table-one-word-pause", "slow: today"],
            ["typed-on-in-quick", "close"], ["", "tab:table"], ["", "focus"], ["", "clear"],
            ["", "slow:blessed are the poor"], ["table-phrase-pause", "close"], ["", "focus"], ["", "clear"],
            ["", "now:mark\\n"], ["table-mark-enter", "close"], ["", "focus"], ["", "clear"],
            ["", "slow:beast"], ["table-title-matches-pause", "now:\\u2193\\n"], ["table-picked-enter", "focus"],
            ["", "clear"], ["", "slow:mark 4"], ["table-reference-pause", "clear"],
            ["", "tab:scripture"], ["", "focus"], ["", "clear"], ["", "slow:he that believeth not"],
            ["scripture-phrase-pause", "close"], ["", "focus"], ["", "clear"], ["", "slow:i am the door"],
            ["scripture-i-am", "close"], ["", "focus"], ["", "clear"], ["", "slow:gen 3"],
            ["scripture-gen-3", "focus"], ["", "clear"], ["", "slow:1 john 3"], ["scripture-1-john-3", "clear"],
            ["", "slow:mar"], ["scripture-mar", "slow:ana tha"], ["scripture-maranatha", "close"],
            ["", "focus"], ["", "clear"], ["", "slow:revel"], ["scripture-revel", "tab:table"],
            // NOTHING CLICKED: the box has no keyboard; real key messages go to the window
            ["", "blur"], ["unclicked-before", "keys:mark 4 35"], ["unclicked-table-reference", "now:\\n"],
            ["unclicked-opened", "blur"], ["", "keys:47-1100"], ["unclicked-scripture-digits", "tab:table"],
            ["", "blur"], ["", "keys:zacchaeus sycamore"], ["unclicked-table-words", "close"],
            ["", "tab:shows"], ["", "blur"], ["", "keys:grace"], ["unclicked-shows", "close"],
            ["", "dialog"], ["", "blur"], ["", "keys:abc"], ["unclicked-under-dialog", "end"]
        ]
        function report(tag) {
            const bar = SelfTest.findItem("selfTestLibraryTabBar")
            const box = SelfTest.findItem("selfTestSearchBox")
            const pane = bar.suggesters[bar.currentPane]
            console.log("[SELFTEST-TABLEWALK] quick " + tag + " tab=" + bar.currentPane + " box='" + box.text + "'"
                        + " line=" + (bar.crossHit ? bar.crossHit.badge + " " + bar.crossHit.label : "none")
                        + " quickOpen=" + quickSearch.shown + " query='" + (quickSearch.shown ? quickSearch.query : "") + "'"
                        + " results=" + (quickSearch.shown ? quickSearch.results.length : "-")
                        + " at=" + (pane && pane.book ? pane.book.name + " " + pane.chapterNumber : "-")
                        + " selected=" + (pane ? JSON.stringify(pane.selected) : "-")
                        + " staged='" + LiveOutputService.readingSetName + "' serial=" + LiveOutputService.readingStageSerial
                        + " editing=" + box.editing
                        + " matches=" + (pane && pane.citationMatches ? pane.citationMatches.length : "-")
                        + " searching=" + (pane && pane.searching !== undefined ? pane.searching : "-"))
            if (quickSearch.shown || tag.startsWith("unclicked"))
                SelfTest.grabWindow("", "quick_" + tag + ".png")
        }
        onTriggered: {
            if (stage >= steps.length) { LiveOutputService.stop(); twQuickRun.stop(); SelfTest.quit(); return }
            const step = steps[stage]
            stage += 1
            if (step[0] !== "")
                twQuickRun.report(step[0])
            const todo = step[1]
            if (todo === "focus") { SelfTest.activate(); SelfTest.focusItem("selfTestSearchInput") }
            else if (todo === "clear") { SelfTest.findItem("selfTestSearchBox").resetText("x"); SelfTest.type("\b") }
            else if (todo === "close") quickSearch.close()
            else if (todo.startsWith("slow:")) { twSlowType.pending = todo.slice(5); twSlowType.restart() }
            else if (todo.startsWith("now:")) SelfTest.type(todo.slice(4).replace("\\n", "\n").replace("\\u2193", "↓"))
            else if (todo === "blur") { SelfTest.activate(); window.contentItem.forceActiveFocus() }
            else if (todo.startsWith("keys:")) { twKeys.pending = todo.slice(5); twKeys.restart() }
            else if (todo === "dialog") window.openSettings("general")
            else if (todo.startsWith("tab:")) { SelfTest.activate(); SelfTest.clickItem("selfTestTab_" + todo.slice(4)) }
        }
    }

    Timer {
        id: twCrossRun
        interval: 1300
        repeat: true
        property int stage: 0
        // [ report tag, what to do next ]: "type:…", "tab:…", "clear", "focus", "shot:…"
        readonly property var steps: [
            ["", "focus"], ["seed", "type:mark"], ["table-mark", "shot:cross_1_mark.png"],
            ["", "type:↓↓↓↓↓"], ["table-mark-walked-down", "type:↑"],
            ["table-mark-walked-up", "type: 4 35"], ["table-mark-4-35", "shot:cross_2_mark435.png"],
            ["", "type:
"], ["", "wait"], ["after-enter-1", "shot:cross_3_opened.png"],
            ["", "type:
"], ["", "wait"], ["after-enter-2", "type:47-1100x"],
            ["scripture-code", "shot:cross_4_code.png"], ["", "type:
"], ["", "wait"],
            ["code-after-enter-1", "type:revelation"], ["table-revelation", "shot:cross_5_revelation.png"],
            ["", "clear"], ["", "type:1 john 3 16"], ["table-1-john-3-16", "clear"],
            ["", "type:habakkuk"], ["table-habakkuk", "clear"], ["", "type:titus"], ["table-titus", "clear"],
            ["", "type:beast"], ["table-beast", "clear"], ["", "type:reva"], ["table-reva", "clear"],
            ["", "type:mark 40"], ["table-mark-40", "type:
"], ["table-mark-40-enter", "clear"],
            ["", "tab:scripture"], ["", "focus"], ["scripture-seed", "type:faith"],
            ["scripture-faith", "shot:cross_6_faith.png"], ["", "type:
"], ["", "wait"], ["faith-after-enter", "tab:scripture"],
            ["", "focus"], ["", "clear"], ["", "type:revel"], ["scripture-revel", "shot:cross_7_scripture_revel.png"],
            ["", "type:↓"], ["scripture-revel-down", "type:
"], ["", "wait"], ["scripture-revel-opened", "tab:table"],
            ["", "focus"], ["", "clear"], ["", "type:john 3"], ["table-john-3", "click"], ["", "wait"], ["clicked-line", "tab:table"],
            // the box's own line: digits after it still name a paragraph / verse, "1 cor" after it is a new search
            ["", "focus"], ["table-seed-again", "type:5"], ["table-seed-digit", "tab:scripture"], ["", "focus"],
            ["scripture-seed-again", "type:16"], ["scripture-seed-digits", "tab:table"], ["", "focus"],
            ["table-seed-third", "type:1 cor 13 4"], ["table-seed-1cor", "type:
"], ["", "wait"],
            ["1cor-opened", "tab:table"], ["", "focus"], ["", "clear"], ["", "type:47-1100x"],
            ["table-own-code", "tab:scripture"], ["", "focus"], ["", "clear"], ["", "type:47-1100x"],
            ["scripture-code-same-sermon", "type:
"], ["", "wait"], ["same-sermon-keeps-place", "wait"]
        ]
        function report(tag) {
            const bar = SelfTest.findItem("selfTestLibraryTabBar")
            const box = SelfTest.findItem("selfTestSearchBox")
            const pane = bar.suggesters[bar.currentPane]
            const hit = bar.crossHit
            console.log("[SELFTEST-TABLEWALK] cross " + tag + " tab=" + bar.currentPane + " box='" + box.text + "'"
                        + " line=" + (hit ? hit.badge + " | " + hit.label + " | " + (hit.strong ? "top" : "bottom") : "none")
                        + " enterTakesLine=" + (pane ? pane.crossActive : "-")
                        + " matches=" + (pane ? pane.citationMatches.length : -1) + " cursor=" + (pane ? pane.matchCursor : -9)
                        + " at=" + (pane && pane.book ? pane.book.name + " " + pane.chapterNumber : "-")
                        + " selected=" + (pane ? JSON.stringify(pane.selected) : "-")
                        + " staged='" + LiveOutputService.readingSetName + "' serial=" + LiveOutputService.readingStageSerial
                        + " live=" + LiveOutputService.live + " focus=" + (SelfTest.findItem("selfTestSearchInput").activeFocus))
        }
        onTriggered: {
            if (stage >= steps.length) { LiveOutputService.stop(); twCrossRun.stop(); SelfTest.quit(); return }
            const step = steps[stage]
            stage += 1
            if (step[0] !== "")
                twCrossRun.report(step[0])
            const todo = step[1]
            if (todo === "focus") { SelfTest.activate(); SelfTest.focusItem("selfTestSearchInput") }
            else if (todo === "clear") { SelfTest.findItem("selfTestSearchBox").resetText("x"); SelfTest.type("") }
            else if (todo.startsWith("type:")) SelfTest.type(todo.slice(5))
            else if (todo.startsWith("tab:")) { SelfTest.activate(); SelfTest.clickItem("selfTestTab_" + todo.slice(4)) }
            else if (todo.startsWith("shot:")) SelfTest.grabWindow("", todo.slice(5))
            else if (todo === "click") { SelfTest.activate(); SelfTest.clickItem("selfTestCrossRow-" + SelfTest.findItem("selfTestLibraryTabBar").suggesters.table.paneTag) }
        }
    }

    Timer {
        id: twTitleFixRun
        interval: 900
        repeat: true
        property int stage: 0
        function report(tag) {
            const pane = selftest.twPane()
            const box = SelfTest.findItem("selfTestSearchBox")
            const rows = pane ? pane.citationMatches : []
            console.log("[SELFTEST-TABLEWALK] titlefix " + tag + " box='" + (box ? box.text : "?") + "' matches=" + rows.length
                        + " first='" + (rows.length > 0 ? String(rows[0].cite) : "") + "'")
        }
        onTriggered: {
            const box = SelfTest.findItem("selfTestSearchBox")
            if (!box) { console.log("[SELFTEST-TABLEWALK] titlefix FAIL no-box"); twTitleFixRun.stop(); SelfTest.quit(); return }
            if (stage === 0) {
                SelfTest.activate()
                SelfTest.focusItem("selfTestSearchInput")
            } else if (stage === 1) {
                box.resetText("x")
                SelfTest.type("\b")
            } else if (stage === 2) {
                twTitleFixRun.report("cleared")
                SelfTest.type("reva")
            } else if (stage === 3) {
                twTitleFixRun.report("typed-reva")
                SelfTest.type("l")
            } else if (stage === 4) {
                twTitleFixRun.report("typed-l")
                SelfTest.type("\b")
            } else if (stage === 5) {
                twTitleFixRun.report("backspace")
                box.resetText("x")
                SelfTest.type("\b")
            } else if (stage === 6) {
                SelfTest.type("faht")
            } else if (stage === 7) {
                twTitleFixRun.report("typed-faht")
                box.resetText("x")
                SelfTest.type("\b")
            } else if (stage === 8) {
                SelfTest.type("zzzzq")
            } else if (stage === 9) {
                twTitleFixRun.report("typed-nonsense")
                twTitleFixRun.stop()
                SelfTest.quit()
            }
            stage += 1
        }
    }

    Timer {
        id: twChecksRun
        interval: 1500
        repeat: true
        property int stage: 0
        property string sigPreviewBefore: ""
        property string sigSlidesBefore: ""
        property string pickedId: ""
        function sig(blocks) {
            return JSON.stringify((blocks || []).map((b) => [b.kind, b.x, b.y, b.width, b.height, b.bind ?? ""]))
        }
        function previewSig(pane) { return twChecksRun.sig(pane.currentPreviewSlide ? pane.currentPreviewSlide.blocks : pane.preview.blocks) }
        function slidesSig(pane) {
            const s = pane.adapter.slides(pane.sourceId, pane.book.id, pane.chapterNumber, pane.selected)
            return twChecksRun.sig(s.length > 0 ? s[0].blocks : [])
        }
        function ndiRow() {
            for (let i = 0; i < OutputListModel.rowCount(); ++i)
                if (String(OutputListModel.getOutput(i).kind) === "NDI") return i
            return -1
        }
        function rowState(i) {
            const o = OutputListModel.getOutput(i)
            return "enabled=" + o.isEnabled + " paused=" + o.isPaused
        }
        onTriggered: {
            const pane = selftest.twPane()
            if (!pane) { console.log("[SELFTEST-TABLEWALK] checks FAIL no-pane"); twChecksRun.stop(); SelfTest.quit(); return }
            if (stage === 0) {
                twChecksRun.sigPreviewBefore = twChecksRun.previewSig(pane)
                twChecksRun.sigSlidesBefore = twChecksRun.slidesSig(pane)
                console.log("[SELFTEST-TABLEWALK] checks before: template=" + pane.templateId
                            + " styleTemplate=" + pane.outputStyleTemplateId
                            + " previewEqSlides=" + (twChecksRun.sigPreviewBefore === twChecksRun.sigSlidesBefore))
                // another table template than the one showing
                const designs = TemplateLibraryService.designs()
                for (const d of designs) {
                    if (String(d.contentType) === "table" && String(d.id) !== pane.templateId && twChecksRun.pickedId === "") {
                        twChecksRun.pickedId = String(d.id)
                    }
                }
                console.log("[SELFTEST-TABLEWALK] checks picking template id=" + twChecksRun.pickedId)
                if (twChecksRun.pickedId !== "")
                    pane.chooseTemplate(twChecksRun.pickedId)
            } else if (stage === 1) {
                const prev = twChecksRun.previewSig(pane), sl = twChecksRun.slidesSig(pane)
                console.log("[SELFTEST-TABLEWALK] checks after pick: template=" + pane.templateId
                            + " previewChanged=" + (prev !== twChecksRun.sigPreviewBefore)
                            + " slidesUnchanged=" + (sl === twChecksRun.sigSlidesBefore)
                            + " styleTemplateStill=" + pane.outputStyleTemplateId)
                pane.chooseTemplate("")
            } else if (stage === 2) {
                const prev = twChecksRun.previewSig(pane)
                console.log("[SELFTEST-TABLEWALK] checks after reset: template=" + pane.templateId
                            + " previewBack=" + (prev === twChecksRun.sigPreviewBefore))
                const i = twChecksRun.ndiRow()
                console.log("[SELFTEST-TABLEWALK] checks ndi row=" + i + " " + (i >= 0 ? twChecksRun.rowState(i) : ""))
                if (i >= 0) console.log("[SELFTEST-TABLEWALK] checks setPaused(true)=" + OutputListModel.setPaused(i, true)
                                        + " -> " + twChecksRun.rowState(i))
            } else if (stage === 3) {
                const i = twChecksRun.ndiRow()
                if (i >= 0) {
                    console.log("[SELFTEST-TABLEWALK] checks paused state: " + twChecksRun.rowState(i))
                    console.log("[SELFTEST-TABLEWALK] checks setPaused(false)=" + OutputListModel.setPaused(i, false)
                                + " -> " + twChecksRun.rowState(i))
                }
            } else if (stage === 4) {
                const i = twChecksRun.ndiRow()
                if (i >= 0) {
                    console.log("[SELFTEST-TABLEWALK] checks resumed: " + twChecksRun.rowState(i))
                    console.log("[SELFTEST-TABLEWALK] checks setEnabled(false)=" + OutputListModel.setEnabled(i, false)
                                + " -> " + twChecksRun.rowState(i))
                    console.log("[SELFTEST-TABLEWALK] checks setEnabled(true)=" + OutputListModel.setEnabled(i, true)
                                + " -> " + twChecksRun.rowState(i))
                }
                twChecksRun.stop()
                SelfTest.quit()
            }
            stage += 1
        }
    }

    // "~browse": the centre page scrolls the passage by itself. Logs `browse <tag> …` with what the page shows (active,
    // window, lines, label), the walk's state (stage serial, staged flow, live) and the pane's followed row, and grabs
    // the page to build/tw_browse<N>.png. The walk's serial must not move; the label must follow the top paragraph.
    Timer {
        id: twBrowseCheck
        interval: 1800
        repeat: true
        property int stage: 0
        property int serial0: -1
        function dp() { return SelfTest.findItem("selfTestCenterPreview") }
        function report(tag) {
            const d = twBrowseCheck.dp()
            const pane = selftest.twPane()
            console.log("[SELFTEST-TABLEWALK] browse " + tag
                        + " active=" + (d ? d.browseActive : "no-page")
                        + " total=" + (d ? d.browseTotal : -1) + " visible=" + (d ? d.browseVisible : -1)
                        + " target=" + (d ? d.browseTarget : -1) + " winStart=" + (d ? d.browseWinStart : -1)
                        + " label='" + (d ? d.browseLabel : "") + "'"
                        + " at=" + (d ? Number(d.browseAt).toFixed(3) : "-")
                        + " serial=" + LiveOutputService.readingStageSerial + " serial0=" + twBrowseCheck.serial0
                        + " stagedFlow=" + LiveOutputService.stagedHasFlow + " live=" + LiveOutputService.live
                        + " scroll=" + LiveOutputService.scrollMode
                        + " followedRow=" + (pane ? pane.followedRowIndex : -1)
                        + " selected=" + (pane ? JSON.stringify(pane.selected) : "[]")
                        + " paneRef='" + (pane ? pane.referenceText : "") + "'"
                        + " tileText='" + (pane && pane.currentPreviewSlide ? String((pane.currentPreviewSlide.parts || [{}])[0].number ?? "") : "") + "'")
            SelfTest.grab("selfTestCenterPreview", "tw_browse" + tag + ".png")
            // the pane's own preview tile: in Scroll mode it must show the same top line at the same size
            const name = "selfTestPanePreview" + (pane && pane.adapter ? pane.adapter.optionsPrefix : "")
            const t = SelfTest.findItem(name)
            console.log("[SELFTEST-TABLEWALK] browse tile " + tag + " active=" + (t ? t.browseActive : "no-tile")
                        + " top=" + (t ? t.browseTopChar() : -1) + " pageTop=" + (d ? d.browseTopChar() : -1)
                        + " size=" + (t ? Number(t.browseSize).toFixed(2) : -1)
                        + " pageSize=" + (d ? Number(d.browseSize).toFixed(2) : -1)
                        + " lines=" + (t ? t.browseTotal : -1) + "/" + (t ? t.browseVisible : -1)
                        + " label='" + (t ? t.browseLabel : "") + "'")
            SelfTest.grab(name, "tw_tile" + tag + ".png")
        }
        onTriggered: {
            const pane = selftest.twPane()
            if (!pane) { console.log("[SELFTEST-TABLEWALK] browse FAIL no-pane"); twBrowseCheck.stop(); SelfTest.quit(); return }
            const d = twBrowseCheck.dp()
            if (stage === 0) {
                twBrowseCheck.serial0 = LiveOutputService.readingStageSerial
                if (!pane.centerPreviewOpen)
                    pane.toggleCenterPreview()
            } else if (stage === 1) {
                twBrowseCheck.report("0-opened")
            } else if (stage === 2) {
                if (d) d.browseBy(14)
            } else if (stage === 3) {
                twBrowseCheck.report("1-down14")
            } else if (stage === 4) {
                if (d) d.browseBy(60)
            } else if (stage === 5) {
                twBrowseCheck.report("2-down60")
            } else if (stage === 6) {
                if (d) d.browseToFraction(0.5)
            } else if (stage === 7) {
                twBrowseCheck.report("3-half")
            } else if (stage === 8) {
                if (d) d.browseBy(-30)
            } else if (stage === 9) {
                twBrowseCheck.report("4-up30")
            } else if (stage === 10) {
                // THE BAR, WITH THE REAL MOUSE: press near its top, drag down, let go — the page must follow.
                const bar = SelfTest.findItem("selfTestCenterPreviewProgress")
                const c = SelfTest.itemCenter("selfTestCenterPreviewProgress")
                console.log("[SELFTEST-TABLEWALK] browse bar visible=" + SelfTest.itemVisible("selfTestCenterPreviewProgress")
                            + " h=" + (bar ? bar.height : -1) + " at=" + (bar ? Number(bar.at).toFixed(3) : "-"))
                if (bar) {
                    SelfTest.activate()
                    SelfTest.move(c.x, c.y - bar.height * 0.4)
                    SelfTest.press(c.x, c.y - bar.height * 0.4)
                    SelfTest.move(c.x, c.y)
                    SelfTest.move(c.x, c.y + bar.height * 0.3)
                }
            } else if (stage === 11) {
                const held = SelfTest.findItem("selfTestCenterPreviewProgress")
                console.log("[SELFTEST-TABLEWALK] browse bar dragging=" + (held ? held.dragging : "-"))
                twBrowseCheck.report("5-bardrag-held")
                const bar = SelfTest.findItem("selfTestCenterPreviewProgress")
                const c = SelfTest.itemCenter("selfTestCenterPreviewProgress")
                if (bar) SelfTest.release(c.x, c.y + bar.height * 0.3)
            } else if (stage === 12) {
                twBrowseCheck.report("6-bardrag-released")
                twBrowseCheck.stop()
                SelfTest.quit()
            }
            stage += 1
        }
    }

    // "~modetag": the centre page is opened over the pick and its Slide/Scroll tag gets two REAL clicks at its
    // centre — each must flip the mode (and the tab's saved choice). Logs `modetag <n> scroll=… saved=…`.
    Timer {
        id: twModeTagCheck
        interval: 1500
        repeat: true
        property int stage: 0
        function report(tag) {
            const pane = selftest.twPane()
            const p = pane && pane.adapter ? String(pane.adapter.optionsPrefix || "") : ""
            console.log("[SELFTEST-TABLEWALK] modetag " + tag + " scroll=" + LiveOutputService.scrollMode
                        + " saved=" + String(SettingsService.values[p + ".scrollWalk"] ?? "")
                        + " tagVisible=" + SelfTest.itemVisible("selfTestCenterPreviewMode"))
        }
        onTriggered: {
            const pane = selftest.twPane()
            if (!pane) { console.log("[SELFTEST-TABLEWALK] modetag FAIL no-pane"); twModeTagCheck.stop(); SelfTest.quit(); return }
            if (stage === 0) {
                if (!pane.centerPreviewOpen)
                    pane.toggleCenterPreview()
                stage = 1
                return
            }
            if (stage === 1 || stage === 2) {
                twModeTagCheck.report(stage === 1 ? "before" : "click1")
                const at = SelfTest.itemCenter("selfTestCenterPreviewMode")
                SelfTest.move(at.x, at.y)
                SelfTest.click(at.x, at.y)
                stage += 1
                return
            }
            twModeTagCheck.report("click2")
            twModeTagCheck.stop()
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestModalFitOpen
        running: typeof SelfTestModalFit !== "undefined" && SelfTestModalFit
        interval: 2500          // let the first QML frame land, as the inset test does
        onTriggered: {
            window.settingsSection = "general"
            settingsScrim.visible = true
            selfTestModalFitLaunch.restart()
        }
    }

    Timer {
        id: selfTestSplitDrag
        running: typeof SelfTestSplit !== "undefined" && SelfTestSplit
        interval: 2500          // let the main screen finish laying out
        onTriggered: {
            const strip = SelfTest.findItem("selfTestProjectSplit")
            if (!strip) {
                console.log("[SELFTEST-SPLIT] split MISSING saved=false")
                SelfTest.quit()
                return
            }
            selftest.splitBefore = Number(SettingsService.values["session.projectsColumnWidth"] ?? -1)
            const h = SelfTest.itemCenter("selfTestProjectSplit")
            SelfTest.move(8, 8)
            SelfTest.press(h.x, h.y)
            SelfTest.move(h.x + 20, h.y)
            SelfTest.move(h.x + 40, h.y)
            SelfTest.move(h.x + 60, h.y)
            SelfTest.move(h.x + 80, h.y)
            SelfTest.release(h.x + 80, h.y)
            console.log("[SELFTEST-SPLIT] dragged override=" + Math.round(showScreen.projectsColumnOverride))
            selfTestSplitCheck.restart()
        }
    }

    Timer {
        id: selfTestSplitCheck
        interval: 2000          // the 500ms save timer, then the store write
        onTriggered: {
            const after = Number(SettingsService.values["session.projectsColumnWidth"] ?? -1)
            console.log("[SELFTEST-SPLIT] split before=" + selftest.splitBefore + " after=" + after
                        + " saved=" + (after > 0 && after !== selftest.splitBefore))
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestPillBoot
        running: typeof SelfTestPill !== "undefined" && SelfTestPill
        interval: 15000
        onTriggered: selfTestPill.start()
    }

    Timer {
        id: selfTestPill
        running: false
        interval: 2500          // a click, then its deferred model write, per tick
        repeat: true
        onTriggered: {
            if (selftest.pillCase >= selftest.pillCases.length) {
                if (!selftest.pillCleaning) {
                    if (selftest.pillAddedVideo >= 0
                            && VideoSourceListModel.getSource(selftest.pillAddedVideo).name
                               === "SelfTest Pill Media")
                        VideoSourceListModel.removeSource(selftest.pillAddedVideo)
                    if (selftest.pillAddedBus >= 0
                            && BusListModel.getBus(selftest.pillAddedBus).name === "SelfTest Pill Bus")
                        BusListModel.removeBus(selftest.pillAddedBus)
                    selftest.pillCleaning = true
                    return
                }
                selfTestPill.stop()
                let verdict = ""
                for (let i = 0; i < selftest.pillCases.length; ++i) {
                    const n = selftest.pillCases[i].name
                    verdict += (verdict === "" ? "" : " ") + n
                               + "=" + (selftest.pillResults[n] === true ? "PASS" : "FAIL")
                }
                console.log("[SELFTEST-PILL] result " + verdict)
                SelfTest.quit()
                return
            }
            const c = selftest.pillCases[selftest.pillCase]
            if (selftest.pillStep === 0) {
                if (!SelfTest.findItem("selfTestMediaPane")) {
                    console.log("[SELFTEST-PILL] pane=missing")
                    selftest.pillResults[c.name] = false
                    selftest.pillCase = selftest.pillCases.length
                    return
                }
                if (!selftest.pillOpenPane())
                    return              // next tick: the pane is coming up
                if (BusListModel.rowCount() === 0) {
                    BusListModel.addBus("SelfTest Pill Bus", "audio")
                    selftest.pillAddedBus = BusListModel.rowCount() - 1
                }
                selftest.pillRow = BusListModel.rowCount() - 1
                {
                    const pane = SelfTest.findItem("selfTestMediaPane")
                    if (pane) {
                        try {
                            const pillBusId = Number(BusListModel.getBus(selftest.pillRow).id)
                            pane.toggleBusMonitorPreview(selftest.pillRow)
                            const opened = pane.busMonitorAudioBusId === pillBusId
                            const taps = pane.meteredLabels.length
                            pane.toggleBusMonitorPreview(selftest.pillRow)
                            console.log("[SELFTEST-PILL] busmon bus=" + selftest.pillRow
                                        + " id=" + pillBusId
                                        + " opened=" + opened + " audioTaps=" + taps
                                        + " released=" + (pane.busMonitorAudioBusId === -1))
                        } catch (e) {
                            console.log("[SELFTEST-PILL] busmon bus=" + selftest.pillRow
                                        + " threw: " + e)
                        }
                    }
                }
                if (!SelfTest.itemVisible(selftest.pillItemName(0)))
                    return
                selftest.pillBefore = [selftest.pillGain(0), selftest.pillGain(1)]
                // Both sides open to begin with: "clicking L closes L" needs L open.
                selftest.pillSet(0, 1.0)
                selftest.pillSet(1, 1.0)
                selftest.pillBy = ""
                selftest.pillClickTries = 0
                selftest.pillSetupTries = 0
                selftest.pillStep = 1
                return
            }
            if (selftest.pillStep === 1) {
                if (!SelfTest.itemVisible(selftest.pillItemName(0))) {
                    // The card scrolled away or the roster changed under us: go
                    // back to setup rather than clicking at a stale point.
                    selftest.pillSetupTries = 0
                    selftest.pillStep = 0
                    return
                }
                // The driver raises the window first, so this is a REAL click
                // delivered to this control (see SelfTestDriver::activate).
                SelfTest.activate()
                SelfTest.clickItem(selftest.pillItemName(0))
                selftest.pillBy = "click"
                selftest.pillClickTries++
                selftest.pillStep = 2
                return
            }
            if (selftest.pillStep === 2) {
                if (Db.isChannelOff(selftest.pillGain(0))) {   // the click landed
                    selftest.pillReadCase()
                    selftest.pillStep = 0
                    selftest.pillCase++
                    return
                }
                if (selftest.pillClickTries < 3) {
                    selftest.pillStep = 1
                    return
                }
                if (selftest.pillBy === "click") {
                    const pill = SelfTest.findItem(selftest.pillItemName(0))
                    selftest.pillBy = "toggled()"
                    if (pill) {
                        try { pill.toggled() }
                        catch (e) { selftest.pillBy = "toggled() failed: " + e }
                    } else {
                        selftest.pillBy = "pillMissing"
                    }
                    selftest.pillStep = 3
                    return
                }
                selftest.pillReadCase()       // nothing moved at all: it fails
                selftest.pillStep = 0
                selftest.pillCase++
                return
            }
            selftest.pillReadCase()           // the fallback's reading
            selftest.pillStep = 0
            selftest.pillCase++
        }
    }

    Timer {
        id: selfTestNewBus
        running: typeof SelfTestNewBus !== "undefined" && SelfTestNewBus
        interval: 8000          // boot, then the rosters' own restore
        onTriggered: selfTestNewBusTick.start()
    }

    Timer {
        id: selfTestSpeakers
        running: typeof SelfTestSpeakers !== "undefined" && SelfTestSpeakers
        interval: 12000         // boot, then the rosters' own restore
        onTriggered: selfTestSpeakersTick.start()
    }

    Timer {
        id: selfTestBusLightBoot
        running: typeof SelfTestBusLight !== "undefined" && SelfTestBusLight
        interval: 15000         // boot, then the rosters' own restore
        onTriggered: selfTestBusLight.start()
    }

    Timer {
        id: selfTestBusLightGrabTail
        running: typeof SelfTestBusLight !== "undefined" && SelfTestBusLight
                    && selftest.busLightStep === 3
        interval: 2500         // the grab's ready signal, then its save
        onTriggered: selftest.busLightFinish("")
    }

    Timer {
        id: selfTestMediaMeterStart
        running: typeof SelfTestMediaMeter !== "undefined" && SelfTestMediaMeter
        // Boot AND the rosters' own restore, which retries on the event loop —
        // the same wait the pill scenario uses before it touches a roster.
        interval: 15000
        onTriggered: selfTestMediaMeter.start()
    }

    Timer {
        id: selfTestMediaMeter
        running: false
        interval: 700            // several samples inside one system sound's worth of audio
        repeat: true
        onTriggered: {
            const files = selftest.mediaMeterFileList()
            if (selftest.mediaMeterPhase === 0) {
                for (let r = VideoSourceListModel.rowCount() - 1; r >= 0; --r) {
                    const n = VideoSourceListModel.getSource(r).name
                    if (n === "SelfTest Meter Live" || n === "SelfTest Meter Silent")
                        VideoSourceListModel.removeSource(r)
                }
                selftest.mediaMeterFile = files[0]
                selftest.mediaMeterEndFile = selftest.mediaMeterFile
                const before = VideoSourceListModel.rowCount()
                VideoSourceListModel.addSourceWith("SelfTest Meter Live", "media",
                                                   selftest.mediaMeterFile, 100, false)
                selftest.mediaMeterLiveRow = before
                VideoSourceListModel.addSourceWith("SelfTest Meter Silent", "media",
                                                   selftest.mediaMeterMissingFile,
                                                   selftest.mediaMeterMissingLevel, false)
                selftest.mediaMeterSilentRow = before + 1
                window.openSettings("av")
                selftest.mediaMeterPhase = 1
                return
            }
            if (selftest.mediaMeterPhase === 1) {
                if (!SelfTest.findItem("selfTestAvBoard"))
                    return
                if (selftest.mediaMeterBar(selftest.mediaMeterLiveRow) < 0
                        || selftest.mediaMeterBar(selftest.mediaMeterSilentRow) < 0)
                    return
                console.log("[SELFTEST-MEDIAMETER] measuring file=" + selftest.mediaMeterFile
                            + " liveRow=" + selftest.mediaMeterLiveRow
                            + " silentRow=" + selftest.mediaMeterSilentRow)
                selftest.mediaMeterPhase = 2
                return
            }
            if (selftest.mediaMeterPhase === 2) {
                const live = selftest.mediaMeterBar(selftest.mediaMeterLiveRow)
                const silent = selftest.mediaMeterBar(selftest.mediaMeterSilentRow)
                if (live > selftest.mediaMeterLiveMax)
                    selftest.mediaMeterLiveMax = live
                if (silent > selftest.mediaMeterSilentMax)
                    selftest.mediaMeterSilentMax = silent
                const dLive = selftest.mediaMeterDialog(selftest.mediaMeterLiveRow,
                                                      selftest.mediaMeterFile, 100)
                const dSilent = selftest.mediaMeterDialog(selftest.mediaMeterSilentRow,
                                                        selftest.mediaMeterMissingFile,
                                                        selftest.mediaMeterMissingLevel)
                if (dLive !== null && dSilent !== null) {
                    selftest.mediaMeterDialogSeen = true
                    if (dLive > selftest.mediaMeterLiveDialogMax)
                        selftest.mediaMeterLiveDialogMax = dLive
                    if (dSilent > selftest.mediaMeterSilentDialogMax)
                        selftest.mediaMeterSilentDialogMax = dSilent
                }
                selftest.mediaMeterSamples++
                if (selftest.mediaMeterLiveMax === 0 && selftest.mediaMeterSamples % 3 === 0
                        && selftest.mediaMeterSamples < 15) {
                    selftest.mediaMeterFilePick = (selftest.mediaMeterFilePick + 1) % files.length
                    selftest.mediaMeterFile = files[selftest.mediaMeterFilePick]
                    selftest.mediaMeterEndFile = selftest.mediaMeterFile
                    VideoSourceListModel.setSublabel(selftest.mediaMeterLiveRow,
                                                     selftest.mediaMeterFile)
                    console.log("[SELFTEST-MEDIAMETER] no level yet - moving the live row to "
                                + selftest.mediaMeterFile)
                }
                if (selftest.mediaMeterSamples < 18)
                    return
                selftest.mediaMeterPhase = 3
                return
            }
            if (selftest.mediaMeterPhase === 3) {
                const live = selftest.mediaMeterLiveMax > 0 ? "PASS" : "FAIL"
                const silent = selftest.mediaMeterSilentMax === 0
                               && selftest.mediaMeterMissingLevel > 0 ? "PASS" : "FAIL"
                let agree = "SKIP"
                if (selftest.mediaMeterDialogSeen)
                    agree = (Math.abs(selftest.mediaMeterLiveMax - selftest.mediaMeterLiveDialogMax)
                                <= 0.5
                             && Math.abs(selftest.mediaMeterSilentMax
                                         - selftest.mediaMeterSilentDialogMax) <= 0.5)
                            ? "PASS" : "FAIL"
                console.log("[SELFTEST-MEDIAMETER] file=" + selftest.mediaMeterEndFile
                            + " samples=" + selftest.mediaMeterSamples
                            + " barLive=" + selftest.mediaMeterLiveMax.toFixed(2)
                            + " barSilent=" + selftest.mediaMeterSilentMax.toFixed(2)
                            + " dialogLive=" + selftest.mediaMeterLiveDialogMax.toFixed(2)
                            + " dialogSilent=" + selftest.mediaMeterSilentDialogMax.toFixed(2)
                            + " storedSilent=" + selftest.mediaMeterMissingLevel
                            + " oldFill="
                            + Math.round(Db.pct(selftest.mediaMeterMissingLevel) * 100) + "%")
                console.log("[SELFTEST-MEDIAMETER] result live=" + live
                            + " silent=" + silent + " agree=" + agree)
                selftest.mediaMeterPhase = 4
                return
            }
            if (selftest.mediaMeterPhase === 4) {
                if (selftest.mediaMeterSilentRow >= 0
                        && VideoSourceListModel.getSource(selftest.mediaMeterSilentRow).name
                           === "SelfTest Meter Silent")
                    VideoSourceListModel.removeSource(selftest.mediaMeterSilentRow)
                if (selftest.mediaMeterLiveRow >= 0
                        && VideoSourceListModel.getSource(selftest.mediaMeterLiveRow).name
                           === "SelfTest Meter Live")
                    VideoSourceListModel.removeSource(selftest.mediaMeterLiveRow)
                selftest.mediaMeterPhase = 5
                return
            }
            selfTestMediaMeter.stop()
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestOpenDialog
        running: typeof SelfTestOpen !== "undefined" && SelfTestOpen
        interval: 45000
        onTriggered: {
            const t0 = Date.now()
            quickSearch.openSearch()
            console.log("[SELFTEST-OPEN] dialog open=" + (Date.now() - t0) + "ms")
            selfTestOpenQuery.restart()
        }
    }

    Timer {
        id: selfTestOpenQuery
        interval: 2000
        repeat: true
        onTriggered: {
            // The search runs off the interface thread and refresh() STARTS a new one (clearing the rows and
            // ignoring any older answer), so re-sending it every tick threw away each search before it could
            // land. Sent once, then waited for; re-sent only every 5th tick (10 s) in case the Table was
            // still indexing when it went out.
            const t0 = Date.now()
            if (selftest.openTestTries % 5 === 0) {
                quickSearch.query = "64-0617 54"
                quickSearch.refresh()
            }
            selftest.openTestTries++
            console.log("[SELFTEST-OPEN] query try=" + selftest.openTestTries
                        + " refresh=" + (Date.now() - t0) + "ms pending=" + quickSearch.searchPending
                        + " rows=" + quickSearch.results.length)
            if (quickSearch.results.length > 0) {
                const r = quickSearch.results[0]
                selfTestOpenQuery.stop()
                console.log("[SELFTEST-OPEN] picking kind=" + r.kind + " verse=" + r.verse + " title=" + r.title)
                selftest.openTestT0 = Date.now()
                quickSearch.choose(r)
                selfTestOpenCheck.restart()
            } else if (selftest.openTestTries >= 20) {
                selfTestOpenQuery.stop()
                console.log("[SELFTEST-OPEN] no results after " + selftest.openTestTries + " tries")
                SelfTest.quit()
            }
        }
    }

    Timer {
        id: selfTestOpenCheck
        interval: 2500
        onTriggered: {
            const pane = SelfTest.findItem("selfTestTablePane")
            console.log("[SELFTEST-OPEN] state pane=" + (pane && pane.book ? pane.book.id : "-")
                        + ":" + (pane ? pane.chapterNumber : "-") + " verses=" + (pane ? pane.chapterVerses.length : -1)
                        + " selected=" + (pane ? JSON.stringify(pane.selected) : "[]")
                        + " total=" + (Date.now() - selftest.openTestT0) + "ms")
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestSearchProbe
        running: typeof SelfTestSearchProbe !== "undefined" && SelfTestSearchProbe !== ""
        interval: 40000   // boot and the sermon indexing
        repeat: true
        onTriggered: {
            if (selftest.probeStep === 0) {
                quickSearch.openSearch()
                if (quickSearch.exact) quickSearch.toggleExact()
                quickSearch.query = SelfTestSearchProbe
                quickSearch.refresh()
                selftest.probeStep = 1
                selfTestSearchProbe.interval = 6000
            } else if (selftest.probeStep === 1) {
                selftest.probeDump("loose")
                quickSearch.toggleExact()
                quickSearch.refresh()
                selftest.probeStep = 2
            } else if (selftest.probeStep === 2) {
                selftest.probeDump("locked")
                selfTestSearchProbe.stop()
                SelfTest.quit()
            }
        }
    }

    Timer {
        id: selfTestExactOpen
        running: typeof SelfTestExact !== "undefined" && SelfTestExact
        // Waits out boot AND the background sermon indexing (see the open test).
        interval: 45000
        onTriggered: {
            quickSearch.openSearch()
            quickSearch.query = selftest.exactProbeWord
            quickSearch.refresh()
            selftest.exactPhase = 0
            selftest.exactTries = 0
            selftest.exactDone = false
            selftest.exactDone2 = false
            selftest.exactDone3 = false
            selftest.selfTestExactPoll.restart()
        }
    }
}
