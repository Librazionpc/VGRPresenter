import QtQuick
import QtMultimedia
import VGRPresenterUI

// ---- THE CENTRE PAGE: any tab's output frame, drawn big -----------------------------------------
// A reusable surface, not a Scripture/Table one. Whoever wants the middle column's big monitor PUSHES a frame
// (see ReferencePane.centerPreviewFrame) and withdraws it with null. The page composes nothing: it draws the
// frame it is handed, so the frame stays live — a template or option change in the pushing pane reaches this
// page through the pane's own bindings.
//
// A host with a picture that is not composed from blocks (CentreMediaPlayer: media files, cameras, screens, NDI)
// hands a black frame and declares its surfaces as children: they are laid exactly over the fitted stage, or over
// the whole page with `edgeToEdge`.
//
// The frame object is anything exposing:
//   blocks          []      — the composed blocks to draw (already built by the pusher)
//   background      string  — the slide's background ("" / "transparent" draws the checkerboard)
//   readingStyleId  string  — the reading walk's surface key ("" = no walk)
//   empty           bool    — true while nothing is picked (shows the hint instead of an empty frame)
//   emptyText       string  — optional; the hint's wording (defaults to this page's `emptyText`)
//   step(dir)       function — optional; the pusher's own ‹ › (+1 next, -1 previous): what the mouse wheel presses
//   scrollMode      bool    — optional; the pusher's Slide (false) / Scroll (true) mode, shown as the page's mode tag
//   toggleMode()    function — optional; what a click on the mode tag does
//   autoScrollSecs  int      — optional; seconds between Auto scroll's steps (without it there is no Auto scroll button)
//   stepLines       int      — optional; lines Auto scroll moves each time while the page scrolls by itself
Item {
    id: root

    property var frame: null
    default property alias stageContent: stageSlot.data
    // A host whose picture covers the page itself (media, feeds), not the fitted stage.
    property bool edgeToEdge: false
    // The page's own colour: black for a picture (it is the letterbox), the app's pane colour for a page
    // that shows no picture at all (a sound, a bus).
    property color pageColor: "#000000"
    // The pointer is on the page: what shows the page's Close, for a host's own controls to show with it.
    readonly property alias pageHovered: pageHover.hovered
    property string previewName: "selfTestCenterPreview"
    // The hint inside an empty frame; the pusher's tab can word it ("Pick a verse", "Pick a paragraph", ...).
    property string emptyText: qsTr("Pick something")

    // ---- THE POINTER -------------------------------------------------------------------------------------------------
    // NOTHING LIGHTS UNDER A MOVING MOUSE (it distracts the reader). A DOUBLE-CLICK on a word highlights it, and a
    // double-click on a highlight takes it off; with the Pointer button on, pressing and dragging highlights a stretch of
    // words as well. Either is KEPT (see KEPT MARKS) and shows on every surface wherever its words do. While a stretch is
    // being dragged over the passage that is on air (pointsOut) it shows on the screens as it grows.
    readonly property bool canPoint: !root.empty && root.frame !== null && root.frame.onAir !== undefined
                                     && designPreview.readingBlockIndex >= 0
    readonly property bool pointsOut: root.canPoint && root.frame.onAir === true && !root.browsing
    property bool pointing: false
    onCanPointChanged: if (!root.canPoint) root.pointing = false
    // Going on or off air turns it off: a Pointer tried out here must be turned on again to reach the screens.
    onPointsOutChanged: root.pointing = false
    property var dragFrom: null       // the word the press landed on, while the button is held
    onPointingChanged: {
        root.dragFrom = null
        if (root.pointing)
            barWalk.stop()
        else
            root.clearPointer()
    }
    function clearPointer() {
        designPreview.ownPointer = null
        LiveOutputService.setReadingPointer("", "", "")
    }
    function pointAt(start, end, text) {
        const before = text.slice(Math.max(0, start - 40), start)
        const words = text.slice(start, end)
        const after = text.slice(end, end + 24)
        if (root.pointsOut)
            LiveOutputService.setReadingPointer(before, words, after, SettingsService.pointerColor)
        else
            designPreview.ownPointer = { before: before, words: words, after: after }
    }
    // ---- KEPT MARKS ------------------------------------------------------------------------------------------------
    // A highlighted word or stretch STAYS: it is saved (reading.keptMarks, Main.qml hands
    // it to LiveOutputService) and every surface marks it wherever its words show — after another pick, and after the
    // app is opened again. A double-click on a kept mark takes it off.
    property var lastStretch: null    // { start, end, text } of the stretch being dragged
    function keptList() {
        let list = []
        try { list = JSON.parse(String(SettingsService.values["reading.keptMarks"] ?? "[]")) } catch (e) { list = [] }
        return Array.isArray(list) ? list : []
    }
    function saveKept(list) { SettingsService.setValue("reading.keptMarks", JSON.stringify(list)) }
    // [from, to) of a mark's words in `text` (ReadingPointerLayer.rangeOf finds them the same way).
    function rangeIn(text, mark) {
        const hay = String(text).toLowerCase()
        const words = String(mark.words ?? "").toLowerCase()
        const before = String(mark.before ?? "").toLowerCase()
        const after = String(mark.after ?? "").toLowerCase()
        if (words === "" || hay === "")
            return [0, 0]
        let at = hay.indexOf(before + words + after)
        if (at >= 0)
            at += before.length
        else if (words.length + after.length >= 12 && hay.indexOf(words + after) >= 0)
            at = hay.indexOf(words + after)
        else if (before.length + words.length >= 12 && hay.indexOf(before + words) >= 0)
            at = hay.indexOf(before + words) + before.length
        return at < 0 ? [0, 0] : [at, at + words.length]
    }
    // The kept mark over [start, end) of `text`, or -1.
    function keptAt(start, end, text) {
        const list = root.keptList()
        for (let i = list.length - 1; i >= 0; --i) {
            const r = root.rangeIn(text, list[i])
            if (r[1] > r[0] && start < r[1] && end > r[0])
                return i
        }
        return -1
    }
    // ONE HIGHLIGHT, ONE COLOUR: kept marks that overlap the new stretch, or are parted from it by spaces only, become
    // part of it (two marks over the same words drew as two shades).
    function keepStretch(start, end, text) {
        const list = root.keptList()
        let from = start, to = end
        for (let grew = true; grew; ) {
            grew = false
            for (let i = list.length - 1; i >= 0; --i) {
                const r = root.rangeIn(text, list[i])
                if (r[1] <= r[0])
                    continue
                const gap = r[0] > to ? text.slice(to, r[0]) : (from > r[1] ? text.slice(r[1], from) : "")
                if (gap.trim() !== "")
                    continue
                from = Math.min(from, r[0])
                to = Math.max(to, r[1])
                list.splice(i, 1)
                grew = true
            }
        }
        list.push({ before: text.slice(Math.max(0, from - 40), from), words: text.slice(from, to),
                    after: text.slice(to, to + 24), color: String(SettingsService.pointerColor) })
        root.saveKept(list)
    }
    // Every kept mark over [start, end) comes off.
    function removeKeptOver(start, end, text) {
        root.saveKept(root.keptList().filter((mark) => {
            const r = root.rangeIn(text, mark)
            return !(r[1] > r[0] && start < r[1] && end > r[0])
        }))
    }

    // A new colour reaches the outputs for a mark that is already up.
    readonly property color markColor: SettingsService.pointerColor
    onMarkColorChanged: if (LiveOutputService.readingPointerWords !== "")
        LiveOutputService.setReadingPointer(LiveOutputService.readingPointerBefore, LiveOutputService.readingPointerWords,
                                            LiveOutputService.readingPointerAfter, root.markColor)
    onVisibleChanged: {
        if (!root.visible) {
            root.pointing = false
            root.autoScrolling = false
        } else
            Qt.callLater(root.autoBrowse)
    }

    // The page's own Close. The host routes it to the pusher (a reference pane withdraws its frame and records
    // the tab's answer), so closing from here is the same press as the pane's own Close.
    signal closeRequested()

    readonly property bool empty: root.frame === null || root.frame.empty === true
    // A Scroll walk on air: what the position bar shows and walks, and what paces the wheel line by line.
    readonly property bool walking: !root.empty && LiveOutputService.scrollMode && LiveOutputService.wallSteppable

    // THE PAGE'S OWN SCROLL. In Scroll mode, while this passage is NOT the one on air, the wheel and the position bar move
    // THIS page only: it lays the passage out itself (DesignPreview's browse) and scrolls that, so no pick is staged, the
    // walk is not moved, and no tile or output changes. The ‹ › press, Play, another pick or leaving Scroll hands the page
    // back to what the walk shows. While it IS the one on air (walkIsOurs) the page shows the walk, and the wheel and the
    // bar move the walk itself — the tiles and outputs with it, as ‹ › does.
    readonly property bool canBrowse: !root.empty && LiveOutputService.scrollMode && root.frame !== null
                                      && typeof root.frame.browsePassage === "function"
    readonly property bool browsing: designPreview.browseActive
    // Starts the page's scroll at the picked paragraph when it has not started; false where there is no passage.
    function startBrowse() {
        if (designPreview.browseActive)
            return true
        const source = root.frame.browsePassage()
        if (!source || String(source.text) === "")
            return false
        root.browseBlocks = root.frame.blocks ?? []
        designPreview.beginBrowse(source.text, source.start, source.words)
        return designPreview.browseActive
    }
    property var browseBlocks: null
    function endBrowse() {
        designPreview.endBrowse()
        root.browseBlocks = null
    }
    // The selection is moved by the page itself (see the frame's browseFollow); what that sets going in the pane — the key,
    // the preview's blocks — settles within a few frames and is not a reason to start over.
    Timer { id: followGuard; interval: 300 }
    // THE PAGE IN SCROLL MODE SHOWS THE PASSAGE, NOT THE PICK'S SLIDE. A pick that nothing walks yet (a single click, or
    // another tab's walk on the screens) drew its first SLIDE — the paragraph alone, as in Slide mode — until the first
    // turn of the wheel. In Scroll mode it opens the passage at the picked paragraph straight away (the page's own scroll),
    // so what it shows is what Scroll reads like. When this tab's own walk is the shared one, the page shows that walk.
    // (and only while it is still on air or staged: after Clear all the walk is nobody's — moved from here its words
    // scrolled on under the old verse label, so the page goes back to its own scroll)
    readonly property bool walkIsOurs: {
        Deps.on(LiveOutputService.stagedRev, LiveOutputService.stagedValid, LiveOutputService.live)
        if (!root.canBrowse || LiveOutputService.readingBudgetFitActive !== true || root.frame.walkOwner === undefined)
            return false
        const owner = String(root.frame.walkOwner)
        return owner !== "" && String(LiveOutputService.readingSetName ?? "") === owner
               && (root.frame.onAir === true || LiveOutputService.stagedIsOurs(owner))
    }
    // (A page nobody can see — a show open over it — drives nothing: its follow moves the pane's selection and list.)
    function autoBrowse() {
        if (root.visible && root.canBrowse && !root.walkIsOurs && !designPreview.browseActive)
            root.startBrowse()
    }
    // ---- AUTO SCROLL ---------------------------------------------------------------------------------------------
    // A timer making the page's forward step: for the passage on air the tab's own › press (the tiles and outputs move
    // with it), before that the page's own scroll alone. It stops at the end of the text, on a step back (‹, wheel up,
    // the position bar), and when anything changes what it is moving: going on or off air, another pick, leaving the page.
    readonly property bool canAutoScroll: root.canBrowse && root.frame.autoScrollSecs !== undefined
    property bool autoScrolling: false
    readonly property bool onAirNow: root.frame !== null && root.frame.onAir === true
    readonly property string autoOwner: root.frame && root.frame.walkOwner !== undefined ? String(root.frame.walkOwner) : ""
    onCanAutoScrollChanged: root.autoScrolling = false
    onOnAirNowChanged: root.autoScrolling = false
    onAutoOwnerChanged: root.autoScrolling = false
    function autoScrollStep() {
        if (root.walkIsOurs) {
            if (!LiveOutputService.lineStep(1))
                root.autoScrolling = false
        } else if (root.startBrowse()) {
            const from = designPreview.browseTopChar()
            designPreview.browseBy(Math.max(1, Number(root.frame.stepLines ?? 1)))
            // (not before the page has laid its lines out: nothing can move yet)
            if (designPreview.browseTotal > 0 && designPreview.browseTopChar() === from)
                root.autoScrolling = false
        }
    }
    Timer {
        interval: Math.max(1, Number((root.frame && root.frame.autoScrollSecs) || 4)) * 1000
        repeat: true
        running: root.autoScrolling
        onTriggered: root.autoScrollStep()
    }

    // THE LIST AND THE LABEL FOLLOW THE PAGE. Once the page has settled on a place, the pane's list scrolls to the paragraph
    // (verse) at the top of the view and the reference label names it ("Genesis 1:21"), as they do when a walk reads on.
    // (The pick itself is NOT changed: that would start the page over.)
    Timer { id: followTimer; interval: 90; onTriggered: root.followBrowse() }
    function followBrowse() {
        if (!root.visible || !designPreview.browseActive || !root.frame || typeof root.frame.browseFollow !== "function")
            return
        followGuard.restart()
        designPreview.browseLabel = String(root.frame.browseFollow(designPreview.browseTopChar(),
                                                                   designPreview.browseStartChar) ?? "")
    }
    Connections {
        target: designPreview
        function onBrowseTargetChanged() { followTimer.restart() }
    }
    // Starts over: the pick, the template, the mode or the walk changed under the page.
    function restartBrowse(why) {
        designPreview.ownPointer = null   // (other words may come up)
        root.endBrowse()
        Qt.callLater(root.autoBrowse)
    }
    onFrameChanged: {
        root.pointing = false
        root.autoScrolling = false
        root.restartBrowse("frame")
    }
    onCanBrowseChanged: root.restartBrowse("canBrowse")
    onWalkIsOursChanged: root.restartBrowse("walkIsOurs")
    Component.onCompleted: Qt.callLater(root.autoBrowse)
    Connections {
        target: root.frame
        ignoreUnknownSignals: true
        function onBrowseKeyChanged() {
            if (followGuard.running)
                return
            if (!root.walkIsOurs)
                root.autoScrolling = false   // (another pick; a walk reading on moves the selection too, and goes on)
            root.restartBrowse("browseKey")
        }
        // A template or an option that decides how the text is laid out (not the paragraph the selection is on: the
        // preview's blocks change with every paragraph the page follows, and are not a reason to start over).
        function onLayoutKeyChanged() { root.restartBrowse("layout") }
    }
    Connections {
        target: LiveOutputService
        function onLineStepChanged() {
            if (LiveOutputService.lineStepDirection < 0)
                root.autoScrolling = false
            root.restartBrowse("lineStep")
        }
        function onReadingStageChanged() {
            root.clearPointer()                           // (other words are up now; the button stays as it is)
            root.restartBrowse("stage")
        }
    }

    Rectangle {
        id: frameBox

        // The frame IS the centre page's whole surface: the page is black, so whatever the column's shape the
        // frame reads as the page (see the stage fit below).
        anchors.fill: parent
        color: root.pageColor
        clip: true

        // ---- THE FRAME FITS THE PAGE AT ANY APP SCALE ----------------------------------------------
        // The page is the box a `StageGrid.w x StageGrid.h` stage is fitted into: DesignPreview does the fit on
        // BOTH axes now (its `unit` is StageGrid.fitScale of the box, and the stage is centred in it), so the
        // frame is whole at every app scale and every window/column shape instead of losing its bottom to a
        // column narrower than the stage. The page is black, so the frame's spare edge reads as the page.
        // ---- THE LIVE STACK UNDER AND OVER THE TEXT ---------------------------------------------------------------------
        // The page is the picture the screens will show, so it stacks what they stack: the media file (or a taken camera /
        // screen) UNDER the text, the overlays (clock, timer, lower thirds...) under or over it, and the text drawn with its
        // template's own values on top — the same order as a monitor tile. A host that draws its own picture (edgeToEdge)
        // keeps it; a blackout hides the stack like it hides the screens; sound has no picture.
        readonly property bool stacksLive: !root.edgeToEdge && !root.empty && root.frame !== null
                                           && !LiveOutputService.blackedOut
        readonly property bool mediaUnder: stacksLive && LiveOutputService.mediaOnAir && !LiveOutputService.mediaIsAudio
        readonly property bool inputUnder: stacksLive && LiveOutputService.inputLabel !== ""
        readonly property bool pictureUnder: mediaUnder || inputUnder

        // ---- BLOCKS THAT SIT UNDER THE PICTURE ----------------------------------------------------------------------------
        // A template's big boxes and shapes (a dark band, a panel) belong BEHIND the video, with only the text on top of it;
        // the engine plans which ones (EngineBridge.backdropBlockIndexes, the monitor tile's own rule). They are marked
        // `underVideo` and drawn by a backdrop pass UNDER the media; the text pass above skips their box (DesignPreview's
        // paintUnderFeed). With no picture under, nothing is marked and the page draws as it always did.
        readonly property var sourceBlocks: (designPreview.browseActive && root.browseBlocks !== null)
                                            ? root.browseBlocks : (root.frame ? (root.frame.blocks ?? []) : [])
        property var markedBlocks: []
        readonly property var backdropMemo: ({ key: "", value: [] })
        readonly property var backdropBlocks: frameBox.markedBlocks.filter(b => b.underVideo === true)
        function refreshMarkedBlocks() {
            const bs = frameBox.sourceBlocks
            if (!frameBox.pictureUnder || bs.length === 0 || typeof EngineBridge === "undefined") {
                frameBox.markedBlocks = bs
                return
            }
            let key = ""
            for (let i = 0; i < bs.length; ++i) {
                const b = bs[i]
                key += b.kind + "," + b.x + "," + b.y + "," + b.width + "," + b.height + ";"
            }
            const memo = frameBox.backdropMemo
            if (key !== memo.key) {
                memo.value = EngineBridge.backdropBlockIndexes(bs.map((b) => ({ meta: b.meta })))   // the plan reads only meta.underVideo
                memo.key = key
            }
            const under = memo.value
            const out = []
            for (let i = 0; i < bs.length; ++i)
                out.push(under.indexOf(i) >= 0 ? Object.assign({}, bs[i], { underVideo: true }) : bs[i])
            frameBox.markedBlocks = out
        }
        onSourceBlocksChanged: frameBox.refreshMarkedBlocks()
        onPictureUnderChanged: frameBox.refreshMarkedBlocks()
        Component.onCompleted: frameBox.refreshMarkedBlocks()

        DesignPreview {
            objectName: "selfTestCenterBackdrop"
            anchors.fill: parent
            visible: frameBox.pictureUnder && frameBox.backdropBlocks.length > 0
            showCheckerboard: false
            background: "transparent"
            backgroundImage: ""
            blocks: frameBox.backdropBlocks
            paintOnly: true
        }

        Item {
            id: liveUnder
            objectName: "selfTestCenterLiveUnder"
            x: designPreview.stageX
            y: designPreview.stageY
            width: designPreview.stageW * designPreview.unitX
            height: designPreview.stageH * designPreview.unitY
            visible: frameBox.pictureUnder
            clip: true

            LiveMediaSurface {
                objectName: "selfTestCenterUnderMedia"
                anchors.fill: parent
                active: frameBox.mediaUnder
                fit: (root.frame && root.frame.mediaFit) ? String(root.frame.mediaFit) : "contain"
            }
            LiveInputSurface {
                id: underInput
                anchors.fill: parent
                active: frameBox.inputUnder
                fillMode: VideoOutput.PreserveAspectFit   // a feed is wide: shown whole
            }
            LiveFrameImage {
                anchors.fill: parent
                visible: frameBox.inputUnder && !underInput.pathGpu
                source: visible ? "image://videopreview/" + encodeURIComponent(LiveOutputService.inputLabel)
                                  + "?n=" + LiveOutputService.inputRev : ""
                fillMode: Image.PreserveAspectFit
            }
        }
        OverlayLayer {
            underSlide: true
            blacked: !frameBox.stacksLive
        }

        DesignPreview {
            id: designPreview
            anchors.fill: parent
            // The picture shows through: no stage colour / checkerboard over a file or a feed.
            showCheckerboard: !frameBox.pictureUnder
            walkOwner: root.frame && root.frame.walkOwner !== undefined ? String(root.frame.walkOwner) : null
            // While the page scrolls by itself it keeps the blocks it began with: the selection follows the paragraph in
            // view, and the preview of THAT paragraph must not change the size and shape the text is laid out in.
            blocks: frameBox.markedBlocks
            background: (frameBox.pictureUnder || !root.frame) ? "transparent" : (root.frame.background ?? "transparent")
            animateLineSteps: LiveOutputService.scrollMode
            // The pusher's own surface key: this page walks the very lines that tab's own preview walks.
            readingStyleId: root.frame ? String(root.frame.readingStyleId ?? "") : ""
            objectName: root.previewName
            pointerPicking: root.pointing || wordArea.containsMouse
        }
        OverlayLayer {
            underSlide: false
            blacked: !frameBox.stacksLive
        }

        // ---- HIGHLIGHTING WORDS (under the page's controls; the wheel passes through) --------------------------------
        MouseArea {
            id: wordArea
            objectName: "selfTestCenterPreviewWords"
            anchors.fill: designPreview
            enabled: root.canPoint
            hoverEnabled: true          // (only so the words' places are ready under the mouse; a move marks nothing)
            preventStealing: root.pointing
            function wordUnder(mouse) { return designPreview.pointerWordAt(mouse.x, mouse.y) }
            onPressed: (mouse) => {
                root.lastStretch = null
                root.dragFrom = root.pointing ? wordUnder(mouse) : null
            }
            onDoubleClicked: (mouse) => {
                const word = wordUnder(mouse)
                root.dragFrom = null
                if (!word)
                    return
                if (root.keptAt(word.start, word.end, word.text) >= 0)
                    root.removeKeptOver(word.start, word.end, word.text)
                else
                    root.keepStretch(word.start, word.end, word.text)
                root.clearPointer()
                root.pointing = true        // the Pointer comes on with it, ready to drag over more words
            }
            onPositionChanged: (mouse) => {
                const word = root.dragFrom ? wordUnder(mouse) : null
                if (!word || word.text !== root.dragFrom.text)
                    return
                const start = Math.min(word.start, root.dragFrom.start)
                const end = Math.max(word.end, root.dragFrom.end)
                // (a press that never leaves its word is a click, and a click marks nothing)
                if (!root.lastStretch && start === root.dragFrom.start && end === root.dragFrom.end)
                    return
                root.lastStretch = { start: start, end: end, text: word.text }
                root.pointAt(start, end, word.text)
            }
            onReleased: {
                root.dragFrom = null
                // A dragged stretch is kept: it is drawn as a kept mark from now on, so the moving mark goes.
                if (root.lastStretch) {
                    root.keepStretch(root.lastStretch.start, root.lastStretch.end, root.lastStretch.text)
                    root.lastStretch = null
                    root.clearPointer()
                }
            }
            onCanceled: { root.dragFrom = null; root.lastStretch = null; root.clearPointer() }
        }

        // The host's own surfaces, on the very rectangle the stage is fitted into (under the page's controls).
        Item {
            id: stageSlot
            x: root.edgeToEdge ? 0 : designPreview.stageX
            y: root.edgeToEdge ? 0 : designPreview.stageY
            width: root.edgeToEdge ? frameBox.width : designPreview.stageW * designPreview.unitX
            height: root.edgeToEdge ? frameBox.height : designPreview.stageH * designPreview.unitY
            clip: true
        }

        // ---- THE MOUSE WHEEL ------------------------------------------------------------------------------------------
        // A notch down is forward, up is back (frame.step): in the tab's Scroll walk on air that is the ‹ › line step,
        // at the walk's own step speed, cursor speed and reading motion; otherwise it only BROWSES — the next slide of
        // the preview, else the next paragraph or verse — and stages or sends nothing (the reader may just be looking).
        // A touchpad's small deltas add up to a notch before anything moves.
        WheelHandler {
            id: lineWheel
            objectName: "selfTestCenterPreviewWheel"
            enabled: !root.empty && root.frame !== null && typeof root.frame.step === "function"
            property real pending: 0
            onEnabledChanged: { lineWheel.pending = 0; wheelPace.queued = 0 }
            onWheel: (ev) => {
                barWalk.stop()                      // (the wheel takes over from the position bar's walk)
                const d = ev.angleDelta.y !== 0 ? ev.angleDelta.y : ev.angleDelta.x
                lineWheel.pending += d
                while (Math.abs(lineWheel.pending) >= 120) {
                    const direction = lineWheel.pending < 0 ? 1 : -1
                    lineWheel.pending += direction * 120
                    if (direction < 0)
                        root.autoScrolling = false
                    if (root.walkIsOurs)
                        wheelPace.add(direction)                // (this passage is on air: the wheel is its ‹ ›)
                    else if (root.canBrowse && root.startBrowse())
                        designPreview.browseBy(direction * 2)   // (the page's own scroll: two lines a notch)
                    else
                        wheelPace.add(direction)
                }
            }
        }
        // ONE PRESS PER GLIDE. Pressed at the wheel's own rate, a spin restarted each line's glide before it had
        // finished — the reading jittered. The notches wait here instead and go out one ‹ › press at a time, a glide
        // apart (the on-air tab's step speed), so the text rolls on smoothly. A long spin is held to a few lines
        // ahead, and turning the wheel the other way drops what was still waiting the first way. Outside a Scroll walk
        // a press is a whole paragraph or slide: one at a time, at most one waiting, so a spin cannot race through.
        Timer {
            id: wheelPace
            property int queued: 0          // + forward, - back: presses still to make
            readonly property int maxAhead: (root.walking || root.walkIsOurs) ? 4 : 1
            repeat: true
            function add(direction) {
                if (wheelPace.queued !== 0 && Math.sign(wheelPace.queued) !== direction)
                    wheelPace.queued = 0
                wheelPace.queued = Math.max(-wheelPace.maxAhead, Math.min(wheelPace.maxAhead, wheelPace.queued + direction))
                if (!wheelPace.running) {
                    wheelPace.press()                         // the first notch moves at once
                    wheelPace.interval = (root.walking || root.walkIsOurs) ? Math.max(60, LiveOutputService.readingStepMs()) : 260
                    wheelPace.start()
                }
            }
            function press() {
                if (wheelPace.queued === 0 || !lineWheel.enabled) {
                    wheelPace.queued = 0
                    wheelPace.stop()
                    return
                }
                const direction = wheelPace.queued > 0 ? 1 : -1
                wheelPace.queued -= direction
                if (root.walkIsOurs)
                    LiveOutputService.lineStep(direction)   // (the passage on air: a line of it, as the tab's ‹ ›)
                else
                    root.frame.step(direction)              // (the tab's ‹ › press itself)
            }
            onTriggered: wheelPace.press()
        }

        // ---- WHERE YOU ARE IN THE PASSAGE (Scroll mode) -------------------------------------------------------------
        // A slim bar down the right edge: the thumb is the part of the passage this page shows. Click or drag it and
        // the PAGE goes there (its own scroll — see canBrowse), or, for the passage on air, the walk does.
        // Until the page has scrolled by itself the thumb shows where the walk is (LiveOutputService.readingProgress).
        Item {
            id: progressBar
            objectName: "selfTestCenterPreviewProgress"
            // The page's own scroll when it has started (what the bar moves); else where the walk is, for looking at.
            readonly property real at: root.browsing ? designPreview.browseAt : walkProgress.at
            readonly property real view: root.browsing ? designPreview.browseView : walkProgress.view
            readonly property real lines: root.browsing ? designPreview.browseLines : walkProgress.lines
            readonly property var walkProgress: {
                Deps.on(LiveOutputService.readingAbsoluteLine)
                Deps.on(LiveOutputService.readingStageSerial)
                const p = root.walking ? LiveOutputService.readingProgress() : ({})
                return { at: Number(p.at ?? 0), view: Number(p.view ?? 0), lines: Number(p.lines ?? 0) }
            }
            readonly property bool shown: (root.browsing || root.walking) && progressBar.lines > 1
            property bool dragging: false

            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.rightMargin: 6
            anchors.topMargin: 44        // (below the page's Close)
            anchors.bottomMargin: 12
            width: 8
            visible: progressBar.shown
            opacity: barHover.hovered || barPress.pressed ? 1 : 0.55
            Behavior on opacity { NumberAnimation { duration: 140 } }

            readonly property real thumbH: Math.max(24, height * Math.max(progressBar.view, 0.04))
            function thumbYFor(fraction) {
                // `at` is the top of the screen's part: the bottom of the track is reached at 1 - view.
                const span = Math.max(1e-6, 1 - progressBar.view)
                return Math.max(0, Math.min(height - thumbH, (height - thumbH) * fraction / span))
            }
            function fractionAt(y) {
                const span = Math.max(1e-6, 1 - progressBar.view)
                return Math.max(0, Math.min(1, (y - thumbH / 2) / Math.max(1, height - thumbH) * span))
            }

            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Theme.surface
                opacity: 0.85
            }
            Rectangle {            // the thumb: the part of the passage this page shows now
                width: parent.width
                height: progressBar.thumbH
                y: progressBar.thumbYFor(progressBar.at)
                radius: width / 2
                color: barHover.hovered || barPress.pressed ? Theme.accent : "#3a3f4d"
                // (not while the pointer holds it: it must be under the pointer, not trailing it)
                Behavior on y { enabled: !progressBar.dragging; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            }

            PositionHoverArea {
                id: barHover
                anchors.fill: barPress
                showCursor: true
                clickEnabled: false
            }
            MouseArea {
                id: barPress
                // (not while pointing: a press meant for the last word of a line landed here and sent the passage off)
                enabled: !root.pointing
                // (a grab strip wider than the bar itself)
                anchors.fill: parent
                anchors.leftMargin: -8
                anchors.rightMargin: -6
                // THE PAGE FOLLOWS THE POINTER WHILE IT IS DRAGGED: the top of the view goes to the place under it, at
                // once (the page's own scroll — nothing is staged and no tile or output moves).
                onPressed: (mouse) => { progressBar.dragging = true; progressBar.seek(mouse.y) }
                onPositionChanged: (mouse) => { if (pressed) progressBar.seek(mouse.y) }
                onReleased: progressBar.dragging = false
                onCanceled: progressBar.dragging = false
            }
            // THE PASSAGE ON AIR: the bar moves the walk itself, the tiles and outputs with it. There is no jump in the
            // walk, so ‹ › presses (one glide apart, as the wheel's) go the way the pointer is until the walk's place
            // reaches it; a drag only changes where they are heading.
            property real walkTarget: -1
            Timer {
                id: barWalk
                repeat: true
                interval: Math.max(60, LiveOutputService.readingStepMs())
                onTriggered: {
                    const p = LiveOutputService.readingProgress()
                    const at = Number(p.at ?? -1)
                    const lines = Number(p.lines ?? 0)
                    if (!root.walkIsOurs || progressBar.walkTarget < 0 || at < 0 || lines < 1) {
                        barWalk.stop()
                        return
                    }
                    // (within one line of the target: arrived)
                    const gap = progressBar.walkTarget - at
                    if (Math.abs(gap) * lines < 1) {
                        barWalk.stop()
                        return
                    }
                    progressBar.walkDirection = gap > 0 ? 1 : -1
                    if (!LiveOutputService.lineStep(progressBar.walkDirection))
                        barWalk.stop()
                }
            }
            // WHATEVER ELSE THE OPERATOR DOES ENDS THIS WALK: a press the other way (‹, the arrow keys), Stop or Go live,
            // or another pick. It used to press on to its target through all of them.
            property int walkDirection: 0
            readonly property string walkingFor: root.frame && root.frame.walkOwner !== undefined
                                                 ? String(root.frame.walkOwner) : ""
            onWalkingForChanged: barWalk.stop()
            Connections {
                target: LiveOutputService
                function onLiveChanged() { barWalk.stop() }
                function onLineStepChanged() {
                    if (LiveOutputService.lineStepDirection === -progressBar.walkDirection)
                        barWalk.stop()
                }
            }
            function seek(y) {
                root.autoScrolling = false
                if (root.walkIsOurs) {
                    progressBar.walkTarget = progressBar.fractionAt(y)
                    if (!barWalk.running) {
                        barWalk.triggered()
                        barWalk.start()
                    }
                } else if (root.startBrowse()) {
                    designPreview.browseToFraction(progressBar.fractionAt(y))
                }
            }
        }

        // ---- THE MODE TAG: SLIDE OR SCROLL, AT A GLANCE ------------------------------------------------------------
        // Which mode the next pick (and the wheel, and ‹ ›) works in, top left of the page; lit in Scroll. A click
        // switches it — the pushing tab's own choice (frame.toggleMode), the same as its toolbar's mode button.
        Rectangle {
            id: modeTag
            objectName: "selfTestCenterPreviewMode"
            readonly property bool scroll: root.frame !== null && root.frame.scrollMode === true
            visible: !root.empty && root.frame !== null && root.frame.scrollMode !== undefined
            anchors.left: parent.left; anchors.top: parent.top
            anchors.leftMargin: 8; anchors.topMargin: 8
            width: modeRow.implicitWidth + 16; height: 26
            radius: height / 2
            color: modeTag.scroll ? Qt.alpha(Theme.accent, 0.85) : Qt.rgba(0, 0, 0, 0.62)
            border.width: 1
            border.color: modeTag.scroll ? Theme.accentLight : Theme.border
            opacity: tagHover.hovered || pageHover.hovered ? 1 : 0.8
            Behavior on opacity { NumberAnimation { duration: 120 } }
            Row {
                id: modeRow
                anchors.centerIn: parent
                spacing: 6
                IconGlyph {
                    anchors.verticalCenter: parent.verticalCenter
                    name: modeTag.scroll ? "textLines" : "slide"
                    color: Theme.controlInk
                    width: 12; height: 12
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modeTag.scroll ? qsTr("Scroll") : qsTr("Slide")
                    color: Theme.controlInk
                    font.family: Theme.fontFamily; font.pixelSize: 12; font.weight: Font.DemiBold
                }
            }
            PositionHoverArea {
                id: tagHover
                anchors.fill: parent
                showCursor: true
                onClicked: if (root.frame && typeof root.frame.toggleMode === "function") root.frame.toggleMode()
            }
            // The tab's ONE Slide/Scroll switch (the toolbar button beside ‹ › is gone): say so on hover.
            HoverDetail {
                anchors.fill: parent
                title: modeTag.scroll ? qsTr("Scroll mode") : qsTr("Slide mode")
                detail: modeTag.scroll
                        ? qsTr("The arrows scroll the passage. Click to switch to slides.")
                        : qsTr("The arrows change slides. Click to scroll the passage instead.")
            }
        }

        // ---- THE AUTO SCROLL BUTTON, beside the mode tag (Scroll mode) -------------------------------------------------
        Rectangle {
            id: autoTag
            objectName: "selfTestCenterPreviewAutoScroll"
            visible: root.canAutoScroll
            anchors.left: modeTag.visible ? modeTag.right : parent.left; anchors.top: parent.top
            anchors.leftMargin: 8; anchors.topMargin: 8
            width: autoLabel.implicitWidth + 20; height: 26
            radius: height / 2
            color: root.autoScrolling ? Qt.alpha(Theme.accent, 0.85) : Qt.rgba(0, 0, 0, 0.62)
            border.width: 1
            border.color: root.autoScrolling ? Theme.accentLight : Theme.border
            opacity: root.autoScrolling || autoHover.hovered || pageHover.hovered ? 1 : 0.8
            Behavior on opacity { NumberAnimation { duration: 120 } }
            Text {
                id: autoLabel
                anchors.centerIn: parent
                text: !root.autoScrolling ? qsTr("Auto scroll")
                      : (root.onAirNow && root.walkIsOurs) ? qsTr("Auto scroll on") : qsTr("Auto scroll on · preview only")
                color: Theme.controlInk
                font.family: Theme.fontFamily; font.pixelSize: 12; font.weight: Font.DemiBold
            }
            PositionHoverArea {
                id: autoHover
                anchors.fill: parent
                showCursor: true
                onClicked: root.autoScrolling = !root.autoScrolling
            }
            HoverDetail {
                anchors.fill: parent
                title: qsTr("Auto scroll")
                detail: root.autoScrolling
                        ? qsTr("Scrolling by itself. Click to stop.")
                        : qsTr("Scrolls the passage by itself. Set the speed in the options on the right.")
            }
        }

        // ---- THE POINTER BUTTON, beside them --------------------------------------------------------------------------
        Rectangle {
            id: pointerTag
            objectName: "selfTestCenterPreviewPointer"
            visible: root.canPoint
            anchors.left: autoTag.visible ? autoTag.right : modeTag.visible ? modeTag.right : parent.left
            anchors.top: parent.top
            anchors.leftMargin: 8; anchors.topMargin: 8
            width: pointerLabel.implicitWidth + 20; height: 26
            radius: height / 2
            color: root.pointing ? Qt.alpha(root.markColor, 0.95) : Qt.rgba(0, 0, 0, 0.62)
            border.width: 1
            border.color: root.pointing ? Qt.lighter(root.markColor, 1.3) : Theme.border
            opacity: root.pointing || pointerHover.hovered || pageHover.hovered ? 1 : 0.8
            Behavior on opacity { NumberAnimation { duration: 120 } }
            Text {
                id: pointerLabel
                anchors.centerIn: parent
                text: !root.pointing ? qsTr("Pointer")
                      : root.pointsOut ? qsTr("Pointer on") : qsTr("Pointer on · preview only")
                color: root.pointing ? "#1b1500" : Theme.controlInk
                font.family: Theme.fontFamily; font.pixelSize: 12; font.weight: Font.DemiBold
            }
            PositionHoverArea {
                id: pointerHover
                anchors.fill: parent
                showCursor: true
                onClicked: root.pointing = !root.pointing
            }
            HoverDetail {
                anchors.fill: parent
                title: qsTr("Pointer")
                detail: root.pointing
                        ? qsTr("Double-click a word to highlight it, or drag across several. Double-click a highlight to remove it.")
                        : qsTr("Double-click a word to highlight it. Turn this on to drag across several words.")
            }
        }

        // ---- ITS COLOUR, while the Pointer is on (the same choice as Settings · General) ------------------------------
        Rectangle {
            id: pointerSwatches
            objectName: "selfTestCenterPreviewPointerColors"
            visible: pointerTag.visible && root.pointing
            anchors.left: pointerTag.right; anchors.verticalCenter: pointerTag.verticalCenter
            anchors.leftMargin: 8
            width: swatchRow.implicitWidth + 12; height: 26
            radius: height / 2
            color: Qt.rgba(0, 0, 0, 0.62)
            border.width: 1
            border.color: Theme.border
            Row {
                id: swatchRow
                anchors.centerIn: parent
                spacing: 4
                Repeater {
                    model: SettingsService.definitions["appearance.pointerColor"].choices
                    delegate: Item {
                        id: pointerSwatch
                        required property var modelData
                        readonly property bool selected: SettingsService.values["appearance.pointerColor"]
                                                         === pointerSwatch.modelData.value
                        width: 18; height: 18
                        Rectangle {
                            anchors.fill: parent
                            radius: width / 2
                            color: "transparent"
                            border.width: pointerSwatch.selected ? 2 : 0
                            border.color: Theme.controlInk
                        }
                        Rectangle {
                            anchors.centerIn: parent
                            width: 12; height: 12
                            radius: width / 2
                            color: pointerSwatch.modelData.color
                        }
                        PositionHoverArea {
                            anchors.fill: parent
                            showCursor: true
                            onClicked: SettingsService.setValue("appearance.pointerColor", pointerSwatch.modelData.value)
                        }
                    }
                }
            }
        }

        // Hover comes from the shared PositionHoverArea (the app's own pointer tracking), so the Close appears the
        // same way the reference pane's own controls do — only while the pointer is on the page.
        PositionHoverArea {
            id: pageHover
            anchors.fill: parent
            showCursor: false
            clickEnabled: false        // the press belongs to the Close below
        }

        Item {
            id: closeButton
            objectName: "selfTestCenterPreviewPageClose"
            anchors.right: parent.right; anchors.top: parent.top
            anchors.rightMargin: 8; anchors.topMargin: 8
            width: 28; height: 28
            opacity: pageHover.hovered ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 120 } }

            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Qt.rgba(0, 0, 0, 0.62)
                border.width: 1
                border.color: Theme.border
            }
            IconGlyph {
                anchors.centerIn: parent
                name: "close"
                color: Theme.controlInk
                width: 11; height: 11
            }
            PositionHoverArea {
                anchors.fill: parent
                onClicked: root.closeRequested()
            }
        }

        Text {
            visible: root.empty
            anchors.centerIn: parent
            text: (root.frame && root.frame.emptyText !== undefined) ? String(root.frame.emptyText)
                                                                  : root.emptyText
            color: Theme.textMuted
            font.family: Theme.fontFamily; font.pixelSize: 16
        }
    }
}
