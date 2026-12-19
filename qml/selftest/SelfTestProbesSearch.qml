import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Running probes: scope lock, marks, pre-split lists, scripture, layout and ranking.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestProbesTableWalk, before SelfTestProbesCanvas): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestProbesTableWalk {
    id: selftest

    // ids other files use
    property alias selfTestExactPoll: selfTestExactPoll

    Timer {
        id: selfTestExactPoll
        interval: 2000
        repeat: true
        onTriggered: {
            selftest.exactTries++
            const rows = selftest.exactSermonRows()
            if (selftest.exactPhase === 0) {
                if (rows.length === 0 && selftest.exactTries < 25) {
                    quickSearch.refresh()   // still indexing: ask again
                    return
                }
                console.log("[SELFTEST-EXACT] unlocked word=" + selftest.exactProbeWord
                            + " rows=" + rows.length
                            + " violations=" + selftest.exactViolations(rows)
                            + " all=" + quickSearch.results.length
                            + selftest.exactDiag(rows))
                SelfTest.clickItem("selfTestSearchExactLock")
                selftest.exactPhase = 1
                selftest.exactTries = 0
                return
            }
            if (selftest.exactTries < 2) {
                if (selftest.exactTries === 1 && selftest.exactPhase === 1) {
                    if (quickSearch.exact)
                        selftest.exactToggleBy = "click"
                    else {
                        selftest.exactToggleBy = "toggleExact()"
                        quickSearch.toggleExact()   // the control's own handler
                    }
                    console.log("[SELFTEST-EXACT] toggle by=" + selftest.exactToggleBy
                                + " shown=" + quickSearch.shown)
                }
                return
            }
            if (selftest.exactPhase === 1) {
                selftest.exactFilteredLocked = rows.length
                console.log("[SELFTEST-EXACT] filtered word=" + selftest.exactProbeWord
                            + " locked=" + (quickSearch.exact === true)
                            + " rows=" + rows.length)
                selftest.exactPhase = 2
                selftest.exactTries = 0
                quickSearch.query = selftest.exactRealWord
                quickSearch.refresh()   // still locked: the real word, exact
                return
            }
            if (selftest.exactPhase === 2) {
                if (rows.length === 0 && selftest.exactTries < 8)
                    return
                const bad = selftest.exactViolations(rows)
                console.log("[SELFTEST-EXACT] result word=" + selftest.exactRealWord
                            + " locked=" + (quickSearch.exact === true)
                            + " rows=" + rows.length + " violations=" + bad
                            + " all=" + quickSearch.results.length
                            + " lockedProbe=" + selftest.exactFilteredLocked)
                selftest.exactPhase = 3
                selftest.exactTries = 0
                quickSearch.query = selftest.exactSentenceWord
                quickSearch.refresh()   // still locked: the sentence, as typed
                return
            }
            // phase 3 — the sentence probe's own read, then the pane phase (the
            // poll must stop re-reading here: a phase with no exit logs forever)
            if (selftest.exactPhase === 3) {
                if (selftest.exactDone || (rows.length === 0 && selftest.exactTries < 8))
                    return
                selftest.exactDone = true
                const sentBad = selftest.exactViolations(rows)
                selftest.exactSentence = { rows: rows.length, bad: sentBad }
                console.log("[SELFTEST-EXACT] sentence word=" + selftest.exactSentenceWord
                            + " locked=" + (quickSearch.exact === true)
                            + " rows=" + rows.length + " violations=" + sentBad
                            + " all=" + quickSearch.results.length
                            + selftest.exactDiag(rows))
                selftest.exactPhase = 4
                selftest.exactTries = 0
                quickSearch.query = selftest.exactTypoWord
                quickSearch.refresh()
                return
            }
            if (selftest.exactPhase === 4 && !selftest.exactDone2 && selftest.exactTries >= 2) {
                selftest.exactDone2 = true
                const h = SelfTest.findItem("selfTestSearchHint")
                selftest.exactHint = h && h.text !== undefined ? String(h.text) : "(no hint item)"
                console.log("[SELFTEST-EXACT] hint locked=" + (quickSearch.exact === true)
                            + " text=" + JSON.stringify(selftest.exactHint))
                selftest.exactPhase = 5
                selftest.exactTries = 0
                if (quickSearch.exact)
                    quickSearch.toggleExact()   // the general (unlocked) case
                quickSearch.query = selftest.exactOrderWord
                quickSearch.refresh()
            }
            // phase 5 — the group-order read, then the pane phase
            if (selftest.exactPhase === 5 && !selftest.exactDone3 && selftest.exactTries >= 2) {
                if (quickSearch.results.length === 0 && selftest.exactTries < 8)
                    return
                selftest.exactDone3 = true
                const first = quickSearch.results.length > 0 ? quickSearch.results[0].kind : "-"
                const srcWords = String(quickSearch.highlightSource).trim().toLowerCase()
                    .split(/\s+/).filter((w) => w !== "")
                const esc = srcWords.map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
                const re = new RegExp("\\b" + esc.join("\\b\\W+(?:\\w+\\W+){0,2}") + "\\b", "i")
                let tablePhrase = false
                for (const r of quickSearch.results)
                    if (r.kind === "table" && re.test(String(selftest.exactRowText(r))))
                        tablePhrase = true
                console.log("[SELFTEST-EXACT] order locked=" + (quickSearch.exact === true)
                            + " first=" + first + " tablePhrase=" + tablePhrase
                            + " kinds=" + JSON.stringify(quickSearch.results.slice(0, 5).map((r) => r.kind)))
                quickSearch.close()
                window.currentView = "show"
                showScreen.showInLibrary("table", "")
                selfTestExactPane.restart()
            }
        }
    }

    Timer {
        id: selfTestExactPane
        interval: 5000   // let the pane build its view + library first
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            if (!p) {
                console.log("[SELFTEST-EXACT] pane missing — the pane lock was not exercised")
                SelfTest.quit()
                return
            }
            p.searching = true
            p.exact = false
            p.runSearch(selftest.exactProbeWord)
            selfTestExactPaneLoose.restart()
        }
    }

    Timer {
        id: selfTestExactPaneLoose
        interval: 5000
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            selftest.exactPaneLoose = p.searchResults.length
            p.toggleExact()   // the pill padlock's own handler
            p.runSearch(selftest.exactProbeWord)
            selfTestExactPaneLocked.restart()
        }
    }

    Timer {
        id: selfTestExactPaneLocked
        interval: 5000
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            console.log("[SELFTEST-EXACT] pane locked=" + (p.exact === true)
                        + " loose=" + selftest.exactPaneLoose
                        + " exactRows=" + p.searchResults.length)
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestScopeOpen
        running: typeof SelfTestScopeLock !== "undefined" && SelfTestScopeLock
        // Waits out boot AND the background sermon indexing.
        interval: 45000
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            if (!p) {
                console.log("[SELFTEST-SCOPE] table pane missing")
                SelfTest.quit()
                return
            }
            p.searching = true
            p.exact = false
            p.scopeLock = false
            p.openBook(0, 1)   // the first year, its first sermon
            selfTestScopeGo.restart()
        }
    }

    Timer {
        id: selfTestScopeGo
        interval: 4000   // the chapter has to load before its scope is real
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            selftest.scopeOpen = String(p.book.id) + ":" + p.chapterNumber
            p.runSearch(selftest.scopeWord)
            selfTestScopeLoose.restart()
        }
    }

    Timer {
        id: selfTestScopeLoose
        interval: 8000   // the worker answers with the whole-library rows
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            selftest.scopeLoose = selftest.scopeMeasure(p.searchResults, p.book.id, p.chapterNumber)
            selftest.scopeReport("table loose", selftest.scopeLoose, "-", selftest.scopeOpen)
            SelfTest.activate()
            SelfTest.clickItem("selfTestChapterLock-table")
            selftest.scopeBy = p.scopeLock === true ? "click" : ""
            if (p.scopeLock !== true) {
                p.toggleScopeLock()   // the pill's own handler
                selftest.scopeBy = p.scopeLock === true ? "handler" : "missed"
            }
            p.runSearch(selftest.scopeWord)
            selfTestScopeLocked.restart()
        }
    }

    Timer {
        id: selfTestScopeLocked
        interval: 8000
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            selftest.scopeLocked = selftest.scopeMeasure(p.searchResults, p.book.id, p.chapterNumber)
            selftest.scopeReport("table locked", selftest.scopeLocked, selftest.scopeBy, selftest.scopeOpen)
            selfTestScopeScripture.restart()
        }
    }

    Timer {
        id: selfTestScopeScripture
        interval: 2000
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            if (!s || !s.books || s.books.length === 0) {
                console.log("[SELFTEST-SCOPE] scripture pane/books missing — table pass only")
                console.log("[SELFTEST-SCOPE] result tableLoose=" + selftest.scopeLoose.places
                            + " tableOutside=" + selftest.scopeLocked.outside
                            + " tableRows=" + selftest.scopeLocked.rows
                            + " tableBy=" + selftest.scopeBy + " scripture=skipped")
                SelfTest.quit()
                return
            }
            s.searching = true
            s.exact = false
            s.scopeLock = false
            s.openBook(0, 1)
            selfTestScopeScriptureGo.restart()
        }
    }

    Timer {
        id: selfTestScopeScriptureGo
        interval: 4000
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            selftest.scopeScriptureOpen = String(s.book.id) + ":" + s.chapterNumber
            s.runSearch(selftest.scopeScriptureWord)
            selfTestScopeScriptureLoose.restart()
        }
    }

    Timer {
        id: selfTestScopeScriptureLoose
        interval: 8000
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            selftest.scopeScriptureLoose = selftest.scopeMeasure(s.searchResults, s.book.id, s.chapterNumber)
            selftest.scopeReport("scripture loose", selftest.scopeScriptureLoose, "-", selftest.scopeScriptureOpen)
            SelfTest.activate()
            SelfTest.clickItem("selfTestChapterLock-scripture")
            selftest.scopeScriptureBy = s.scopeLock === true ? "click" : ""
            if (s.scopeLock !== true) {
                s.toggleScopeLock()
                selftest.scopeScriptureBy = s.scopeLock === true ? "handler" : "missed"
            }
            s.runSearch(selftest.scopeScriptureWord)
            selfTestScopeScriptureLocked.restart()
        }
    }

    Timer {
        id: selfTestScopeScriptureLocked
        interval: 8000
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            selftest.scopeScriptureLocked = selftest.scopeMeasure(s.searchResults, s.book.id, s.chapterNumber)
            selftest.scopeReport("scripture locked", selftest.scopeScriptureLocked, selftest.scopeScriptureBy,
                               selftest.scopeScriptureOpen)
            console.log("[SELFTEST-SCOPE] result tableLoose=" + selftest.scopeLoose.places
                        + " tableOutside=" + selftest.scopeLocked.outside
                        + " tableRows=" + selftest.scopeLocked.rows
                        + " tableBy=" + selftest.scopeBy
                        + " tableScope=" + selftest.scopeOpen
                        + " scriptureLoose=" + selftest.scopeScriptureLoose.places
                        + " scriptureOutside=" + selftest.scopeScriptureLocked.outside
                        + " scriptureRows=" + selftest.scopeScriptureLocked.rows
                        + " scriptureBy=" + selftest.scopeScriptureBy
                        + " scriptureScope=" + selftest.scopeScriptureOpen)
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestMarkOpen
        running: typeof SelfTestMark !== "undefined" && SelfTestMark
        interval: 45000   // boot, the store restore and the background re-index
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            if (!s) {
                selftest.markSkip = "scripture pane missing"
                selftest.markReport(false)
                SelfTest.quit()
                return
            }
            s.searching = false
            s.openBook(0, 1)   // the first Bible, its first book, chapter 1
            selfTestMarkGo.restart()
        }
    }

    Timer {
        id: selfTestMarkGo
        interval: 4000   // the chapter has to load before a verse can be marked
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            selftest.markWhere = String(s.sourceId) + " " + String(s.book.id)
                                + " " + s.chapterNumber
            selftest.markVerse = selftest.markPickVerse()
            if (selftest.markVerse === 0) {
                selftest.markSkip = "no unmarked verse in the open chapter"
                selftest.markReport(false)
                SelfTest.quit()
                return
            }
            // ---- the star: the row control's own handler, as the interface
            // thread feels it (the JSON build AND the write are inside it).
            let t0 = Date.now()
            s.toggleHighlight(selftest.markVerse)
            selftest.markMs.on = Date.now() - t0
            selfTestMarkOn.restart()
        }
    }

    Timer {
        id: selfTestMarkOn
        interval: 700   // the pane's batched mark map lands on the next revision
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            if (s.markFor(selftest.markVerse).highlight !== true) {
                selftest.markDetail = "the highlight never reached the pane"
                selftest.markReport(false)
                SelfTest.quit()
                return
            }
            const t0 = Date.now()
            s.toggleHighlight(selftest.markVerse)
            selftest.markMs.off = Date.now() - t0
            selfTestMarkOff.restart()
        }
    }

    Timer {
        id: selfTestMarkOff
        interval: 700
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            if (s.markFor(selftest.markVerse).highlight === true) {
                selftest.markDetail = "the highlight did not clear again"
                selftest.markReport(false)
                SelfTest.quit()
                return
            }
            // ---- the note: the editor's own open/save pair, timed.
            s.openNoteEditor(selftest.markVerse)
            const t0 = Date.now()
            s.saveNoteDraft(selftest.markNoteText)
            selftest.markMs.note = Date.now() - t0
            selfTestMarkNote.restart()
        }
    }

    Timer {
        id: selfTestMarkNote
        interval: 700
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            if (s.markFor(selftest.markVerse).note !== selftest.markNoteText) {
                selftest.markDetail = "the note never reached the pane"
                selftest.markReport(false)
                SelfTest.quit()
                return
            }
            s.openNoteEditor(selftest.markVerse)
            const t0 = Date.now()
            s.saveNoteDraft("")   // empty = the delete gesture
            selftest.markMs.noteOff = Date.now() - t0
            selfTestMarkDone.restart()
        }
    }

    Timer {
        id: selfTestMarkDone
        interval: 700
        onTriggered: {
            const s = SelfTest.findItem("selfTestScripturePane")
            const m = s.markFor(selftest.markVerse)
            if (m.highlight || m.note) {
                selftest.markDetail = "the verse is still marked (highlight="
                                    + !!m.highlight + " note='" + (m.note || "") + "')"
                selftest.markReport(false)
                SelfTest.quit()
                return
            }
            selftest.markReport(true)
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestPreSplitOpen
        running: typeof SelfTestPreSplit !== "undefined" && SelfTestPreSplit
        // Boot AND the background sermon indexing, as the chapter-lock scenario
        // waits them out.
        interval: 45000
        onTriggered: {
            window.currentView = "show"
            showScreen.showInLibrary("table", "")
            selfTestPreSplitOpened.restart()
        }
    }

    Timer {
        id: selfTestPreSplitOpened
        interval: 1500   // a beat for the tab switch to lay the pane out
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            if (!p || p.books.length === 0) {
                console.log("[SELFTEST-PRESPLIT] table pane/books missing — no sermon to cut")
                SelfTest.quit()
                return
            }
            selftest.preSplitRestore = {
                split: SettingsService.value("table.splitLongVerses"),
                words: SettingsService.value("table.wordsPerSlide")
            }
            // A budget of 20 words guarantees a sermon paragraph divides (its own
            // shipped number is 40, and its paragraphs run to hundreds).
            SettingsService.setValue("table.splitLongVerses", true)
            SettingsService.setValue("table.wordsPerSlide", 20)
            p.searching = false
            selftest.preSplitOpenAt = Date.now()
            p.openBook(p.bookIndex === 0 ? 1 : 0, 1)
            selfTestPreSplitPoll.restart()
        }
    }

    Timer {
        id: selfTestPreSplitPoll
        interval: 25
        repeat: true
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            if (!p || selftest.preSplitTries++ > 800)
                return
            // A row ITEM, not just the model: the verse list's own delegate is what the
            // operator sees, so its existence is the list having been built.
            if (p.chapterLoading || p.chapterVerses.length === 0
                    || !SelfTest.findItem("selfTestVerseRow_1"))
                return
            const splitNow = p.mainRows.filter((r) => r.continuation === true).length
            if (selftest.preSplitFacts.openMs < 0) {
                selftest.preSplitFacts.openMs = Date.now() - selftest.preSplitOpenAt
                selftest.preSplitFacts.openSplit = splitNow
            }
            if (splitNow !== selftest.preSplitFacts.lastSplit) {
                selftest.preSplitFacts.lastSplit = splitNow
                selftest.preSplitFacts.lastChangeAt = Date.now()
                selftest.preSplitTries = 0   // an arriving half resets the patience, not the poll
                return
            }
            const lastChange = selftest.preSplitFacts.lastChangeAt || selftest.preSplitOpenAt
            if (Date.now() - lastChange < 600)
                return
            selftest.preSplitFacts.finalSplit = splitNow
            selftest.preSplitFacts.settledMs = Date.now() - selftest.preSplitOpenAt
            selfTestPreSplitPoll.stop()
            selftest.preSplitFacts.hadPick = p.selected.length > 0
            p.selected = []
            p.previewSlideIndex = 0
            const rows = p.mainRows
            const split = rows.filter((r) => r.continuation === true)
            selftest.preSplitFacts.rows = rows.length
            selftest.preSplitFacts.split = split.length
            console.log("[SELFTEST-PRESPLIT] opened book=" + p.book.name + " " + p.chapterNumber
                        + " rows=" + rows.length + " splitRows=" + split.length
                        + " openMs=" + selftest.preSplitFacts.openMs
                        + " openSplitRows=" + selftest.preSplitFacts.openSplit
                        + " settledMs=" + selftest.preSplitFacts.settledMs
                        + " pickedBefore=" + (selftest.preSplitFacts.hadPick ? 1 : 0)
                        + " pickedNow=" + p.selected.length)
            if (split.length === 0) {
                console.log("[SELFTEST-PRESPLIT] result rows=" + rows.length
                            + " splitRows=0 openMs=" + selftest.preSplitFacts.openMs
                            + " — the list was NOT divided before the click")
                selftest.preSplitRestoreSettings()
                SelfTest.quit()
                return
            }
            selftest.preSplitOpenRow = split[0]
            selftest.preSplitRowReady = false
            p.revealRow(p.mainRows.findIndex((r) => Number(r.number) === Number(split[0].number)
                                               && Number(r.partIndex ?? 0) === Number(split[0].partIndex ?? 0)))
            SelfTest.activate()
            selfTestPreSplitClicked.restart()
        }
    }

    Timer {
        id: selfTestLayoutHeartbeat
        interval: 16
        repeat: true
        running: typeof SelfTestLayout !== "undefined" && SelfTestLayout
        onTriggered: {
            const now = Date.now()
            const last = selftest.layoutProbeBeat
            selftest.layoutProbeBeat = now
            if (last <= 0)
                return
            const lost = (now - last) - 16
            if (lost < 8)
                return
            selftest.layoutProbeStallSum += lost
            if (lost > selftest.layoutProbeStallMax)
                selftest.layoutProbeStallMax = lost
        }
    }

    Timer {
        id: selfTestLayoutProbe
        interval: 1000
        repeat: true
        running: typeof SelfTestLayout !== "undefined" && SelfTestLayout
        onTriggered: {
            const pending = selftest.layoutProbePendingStep
            const wasScroll = pending !== null && pending !== undefined && pending.scroll !== undefined
            if (selftest.layoutProbePending !== "" && !wasScroll)
                EngineBridge.log("info", "LayoutProbe",
                                 selftest.layoutProbeLine(selftest.layoutProbePending,
                                                        Date.now() - selftest.layoutProbeT0))
            else if (wasScroll) {
                if (selftest.scrollStep !== null && !selftest.scrollArmed) {
                    EngineBridge.log("info", "LayoutProbe",
                                     selftest.layoutProbeLine(selftest.layoutProbePending,
                                                            Date.now() - selftest.layoutProbeT0))
                    selfTestScrollStart.stop()
                    selftest.scrollStep = null
                }
                // The next step's line still has to measure its own step, not what the scroll left
                // behind, so the baseline moves here even though nothing was printed.
                selftest.layoutProbePrev = selftest.layoutProbeSnapshot()
            }
            selftest.scrollMeterOn = false
            selftest.layoutProbeStallMax = 0
            selftest.layoutProbeStallSum = 0
            if (selftest.layoutProbeStep >= selftest.layoutProbeSteps.length) {
                const now = selftest.layoutProbeSnapshot()
                EngineBridge.log("info", "LayoutProbe",
                                 "phase=done showsRows=" + now.showsRows + " showsBuilt=" + now.showsBuilt
                                 + " mediaRows=" + now.mediaRows + " mediaBuilt=" + now.mediaBuilt
                                 + " overlayRows=" + now.overlayRows + " overlayBuilt=" + now.overlayBuilt
                                 + " templateRows=" + now.templateRows + " templateBuilt=" + now.templateBuilt
                                 + " verseRows=" + now.verseRows + " verseBuilt=" + now.verseBuilt
                                 + " hitBuilt=" + now.hitBuilt)
                SelfTest.quit()
                return
            }
            const step = selftest.layoutProbeSteps[selftest.layoutProbeStep++]
            selftest.layoutProbePending = step.tag
            selftest.layoutProbePendingStep = step
            selftest.layoutProbeT0 = Date.now()
            // The library dock has to be the view on screen for any of this to lay out
            // (see the presplit scenario's own note on the launch state).
            if (selftest.layoutProbeStep === 1)
                window.currentView = "show"
            if (step.pane !== undefined)
                showScreen.showInLibrary(step.pane, step.query === undefined ? "" : step.query)
            else if (step.body !== undefined) {
                // The pane's OWN search box (see the pane-highlight scenario): the magnifier's
                // click reveals it, then the query is typed into it.
                const pane = SelfTest.findItem(step.body === "table" ? "selfTestTablePane" : "selfTestScripturePane")
                if (pane && step.search === true)
                    pane.searching = true
                const box = SelfTest.findItem("selfTestSearchBox-" + step.body)
                if (box)
                    box.text = step.text
            }
            if (step.scroll !== undefined) {
                selftest.layoutProbeFlushScroll()
                selftest.scrollListName = step.scroll
                selftest.scrollStep = step
                selftest.scrollFound = false
                selftest.scrollArmed = false
                selftest.scrollLogArmed = false
                selftest.scrollTries = 0
                selftest.scrollMeterReset()
                selfTestScrollStart.restart()
            }
        }
    }

    Timer {
        id: selfTestPreSplitClicked
        interval: 250
        repeat: true
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            const row = selftest.preSplitOpenRow
            const name = selftest.preSplitRowName(row)
            if (!selftest.preSplitRowReady) {
                if (!SelfTest.itemVisible(name)) {
                    const waited = ++selftest.preSplitWaitTicks
                    if (waited % 40 === 0)
                        console.log("[SELFTEST-PRESPLIT] still waiting for " + name
                                    + " to be on screen: model=" + p.mainRows.length
                                    + " rows=" + p.chapterVerses.length
                                    + " rowAt=" + p.mainRows.findIndex((r) => Number(r.number) === Number(row.number)
                                                                       && Number(r.partIndex ?? 0) === Number(row.partIndex ?? 0))
                                    + " paneVisible=" + p.visible
                                    + " paneSize=" + Math.round(p.width) + "x" + Math.round(p.height)
                                    + " row1Visible=" + SelfTest.itemVisible("selfTestVerseRow_1")
                                    + " exists=" + (SelfTest.findItem(name) ? 1 : 0)
                                    + " selected=" + p.selected.join(","))
                    if (waited > 240) {
                        selfTestPreSplitClicked.stop()
                        console.log("[SELFTEST-PRESPLIT] result rows=" + selftest.preSplitFacts.rows
                                    + " splitRows=" + selftest.preSplitFacts.split
                                    + " openMs=" + selftest.preSplitFacts.openMs
                                    + " openSplitRows=" + selftest.preSplitFacts.openSplit
                                    + " finalSplitRows=" + selftest.preSplitFacts.finalSplit
                                    + " settledMs=" + selftest.preSplitFacts.settledMs
                                    + " agreement=false notclicked=" + name)
                        selftest.preSplitRestoreSettings()
                        SelfTest.quit()
                    }
                    return
                }
                SelfTest.clickItem(name)
                selftest.preSplitRowReady = true
                return   // judged from the next tick, once the click has arrived
            }
            if (p.selected.indexOf(Number(row.number)) < 0 && selftest.preSplitClickTries++ < 60)
                return
            selfTestPreSplitClicked.stop()
            let part = -1
            for (const piece of p.previewSlideParts || [])
                if (Number(piece.number) === Number(row.number))
                    part = Number(piece.partIndex ?? 0)
            const agreed = p.selected.indexOf(Number(row.number)) >= 0 && part === Number(row.partIndex)
            console.log("[SELFTEST-PRESPLIT] clicked " + selftest.preSplitRowName(row)
                        + " selected=" + p.selected.join(",") + " previewPart=" + part)
            selftest.preSplitRestoreSettings()
            console.log("[SELFTEST-PRESPLIT] result rows=" + selftest.preSplitFacts.rows
                        + " splitRows=" + selftest.preSplitFacts.split
                        + " openMs=" + selftest.preSplitFacts.openMs
                        + " openSplitRows=" + selftest.preSplitFacts.openSplit
                        + " finalSplitRows=" + selftest.preSplitFacts.finalSplit
                        + " settledMs=" + selftest.preSplitFacts.settledMs
                        + " pickedBefore=" + (selftest.preSplitFacts.hadPick ? 1 : 0)
                        + " clickedPart=" + Number(row.partIndex)
                        + " previewPart=" + part
                        + " agreement=" + agreed)
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestRank
        running: typeof SelfTestRank !== "undefined" && SelfTestRank
        interval: 45000   // boot + the background sermon indexing
        onTriggered: {
            quickSearch.openSearch()
            quickSearch.query = selftest.rankQuery
            quickSearch.refresh()
            selfTestRankRead.restart()
        }
    }

    Connections {
        target: SearchService
        function onResultsReady(token, rows) {
            if (token !== selftest.diagSearchToken)
                return
            console.log("[SELFTEST-RANK] serviceRows=" + rows.length
                        + " (the service's own answer for the same query)")
            selfTestRankDiagWait.stop()
            SelfTest.quit()
        }
    }

    Connections {
        target: ShowService
        function onDocumentJobFinished(token, kind, ok, error, payload) {
            if (!(typeof SelfTestShowIo !== "undefined" && SelfTestShowIo))
                return
            if (kind === "save" && token === selftest.showIo.saveToken)
                selftest.showIoSaveLanded(ok)
            else if (kind === "open" && token === selftest.showIo.openToken)
                selftest.showIoOpenLanded(ok, (payload && payload.show && payload.show.slides) ? payload.show.slides.length : -1)
            else if (kind === "timer" && token === selftest.showIo.timerToken)
                selftest.showIoTimerLanded(ok)
            else if (kind === "saveCopy" && token === selftest.showIo.copyToken)
                selftest.showIoCopyLanded(ok)
        }
    }

    Timer {
        id: selfTestShowIo
        running: typeof SelfTestShowIo !== "undefined" && SelfTestShowIo
        interval: 18000   // boot, then the engine's stores
        onTriggered: selftest.showIoBegin()
    }

    Connections {
        target: ShowService
        function onDocumentJobFinished(token, kind, ok) {
            if (!(typeof SelfTestQuit !== "undefined" && SelfTestQuit))
                return
            if (kind !== "save")
                return
            if (token === selftest.quitProbe.seedToken) {
                selftest.quitSeeded(ok)
            } else if (selftest.quitProbe.armed) {
                // The close-time save's verdict, the one that gates the close.
                selftest.quitLog("saved", "ok=" + ok + " file=" + SettingsService.fileExists("quit_probe.vgr")
                               + " closeConfirmed=" + window.closeConfirmed)
            }
        }
    }

    Timer {
        id: selfTestQuit
        running: typeof SelfTestQuit !== "undefined" && SelfTestQuit
        interval: 18000   // boot, then the engine's stores
        onTriggered: selftest.quitBegin()
    }

    Timer {
        id: selfTestQuitWatchdog
        running: typeof SelfTestQuit !== "undefined" && SelfTestQuit
        interval: 45000
        onTriggered: {
            selftest.quitLog("timeout", "the window never closed — quitting so the harness reports the hang")
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestScripture
        running: typeof SelfTestScripture !== "undefined" && SelfTestScripture
        interval: 22000   // boot, the Bible restore and the sermon indexing
        onTriggered: {
            window.currentView = "show"
            showScreen.showInLibrary("scripture", "")
            selfTestScriptureFirst.restart()
        }
    }

    Timer {
        id: selfTestScriptureFirst
        interval: 8000    // the pane's own reads land while the tab comes up
        onTriggered: {
            selftest.scriptureProbe("first")
            const p = SelfTest.findItem("selfTestScripturePane")
            if (p)
                p.syncSources()   // what a tab switch does to this pane
            selfTestScriptureSecond.restart()
        }
    }

    Timer {
        id: selfTestScriptureSecond
        interval: 5000
        onTriggered: {
            selftest.scriptureProbe("re-ask")
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestPickLat
        running: typeof SelfTestPickLat !== "undefined" && SelfTestPickLat
        interval: 22000      // boot, the Bible restore and the sermon indexing
        onTriggered: {
            window.currentView = "show"
            showScreen.showInLibrary("scripture", "")
            selfTestPickLatReady.restart()
        }
    }

    Timer {
        id: selfTestPickLatReady
        interval: 8000       // the pane's own reads land while the tab comes up
        onTriggered: {
            const p = SelfTest.findItem("selfTestScripturePane")
            const verses = p ? (p.chapterVerses || []) : []
            if (!p || verses.length < 2) {
                console.log("[SELFTEST-PICKLAT] FAIL no-pane pane=" + (p ? "yes" : "no")
                            + " verses=" + verses.length)
                SelfTest.quit()
                return
            }
            // The SECOND verse: the first is what a fresh tab already has staged,
            // and a pick that changes nothing measures nothing.
            const v = verses[1]
            selftest.plNumber = Number(v.number ?? 0)
            selftest.plPart = Number(v.partIndex ?? 0)
            selftest.plNeed = String(v.text ?? "").trim().slice(0, 24)
            if (selftest.plNeed === "") {
                console.log("[SELFTEST-PICKLAT] FAIL no-text verse=" + selftest.plNumber)
                SelfTest.quit()
                return
            }
            // Picked the way a click picks it (pickRow / stageSubpart): the verse is SELECTED first —
            // the pane builds its slides from the selection, so an unselected verse is refused
            // (stageOutputPart -> false, nothing on air). Only the stage itself is timed.
            p.selectSubpart(selftest.plNumber, selftest.plPart)
            const t0 = Date.now()
            const pickOk = p.stageOutputPart(selftest.plNumber, selftest.plPart)
            const syncMs = Date.now() - t0
            selftest.plT0 = t0
            const hit = selftest.plLandedOn(selftest.plNeed)
            console.log("[SELFTEST-PICKLAT] kind=scripture verse=" + selftest.plNumber
                        + " syncMs=" + syncMs + " pickOk=" + pickOk
                        + " landedOn=" + (hit === "" ? "none" : hit)
                        + " tile=" + (SelfTest.findItem("selfTestMonitorTile0") ? "yes" : "missing")
                        + " staged='" + String(LiveOutputService.stagedName ?? "") + "'"
                        + " paneRef=" + JSON.stringify(String(p.referenceText ?? ""))
                        + " allows=" + OutputListModel.activeStyleAllows("scripture")
                        + " need=" + JSON.stringify(selftest.plNeed))
            if (hit !== "") {
                console.log("[SELFTEST-PICKLAT] tileMs=" + (Date.now() - selftest.plT0)
                            + " (the tile already held it when the pick returned)")
                selfTestPickLatQuit.restart()   // ...the poll owns the quit otherwise
            } else {
                selfTestPickLatPoll.restart()
            }
        }
    }
}
