import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Running probes: search seed, panes, cursor, quiet time, the edit canvas, warnings and GPU.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestProbesSearch, before SelfTestProbesLists): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestProbesSearch {
    id: selftest

    Timer {
        id: selfTestPaneHighlight
        running: typeof SelfTestPaneHighlight !== "undefined" && SelfTestPaneHighlight
        interval: 45000   // boot + the background sermon indexing
        onTriggered: {
            window.currentView = "show"
            showScreen.showInLibrary("table", "")
            const p = SelfTest.findItem("selfTestTablePane")
            if (!p) {
                console.log("[SELFTEST-PANEHL] table pane missing")
                SelfTest.quit()
                return
            }
            const box = SelfTest.findItem("selfTestSearchBox-table")
            if (!box) {
                console.log("[SELFTEST-PANEHL] pane search box missing")
                SelfTest.quit()
                return
            }
            p.searching = true       // the magnifier's click: the box appears
            p.exact = false
            p.scopeLock = false
            box.text = selftest.paneQuery   // typing — the box's debounce searches
            selfTestPaneHighlightRead.restart()
        }
    }

    Timer {
        id: selfTestPaneHighlightRead
        interval: 12000   // the worker answers with the whole-library rows
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            // The width a row ACTUALLY shows: read it off a rendered row rather
            // than assuming one (the row's own text object is named for this).
            const probe = SelfTest.findItem("selfTestPaneHitSnippet")
            const rowWidth = probe && probe.width > 0 ? probe.width : 700
            console.log("[SELFTEST-PANEHL] pass1 query='" + selftest.paneQuery + "' rowWidth="
                        + Math.round(rowWidth) + " hint='" + selftest.paneHint(p) + "'")
            const pass1 = selftest.panePass(p, selftest.paneQuery, rowWidth)
            SelfTest.grab("selfTestTablePane", "panehl_pass1.png")
            SelfTest.grab("selfTestPaneHitSnippet", "panehl_row0.png")
            selfTestPaneHighlightTypo.pass1 = pass1
            selfTestPaneHighlightTypo.restart()
        }
    }

    // One beat after the grab request: grabToImage renders asynchronously, so the
    // query changes only once the picture of pass one is in flight.
    Timer {
        id: selfTestPaneHighlightTypo
        property var pass1: ({ rows: 0, unmarked: 0, firstHitPct: -1, worstHitPct: -1,
                               renderedUnmarked: "" })
        interval: 1500
        onTriggered: {
            const box = SelfTest.findItem("selfTestSearchBox-table")
            if (!box) {
                console.log("[SELFTEST-PANEHL] pane search box vanished")
                SelfTest.quit()
                return
            }
            // Pass two: the same query with a misspelling, typed into the same
            // box — the fixer's correction has to reach this pane's hint.
            box.text = selftest.paneTypoQuery
            selfTestPaneHighlightTypoRead.restart()
        }
    }

    Timer {
        id: selfTestPaneHighlightTypoRead
        interval: 14000   // the typo query searches AND resolves afresh
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            const probe = SelfTest.findItem("selfTestPaneHitSnippet")
            const rowWidth = probe && probe.width > 0 ? probe.width : 700
            const hint = selftest.paneHint(p)
            const hintItem = SelfTest.findItem("selfTestPaneSearchHint-table")
            const hintShown = hintItem ? (hintItem.visible && hintItem.text !== "") : false
            console.log("[SELFTEST-PANEHL] pass2 query='" + selftest.paneTypoQuery
                        + "' hint='" + hint + "' hintShown=" + hintShown
                        + " hintText='" + (hintItem ? hintItem.text : "-") + "'")
            const pass2 = selftest.panePass(p, selftest.paneTypoQuery, rowWidth)
            const p1 = selfTestPaneHighlightTypo.pass1
            console.log("[SELFTEST-PANEHL] result rows=" + p1.rows
                        + " unhiglightedRows=" + p1.unmarked
                        + " renderedUnmarked='" + p1.renderedUnmarked + "'"
                        + " firstHitAt=" + (p1.firstHitPct < 0 ? "none" : p1.firstHitPct + "%")
                        + " worstHitAt=" + (p1.worstHitPct < 0 ? "none" : p1.worstHitPct + "%")
                        + " typoRows=" + pass2.rows
                        + " typoRenderedUnmarked='" + pass2.renderedUnmarked + "'"
                        + " typoHint='" + hint + "'"
                        + " typoHintShown=" + hintShown)
            // Pass two's pixels (the misspelled query's rows + the correction).
            SelfTest.grab("selfTestTablePane", "panehl_pass2.png")
            selfTestPaneHighlightDone.restart()
        }
    }

    // quit() DESTROYS the window while grabToImage's async render is still in
    // flight (the pattern run_exact_test.sh learned), so quit one beat later.
    Timer {
        id: selfTestPaneHighlightDone
        interval: 2000
        onTriggered: SelfTest.quit()
    }

    Timer {
        id: selfTestQuietTimeGrab
        running: typeof SelfTestQuietTime !== "undefined" && SelfTestQuietTime
        interval: 14000   // boot + the C++ scenario's stage/GO LIVE, then a settled frame
        onTriggered: {
            const count = OutputListModel.rowCount()
            for (let i = 0; i < count; ++i) {
                const ok = SelfTest.grab("selfTestMonitorTile" + i, "qt_tile_" + i + ".png")
                console.log("[SELFTEST-QUIETTIME] grabbed ok=" + ok
                            + " live=" + LiveOutputService.live
                            + " onAir='" + LiveOutputService.onAirTitle + "'"
                            + " " + selftest.quietTimeFacts(i)
                            + " kind=" + String((OutputListModel.getOutput(i) || {}).kind || ""))
            }
            selfTestQuietTimeDone.restart()
        }
    }

    Timer {
        id: selfTestQuietTimeDone
        interval: 2500    // grabToImage renders asynchronously; quit() would destroy the picture
        onTriggered: SelfTest.quit()
    }

    Timer {
        id: selfTestSeed
        running: typeof SelfTestSeed !== "undefined" && SelfTestSeed
        interval: 25000   // boot (the pane opens a sermon well before the indexing ends)
        onTriggered: {
            window.currentView = "show"
            showScreen.showInLibrary("table", "")
            selfTestSeedOpen.restart()
        }
    }

    Timer {
        id: selfTestSeedOpen
        interval: 6000
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            if (!p || !p.books || p.books.length === 0) {
                console.log("[SELFTEST-SEED] pane/books missing")
                SelfTest.quit()
                return
            }
            // A NAMED sermon (the user's own 55-0117 when the library has it), so the
            // seed line a failure prints is one a person can compare to their screen.
            let target = null
            for (const b of p.books) {
                if (String(b.id || "").indexOf("0117") >= 0) { target = b; break }
            }
            if (!target)
                target = p.books[0]
            const chapter = target.chapters && target.chapters.length > 0 ? target.chapters[0] : 0
            console.log("[SELFTEST-SEED] opening book='" + target.id + "' chapter=" + chapter)
            p.goTo({ bookId: target.id, chapter: chapter, verseStart: 0, verseEnd: 0 })
            selfTestSeedWait.restart()
        }
    }

    Timer {
        id: selfTestSeedWait
        interval: 5000    // the chapter read comes back off the worker
        onTriggered: {
            selftest.seedState("seeded")
            SelfTest.grab("selfTestLibraryTabBar", "seed_before.png")
            selfTestSeedFocus.restart()
        }
    }

    Timer {
        id: selfTestSeedFocus
        interval: 1200
        onTriggered: {
            // Focus FILLS the box (TabSearchBox.applySeed) — the real focus path,
            // through the item, not by setting `text` from outside.
            const ok = SelfTest.focusItem("selfTestSearchInput")
            selftest.seedState("focused=" + ok)
            selfTestSeedType.restart()
        }
    }

    Timer {
        id: selfTestSeedType
        interval: 1500
        onTriggered: {
            SelfTest.type("56")
            selftest.seedState("typed")
            selfTestSeedRead.restart()
        }
    }

    Timer {
        id: selfTestSeedRead
        interval: 5000    // the pane's resolve + the reading beat
        onTriggered: {
            const box = SelfTest.findItem("selfTestSearchBox")
            const p = SelfTest.findItem("selfTestTablePane")
            const picked = p ? p.selected.map((n) => Number(n)) : []
            const atNumber = picked.length > 0 ? picked[0] : -1
            selftest.seedState("result")
            console.log("[SELFTEST-SEED] result boxText='" + (box ? box.text : "-")
                        + " atParagraph=" + atNumber
                        + " verdict=" + (atNumber === 56 ? "moved" : "stayed"))
            SelfTest.grab("selfTestTablePane", "seed_after.png")
            SelfTest.grab("selfTestLibraryTabBar", "seed_box.png")
            selftest.seedEditStep = 0
            selfTestSeedEdit.restart()
        }
    }

    Timer {
        id: selfTestSeedEdit
        interval: 900
        onTriggered: {
            const step = selftest.seedEditStep++
            if (step === 0) {
                selftest.seedEditLog("start")
                SelfTest.type("←←←")
            } else if (step === 1) {
                selftest.seedEditLog("after-3-left")
                SelfTest.type("")
            } else if (step === 2) {
                selftest.seedEditLog("after-backspace")
            } else if (step === 3) {
                selftest.seedEditLog("after-backspace+settle")
                SelfTest.grab("selfTestLibraryTabBar", "seed_edit.png")
                SelfTest.type("→→→→→→")
            } else if (step === 4) {
                selftest.seedEditLog("after-6-right")
                const f = SelfTest.findItem("selfTestSearchInput")
                let erase = ""
                for (let i = 0; i < (f ? f.text.length : 0) + 2; ++i)
                    erase += ""
                SelfTest.type(erase)
            } else if (step === 5) {
                selftest.seedEditLog("after-erase-all")
            } else if (step < 14) {
                if (step === 6) showScreen.showInLibrary("scripture", "")
                if (step === 7) { SelfTest.focusItem("selfTestSearchInput"); SelfTest.type(""); SelfTest.type("1joh") }
                if (step === 9) SelfTest.type("
        ")
                if (step === 10) SelfTest.type("1joh")
                if (step === 11) SelfTest.type("n")
                if (step === 12) SelfTest.type("2")
                selftest.seedEditLog("erased+" + ((step - 5) * 0.9).toFixed(1) + "s")
            } else {
                selftest.seedEditLog("final")
                selfTestSeedEdit.stop()
                selfTestSeedClick.restart()
                return
            }
            selfTestSeedEdit.restart()
        }
    }

    Timer {
        id: selfTestSeedClick
        interval: 1200
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            if (!p) {
                SelfTest.quit()
                return
            }
            let row = null
            for (const r of p.mainRows)
                if (r.continuation === true) { row = r; break }
            if (!row)
                for (const r of p.mainRows)
                    if (Number(r.number) > 0) { row = { number: r.number, partIndex: 0 }; break }
            if (!row) {
                console.log("[SELFTEST-SEED] click no row to click")
                SelfTest.quit()
                return
            }
            selftest.seedClickRow = { number: Number(row.number), part: Number(row.partIndex ?? 0) }
            selftest.seedClickBefore = selftest.seedStagedTitle()
            p.selectSubpart(selftest.seedClickRow.number, selftest.seedClickRow.part)
            selfTestSeedClickSingle.restart()
        }
    }

    Timer {
        id: selfTestSeedClickSingle
        interval: 1500
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            selftest.seedClickAfterSingle = selftest.seedStagedTitle()
            console.log("[SELFTEST-SEED] click single row=" + selftest.seedClickRow.number
                        + "-" + selftest.seedClickRow.part
                        + " before='" + selftest.seedClickBefore + "'"
                        + " after='" + selftest.seedClickAfterSingle + "'"
                        + " staged=" + (selftest.seedClickAfterSingle !== selftest.seedClickBefore))
            p.stageSubpart(selftest.seedClickRow.number, selftest.seedClickRow.part)
            selfTestSeedClickDouble.restart()
        }
    }

    Timer {
        id: selfTestPaneRows
        running: typeof SelfTestPaneRows !== "undefined" && SelfTestPaneRows
        interval: 40000   // boot + the background sermon indexing (the pane-highlight wait)
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            if (!p) {
                console.log("[SELFTEST-PANEROWS] table pane missing")
                SelfTest.quit()
                return
            }
            SelfTest.activate()
            window.currentView = "show"             // the library dock has to be the view on screen
            showScreen.showInLibrary("table", "")   // the tab, nothing typed yet
            p.searching = false                     // no pill search: the MATCHES list is the one on screen
            // The user's own two characters, typed into the TAB BAR's box: the
            // provider runs on every keystroke, exactly as it does for a hand.
            SelfTest.focusItem("selfTestSearchInput")
            SelfTest.type(selftest.paneRowsQuery)
            selfTestPaneRowsMatch.restart()
        }
    }

    Timer {
        id: selfTestCursorScale
        running: typeof SelfTestCursorScale !== "undefined" && SelfTestCursorScale
        interval: 14000   // the app's own QML load
        onTriggered: {
            window.openSettings("styles")
            // Phase A at the design size: min(1440/1440, 900/900) = 1, so nothing
            // on screen is scaled.
            window.width = 1440
            window.height = 900
            selfTestCursorScalePark.restart()
        }
    }

    Timer {
        id: selfTestCursorScalePark
        interval: 2200    // the settings card lays out at the new scale
        onTriggered: {
            const button = SelfTest.findItem("selfTestAddStyle")
            const c = button ? button.mapToItem(null, button.width / 2, button.height / 2)
                             : { x: -1, y: -1 }
            if (!button || c.x < 0) {
                console.log("[SELFTEST-CURSORSCALE] no button to park on (found=" + (button ? "yes" : "no") + ")")
                selftest.cursorScalePark = "missing"
                selfTestCursorScaleNext.restart()
                return
            }
            const shape = SelfTest.cursorAt(c.x, c.y)
            selftest.cursorScalePark = "A uiScale=" + window.uiScale.toFixed(3)
                        + " cursor=" + shape
            console.log("[SELFTEST-CURSORSCALE] itemsAt\n" + SelfTest.itemsAt(c.x, c.y))
            console.log("[SELFTEST-CURSORSCALE] buttonHover=" + button.children.filter((k) => k.containsMouse !== undefined)
                            .map((k) => k.containsMouse + "/" + k.cursorShape).join(","))
            console.log("[SELFTEST-CURSORSCALE] appCursor active=" + AppCursor.active + " shape=" + AppCursor.shape
                        + " stack=" + AppCursor._stack.map((e) => String(e.owner).slice(0, 60) + ":" + e.shape + "/" + e.priority).join(" | "))
            console.log("[SELFTEST-CURSORSCALE] phase=A uiScale=" + window.uiScale.toFixed(3)
                        + " parked at " + Math.round(c.x) + "," + Math.round(c.y)
                        + " button=" + Math.round(button.width) + "x" + Math.round(button.height)
                        + " osCursor=" + shape)
            selfTestCursorScaleNext.restart()
        }
    }

    Timer {
        id: selfTestCursorScaleNext
        interval: 6000    // long enough for the shell runner to read the OS cursor
        onTriggered: {
            if (selftest.cursorScalePark.indexOf("A ") === 0) {
                // Phase B: a window 20% bigger than the design in both axes, so
                // uiScale is 1.2 and several layers are scaled.
                window.width = 1728
                window.height = 1080
                console.log("[SELFTEST-CURSORSCALE] phase=B uiScale=" + window.uiScale.toFixed(3))
                selfTestCursorScaleB.restart()
                return
            }
            if (selftest.cursorScalePark.indexOf("B ") === 0) {
                // Phase C: the app's own frame — the gesture in "the app
                // rescaling", i.e. dragging the window's border to resize it.
                selfTestCursorScaleC.restart()
                return
            }
            console.log("[SELFTEST-CURSORSCALE] result parkA='" + selftest.cursorScalePark
                        + "' frameEdge='" + selftest.cursorFrameEdge
                        + "' frameCorner='" + selftest.cursorFrameCorner + "' done")
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestCursorScaleB
        interval: 2200
        onTriggered: {
            const button = SelfTest.findItem("selfTestAddStyle")
            const c = button ? button.mapToItem(null, button.width / 2, button.height / 2)
                             : { x: -1, y: -1 }
            if (!button || c.x < 0) {
                console.log("[SELFTEST-CURSORSCALE] phase=B button missing")
                selftest.cursorScalePark = "B missing"
                selfTestCursorScaleNext.restart()
                return
            }
            const shape = SelfTest.cursorAt(c.x, c.y)
            selftest.cursorScalePark = "B uiScale=" + window.uiScale.toFixed(3)
                        + " cursor=" + shape
            console.log("[SELFTEST-CURSORSCALE] phase=B uiScale=" + window.uiScale.toFixed(3)
                        + " parked at " + Math.round(c.x) + "," + Math.round(c.y)
                        + " button=" + Math.round(button.width) + "x" + Math.round(button.height)
                        + " osCursor=" + shape)
            selfTestCursorScaleNext.restart()
        }
    }

    Timer {
        id: selfTestCursorScaleC
        interval: 2200
        onTriggered: {
            settingsScrim.visible = false
            const atEdge = { x: 3, y: Math.round(window.height / 2) }
            const atCorner = { x: 3, y: 3 }
            selftest.cursorFrameEdge = SelfTest.cursorAt(atEdge.x, atEdge.y)
            const edgeAgain = SelfTest.cursorAt(atEdge.x, atEdge.y + 1)
            console.log("[SELFTEST-CURSORSCALE] frame edge first=" + selftest.cursorFrameEdge
                        + " next=" + edgeAgain)
            const grip = SelfTest.findItem("selfTestFrameGrip")
            console.log("[SELFTEST-CURSORSCALE] frame grip found=" + (grip ? "yes" : "no")
                        + " hovered=" + (grip ? grip.hovered : "?")
                        + " want=" + (grip ? grip.cursorShape : "?")
                        + " showCursor=" + (grip ? grip.showCursor : "?")
                        + " geoHovered=" + (grip ? AppCursor.hovered(grip) : "?")
                        + " blocked=" + (grip ? AppCursor.blocked(grip) : "?")
                        + " stackDepth=" + AppCursor._stack.length
                        + " active=" + AppCursor.active + " shape=" + AppCursor.shape)
            selftest.cursorFrameCorner = SelfTest.cursorAt(atCorner.x, atCorner.y)
            // Marks the phase as done — the step timer branches on this string,
            // so leaving it at "B ..." re-ran this phase forever.
            selftest.cursorScalePark = "C uiScale=" + window.uiScale.toFixed(3)
                        + " edge=" + selftest.cursorFrameEdge
                        + " corner=" + selftest.cursorFrameCorner
            console.log("[SELFTEST-CURSORSCALE] phase=C windowed="
                        + String(window.visibility === Window.Windowed)
                        + " size=" + window.width + "x" + window.height
                        + " edge@" + atEdge.x + "," + atEdge.y + "=" + selftest.cursorFrameEdge
                        + " corner@" + atCorner.x + "," + atCorner.y + "=" + selftest.cursorFrameCorner)
            selfTestCursorScaleNext.restart()
        }
    }

    Timer {
        id: selfTestCanvasSetup
        running: typeof SelfTestCanvasCursor !== "undefined" && SelfTestCanvasCursor
        interval: 24000   // boot: QML load (~15s) + the show/slide models
        onTriggered: {
            SelfTest.activate()
            window.currentView = "edit"
            editScreen.newShow()
            const canvas = SelfTest.findItem("selfTestCanvas")
            const item = editScreen.addCanvasItem("text")
            if (!item || !canvas) {
                console.log("[SELFTEST-CANVAS] cannot probe: item=" + (item ? "ok" : "MISSING")
                            + " canvas=" + (canvas ? "ok" : "MISSING"))
                SelfTest.quit()
                return
            }
            selftest.canvasItemName = "canvasItem_" + item.key
            AppCursor.debug = true
            // The reported shape: the item framed to the canvas edge, where the
            // dots used to be clipped away (item and canvas both 754x428).
            item.x = 0
            item.y = 0
            item.width = canvas.width
            item.height = canvas.height
            item.text = "{scripture_number} {scripture_text}"
            console.log("[SELFTEST-CANVAS] framed " + selftest.canvasItemName + " to the canvas "
                        + Math.round(canvas.width) + "x" + Math.round(canvas.height))
            selfTestCanvasProbe.restart()
        }
    }

    Timer {
        id: selfTestCanvasProbe
        interval: 2500    // the frame + the handle animations settle
        onTriggered: {
            const item = SelfTest.findItem(selftest.canvasItemName)
            if (!item) {
                console.log("[SELFTEST-CANVAS] the item delegate is gone")
                SelfTest.quit()
                return
            }
            selftest.canvasBuildProbes("_" + selftest.canvasItemName)
            selftest.canvasIndex = 0
            selftest.canvasReading = false
            selfTestCanvasStep.restart()
        }
    }

    Timer {
        id: selfTestOutSaveAddStyle
        running: typeof SelfTestOutputSave !== "undefined" && SelfTestOutputSave
        interval: 12000          // boot + first QML frame, like the other scenarios
        onTriggered: {
            selftest.outSaveStylesBefore = StyleListModel.rowCount()
            window.settingsSection = "styles"
            settingsScrim.visible = true
            SelfTest.clickItem("selfTestAddStyle")
            selfTestOutSaveSeeded.restart()
        }
    }

    Timer {
        id: selfTestUiWarnStart
        running: typeof SelfTestUiWarn !== "undefined" && SelfTestUiWarn
        // Boot + first frame + the pane's own content read: the menu bar is up
        // long before the panes have anything in them.
        interval: 6000
        onTriggered: {
            console.log("[SELFTEST-UIWARN] start")
            selftest.uiWarnPhase = 1
            SelfTest.clickItem("selfTestMenuLogo")   // open the logo menu
            selfTestUiWarnTick.restart()
        }
    }

    Timer {
        id: selfTestUiWarnTick
        interval: 1200
        repeat: true
        onTriggered: {
            switch (selftest.uiWarnPhase) {
            case 1: {
                // Hover the "Settings" row for real: this is what makes the
                // flyout fly out (settingsRowHovered -> recompute).
                const row = selftest.uiWarnItem("selfTestDropdownRow_Settings")
                if (!row) {
                    console.log("[SELFTEST-UIWARN] logo menu did not open (no Settings row)")
                    selftest.uiWarnPhase = 3
                    return
                }
                const c = row.mapToItem(null, row.width / 2, row.height / 2)
                SelfTest.move(c.x, c.y)
                selftest.uiWarnPhase = 2
                return
            }
            case 2: {
                const fly = selftest.uiWarnItem("selfTestSettingsFlyout")
                selftest.uiWarnFlyoutOpened = !!(fly && fly.visible)
                console.log("[SELFTEST-UIWARN] settings flyout visible=" + selftest.uiWarnFlyoutOpened)
                const g = selftest.uiWarnItem("selfTestDropdownRow_General")
                const s = selftest.uiWarnItem("selfTestDropdownRow_Styles")
                if (g) {
                    const cg = g.mapToItem(null, g.width / 2, g.height / 2)
                    SelfTest.move(cg.x, cg.y)
                }
                if (s) {
                    const cs = s.mapToItem(null, s.width / 2, s.height / 2)
                    SelfTest.move(cs.x, cs.y)
                }
                selftest.uiWarnPhase = 3
                return
            }
            case 3: {
                // The verse half. The Table tab hosts the pane under test.
                SelfTest.clickItem("selfTestTab_table")
                selftest.uiWarnPhase = 4
                return
            }
            case 4: {
                const row = selftest.uiWarnItem("selfTestVerseRow_1")
                if (!row) {
                    if (selftest.uiWarnTries++ < 8)
                        return          // the pane may still be loading its passage
                    console.log("[SELFTEST-UIWARN] no verse rows in the pane: double-click NOT exercised")
                    selftest.uiWarnPhase = 6
                    return
                }
                selftest.uiWarnVerses = true
                const now = SettingsService.value("table.splitLongVerses") === true
                SettingsService.setValue("table.splitLongVerses", !now)
                SettingsService.setValue("table.splitLongVerses", now)
                selftest.uiWarnPhase = 5
                return
            }
            case 5: {
                SelfTest.clickItem("selfTestVerseRow_1")
                SelfTest.clickItem("selfTestVerseRow_1")
                console.log("[SELFTEST-UIWARN] verse double-click sent (pane owner re-resolved by the handler)")
                selftest.uiWarnPhase = 6
                return
            }
            default:
                selfTestUiWarnTick.stop()
                console.log("[SELFTEST-UIWARN] done flyoutOpened=" + selftest.uiWarnFlyoutOpened
                            + " verses=" + selftest.uiWarnVerses)
                SelfTest.quit()
                return
            }
        }
    }

    Timer {
        id: selfTestGpuStart
        running: typeof SelfTestGpu !== "undefined" && SelfTestGpu
        interval: 9000            // boot, then the store's own read (see whenReady)
        onTriggered: {
            window.openSettings("general")
            selfTestGpuTick.start()
        }
    }

    Timer {
        id: selfTestGpuTick
        interval: 1200
        repeat: true
        onTriggered: {
            switch (selftest.gpuPhase) {
            case 0: {
                const flick = SelfTest.findItem("selfTestGeneralFlick")
                const toggle = SelfTest.findItem(selftest.gpuToggleName)
                if (!flick || !toggle) {
                    if (selftest.gpuTries++ < 8)
                        return
                    console.log("[SELFTEST-GPU] result missing=yes flick=" + !!flick
                                + " toggle=" + !!toggle)
                    SelfTest.quit()
                    return
                }
                if (!selftest.gpuToggleOnScreen()) {
                    // Scroll the row to the MIDDLE of the viewport and look
                    // again next tick: the click has to be inside the window.
                    const y = toggle.mapToItem(flick.contentItem, 0, 0).y
                    const max = Math.max(0, flick.contentHeight - flick.height)
                    flick.contentY = Math.min(max, Math.max(0, y - flick.height / 2))
                    if (selftest.gpuTries++ < 12) {
                        const c = SelfTest.itemCenter(selftest.gpuToggleName)
                        console.log("[SELFTEST-GPU] scrolling to the row (toggle at "
                                    + Math.round(c.x) + "," + Math.round(c.y)
                                    + " contentY=" + Math.round(flick.contentY)
                                    + " of " + Math.round(max) + ")")
                        return
                    }
                    console.log("[SELFTEST-GPU] result missing=yes toggle=notonscreen")
                    SelfTest.quit()
                    return
                }
                selftest.gpuWasOn = selftest.gpuValue()
                selftest.gpuNowOn = !selftest.gpuWasOn
                console.log("[SELFTEST-GPU] switch before=" + selftest.gpuWasOn
                            + " clicking for=" + selftest.gpuNowOn)
                SelfTest.activate()
                SelfTest.clickItem(selftest.gpuToggleName)
                selftest.gpuClicks = 1
                selftest.gpuPhase = 1
                return
            }
            case 1: {
                if (selftest.gpuValue() !== selftest.gpuNowOn) {
                    if (selftest.gpuClicks < 3) {
                        selftest.gpuClicks++
                        if (selftest.gpuClicks === 2) {
                            const c = SelfTest.itemCenter(selftest.gpuToggleName)
                            console.log("[SELFTEST-GPU] click missed at " + Math.round(c.x) + "," + Math.round(c.y)
                                        + " — retrying")
                        }
                        SelfTest.activate()
                        SelfTest.clickItem(selftest.gpuToggleName)
                        return
                    }
                    selftest.gpuBy = "setValue"
                    selftest.gpuSet(selftest.gpuNowOn)
                } else {
                    selftest.gpuBy = "click"
                }
                selftest.gpuTries = 0
                selftest.gpuPhase = 2
                return
            }
            case 2: {
                if (SettingsService.rendererInUse === "" && selftest.gpuTries++ < 10)
                    return
                selftest.gpuOnEngine = SettingsService.rendererInUse
                selftest.gpuConsistent = selftest.gpuNoteConsistent(selftest.gpuNoteText())
                console.log("[SELFTEST-GPU] on value=" + selftest.gpuValue()
                            + " engine=" + selftest.gpuOnEngine
                            + " gpu=" + SettingsService.rendererOnGpu
                            + " consistent=" + selftest.gpuConsistent
                            + " by=" + selftest.gpuBy
                            + " note=" + selftest.gpuNoteText())
                selftest.gpuTries = 0
                selftest.gpuPhase = 3
                return
            }
            case 3: {
                SelfTest.activate()
                SelfTest.clickItem(selftest.gpuToggleName)
                selftest.gpuClicks = 0
                selftest.gpuPhase = 4
                return
            }
            case 4: {
                if (selftest.gpuValue() !== selftest.gpuWasOn) {
                    if (selftest.gpuClicks < 3) {
                        selftest.gpuClicks++
                        SelfTest.activate()
                        SelfTest.clickItem(selftest.gpuToggleName)
                        return
                    }
                    selftest.gpuSet(selftest.gpuWasOn)
                }
                selftest.gpuTries = 0
                selftest.gpuPhase = 5
                return
            }
            case 5: {
                if (SettingsService.rendererOnGpu && selftest.gpuTries++ < 10)
                    return            // still on the backend the flip installed
                selftest.gpuOffEngine = SettingsService.rendererInUse
                console.log("[SELFTEST-GPU] result restored=" + (selftest.gpuValue() === selftest.gpuWasOn)
                            + " was=" + selftest.gpuWasOn
                            + " value=" + selftest.gpuValue()
                            + " engine=" + selftest.gpuOffEngine
                            + " gpu=" + SettingsService.rendererOnGpu
                            + " onEngine=" + selftest.gpuOnEngine
                            + " onConsistent=" + selftest.gpuConsistent
                            + " by=" + (selftest.gpuBy === "" ? "none" : selftest.gpuBy)
                            + " label=" + selftest.gpuLabelText())
                selfTestGpuTick.stop()
                SelfTest.quit()
                return
            }
            }
        }
    }
}
