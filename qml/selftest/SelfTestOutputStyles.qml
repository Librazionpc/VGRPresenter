import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// What outputs and their styles draw, late NDI, blackout and video rate: state and helpers.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestPanes, before SelfTestCaptureAndBuses): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestPanes {
    id: selftest

    // ids other files use
    property alias selfTestOutsLiveBlackedOpen: selfTestOutsLiveBlackedOpen
    property alias selfTestTileFactsMedia: selfTestTileFactsMedia
    property alias selfTestBlankLiveGo: selfTestBlankLiveGo
    property alias selfTestNdiLateBefore: selfTestNdiLateBefore
    property alias selfTestBlackoutEnded: selfTestBlackoutEnded
    property alias selfTestVideoPerfWarm: selfTestVideoPerfWarm
    property alias selfTestVideoFpsWarm: selfTestVideoFpsWarm

    // ---- What each output's style does to a slide (VGR_OUTS_TEST=1) --------
    property int outsPhase: 0
    property int outsTries: 0
    readonly property var outsScopePhrases: [
        "Restyles Scripture and The Table",   // content families, shows keep their own
        "Lays out shows too",   // the style's Shows slot names a template
        "No layout of its own"                // background and placement only
    ]
    // ONE OUTPUT'S STATE, from the engine's own facts (LiveOutputService). The probes read outputs from the roster and
    // the engine, not from a settings page: outputs are made, wired and configured on Routing, which carries no
    // per-output status line of its own. The words are the ones the operator-facing views use.
    function outputStateLine(o) {
        const name = String(o.name)
        const enabled = o.isEnabled !== false
        const runtime = LiveOutputService.outputRuntime[name] || null
        const stalled = LiveOutputService.live && enabled && LiveOutputService.outputFeedStalled(name)
        const delivering = !!runtime && runtime.presented === true && !stalled
        let text
        if (!enabled) text = "Switched off"
        else if (!LiveOutputService.live) text = "Ready (go live to send)"
        else if (delivering) text = "Live · " + runtime.frames + " frames delivered"
        else text = "Warming up · waiting for the first frame"
        if (enabled && LiveOutputService.blackedOut && text.indexOf("blackout") < 0) text += " · blackout up"
        if (enabled && stalled && text.indexOf("no feed") < 0) text += " · no feed"
        return text
    }
    function outsSample() {
        const found = { rows: 0, styled: 0, described: 0, reported: 0, lines: [] }
        for (let i = 0; i < OutputListModel.rowCount(); ++i) {
            const item = OutputListModel.getOutput(i)
            if (!item)
                break
            ++found.rows
            const styleName = String(item.styleName || "")
            const note = String(item.styleLayout || "")
            let named = "none"
            for (const phrase of selftest.outsScopePhrases)
                if (note.indexOf(phrase) === 0) { named = phrase; break }
            if (styleName !== "None" && styleName !== "") {
                ++found.styled
                if (named !== "none")
                    ++found.described
            }
            const status = selftest.outputStateLine(item)
            // Every output, of every kind, has to be able to say what it is doing.
            if (status !== "")
                ++found.reported
            found.lines.push("[SELFTEST-OUTS] row=" + i + " output=\"" + String(item.name)
                             + "\" kind=\"" + String(item.kind) + "\" status=\"" + status + "\""
                             + " style=\"" + styleName + "\" scope=\"" + named
                             + "\" note=\"" + note + "\"")
        }
        return found
    }

    // ---- DYNAMIC SHOWS LIST PROBE (VGR_SELFTEST=1 VGR_DYNLIST_TEST=1) ----------------------------------------
    // Max lines 3 on "Untitled dynamic show (2)"'s variable item (saved), Functions · Dynamic shows photographed as a
    // list (build/dynlist.png), the show's ROW single-clicked with the real mouse: the Show page must open it, split
    // into its parts (build/dynlist_center.png). The show is written back as it was.
    property int dlPhase: 0
    property var dlOriginal: null
    property string dlPath: ""

    // ---- ITEM LIMIT PROBE (VGR_SELFTEST=1 VGR_ITEMLIMIT_TEST=1 [VGR_ITEMLIMIT_SHOW="Untitled dynamic show (2)"]) ---
    // Sets Max lines 3 on the show's variable item and saves the file (the meta must survive it), opens the show on the
    // Show page, logs the slides it plays and photographs them (build/itemlimit.png) — then writes the show back as it was.
    property int ilPhase: 0
    property var ilOriginal: null
    property string ilPath: ""

    // ---- LIST SECTIONS PROBE (VGR_SELFTEST=1 VGR_LISTSECTION_TEST=1) -----------------------------------------
    // The Table's Favourite and Frequently used, full width with a day picker (photographed: build/list_<section>.png),
    // a day picked narrows the list; then Scripture's History "Verses" line must follow a read change AT ONCE (a verse
    // switched off and on again through the service — the record ends as it started).
    property int lsPhase: 0
    property var lsNote: ({})

    // ---- HISTORY ROW CLICK PROBE (VGR_SELFTEST=1 VGR_HISTCLICK_TEST=1) --------------------------------------
    // Shows The Table, opens its History, and clicks the REAL mouse on the first row's title: the row must open its
    // sermon (the section goes to Sermons) and its switch must not move.
    property int hcPhase: 0
    property var hcBefore: null

    // ---- MAKE SHOW PROBE (VGR_SELFTEST=1 VGR_MAKESHOW_TEST=scripture|table) --------------------------------
    // Opens that tab's History and presses Make show (on the reader's own History, as the button does), then logs
    // the Converted history shows — their names and their slides' titles.
    property int msPhase: 0

    // ---- SHOW TEXT FIT PROBE (VGR_SELFTEST=1 VGR_SHOWFIT_TEST=1 [VGR_SHOWFIT_NAME="3 THEY COME"]) ---------
    // Opens the show on the Show page as a click in the Shows list does, logs each slide's composed text boxes
    // (box size, font size, auto-size, the words) and photographs the page (build/showfit.png).
    property int sfPhase: 0
    property real sfHoldUntil: 0
    property var sfSplitWas: []

    // ---- ROUTING BOX-SELECT PROBE (VGR_SELFTEST=1 VGR_ROUTEMARQUEE_TEST=1) ----------------------------
    // Opens Settings · Routing and drags the REAL mouse from the board's bottom-right corner to its top-left
    // (blank canvas there, so the box should start), photographs mid-drag (build/route_marquee.png) and
    // logs how many cards the box picked.
    property int rmPhase: 0
    property int rmToggleRow: -1
    property var rmFrom: null
    property var rmTo: null

    // ---- Every row's LIVE runtime line (VGR_OUTSLIVE_TEST=1) -----------------
    function outsLiveSample(tag) {
        let rows = 0
        let reporting = 0
        let blackout = 0
        let offAir = 0
        for (let i = 0; i < OutputListModel.rowCount(); ++i) {
            const item = OutputListModel.getOutput(i)
            // Switched-off outputs send nothing and say so; the checks below are about the outputs that are on.
            if (!item || item.isEnabled === false)
                continue
            ++rows
            const status = selftest.outputStateLine(item)
            const kind = String(item.kind)
            // An output REPORTS when it can say its own state: live and sending, or warming up.
            if (status.indexOf("Live \u00b7 ") === 0 || status.indexOf("Warming up") === 0)
                ++reporting
            if (status.indexOf("blackout up") >= 0)
                ++blackout
            if (status.indexOf("go live to send") >= 0)
                ++offAir
            console.log("[SELFTEST-OUTSLIVE] " + tag + " row=" + i + " kind=\"" + kind
                        + "\" status=\"" + status + "\"")
        }
        console.log("[SELFTEST-OUTSLIVE] " + tag + " result rows=" + rows
                    + " reporting=" + reporting + " blackout=" + blackout
                    + " offair=" + offAir)
        const wallTiles = []
        for (let i = 0; i < OutputListModel.rowCount(); ++i) {
            const tile = selftest.tfTile(i)
            wallTiles.push(i + ":" + (tile ? String(tile.runtimeState) : "<missing>"))
        }
        console.log("[SELFTEST-OUTSLIVE] " + tag + " tiles=" + JSON.stringify(wallTiles.join(" | ")))
    }
    property var outsHoverAt: null
    property string outsHoverTip: ""
    Timer {
        id: selfTestOutsLiveBlackedOpen
        interval: 3000           // the carrier and the 1 Hz probe both land
        onTriggered: {
            window.openSettings("routing")
            selfTestOutsLiveBlackedSample.restart()
        }
    }
    Timer {
        id: selfTestOutsLiveBlackedSample
        interval: 2500           // rows exist again, the dialog has laid out
        onTriggered: {
            selftest.outsLiveSample("blackout")
            settingsScrim.visible = false
            SelfTest.clickItem("selfTestWallBlackout")
            selfTestOutsLiveRestoredOpen.restart()
        }
    }
    Timer {
        id: selfTestOutsLiveRestoredOpen
        interval: 3000
        onTriggered: {
            window.openSettings("routing")
            selfTestOutsLiveRestoredSample.restart()
        }
    }
    Timer {
        id: selfTestOutsLiveRestoredSample
        interval: 2500
        onTriggered: {
            selftest.outsLiveSample("restored")
            LiveOutputService.stop()
            selfTestOutsLiveQuit.restart()
        }
    }
    Timer {
        id: selfTestOutsLiveQuit
        interval: 1200
        onTriggered: SelfTest.quit()
    }

    // ---- Style background reaches the output tiles (VGR_STYLEBG_TEST=1) -----
    property var bsTileItem: null
    property string bsOriginalStyleId: ""
    property bool bsPreviewSameRoster: false
    property int bsTileIndex: -1
    property int bsStyleRow: 0
    property string bsStyleId: ""
    property string bsImage: ""
    property string bsOriginalImage: ""
    function bsFindImage() {
        for (let i = 0; i < StyleListModel.rowCount(); ++i) {
            const p = StyleListModel.getStyle(i).backgroundImage
            if (p !== undefined && p !== "" && SettingsService.fileExists(p))
                return String(p)
        }
        // A picture every machine of that OS ships: the stock wallpapers (Windows, macOS, a common Linux one).
        const candidates = ["C:/Windows/Web/Wallpaper/Windows/img0.jpg",
                            "C:/Windows/Web/Wallpaper/Windows/img1.jpg",
                            "C:/Windows/Web/Screen/img100.jpg",
                            "/System/Library/Desktop Pictures/Solid Colors/Black.png",
                            "/Library/Desktop Pictures/Monterey Graphic.heic",
                            "/usr/share/backgrounds/warty-final-ubuntu.png",
                            "/usr/share/pixmaps/debian-logo.png"]
        for (const c of candidates)
            if (SettingsService.fileExists(c))
                return c
        return ""
    }
    function bsFindTile(wall, index) {
        if (!wall)
            return null
        if (wall.objectName === "selfTestMonitorTile" + index)
            return wall
        const kids = wall.children
        if (!kids)
            return null
        for (let i = 0; i < kids.length; ++i) {
            const hit = selftest.bsFindTile(kids[i], index)
            if (hit)
                return hit
        }
        return null
    }
    function bsLayerFacts() {
        return selftest.bsLayerFactsOf(selftest.bsTileItem)
    }
    function bsLayerFactsOf(tile) {
        if (!tile)
            return { line: "tileLayer=none" }
        const pane = selftest.bsLayerFacts_find(tile, "selfTestTilePane")
        if (!pane)
            return { line: "tilePane=missing" }
        const kids = pane.children
        let checkers = -1, design = -1, media = -1, backdrop = -1, feed = -1, order = []
        for (let i = 0; i < kids.length; ++i) {
            const n = String(kids[i].objectName || "")
            order.push(n !== "" ? n.replace("selfTestTile", "") : "-")
            if (n === "selfTestTileCheckers") checkers = i
            else if (n === "selfTestTileDesignPreview") design = i
            else if (n === "selfTestTileMediaFrame") media = i
            else if (n === "selfTestTileBackdropPreview") backdrop = i
            else if (n === "selfTestTileInputFeed") feed = i
        }
        const belowContent = checkers >= 0 && design >= 0 && checkers < design
            && (media < 0 || checkers < media)
        const feedOverBackdrop = backdrop < 0 || feed < 0 || backdrop < feed
        const contentOverFeed = feed < 0 || design < 0 || feed < design
        return { line: "tileLayer=checkers" + checkers + " design" + design
                      + " media" + media + " backdrop" + backdrop + " feed" + feed
                      + " belowContent=" + String(belowContent)
                      + " feedOverBackdrop=" + String(feedOverBackdrop)
                      + " contentOverFeed=" + String(contentOverFeed)
                      + " order=" + order.join(","),
                 belowContent: belowContent,
                 feedOverBackdrop: feedOverBackdrop,
                 contentOverFeed: contentOverFeed }
    }
    // Recursive helper (QML functions can't declare nested named functions
    // that recurse cleanly).
    function bsLayerFacts_find(item, name) {
        if (!item)
            return null
        if (item.objectName === name)
            return item
        const kids = item.children
        if (!kids)
            return null
        for (let i = 0; i < kids.length; ++i) {
            const hit = selftest.bsLayerFacts_find(kids[i], name)
            if (hit)
                return hit
        }
        return null
    }

    function bsReport(tag) {
        const tile = selftest.bsTileItem
        if (tag === "cleared")
            console.log("[SELFTEST-STYLEBG] tile layers: " + selftest.bsLayerFacts().line)
        // THE TILE'S CURRENT PROPERTIES. This probe used to read `tile.styleBg` / `tile.styled`, which
        // the tile has not exposed since it started reading the roster itself — every step printed "?"
        // and the scenario failed its own premise. The style background is `styleBackground`, and
        // whether the tile PAINTS it is answered by the layer itself (found by name), which is the
        // thing under test: a tile that knows the image but does not draw it is the bug this catches.
        const bg = tile && tile.styleBackground ? tile.styleBackground : null
        const styleLayer = tile ? selftest.bsLayerFacts_find(tile, "selfTestTileStyleImage") : null
        const layerSource = styleLayer ? String(styleLayer.source) : ""
        const tileHasImage = styleLayer
            ? (styleLayer.visible === true && layerSource !== "")
            : (bg ? bg.hasImage === true : false)
        const ti = selftest.bsTileIndex
        const modelBg = ti >= 0 ? OutputListModel.styleBackground(ti) : null
        console.log("[SELFTEST-STYLEBG] " + tag
                    + " tile=" + (tile ? "yes" : "no")
                    + " tileIndex=" + ti
                    + " tileStyleId=" + (tile ? String(tile.styleId) : "?")
                    + " styleMatch=" + (tile ? String(String(tile.styleId) === selftest.bsStyleId) : "?")
                    + " tileHasImage=" + String(tileHasImage)
                    + " tileImage=" + JSON.stringify(layerSource.replace("file:///", ""))
                    + " tileColor=" + JSON.stringify(bg ? String(bg.backgroundColor) : "?")
                    + " tileStyled=" + (tile ? String(tile.styleBackgroundPaints === true) : "?")
                    + " modelHasImage=" + (modelBg ? String(modelBg.hasImage) : "?")
                    + " styleImage=" + JSON.stringify(String(StyleListModel.getStyle(selftest.bsStyleRow).backgroundImage)))
    }
    // ---- What each wall tile is drawing (VGR_TILEFACTS_TEST=1) -------------
    // The still the tile-facts run takes: VGR_TILEFACTS_MEDIA, else the folder's own test file (no
    // machine's personal path is baked in; without either, the media phase of the run is skipped).
    property string tfMedia: typeof SelfTestTileFactsMedia !== "undefined" ? String(SelfTestTileFactsMedia) : ""
    function tfTile(i) {
        return selftest.bsFindTile(SelfTest.findItem("selfTestMonitorWall"), i)
    }
    function tfLine(phase, i) {
        const tile = selftest.tfTile(i)
        if (!tile)
            return "[SELFTEST-TILES] phase=" + phase + " tile=" + i + " missing=yes"
        const s = tile.onAirSlide ? tile.onAirSlide : ({})
        const row = OutputListModel.getOutput(i) || {}
        const pane = selftest.bsLayerFacts_find(tile, "selfTestTilePane")
        const checkers = selftest.bsLayerFacts_find(tile, "selfTestTileCheckers")
        const design = selftest.bsLayerFacts_find(tile, "selfTestTileDesignPreview")
        const media = selftest.bsLayerFacts_find(tile, "selfTestTileMediaFrame")
        const feed = selftest.bsLayerFacts_find(tile, "selfTestTileInputFeed")
        const frame = selftest.bsLayerFacts_find(tile, "selfTestTileFrame")
        return "[SELFTEST-TILES] phase=" + phase + " tile=" + i
             + " styleId=" + JSON.stringify(String(tile.styleId))
             + " active=" + tile.active + " enabled=" + tile.isEnabled
             + " runtime=" + JSON.stringify(String(tile.runtimeState))
             + " rtFrames=" + (tile.runtime ? tile.runtime.frames : -1)
             + " rtAge=" + (tile.runtime ? tile.runtime.ageMs : -1)
             + " modelFit=" + JSON.stringify(String(row.mediaFit))
             + " live=" + LiveOutputService.live
             + " hasFrame=" + tile.hasFrame + " framePriority=" + tile.framePriority
             + " hasSlidePreview=" + tile.hasSlidePreview
             + " mediaOnAir=" + tile.mediaOnAir + " inputTaken=" + tile.inputTaken
             + " fit=" + JSON.stringify(String(tile.effectiveFit))
             + " fillMode=" + tile.effectiveFillMode
             + " | map valid=" + s.valid
             + " explicitTransparent=" + s.explicitTransparent
             + " stylePaintless=" + s.stylePaintless
             + " frameTransparent=" + s.frameTransparent
             + " styleColor=" + JSON.stringify(String(s.styleColor))
             + " background=" + JSON.stringify(String(s.background))
             + " styleImagePainted=" + s.styleImagePainted
             + " mediaFitComposed=" + JSON.stringify(String(s.mediaFit))
             + " clearedByTake=" + s.clearedByTake
             + " blocks=" + (s.blocks ? s.blocks.length : -1)
             + " | layers paneColor=" + JSON.stringify(String(pane ? pane.color : "?"))
             + " checkers=" + (checkers ? checkers.visible : "?")
             + " design=" + (design ? design.visible : "?")
             + " media=" + (media ? media.visible : "?") + "/fill" + (media ? String(media.fillMode) : "?")
             + "/src" + (media ? String(media.source).substring(0, 24) : "?")
             + " frame=" + (frame ? frame.visible : "?") + "/src" + (frame ? String(frame.source).substring(0, 40) : "?")
             + " input=" + (feed ? feed.visible : "?")
             + " | tileW=" + Math.round(tile.width) + " paneW=" + Math.round(pane ? pane.width : 0)
    }
    function tfReport(phase) {
        const count = OutputListModel.rowCount()
        for (let i = 0; i < count; ++i) {
            console.log(selftest.tfLine(phase, i))
            const tile = selftest.tfTile(i)
            if (!tile)
                continue
            const raw = LiveOutputService.stagedSlideRaw
            const useRaw = (raw && Object.keys(raw).length > 0) ? raw : LiveOutputService.onAirSlideRaw
            const fresh = LiveOutputService.previewWithStyle(
                (useRaw && typeof useRaw === "object") ? useRaw : {}, String(tile.styleId))
            console.log("[SELFTEST-TILES] phase=" + phase + " tile=" + i + " fresh"
                        + " clearedByTake=" + fresh.clearedByTake
                        + " frameTransparent=" + fresh.frameTransparent
                        + " stylePaintless=" + fresh.stylePaintless
                        + " styleImagePainted=" + fresh.styleImagePainted
                        + " styleColor=" + JSON.stringify(String(fresh.styleColor))
                        + " blocks=" + (fresh.blocks ? fresh.blocks.length : -1))
        }
        // The shared state both tiles read, printed once: anything that differs
        // per tile above is NOT sourced here.
        const staged = LiveOutputService.stagedSlideRaw
        console.log("[SELFTEST-TILES] phase=" + phase + " roster=" + count
                    + " live=" + LiveOutputService.live
                    + " mediaOnAir=" + LiveOutputService.mediaOnAir
                    + " mediaLabel=" + JSON.stringify(String(LiveOutputService.mediaMeterLabel))
                    + " mediaFitService=" + JSON.stringify(String(LiveOutputService.mediaFit))
                    + " frameRev=" + LiveOutputService.frameRev
                    + " mediaRev=" + LiveOutputService.mediaRev
                    + " stagedKeys=" + (staged ? Object.keys(staged).length : 0))
    }
    // A PNG of every tile, so the facts above can be checked against what the
    // operator actually sees (the report is about a PICTURE, not a property).
    function tfGrab(phase) {
        const count = OutputListModel.rowCount()
        for (let i = 0; i < count; ++i) {
            const ok = SelfTest.grab("selfTestMonitorTile" + i,
                                     "tilefacts_" + phase + "_" + i + ".png")
            console.log("[SELFTEST-TILES] grab phase=" + phase + " tile=" + i + " ok=" + ok)
        }
    }
    Timer {
        id: selfTestTileFactsMedia
        interval: 3000
        onTriggered: {
            if (selftest.tfMedia === "")
                console.log("[SELFTEST-TILES] no VGR_TILEFACTS_MEDIA — the media phase is skipped")
            else
                LiveOutputService.takeMedia(selftest.tfMedia, selftest.tfMedia.replace(/^.*[\\/]/, ""))
            console.log("[SELFTEST-TILES] takeMedia label=" + JSON.stringify(String(LiveOutputService.mediaMeterLabel)))
            selfTestTileFactsAfterMedia.restart()
        }
    }
    Timer {
        id: selfTestTileFactsAfterMedia
        interval: 5000
        onTriggered: {
            selftest.tfReport("media")
            selftest.tfGrab("media")
            selfTestTileFactsAfterLive.restart()
        }
    }
    Timer {
        id: selfTestTileFactsAfterLive
        interval: 4000
        onTriggered: {
            selftest.tfReport("media2")
            selftest.tfGrab("media2")
            LiveOutputService.goLive()
            selfTestTileFactsLiveReport.start()
        }
    }
    Timer {
        id: selfTestTileFactsLiveReport
        interval: 6000
        onTriggered: {
            selftest.tfReport("live")
            selftest.tfGrab("live")
            selfTestTileFactsQuit.start()
        }
    }
    Timer {
        id: selfTestTileFactsQuit
        interval: 1500
        onTriggered: SelfTest.quit()
    }

    // ---- Blank GO LIVE carrier + a live input (VGR_BLANKLIVE_TEST=1) --------
    property string blLabel: ""
    Timer {
        id: selfTestBlankLiveGo
        interval: 5000
        onTriggered: {
            // Nothing staged and (in this run) no show open: GO LIVE lands on the
            // blank carrier — the state under test.
            LiveOutputService.goLive()
            console.log("[SELFTEST-BLANKLIVE] goLive live=" + LiveOutputService.live
                        + " input=" + JSON.stringify(String(LiveOutputService.inputLabel)))
            selfTestBlankLiveContent.restart()
        }
    }
    Timer {
        id: selfTestBlankLiveContent
        interval: 5000
        onTriggered: {
            const slide = {
                valid: true,
                title: "Blank Live Probe",
                text: "media plus content",
                background: "",
                blocks: [ { kind: "text", text: "media plus content", x: 60, y: 60,
                            width: 630, height: 300, meta: { fontSize: 48 } } ]
            }
            LiveOutputService.goLiveWithSlides("Blank Live Probe", [ slide ])
            console.log("[SELFTEST-BLANKLIVE] content live=" + LiveOutputService.live
                        + " input=" + JSON.stringify(String(LiveOutputService.inputLabel)))
            selfTestBlankLiveReport.restart()
        }
    }
    Timer {
        id: selfTestBlankLiveReport
        interval: 5000
        onTriggered: {
            const blTile = selftest.bsFindTile(SelfTest.findItem("selfTestMonitorWall"), 0)
            console.log("[SELFTEST-BLANKLIVE] tile layers: " + selftest.bsLayerFactsOf(blTile).line)
            console.log("[SELFTEST-BLANKLIVE] done live=" + LiveOutputService.live)
            LiveOutputService.clearInput()
            SelfTest.quit()
        }
    }
    // ---- An NDI output added WHILE LIVE (VGR_NDILATE_TEST=1) ----------------
    property string ndiLateName: "NDI Late"
    property string ndiLateBaseName: "NDI Late Base"
    property string ndiSilentName: "NDI Silent"
    property bool ndiSilentAdded: false
    property bool ndiLateAddedBase: false
    property bool ndiLateAddedRow: false
    property int ndiLateTick: 0
    function ndiLateRowOf(name) {
        for (let i = 0; i < OutputListModel.rowCount(); ++i)
            if (String(OutputListModel.getOutput(i).name) === String(name))
                return i
        return -1
    }
    // The feed's per-output state, one entry per NDI row: what the pill and the
    // Settings · Outputs row read, so it is the same number the operator sees.
    function ndiLateStates() {
        const states = LiveOutputService.ndiOutputStates || {}
        let line = ""
        for (let i = 0; i < OutputListModel.rowCount(); ++i) {
            const row = OutputListModel.getOutput(i)
            if (String(row.kind) !== "NDI") continue
            const st = states[row.name] || {}
            line += (line === "" ? "" : " ") + String(row.name) + "{frames="
                    + (st.frames !== undefined ? st.frames : "-")
                    + ",sending=" + st.sending + ",warming=" + st.warming + "}"
        }
        return line
    }
    function ndiLateReport(tag) {
        console.log("[SELFTEST-NDILATE] " + tag
                    + " live=" + LiveOutputService.live
                    + " rows=" + OutputListModel.rowCount()
                    + " ndiAvailable=" + EngineBridge.ndiAvailable
                    + " ndiState=" + JSON.stringify(String(EngineBridge.ndiState))
                    + " feedSending=" + LiveOutputService.ndiSending
                    + " feedName=" + JSON.stringify(String(LiveOutputService.ndiSendingOutputName))
                    + " " + selftest.ndiLateStates())
    }
    // Undo whatever this run added, highest index first (a removal shifts the
    // rows above it).
    function ndiLateRestore() {
        const names = []
        if (selftest.ndiLateAddedRow) names.push(selftest.ndiLateName)
        if (selftest.ndiLateAddedBase) names.push(selftest.ndiLateBaseName)
        for (const name of names) {
            const row = selftest.ndiLateRowOf(name)
            if (row >= 0) OutputListModel.removeOutput(row)
        }
    }
    Connections {
        target: EventBus
        function onEventPosted(topic, payload) {
            if (String(topic).indexOf("outputs.ndi.") !== 0)
                return
            console.log("[SELFTEST-NDILATE] notif " + String(topic) + " | " + String(payload.message))
        }
    }
    Timer {
        id: selfTestNdiLateBefore
        interval: 7000           // long enough for the baseline sender to open
        onTriggered: {
            selftest.ndiLateReport("before")
            // THE ACT: a second NDI output, created while the show is live —
            // exactly what the operator did when the new source stayed dark.
            OutputListModel.addScreen(selftest.ndiLateName, "NDI", "1920 × 1080", "30 Hz", "none")
            OutputListModel.setEnabled(selftest.ndiLateRowOf(selftest.ndiLateName), true)
            selftest.ndiLateAddedRow = true
            selftest.ndiLateReport("added")
            selftest.ndiLateTick = 0
            selfTestNdiLateSample.start()
        }
    }
    Timer {
        id: selfTestNdiLateSample
        interval: 1000
        repeat: true
        onTriggered: {
            ++selftest.ndiLateTick
            selftest.ndiLateReport("sample" + selftest.ndiLateTick)
            if (selftest.ndiLateTick < 12)
                return
            selfTestNdiLateSample.stop()
            OutputListModel.addScreen(selftest.ndiSilentName, "NDI", "1920 × 1080", "30 Hz", "none")
            OutputListModel.setEnabled(selftest.ndiLateRowOf(selftest.ndiSilentName), false)
            selftest.ndiSilentAdded = true
            selftest.ndiLateReport("silent-added")
            selfTestNdiSilentDone.start()
        }
    }
    Timer {
        id: selfTestNdiSilentDone
        interval: 9000           // the feed's 6 s grace + a few polls
        onTriggered: {
            const row = selftest.ndiLateRowOf(selftest.ndiSilentName)
            if (row >= 0)
                OutputListModel.removeOutput(row)
            selftest.ndiSilentAdded = false
            selftest.ndiLateRestore()
            LiveOutputService.stop()
            selftest.ndiLateReport("done")
            selfTestNdiLateQuit.start()
        }
    }
    Timer {
        id: selfTestNdiLateQuit
        interval: 1500           // let the roster write settle before the quit
        onTriggered: SelfTest.quit()
    }
    // ---- Blackout, through the wall's own control (VGR_BLACKOUT_TEST=1) ------
    property bool boVisible: false
    property bool boPressed: false
    property bool boEnded: false
    property string boLabel: ""
    Timer {
        id: selfTestBlackoutEnded
        interval: 2500
        onTriggered: {
            selftest.boEnded = !LiveOutputService.blackedOut
            console.log("[SELFTEST-BLACKOUT] ended blackedOut=" + LiveOutputService.blackedOut
                        + " live=" + LiveOutputService.live
                        + " blocks=" + (LiveOutputService.onAirSlide.blocks
                                         ? LiveOutputService.onAirSlide.blocks.length : -1))
            selfTestBlackoutQuit.restart()
        }
    }
    Timer {
        id: selfTestBlackoutQuit
        interval: 3500           // let the restored frames land before the last phase
        onTriggered: selfTestBlackoutStopPhase.restart()
    }
    Timer {
        id: selfTestBlackoutStopPhase
        interval: 100
        onTriggered: {
            SelfTest.clickItem("selfTestWallBlackout")
            selfTestBlackoutStop.restart()
        }
    }
    Timer {
        id: selfTestBlackoutStop
        interval: 2500
        onTriggered: {
            console.log("[SELFTEST-BLACKOUT] reblacked blackedOut="
                        + LiveOutputService.blackedOut)
            LiveOutputService.stop()
            selfTestBlackoutStopped.restart()
        }
    }
    Timer {
        id: selfTestBlackoutStopped
        interval: 2500
        onTriggered: {
            const s = LiveOutputService.stagedSlide
            console.log("[SELFTEST-BLACKOUT] stopped live=" + LiveOutputService.live
                        + " stagedBlocks=" + (s.blocks ? s.blocks.length : -1)
                        + " stagedClearStage=" + (s.clearStage === true)
                        + " blackedOut=" + LiveOutputService.blackedOut)
            if (LiveOutputService.inputLabel !== "")
                LiveOutputService.clearInput()
            console.log("[SELFTEST-BLACKOUT] done")
            SelfTest.quit()
        }
    }
    // ---- THE LIVE VIDEO PATH, MEASURED (VGR_VIDEOPERF_TEST=1) ----------------
    property string vpLabel: ""
    property int vpSamples: 0
    property double vpT0: 0
    property var vpFrames: ({})
    Timer {
        id: selfTestVideoPerfWarm
        interval: 4000           // the tap opens off-thread; give it frames first
        onTriggered: {
            selftest.vpT0 = Date.now()
            selfTestVideoPerfSample.start()
        }
    }
    Timer {
        id: selfTestVideoPerfSample
        interval: 500
        repeat: true
        onTriggered: {
            const t = Date.now() - selftest.vpT0
            for (let i = 0; i < OutputListModel.rowCount(); ++i) {
                const out = OutputListModel.getOutput(i)
                const name = String(out && out.name !== undefined ? out.name : ("out" + i))
                const rt = LiveOutputService.outputRuntime[name] || null
                const frames = rt ? (Number(rt.frames) || 0) : 0
                let ageMs = -1
                if (rt && rt.ageMs !== undefined && rt.ageMs !== null)
                    ageMs = Number(rt.ageMs)
                console.log("[SELFTEST-VIDEOPERF] t=" + t + " out=" + JSON.stringify(name)
                            + " frames=" + frames
                            + " ageMs=" + (ageMs >= 0 ? Math.round(ageMs) : "-1")
                            + " enabled=" + (out && out.isEnabled ? 1 : 0))
            }
            console.log("[SELFTEST-VIDEOPERF] t=" + t + " loop=" + LiveOutputService.framesSentNow()
                        + " preview=" + LiveOutputService.previewFramesNow()
                        + " inputRev=" + LiveOutputService.inputRev
                        + " inputLive=" + LiveOutputService.inputLive)
            if (++selftest.vpSamples >= 20) {
                selfTestVideoPerfSample.stop()
                LiveOutputService.clearInput()
                console.log("[SELFTEST-VIDEOPERF] done samples=" + selftest.vpSamples)
                SelfTest.quit()
            }
        }
    }
    // ---- VIDEO RATE TEST (VGR_VIDEOFPS_TEST=1, file = VGR_VIDEOFPS_FILE) -----------------------
    // The integrated camera first, then the video file, each on air through the real path. Every two
    // seconds: the SOURCE's frames per second (the camera tap / the decoder's own count) next to what
    // the program loop composed, what the NDI feed sent and what each output received. The outputs
    // must keep up with the source — under load too (the runner script burns the CPUs meanwhile).
    property var vfGpuBefore: undefined
    property string vfPhase: ""
    property int vfSamples: 0
    property var vfPrev: ({})
    function vfSnapshot() {
        const snap = { t: Date.now(), tile: Number(LiveOutputService.frameRev), cam: Number(LiveOutputService.inputRev),
                       media: Number(LiveOutputService.mediaFramesDecoded()),
                       loop: Number(LiveOutputService.framesSentNow()),
                       ndi: Number(LiveOutputService.ndiFramesSent), out: ({}) }
        for (let i = 0; i < OutputListModel.rowCount(); ++i) {
            const o = OutputListModel.getOutput(i)
            const name = String(o && o.name !== undefined ? o.name : ("out" + i))
            const rt = LiveOutputService.outputRuntime[name] || null
            snap.out[name] = rt ? (Number(rt.frames) || 0) : 0
        }
        return snap
    }
    // Interface-thread responsiveness while the video runs: a 16 ms timer's real gaps. The audio meters
    // and every animation ride this thread, so a gap well above 16 ms IS the stutter.
    property real vfLastGui: 0
    property real vfGuiMax: 0
    property real vfGuiSum: 0
    property int vfGuiN: 0
    Timer {   // the baseline before anything is on air
        interval: 2000
        repeat: true
        running: typeof SelfTestVideoFps !== "undefined" && SelfTestVideoFps && selftest.vfPhase === ""
        onTriggered: {
            console.log("[SELFTEST-VIDEOFPS] phase=idle gui=" + (selftest.vfGuiN > 0 ? (selftest.vfGuiSum / selftest.vfGuiN).toFixed(1) : "-")
                        + "/" + selftest.vfGuiMax.toFixed(0) + "ms")
            selftest.vfGuiSum = 0; selftest.vfGuiN = 0; selftest.vfGuiMax = 0
        }
    }
    function vfReport() {
        const guiLine = " gui=" + (selftest.vfGuiN > 0 ? (selftest.vfGuiSum / selftest.vfGuiN).toFixed(1) : "-")
                        + "/" + selftest.vfGuiMax.toFixed(0) + "ms"
        selftest.vfGuiSum = 0; selftest.vfGuiN = 0; selftest.vfGuiMax = 0
        const now = selftest.vfSnapshot()
        const prev = selftest.vfPrev
        const dt = prev.t ? (now.t - prev.t) / 1000 : 0
        if (dt > 0.2) {
            const src = selftest.vfPhase === "camera" ? (now.cam - prev.cam) : (now.media - prev.media)
            let line = "[SELFTEST-VIDEOFPS] phase=" + selftest.vfPhase + " dt=" + dt.toFixed(2)
                       + " source=" + (src / dt).toFixed(1)
                       + " loop=" + ((now.loop - prev.loop) / dt).toFixed(1)
                       + " tile=" + ((now.tile - prev.tile) / dt).toFixed(1)
                       + " ndi=" + ((now.ndi - prev.ndi) / dt).toFixed(1) + guiLine
            for (const k in now.out)
                line += " out[" + k + "]=" + ((now.out[k] - (prev.out[k] || 0)) / dt).toFixed(1)
            console.log(line)
        }
        selftest.vfPrev = now
    }
    Timer {
        id: selfTestVideoFpsWarm
        interval: 5000
        onTriggered: {
            selftest.vfPrev = selftest.vfSnapshot()
            selfTestVideoFpsSample.restart()
        }
    }
    Timer {
        id: selfTestVideoFpsSample
        interval: 2000
        repeat: true
        onTriggered: {
            selftest.vfReport()
            if (selftest.vfPhase === "file")
                console.log("[SELFTEST-VIDEOFPS] file declares " + Number(LiveOutputService.mediaSourceFps()).toFixed(2)
                            + " fps, state=" + LiveOutputService.mediaState)
            if (selftest.vfSamples === 3) {   // LOOK at what the tiles show (build/vf_shot_*.png)
                for (let t = 0; t < 2; ++t)
                    SelfTest.grab("selfTestMonitorTile" + t, "vf_shot_" + selftest.vfPhase + "_" + t + ".png")
            }
            if (++selftest.vfSamples < 6)
                return
            selfTestVideoFpsSample.stop()
            selftest.vfSamples = 0
            if (selftest.vfPhase === "camera" && String(SelfTestVideoFpsFile) !== "") {
                LiveOutputService.clearInput()
                selftest.vfPhase = "file"
                LiveOutputService.takeMedia(String(SelfTestVideoFpsFile), "video rate file")
                if (LiveOutputService.mediaMuted === false)
                    LiveOutputService.mediaToggleMuted()
                selftest.vfPrev = ({})
                selfTestVideoFpsWarm.restart()
                return
            }
            if (typeof SelfTestVideoGpu !== "undefined" && SelfTestVideoGpu && selftest.vfGpuBefore !== undefined)
                SettingsService.setValue("preferences.hardwareAcceleration", selftest.vfGpuBefore)
            // Grab what an output tile shows, to LOOK at the frame (VGR_VIDEOFPS_SHOT=<prefix>).
            console.log("[SELFTEST-VIDEOFPS] done")
            LiveOutputService.clearMedia()
            LiveOutputService.clearInput()
            SelfTest.quit()
        }
    }
    // ONE ROW PER MONITOR TILE: every term its picture depends on, plus the grab of that tile. A blank
    // tile is then a line in this table, not a guess — `gate`/`onAir`/`engine`/`frame` say which term
    // refused it.
    function selfTestTileFacts(tag) {
        for (let t = 0; ; ++t) {
            const tile = SelfTest.findItem("selfTestMonitorTile" + t)
            if (!tile)
                break
            console.log("[SELFTEST-CARD] " + tag + " tile=" + t
                        + " name=" + JSON.stringify(String(tile.name))
                        + " enabled=" + tile.isEnabled
                        + " gate=" + tile.mediaGateOpen
                        + " onAir=" + tile.mediaOnAir
                        + " engine=" + tile.engineComposed
                        + " frame=" + tile.hasFrame
                        + " slide=" + tile.hasSlidePreview
                        + " overlays=" + tile.overlaysOn)
            SelfTest.grab("selfTestMonitorTile" + t, "cp_" + tag + "_tile_" + t + ".png")
        }
    }
}
