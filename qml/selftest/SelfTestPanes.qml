import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// The reference panes, pick latency, the edit canvas, output saving and the GPU switch: state and helpers.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestShowAndLive, before SelfTestOutputStyles): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestShowAndLive {
    id: selftest

    // ids other files use
    property alias selfTestPickLatQuit: selfTestPickLatQuit
    property alias selfTestPickLatPoll: selfTestPickLatPoll
    property alias selfTestSeedClickDouble: selfTestSeedClickDouble
    property alias selfTestPaneRowsMatch: selfTestPaneRowsMatch
    property alias selfTestCanvasStep: selfTestCanvasStep
    property alias selfTestOutSaveSeeded: selfTestOutSaveSeeded

    // ---- The Scripture pane's columns, as the app really fills them -----------
    function scriptureProbe(tag) {
        const p = SelfTest.findItem("selfTestScripturePane")
        if (!p) {
            console.log("[SELFTEST-SCRIPTURE] " + tag + " pane missing")
            return
        }
        const id = String(p.sourceId ?? "")
        console.log("[SELFTEST-SCRIPTURE] " + tag
                    + " sources=" + (p.sources ? p.sources.length : -1)
                    + " sourceId='" + id + "'"
                    + " paneBooks=" + (p.books ? p.books.length : -1)
                    + " visibleBooks=" + (p.visibleBooks ? p.visibleBooks.length : -1)
                    + " chapterVerses=" + (p.chapterVerses ? p.chapterVerses.length : -1)
                    + " serviceBibles=" + ScriptureService.bibles.length
                    + " serviceBooks=" + (id !== "" ? ScriptureService.books(id).length : -1))
    }

    // ---- PICK LATENCY: a verse pick, measured to the tile ----------------------
    property int plNumber: -1
    property int plPart: 0
    property string plNeed: ""
    property real plT0: 0
    function plLandedOn(need) {
        const tile = SelfTest.findItem("selfTestMonitorTile0")
        if (tile && selftest.lsCompText(tile.onAirSlide).indexOf(need) >= 0)
            return "tile"
        if (selftest.lsCompText(LiveOutputService.stagedSlide).indexOf(need) >= 0)
            return "service"
        return ""
    }
    function plTileText() {
        const tile = SelfTest.findItem("selfTestMonitorTile0")
        const fromTile = tile ? selftest.lsCompText(tile.onAirSlide) : ""
        const fromService = selftest.lsCompText(LiveOutputService.stagedSlide)
        return fromTile.length > 0 ? fromTile : fromService
    }
    Timer {
        id: selfTestPickLatPoll
        interval: 8
        repeat: true
        onTriggered: {
            const waited = Date.now() - selftest.plT0
            const landed = selftest.plLandedOn(selftest.plNeed)
            const got = selftest.plTileText()
            if (landed !== "") {
                selfTestPickLatPoll.stop()
                console.log("[SELFTEST-PICKLAT] tileMs=" + waited + " landedOn=" + landed
                            + " text=" + JSON.stringify(got.slice(0, 32)))
                selfTestPickLatQuit.restart()
            } else if (waited > 5000) {
                selfTestPickLatPoll.stop()
                console.log("[SELFTEST-PICKLAT] FAIL no-tile after " + waited
                            + " ms text=" + JSON.stringify(got.slice(0, 32)))
                selfTestPickLatQuit.restart()
            }
        }
    }
    Timer {
        id: selfTestPickLatQuit
        interval: 600
        onTriggered: {
            console.log("[SELFTEST-PICKLAT] done")
            SelfTest.quit()
        }
    }

    // ---- The Table pane's own search box: highlight + hit placement -----------
    readonly property string paneQuery: "compelling that"
    readonly property string paneTypoQuery: "complling that"
    function paneMark(rendered) {
        return String(rendered ?? "")
            .replace(/<b><font color="[^"]*">/g, "«")   // any highlight colour (the theme picks it)
            .replace(/<\/font><\/b>/g, "»")
            .replace(/&amp;/g, "&")
    }
    // A rendered row with its markup taken back off (the raw text a row shows).
    function panePlain(rendered) {
        return String(rendered ?? "").replace(/<[^>]*>/g, "")
    }
    function paneWords(query) {
        return String(query ?? "").toLowerCase().match(/[a-z0-9]+/g) || []
    }
    // The typed words a row's text visibly carries but does NOT wrap — "that"
    // yellow beside a plain "compelling" is the broken highlighter the user saw.
    function paneUnmarked(marked, visible, words) {
        let missing = ""
        for (const w of words) {
            if (String(visible).toLowerCase().indexOf(w) < 0) continue
            if (marked.toLowerCase().indexOf("«" + w) < 0) missing += w + " "
        }
        return missing
    }
    function panePass(p, query, rowWidth) {
        const rows = p.searchResults
        const words = selftest.paneWords(query)
        let unmarked = 0
        let firstHitPct = -1
        let worstHitPct = -1
        for (let i = 0; i < rows.length && i < 8; ++i) {
            const shown = p.centeredSnippet(rows[i].snippet, rowWidth)
            const marked = selftest.paneMark(p.highlight(shown))
            const missing = selftest.paneUnmarked(marked, shown, words)
            if (missing !== "") ++unmarked
            const at = marked.indexOf("«")
            const pct = at < 0 || marked.length === 0
                        ? -1 : Math.round(100 * at / marked.length)
            if (pct >= 0 && (firstHitPct < 0 || pct < firstHitPct)) firstHitPct = pct
            if (pct > worstHitPct) worstHitPct = pct
            console.log("[SELFTEST-PANEHL] row" + i + "=" + rows[i].reference
                        + " hitAt=" + pct + "% unmarked='" + missing + "' «"
                        + marked.substring(0, 96) + "»")
        }
        const probe = SelfTest.findItem("selfTestPaneHitSnippet")
        let rendered = ""
        let renderedUnmarked = "missing"   // no row Text on screen at all
        if (probe) {
            rendered = selftest.paneMark(probe.text)
            renderedUnmarked = selftest.paneUnmarked(rendered, selftest.panePlain(probe.text), words)
        }
        console.log("[SELFTEST-PANEHL] rendered query='" + query + "' unmarked='"
                    + renderedUnmarked + "' «" + rendered.substring(0, 96) + "»")
        return { rows: rows.length, unmarked: unmarked, firstHitPct: firstHitPct,
                 worstHitPct: worstHitPct, renderedUnmarked: renderedUnmarked }
    }
    // The gold hint line's payload: typed word, what the engine searched for
    // instead, and the half-typed word's readings.
    function paneHint(p) {
        return p.resolvedWords.map((w) => w.typed + "->" + w.resolved
                                   + ((w.candidates && w.candidates.length > 0)
                                      ? "(" + w.candidates.slice(0, 3).join("/") + ")" : ""))
                              .join(" ")
    }

    // ---- Quiet Time pick -> the WALL'S OWN PIXELS (VGR_QUIETTIME_TEST=1) ------
    // The C++ scenario stages the pick and presses GO LIVE; this side photographs what the wall
    // actually drew afterwards, with the app's own grab (SelfTest.grab, the same one the tablewalk
    // uses), and prints each tile's own facts beside its picture. "The lower third went black on
    // GO LIVE" then reads as pixels plus the reason, instead of being inferred from a map.
    function quietTimeFacts(i) {
        const t = SelfTest.findItem("selfTestMonitorTile" + i)
        if (!t)
            return "tile=" + i + " facts=<missing>"
        const s = t.onAirSlide || {}
        return "tile=" + i
            + " name=" + t.name
            + " slide=" + t.hasSlidePreview
            + " blocks=" + ((s.blocks && s.blocks.length) || 0)
            + " engineComposed=" + t.engineComposed
            + " framePriority=" + (s.framePriority === true)
            + " frameClear=" + t.frameClear
            + " cleared=" + (s.cleared === true)
            + " category='" + (s.showCategory || "") + "'"
            + " enabled=" + ((OutputListModel.getOutput(i) || {}).isEnabled === true)
    }

    // ---- The tab search's SEED: does the open sermon fill the box, and do the
    function seedState(tag, paneName) {
        const box = SelfTest.findItem("selfTestSearchBox")
        const field = SelfTest.findItem("selfTestSearchInput")
        const p = SelfTest.findItem(paneName !== undefined ? paneName : "selfTestTablePane")
        console.log("[SELFTEST-SEED] " + tag
                    + " boxText='" + (box ? box.text : "-missing-") + "'"
                    + " hint='" + (box ? box.emptyHint : "-") + "'"
                    + " seed='" + (box ? box.seedText : "-") + "'"
                    + " follows=" + (box ? box.seedFollows : "-")
                    + " focused=" + (field ? field.activeFocus : "-")
                    + " paneBook='" + (p && p.book ? p.book.id : "") + "'"
                    + " chapter=" + (p ? p.chapterNumber : -1)
                    + " rows=" + (p ? p.mainRows.length : -1)
                    + " selected=[" + (p ? p.selected.join(",") : "") + "]"
                    + " ref='" + (p ? p.referenceText : "") + "'")
    }
    function seedStagedTitle() {
        const staged = LiveOutputService.stagedSlide
        return staged && staged.title !== undefined ? String(staged.title) : ""
    }
    // ---- editing the box with the keyboard: the caret keys and Backspace must act on the text ----
    property int seedEditStep: 0
    function seedEditLog(tag) {
        const f = SelfTest.findItem("selfTestSearchInput")
        const box = SelfTest.findItem("selfTestSearchBox")
        console.log("[SELFTEST-SEEDEDIT] " + tag + " text='" + (f ? f.text : "-") + "' caret=" + (f ? f.cursorPosition : -1)
                    + " sel='" + (f ? f.selectedText : "-") + "' len=" + (f ? f.text.length : -1) + " boxW=" + (box ? Math.round(box.width) : -1)
                    + " focus=" + (f ? f.activeFocus : "-"))
    }
    property var seedClickRow: null
    property string seedClickBefore: ""
    property string seedClickAfterSingle: ""
    Timer {
        id: selfTestSeedClickDouble
        interval: 1500
        onTriggered: {
            const double = selftest.seedStagedTitle()
            console.log("[SELFTEST-SEED] click double='" + double + "'"
                        + " verdict=" + ((selftest.seedClickAfterSingle === selftest.seedClickBefore
                                           && double !== "" && double !== selftest.seedClickBefore)
                                          ? "ok" : "wrong"))
            selfTestSeedScripture.restart()
        }
    }
    // THE SAME FEATURE ON SCRIPTURE (user call: "scripture too needs that feature"):
    // its box holds "Genesis 1: " and the digits typed after it are the VERSE.
    Timer {
        id: selfTestSeedScripture
        interval: 1200
        onTriggered: {
            showScreen.showInLibrary("scripture", "")
            selfTestSeedScriptureOpen.restart()
        }
    }
    Timer {
        id: selfTestSeedScriptureOpen
        interval: 4000
        onTriggered: {
            const p = SelfTest.findItem("selfTestScripturePane")
            if (!p || !p.books || p.books.length === 0) {
                console.log("[SELFTEST-SEED] scripture pane/books missing")
                SelfTest.quit()
                return
            }
            let target = null
            for (const b of p.books) {
                if (String(b.name || "").toLowerCase() === "genesis") { target = b; break }
            }
            if (!target)
                target = p.books[0]
            console.log("[SELFTEST-SEED] scripture book='" + target.name + "'")
            p.goTo({ bookId: target.id, chapter: 1, verseStart: 0, verseEnd: 0, matchText: "" })
            selfTestSeedScriptureWait.restart()
        }
    }
    Timer {
        id: selfTestSeedScriptureWait
        interval: 4000
        onTriggered: {
            selftest.seedState("scripture seeded", "selfTestScripturePane")
            const ok = SelfTest.focusItem("selfTestSearchInput")
            selftest.seedState("scripture focused=" + ok, "selfTestScripturePane")
            selfTestSeedScriptureType.restart()
        }
    }
    // What the pane's own resolve says for what the box holds — the half a position
    // check cannot see ("the line is in the box but the pane stayed on verse 1").
    function seedResolveProbe(paneName) {
        const p = SelfTest.findItem(paneName)
        if (!p)
            return "pane missing"
        const box = SelfTest.findItem("selfTestSearchBox")
        const text = box ? box.text : ""
        const resolved = p.adapter ? p.adapter.resolve(text, p.sourceId) : ({ error: "no adapter" })
        return "filter='" + p.filter + "' pending='" + p.pendingJump + "'"
               + " resolve=" + JSON.stringify(resolved)
    }
    Timer {
        id: selfTestSeedScriptureType
        interval: 1200
        onTriggered: {
            // The user's own case: verse 8 in the open chapter.
            SelfTest.type("8")
            selftest.seedState("scripture typed", "selfTestScripturePane")
            console.log("[SELFTEST-SEED] scripture typed " + selftest.seedResolveProbe("selfTestScripturePane"))
            selfTestSeedScriptureRead.restart()
        }
    }
    Timer {
        id: selfTestSeedScriptureRead
        interval: 5000    // the reference read is cached off-thread: it lands a beat later
        onTriggered: {
            const box = SelfTest.findItem("selfTestSearchBox")
            const p = SelfTest.findItem("selfTestScripturePane")
            const picked = p ? p.selected.map((n) => Number(n)) : []
            selftest.seedState("scripture result", "selfTestScripturePane")
            console.log("[SELFTEST-SEED] scripture result boxText='" + (box ? box.text : "-")
                        + " atVerse=" + (picked.length > 0 ? picked[0] : -1)
                        + " ref='" + (p ? p.referenceText : "") + "'")
            console.log("[SELFTEST-SEED] scripture result " + selftest.seedResolveProbe("selfTestScripturePane"))
            SelfTest.grab("selfTestLibraryTabBar", "seed_scripture_box.png")
            selfTestSeedWalk.restart()
        }
    }
    Timer {
        id: selfTestSeedWalk
        interval: 1200
        onTriggered: {
            showScreen.showInLibrary("table", "")
            selfTestSeedWalkSetup.restart()
        }
    }
    Timer {
        id: selfTestSeedWalkSetup
        interval: 2500
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            const box = SelfTest.findItem("selfTestSearchBox")
            if (!p || !box) {
                SelfTest.quit()
                return
            }
            box.resetText("56-")
            p.paneSuggestions("56-")
            box.stepMatch(1)
            selfTestSeedWalkRead.restart()
        }
    }
    Timer {
        id: selfTestSeedWalkRead
        interval: 1200
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            const row = p && p.citationMatches.length > 0 ? p.citationMatches[Math.max(0, p.matchCursor)] : null
            const peek = p && p.peekVerses.length > 0 ? String(p.peekVerses[0].text).substring(0, 48) : ""
            console.log("[SELFTEST-SEED] walk rows=" + (p ? p.citationMatches.length : -1)
                        + " cursor=" + (p ? p.matchCursor : -1)
                        + " row='" + (row ? (row.cite || row.label) : "") + "'"
                        + " peekIndex=" + (p ? p.peekIndex : -1)
                        + " peek='" + peek + "'")
            const box = SelfTest.findItem("selfTestSearchBox")
            // The selector across the columns (the ‹ › in search mode): the box hands
            // Left/Right to the pane while the result list is up.
            console.log("[SELFTEST-SEED] column listMode=" + box.listMode
                        + " before=" + (p ? p.column : -1))
            box.stepColumn(-1)
            console.log("[SELFTEST-SEED] column after=" + (p ? p.column : -1))
            // NARROW, DON'T OPEN: on the sermons column Up/Down must move the selector
            // and narrow the results, leaving the preview (the pick) alone.
            const selBefore = JSON.stringify(p.selected)
            const chBefore = p.chapterNumber
            box.stepMatch(-1)
            console.log("[SELFTEST-SEED] narrow column=" + p.column
                        + " chapterCursor=" + p.chapterCursor
                        + " matches=" + p.citationMatches.length + "/" + p.allMatches.length
                        + " chapters=" + (p.book ? p.book.chapters.length : -1)
                        + " selectionFrozen=" + (JSON.stringify(p.selected) === selBefore
                                                   && p.chapterNumber === chBefore))
            box.accepted(box.text)      // the Return the field delivers
            selfTestSeedWalkReturn.restart()
        }
    }
    Timer {
        id: selfTestSeedWalkReturn
        interval: 1500
        onTriggered: {
            const box = SelfTest.findItem("selfTestSearchBox")
            const p = SelfTest.findItem("selfTestTablePane")
            console.log("[SELFTEST-SEED] return boxText='" + (box ? box.text : "-") + "'"
                        + " matches=" + (p ? p.citationMatches.length : -1)
                        + " ref='" + (p ? p.referenceText : "") + "'")
            // ESC puts the search back where it started (the place captured on the first
            // keystroke), so this run ends by leaving search mode.
            box.dismissed()
            selfTestSeedEsc.restart()
        }
    }
    Timer {
        id: selfTestSeedEsc
        interval: 1500
        onTriggered: {
            const p = SelfTest.findItem("selfTestTablePane")
            console.log("[SELFTEST-SEED] esc matches=" + (p ? p.citationMatches.length : -1)
                        + " searchMode=" + (p ? p.searchMode : "-")
                        + " ref='" + (p ? p.referenceText : "") + "'")
            selfTestSeedDone.restart()
        }
    }
    Timer {
        id: selfTestSeedDone
        interval: 2000
        onTriggered: SelfTest.quit()
    }

    // ---- Do the pane's result lists build a VIEWPORT, not the whole model? ----
    readonly property string paneRowsQuery: "th"   // the user's two characters
    property var paneRowsFacts: ({})

    // A list's counters, read together (a missing counter is -1, so a pane that
    // lost them can never be read as "built nothing").
    function paneRowsRead(which) {
        const p = SelfTest.findItem("selfTestTablePane")
        if (!p)
            return { rows: -1, built: -1 }
        const n = (name) => (p[name] === undefined ? -1 : p[name])
        if (which === "match")
            return { rows: p.citationMatches.length, built: n("matchRowBuilds") }
        if (which === "hit")
            return { rows: p.searchResults.length, built: n("hitRowBuilds") }
        return { rows: -1, built: -1 }
    }
    // Scroll to the END of the list the mode shows — the same object the user's
    // wheel moves, so the measurement is about the list, not a lookalike.
    function paneRowsScroll(which) {
        const facts = selftest.paneRowsFacts[which]
        const list = SelfTest.findItem(which === "match" ? "selfTestPaneMatchList"
                                                        : "selfTestPaneHitList")
        if (list && facts && facts.rows > 0)
            list.positionViewAtIndex(facts.rows - 1, ListView.End)
    }
    function paneRowsLastRow(which, rows) {
        const name = which === "match" ? "selfTestMatchRow_" + (rows - 1)
                                      : "selfTestHitRow_" + (rows - 1)
        return SelfTest.itemVisible(name)
    }
    function paneRowsLog(which, phase) {
        const now = selftest.paneRowsRead(which)
        const facts = selftest.paneRowsFacts
        if (facts[which] === undefined)
            facts[which] = { rows: now.rows, built: now.built, scrolledBuilt: -1, lastRow: false }
        if (phase === "scrolled") {
            facts[which].scrolledBuilt = now.built
            facts[which].lastRow = selftest.paneRowsLastRow(which, facts[which].rows)
        }
        const f = facts[which]
        console.log("[SELFTEST-PANEROWS] " + which + " " + phase + " rows=" + f.rows
                    + " built=" + f.built + " scrolledBuilt=" + f.scrolledBuilt
                    + " lastRow=" + f.lastRow)
    }
    // The pane's search box field, as the pane-highlight scenario drives it (the
    // field's own debounce runs the search).
    function paneRowsPillBox() {
        return SelfTest.findItem("selfTestSearchBox-table")
    }
    Timer {
        id: selfTestPaneRowsMatch
        interval: 5000   // the provider answers per keystroke; this is the pane laying out
        onTriggered: {
            selftest.paneRowsLog("match", "kept")
            selftest.paneRowsScroll("match")
            selfTestPaneRowsMatchEnd.restart()
        }
    }
    Timer {
        id: selfTestPaneRowsMatchEnd
        interval: 2000   // the scroll has to land, and the rows it brought in build
        onTriggered: {
            selftest.paneRowsLog("match", "scrolled")
            // The pill's own search, the OTHER result list in this pane (the same
            // two characters, so the two lists are answering one query). The pane
            // has no hover-preview list any more: one click opens a match.
            const p = SelfTest.findItem("selfTestTablePane")
            p.searching = true
            p.exact = false
            const box = selftest.paneRowsPillBox()
            if (!box) {
                console.log("[SELFTEST-PANEROWS] pane search box missing")
                selftest.paneRowsReport()
                return
            }
            box.text = selftest.paneRowsQuery
            selfTestPaneRowsHits.restart()
        }
    }
    Timer {
        id: selfTestPaneRowsHits
        interval: 18000   // the whole-library scan behind the pill's search (the pane-highlight wait)
        onTriggered: {
            selftest.paneRowsLog("hit", "kept")
            selftest.paneRowsScroll("hit")
            selfTestPaneRowsHitsEnd.restart()
        }
    }
    Timer {
        id: selfTestPaneRowsHitsEnd
        interval: 2000
        onTriggered: selftest.paneRowsReport()
    }
    // The scenario's own closing line (the runner's marker) + the pixels of the
    // state it measured.
    function paneRowsReport() {
        const f = selftest.paneRowsFacts
        selftest.paneRowsLog("hit", "scrolled")
        SelfTest.grab("selfTestTablePane", "panerows_pane.png")
        const line = (which) => (f[which] ? (f[which].rows + "/" + f[which].built + "/"
                                             + f[which].scrolledBuilt + "/" + f[which].lastRow)
                                          : "-/-")
        console.log("[SELFTEST-PANEROWS] result query='" + selftest.paneRowsQuery
                    + "' matches=" + line("match")
                    + " hits=" + line("hit"))
        selfTestPaneRowsDone.restart()
    }
    // quit() one beat after the grab request (see the pane-highlight scenario).
    Timer {
        id: selfTestPaneRowsDone
        interval: 2000
        onTriggered: SelfTest.quit()
    }

    // ---- Is the cursor still SHOWN once the app is scaled? --------------------
    property string cursorScalePark: ""
    property string cursorFrameEdge: ""
    property string cursorFrameCorner: ""

    // ---- The edit canvas: the adjustment points and their cursors ------------
    property var canvasProbe: []
    property int canvasIndex: 0
    property bool canvasReading: false
    property var canvasStats: null
    property string canvasItemName: ""
    property string canvasInterior: "untested"
    property string canvasRescale: "untested"

    function canvasSceneBounds(item) {
        const p0 = item.mapToItem(null, 0, 0)
        const p1 = item.mapToItem(null, item.width, item.height)
        return { x: Math.min(p0.x, p1.x), y: Math.min(p0.y, p1.y),
                 right: Math.max(p0.x, p1.x), bottom: Math.max(p0.y, p1.y) }
    }
    function canvasInside(inner, outer) {
        return inner.x >= outer.x - 0.5 && inner.y >= outer.y - 0.5
            && inner.right <= outer.right + 0.5 && inner.bottom <= outer.bottom + 0.5
    }
    // The shape each dot must claim, by the same rule DraggableCanvasText's
    // ResizeHandle.targetShape() uses (corner 0/3 = top-left/bottom-right).
    function canvasCornerShape(index) {
        const left = index !== 1 && index !== 3
        const top = index < 2
        return left === top ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
    }
    function canvasEdgeShape(index) {
        return (index === 0 || index === 2) ? Qt.SizeVerCursor : Qt.SizeHorCursor
    }
    function canvasPushProbe(label, item, want) {
        const entry = { label: label, want: want, got: -1, x: -1, y: -1 }
        if (item) {
            const c = item.mapToItem(null, item.width / 2, item.height / 2)
            entry.x = c.x
            entry.y = c.y
            entry.rect = selftest.canvasSceneBounds(item)
        }
        selftest.canvasProbe.push(entry)
        return entry
    }
    // Every adjustment point, then the body, then the body under the press.
    // `suffix` = "_" + the item delegate's objectName (see handleSuffix).
    function canvasBuildProbes(suffix) {
        selftest.canvasProbe = []
        selftest.canvasStats = { dots: 0, inside: 0, ok: 0, total: 0, body: "untested", press: "untested" }
        const canvas = SelfTest.findItem("selfTestCanvas")
        const item = SelfTest.findItem(selftest.canvasItemName)
        const cb = canvas ? selftest.canvasSceneBounds(canvas) : null
        console.log("[SELFTEST-CANVAS] canvas=" + (cb
                        ? Math.round(cb.x) + "," + Math.round(cb.y) + " "
                          + Math.round(cb.right - cb.x) + "x" + Math.round(cb.bottom - cb.y)
                        : "MISSING")
                    + " item=" + selftest.canvasItemName + (item ? " found" : " MISSING"))
        for (let i = 0; i < 4; ++i) {
            const dot = SelfTest.findItem("canvasDotCorner" + i + suffix)
            const probe = selftest.canvasPushProbe("corner" + i, dot, selftest.canvasCornerShape(i))
            selftest.canvasCountDot(probe, dot, cb)
        }
        for (let i = 0; i < 4; ++i) {
            const dot = SelfTest.findItem("canvasDotEdge" + i + suffix)
            const probe = selftest.canvasPushProbe("edge" + i, dot, selftest.canvasEdgeShape(i))
            selftest.canvasCountDot(probe, dot, cb)
        }
        selftest.canvasPushProbe("body", item, Qt.IBeamCursor)
        selftest.canvasPushProbe("press", item, Qt.ClosedHandCursor).press = true
        selftest.canvasPushProbe("released", item, Qt.IBeamCursor).release = true
    }
    function canvasCountDot(probe, dot, canvasBounds) {
        if (!dot) {
            console.log("[SELFTEST-CANVAS] " + probe.label + " MISSING (no item named to match)")
            return
        }
        ++selftest.canvasStats.dots
        const inside = canvasBounds && selftest.canvasInside(probe.rect, canvasBounds)
        if (inside)
            ++selftest.canvasStats.inside
        console.log("[SELFTEST-CANVAS] " + probe.label + " at "
                    + Math.round(probe.rect.x) + "," + Math.round(probe.rect.y)
                    + " inside=" + inside)
    }
    function canvasFinishPass(phase) {
        const s = selftest.canvasStats
        const verdict = "dots=" + s.inside + "/" + s.dots + " shapes=" + s.ok + "/" + s.total
                      + " body=" + s.body + " press=" + s.press
        console.log("[SELFTEST-CANVAS] pass=" + phase + " " + verdict)
        if (phase === "interior") {
            selftest.canvasInterior = verdict
            // The pass's press + release on the SELECTED item is a click, and a click on a selected label opens it for
            // editing (EditableCanvasLabel.onClicked) — right for the app, but the next pass would then press inside the
            // text editor and read its I-beam. Leave the editor, as Escape does, so both passes probe the same thing.
            const closeEditors = (o) => {
                if (!o) return
                if (o.editing === true) o.editing = false
                const kids = o.children || []
                for (let i = 0; i < kids.length; ++i) closeEditors(kids[i])
            }
            closeEditors(SelfTest.findItem(selftest.canvasItemName))
            const before = window.width
            window.width = window.width > 1100 ? window.width - 160 : window.width + 160
            console.log("[SELFTEST-CANVAS] rescaling window " + Math.round(before) + " -> "
                        + Math.round(window.width) + " (uiScale " + window.uiScale.toFixed(3) + ")")
            selfTestCanvasRescale.restart()
            return
        }
        selftest.canvasRescale = verdict
        console.log("[SELFTEST-CANVAS] result interior: " + selftest.canvasInterior
                    + " | rescale: " + selftest.canvasRescale)
        SelfTest.grab("selfTestCanvas", "canvas_handles.png")
        selfTestCanvasDone.restart()
    }
    Timer {
        id: selfTestCanvasStep
        interval: 260     // one real cursor move, then one event-loop beat
        repeat: true
        onTriggered: {
            const list = selftest.canvasProbe
            if (selftest.canvasIndex >= list.length) {
                stop()
                selftest.canvasFinishPass(selftest.canvasInterior === "untested" ? "interior" : "rescale")
                return
            }
            const entry = list[selftest.canvasIndex]
            if (!selftest.canvasReading) {
                selftest.canvasReading = true
                if (entry.x >= 0) {
                    if (entry.press)
                        SelfTest.press(entry.x, entry.y)
                    else if (entry.release)
                        SelfTest.release(entry.x, entry.y)   // RELEASED is read after the release, not before it
                    else
                        SelfTest.move(entry.x, entry.y)
                }
                return
            }
            entry.got = AppCursor.active ? AppCursor.shape : -1
            const rescale = selftest.canvasInterior !== "untested"
            if (entry.label === "body" || entry.label === "press") {
                const key = entry.label === "body" ? "body" : "press"
                selftest.canvasStats[key] = entry.got === entry.want ? "ok" : "no"
            }
            selftest.canvasStats.total += 1
            if (entry.got === entry.want)
                selftest.canvasStats.ok += 1
            console.log("[SELFTEST-CANVAS] " + (rescale ? "rescale " : "") + entry.label
                        + " got=" + entry.got + " want=" + entry.want
                        + (entry.got === entry.want ? " ok" : " MISMATCH"))
            selftest.canvasReading = false
            ++selftest.canvasIndex
        }
    }
    Timer {
        id: selfTestCanvasRescale
        interval: 1500    // the window resize re-lays out every scaled layer
        onTriggered: {
            SelfTest.activate()   // the resize can hand the foreground away
            selftest.canvasBuildProbes("_" + selftest.canvasItemName)
            selftest.canvasIndex = 0
            selftest.canvasReading = false
            selfTestCanvasStep.restart()
        }
    }
    // quit() DESTROYS the window while grabToImage's async render is still in
    // flight (the pattern run_exact_test.sh learned), so quit one beat later.
    Timer {
        id: selfTestCanvasDone
        interval: 2000
        onTriggered: SelfTest.quit()
    }

    // ---- Routing · configure an output -> Save (VGR_OUTSAVE_TEST=1 only) ------
    // The output dialog lives on the Routing canvas now (Settings · Outputs is gone from the menu). It has no style
    // field — a style is wired to an output — so the guard is: configure + Save must close the dialog and leave the
    // output wearing the style it was wired to.
    property var outSaveScreen: null
    property string outSaveStyleId: ""
    property string outSaveWanted: ""
    property int outSaveStylesBefore: 0
    property string outSavePhase: "A"
    function outSaveDialogShown() {
        const d = SelfTest.findItem("selfTestRoutingOutputDialog")
        return d ? (d.opacity > 0 ? "true" : "false") : "?"
    }
    function outSaveBeginPass(phase, wanted) {
        selftest.outSavePhase = phase
        selftest.outSaveWanted = wanted
        OutputListModel.setStyle(0, wanted)
        selftest.outSaveScreen.openEditOutput(0)
        selfTestOutSaveClick.restart()
    }
    function outSaveReport(tag) {
        const o = OutputListModel.getOutput(0)
        const styleId = o && o.styleId !== undefined ? String(o.styleId) : "?"
        const closed = selftest.outSaveScreen && selftest.outSaveScreen.editOutputRow < 0
        console.log("[SELFTEST-OUTSAVE] " + tag
                    + " styles=" + StyleListModel.rowCount()
                    + " rows=" + OutputListModel.rowCount()
                    + " editIndex=" + (selftest.outSaveScreen ? selftest.outSaveScreen.editOutputRow : "?")
                    + " dialog=" + selftest.outSaveDialogShown()
                    + " out0=" + JSON.stringify(o)
                    + " wanted=" + JSON.stringify(selftest.outSaveWanted)
                    + " closed=" + (closed ? "true" : "false")
                    + " styled=" + (styleId === selftest.outSaveWanted ? "true" : "false"))
    }
    Timer {
        id: selfTestOutSaveSeeded
        interval: 1500           // let the Styles screen build and the click land
        onTriggered: {
            if (StyleListModel.rowCount() === selftest.outSaveStylesBefore) {
                StyleListModel.addStyle()
                console.log("[SELFTEST-OUTSAVE] add-style click missed - called addStyle() directly")
            }
            console.log("[SELFTEST-OUTSAVE] roster before=" + selftest.outSaveStylesBefore
                        + " after=" + StyleListModel.rowCount())
            selftest.outSaveStyleId = String(StyleListModel.data(
                StyleListModel.index(0, 0), StyleListModel.IdRole))
            OutputListModel.setStyle(0, selftest.outSaveStyleId)
            window.settingsSection = "routing"
            selfTestOutSaveEditA.restart()
        }
    }
    Timer {
        id: selfTestOutSaveEditA
        interval: 1500           // the section Loader rebuilds the page
        onTriggered: {
            // "routingScreen" is the name Main.qml gives the page instance
            // (the section Loader rebuilds it on every section switch).
            const s = SelfTest.findItem("routingScreen")
            if (!s) {
                console.log("[SELFTEST-OUTSAVE] no routing screen — scenario cannot run")
                SelfTest.quit()
                return
            }
            selftest.outSaveScreen = s
            selftest.outSaveBeginPass("A", selftest.outSaveStyleId)
        }
    }
    Timer {
        id: selfTestOutSaveClick
        interval: 250            // let the dialog lay out + fade in first
        onTriggered: {
            selftest.outSaveReport("press" + selftest.outSavePhase)
            SelfTest.clickItem("selfTestRoutingOutputDialog_save")
            selfTestOutSaveMissed.restart()
        }
    }
    Timer {
        id: selfTestOutSaveMissed
        interval: 450
        onTriggered: {
            const s = selftest.outSaveScreen
            if (s.editOutputRow >= 0) {
                console.log("[SELFTEST-OUTSAVE] save click missed in pass " + selftest.outSavePhase
                            + " — called submitOutput() directly")
                s.submitOutput()
            }
            selfTestOutSaveResult.restart()
        }
    }
    Timer {
        id: selfTestOutSaveResult
        interval: 700
        onTriggered: {
            selftest.outSaveReport("result" + selftest.outSavePhase)
            if (selftest.outSavePhase === "A") {
                const last = String(StyleListModel.data(
                    StyleListModel.index(StyleListModel.rowCount() - 1, 0), StyleListModel.IdRole))
                selftest.outSaveBeginPass("B", last)
            } else {
                SelfTest.quit()
            }
        }
    }

    // ---- Post-fix warning regression (VGR_UIWARN_TEST=1) ---------------------
    // Two QML warnings that only REAL input produces, which is why every
    // property-level trace stayed clean while the log filled up:
    //   1. AppMenuBar, "Binding loop detected for property settingsFlyoutOpen":
    //      hovering the logo menu's "Settings" row flies the section flyout out
    //      under the pointer, which re-enters the flyout recompute.
    //   2. ReferencePane, "Cannot read property 'playPicked' of undefined":
    property int uiWarnPhase: 0
    property bool uiWarnFlyoutOpened: false
    property bool uiWarnVerses: false
    function uiWarnItem(name) { return SelfTest.findItem(name) }
    property int uiWarnTries: 0

    // ---- Hardware rendering switch (VGR_GPU_TEST=1) --------------------------
    property int gpuPhase: 0
    property int gpuTries: 0
    property bool gpuWasOn: false
    property bool gpuNowOn: false
    property bool gpuConsistent: false
    property int gpuClicks: 0
    property string gpuBy: ""
    property string gpuOnEngine: ""
    property string gpuOffEngine: ""
    readonly property string gpuKey: "preferences.hardwareAcceleration"
    readonly property string gpuToggleName: "selfTestToggle_preferences.hardwareAcceleration"
    function gpuValue() { return SettingsService.values[selftest.gpuKey] === true }
    function gpuToggleOnScreen() {
        const c = SelfTest.itemCenter(selftest.gpuToggleName)
        return c.x > 0 && c.y > 0 && c.x < window.width && c.y < window.height
    }
    function gpuNoteText() {
        const t = SelfTest.findItem("selfTestNote_" + selftest.gpuKey)
        return t ? String(t.text) : ""
    }
    function gpuLabelText() {
        const t = SelfTest.findItem("selfTestLabel_" + selftest.gpuKey)
        return t ? String(t.text) : ""
    }
    function gpuNoteConsistent(note) {
        const saysNoGpu = note.indexOf("No usable GPU") >= 0
        const saysCard = note.indexOf("graphics card") >= 0
        if (SettingsService.rendererOnGpu)
            return saysCard && !saysNoGpu
        return selftest.gpuNowOn ? saysNoGpu : !saysNoGpu
    }
    // Writes the value the toggle's own handler writes — the documented fallback
    // for a synthetic click that missed (see SelfTestDriver's foreground note).
    function gpuSet(on) {
        SettingsService.setValue(selftest.gpuKey, on)
    }
}
