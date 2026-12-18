import QtQuick
import VGRPresenterUI

Rectangle {
    id: root

    // OutputListModel roles
    required property string name
    required property string badge
    required property string styleId
    required property bool active
    required property bool isEnabled
    required property var model
    // THE MEDIA-ON-AIR GATE AND THE OVERLAY GATE, FROM THEIR ONE HOME (OutputGateState). They are asked
    // BY NAME (see LiveMediaSurface), never by row index: the tile's model index and the board's row were
    // not the same key in every model, and an index-keyed gate answered about someone else's row — that
    // is how a connected output could sit black. This tile and the output window used to each carry the
    // rule, and the copies drifted (see the component's header).
    OutputGateState {
        id: gate
        outputName: String(root.name)
        outputEnabled: root.isEnabled
        blacked: root.blacked
        inputTaken: root.inputTaken
        onDynamicOnChanged: Qt.callLater(root.refreshOnAirSlide)
    }
    // THE ONE ANSWER TO "HOW LOUD IS THIS OUTPUT" — see OutputLevelSource; the two strips only read it.
    OutputLevelSource {
        id: levelSrc
        outputName: String(root.name)
        outputEnabled: root.isEnabled
        mediaGateOpen: root.mediaGateOpen
        inputTaken: root.inputTaken
    }
    readonly property var levelSource: levelSrc
    readonly property bool mediaGateOpen: gate.mediaOpen
    readonly property bool overlaysOn: gate.overlaysOn

    readonly property string ownBuffer: (root.model !== null && root.model !== undefined)
                                        ? String(root.model.frameBuffer ?? "") : ""
    readonly property bool hasFrame: LiveOutputService.frameRev > 0
                                     && (LiveOutputService.live || root.mediaOnAir)
    readonly property url frameSource: {
        if (!hasFrame)
            return ""
        return (LiveOutputService.live && ownBuffer !== "")
            ? "image://livepreview/" + ownBuffer + "?v=" + LiveOutputService.frameRev
            : "image://livepreview/__live_preview__?v=" + LiveOutputService.frameRev
    }

    // ---- THE ONE COMPOSITION THIS TILE DRAWS FROM --------------------------
    property var onAirSlide: ({})
    property bool onAirSlideBusy: false
    property bool onAirSlidePending: false
    // THE WALL'S TILES TAKE TURNS. One pick reached every tile in the same event-loop turn, and each laid its preview
    // out again (4-190 ms apiece, the first time a size is seen): four of them back to back froze the interface for a
    // second or two while stressed. A tile with a slot above 0 (MonitorWall sets it from the tile's place on the wall)
    // now waits slot * staggerStepMs and then reads the LATEST state, so the interface answers between tiles and a burst
    // of events still costs one refresh. Slot 0 and a tile that has not composed yet (it would show nothing) go at once.
    property int staggerSlot: 0
    readonly property int staggerStepMs: 45
    Timer {
        id: staggerTimer
        repeat: false
        interval: root.staggerSlot * root.staggerStepMs
        onTriggered: root.refreshOnAirSlideNow()
    }
    function refreshOnAirSlide() {
        if (!root.isEnabled)
            return
        if (root.staggerSlot > 0 && root.slideMemo.key !== "") {
            if (!staggerTimer.running)
                staggerTimer.start()
            return
        }
        root.refreshOnAirSlideNow()
    }
    function refreshOnAirSlideNow() {
        // AN OUTPUT THAT IS OFF IS PAUSED: its tile is off the wall and composes nothing (onIsEnabledChanged
        // catches it up the moment it is switched back on).
        if (!root.isEnabled)
            return
        if (root.onAirSlideBusy) {
            root.onAirSlidePending = true
            return
        }
        root.onAirSlideBusy = true
        const t0 = EngineBridge.perfProbe ? EngineBridge.perfNow() : 0
        do {
            root.onAirSlidePending = false
            root.refreshOnAirSlideOnce()
        } while (root.onAirSlidePending)
        root.onAirSlideBusy = false
        if (EngineBridge.perfProbe)
            EngineBridge.perfNote("OutputMonitorTile.refreshOnAirSlide[" + root.styleId + "]", EngineBridge.perfNow() - t0)
    }
    function refreshOnAirSlideOnce() {
        // The key first, and only from scalars: a hit must not touch the slide (reading it
        // converts the whole passage into JS, once per handler, on the thread that draws).
        // That is several handlers per pick — the tile's own Connections alone has seven.
        const walking = LiveOutputService.stagedHasFlow || LiveOutputService.onAirHasFlow
        const key = walking
            ? "walk|" + root.styleId + "|" + root.stylePulse + "|rev:"
              + LiveOutputService.stagedRev
              + "|" + LiveOutputService.readingSetName + "|" + LiveOutputService.readingStageSerial
              + "|" + LiveOutputService.readingPage
              + "|" + LiveOutputService.live
              + "|" + LiveOutputService.mediaOnAir + "|" + LiveOutputService.mediaRev
              + "|" + LiveOutputService.inputLabel
            // NOT a walk: a picture that has no flow used to have NO key, so each of the tile's seven handlers
            // recomposed the whole slide for one event (about 500 recomposes in two minutes of stepping, ~10% of
            // the interface thread). What the composition depends on is scalars too: what is staged, what is on air
            // (its own revision), live, the media and the taken input.
            : "slide|" + root.styleId + "|" + root.stylePulse + "|" + LiveOutputService.stagedRev
              + "|" + LiveOutputService.onAirRev + "|" + LiveOutputService.live
              + "|" + LiveOutputService.mediaOnAir + "|" + LiveOutputService.mediaRev
              + "|" + LiveOutputService.inputLabel + "|" + LiveOutputService.readingStageSerial
        // WHILE THE ENGINE'S FRAME DRAWS THIS TILE (frameDrawsTile) the composition's FACTS are all it needs: the blocks carry the
        // passage and are never laid out here, so they are not converted either. Anything not live still wants the blocks.
        const factsOnly = root.wantsFactsOnly
        const memo = root.slideMemo
        if (key !== "" && key === memo.key && factsOnly === memo.factsOnly) {
            const held = gate.admit(memo.value)
            if (root.onAirSlide !== held)
                root.onAirSlide = held
            return
        }
        // A WALKING PICTURE IS COMPOSED ONCE PER STYLE, FOR EVERY SURFACE OF IT (see composedForStyle): the key is
        // the picture's scalars alone — the style id is the cache's own, and the style roster invalidates it.
        if (EngineBridge.perfProbe) {
            // WHICH PART OF THE KEY MOVED (walk|style|pulse|rev|set|serial|page|live|mediaOnAir|mediaRev|input).
            const now = key.split("|"), was = String(memo.key).split("|")
            for (let i = 0; i < now.length; ++i)
                if (now[i] !== was[i])
                    EngineBridge.perfNote("tile.keyfield" + i + " " + ["walk", "style", "pulse", "rev", "set", "serial", "page", "live", "mediaOnAir", "mediaRev", "input"][i], 0)
        }
        const tCompose = EngineBridge.perfProbe ? EngineBridge.perfNow() : 0
        // A plain slide too: every tile (and output window) of one style shares ONE composition of the picture — the
        // tiles used to compose it once each, the interface thread's top cost on air with several outputs.
        const pictureKey = walking
            ? key.slice(("walk|" + root.styleId + "|" + root.stylePulse + "|").length)
            : key.slice(("slide|" + root.styleId + "|" + root.stylePulse + "|").length)
        let composed = factsOnly
            ? LiveOutputService.composedFactsForStyle(root.styleId, pictureKey)
            : LiveOutputService.composedForStyle(root.styleId, pictureKey)
        if (EngineBridge.perfProbe)
            EngineBridge.perfNote("tile.composedForStyle[" + root.styleId + "]", EngineBridge.perfNow() - tCompose)
        const tAssign = EngineBridge.perfProbe ? EngineBridge.perfNow() : 0
        memo.key = key
        memo.value = composed
        memo.factsOnly = factsOnly
        // Same composition (identity) = nothing to announce: a write of the same object still ran onOnAirSlideChanged
        // (the backdrop plan, the marked-block clones, then DesignPreview laying the slide out again) for no change.
        const admitted = gate.admit(composed)
        if (root.onAirSlide !== admitted)
            root.onAirSlide = admitted
        if (EngineBridge.perfProbe)
            EngineBridge.perfNote("tile.assignOnAirSlide[" + root.styleId + "]", EngineBridge.perfNow() - tAssign)
    }
    // A plain object mutated in place: its IDENTITY never changes, so writing it
    // cannot re-enter the binding above (a property write there would).
    readonly property var slideMemo: ({ key: "", value: {}, factsOnly: false })
    readonly property bool wantsFactsOnly: LiveOutputService.live && root.hasFrame && !root.mediaOnAir && !root.blacked
                                           && !root.drawsReading
    // A READING PASSAGE THAT SCROLLS IS DRAWN BY THE TILE ITSELF, as the centre page and the HDMI window draw it: the
    // engine's frames arrive 7-15 times a second on the software renderer, so a tile showing them moved in jumps, and
    // its highlight was the engine's drawing, not the page's. With a camera on the output the engine's frame stays.
    readonly property bool drawsReading: LiveOutputService.live && LiveOutputService.onAirReading
                                         && LiveOutputService.scrollMode && !root.inputTaken
    onStylePulseChanged: root.refreshOnAirSlide()
    onStyleIdChanged: root.refreshOnAirSlide()
    Connections {
        target: LiveOutputService
        function onMediaChanged() {
            // ONE LINE PER TAKE-STATE CHANGE (never per frame): what this tile decided to draw, so a black
            // tile is read from engine.log instead of guessed at.
            EngineBridge.log("info", "TilePicture",
                "tile=" + root.name + " onAir=" + LiveOutputService.mediaOnAir
                + " localOnAir=" + root.mediaOnAir + " video=" + LiveOutputService.mediaIsVideo
                + " live=" + LiveOutputService.live + " engineComposed=" + root.engineComposed
                + " slide=" + root.hasSlidePreview + " overlays=" + root.overlaysOn
                + " route=" + RoutingService.mediaRouteStateForName(String(root.name))
                + " styleImage=" + (root.onAirSlide.styleImagePainted === true))
            root.refreshOnAirSlide()
        }
        // mediaTick fires with every decoded frame and every position update. The composition depends on
        // WHAT is on air, not on which frame of it: recomposing the whole slide per frame, for every tile,
        // was ~0.4 s of interface-thread work per frame (the meters and animations froze with it).
        function onMediaTick() {
            const key = LiveOutputService.mediaOnAir + "|" + LiveOutputService.mediaIsAudio
                        + "|" + LiveOutputService.mediaName
            if (key === root.lastMediaKey)
                return
            root.lastMediaKey = key
            root.refreshOnAirSlide()
        }
        // inputChanged fires with EVERY video frame (the revision counter rides it). The slide's
        // composition depends on WHICH input is taken, not on its pixels: recomposing the whole
        // slide per video frame, for every tile, was GUI-thread work that stalled the picture.
        function onInputChanged() {
            const key = LiveOutputService.inputLabel + "|" + LiveOutputService.inputKind
                        + "|" + LiveOutputService.inputLive
            if (key === root.lastInputKey)
                return
            root.lastInputKey = key
            root.refreshOnAirSlide()
        }
        function onReadingPageChanged() { root.refreshOnAirSlide() }
        function onStagedChanged() { root.refreshOnAirSlide() }
        function onOnAirChanged() { root.refreshOnAirSlide() }
        function onLiveChanged() { root.refreshOnAirSlide() }
    }
    // The first engine frame (or its loss) moves what the tile draws from: composition or frame.
    onHasFrameChanged: root.refreshOnAirSlide()
    onMediaOnAirChanged: root.refreshOnAirSlide()
    onDrawsReadingChanged: root.refreshOnAirSlide()
    property string lastInputKey: ""
    property string lastMediaKey: ""
    Component.onCompleted: root.refreshOnAirSlide()
    readonly property bool hasSlidePreview: onAirSlide.valid === true
                                            && ((onAirSlide.blocks && onAirSlide.blocks.length > 0)
                                                || (onAirSlide.factsOnly === true && onAirSlide.blockCount > 0))
    readonly property int readingDrawnLines: contentPreview.readingDrawnLines
    readonly property int readingExpectedLines: contentPreview.readingExpectedLines
    readonly property string readingDrawnAt: String(root.objectName) + "@"
                                            + Number(contentPreview.readingDrawnBoxW).toFixed(0)
                                            + "x" + Number(contentPreview.readingDrawnBoxH).toFixed(0)

    // ---- What the feed does NOT bury: the backdrop pass ------------------
    readonly property var backdropMemo: ({ key: "", value: [], src: null })
    property var backdropIndexes: []
    function refreshBackdropIndexes() {
        const bs = root.onAirSlide && root.onAirSlide.blocks ? root.onAirSlide.blocks : []
        if (bs.length === 0 || typeof EngineBridge === "undefined") {
            if (root.backdropIndexes.length !== 0)
                root.backdropIndexes = []
            return
        }
        if (root.backdropMemo.src === bs)
            return   // the very array already planned: its geometry cannot have changed
        root.backdropMemo.src = bs
        // The plan reads ONE thing of a block — its meta's underVideo flag (SceneBuilder::PlanBlockLayers) — so that is
        // all the key holds and all the engine is handed. Handing it the blocks whole converted every passage's text
        // (and every font field) across the QML/C++ boundary for each composition: ~6 ms per tile per press.
        let key = ""
        for (let i = 0; i < bs.length; ++i)
            key += String(bs[i].meta ? bs[i].meta.underVideo : "") + ";"
        const memo = root.backdropMemo
        if (key === memo.key) {
            if (root.backdropIndexes !== memo.value)
                root.backdropIndexes = memo.value
            return
        }
        const plan = EngineBridge.backdropBlockIndexes(bs.map((b) => ({ meta: b.meta })))
        memo.key = key
        memo.value = plan
        root.backdropIndexes = plan
    }
    onOnAirSlideChanged: {
        const t0 = EngineBridge.perfProbe ? EngineBridge.perfNow() : 0
        root.refreshBackdropIndexes()
        root.refreshMarkedBlocks()
        if (EngineBridge.perfProbe)
            EngineBridge.perfNote("tile.onAirSlideChanged", EngineBridge.perfNow() - t0)
    }
    property var markedBlocks: []
    // What markedBlocks was last built from (identity): the same blocks under the same plan give the same answer, and a
    // NEW array of cloned blocks makes DesignPreview lay the whole slide out again.
    readonly property var markedMemo: ({ blocks: null, under: null })
    function refreshMarkedBlocks() {
        const bs = root.onAirSlide && root.onAirSlide.blocks ? root.onAirSlide.blocks : []
        const under = root.backdropIndexes
        const mm = root.markedMemo
        if (mm.blocks === bs && mm.under === under)
            return
        mm.blocks = bs
        mm.under = under
        if (under.length === 0) {
            if (root.markedBlocks !== bs)
                root.markedBlocks = bs
            return
        }
        const out = []
        for (let i = 0; i < bs.length; ++i) {
            const b = bs[i]
            out.push(under.indexOf(i) >= 0 ? Object.assign({}, b, { underVideo: true }) : b)
        }
        root.markedBlocks = out
    }
    readonly property var backdropBlocks: root.markedBlocks.filter(b => b.underVideo === true)

    // ---- Taken input layer (the Media pane's click-to-preview) ----------
    readonly property bool blacked: LiveOutputService.blackedOut
    // A camera / screen put on air shows here only when it is wired to this output (see videoInputAllowed).
    readonly property bool inputAllowed: {
        Deps.on(OutputListModel.videoGateRevision)
        return OutputListModel.videoInputAllowedForName(String(root.name), LiveOutputService.inputLabel)
    }
    readonly property bool inputTaken: !root.blacked && LiveOutputService.inputLabel !== "" && root.inputAllowed
    // While live and a CAMERA is taken, the ENGINE has already composed this output's picture (the video
    // AND its slide: exactly what NDI sends). The tile shows that frame, loaded off the interface thread,
    // instead of decoding the camera's JPEG here for every frame and drawing the slide over it a second
    // time — that per-frame work on the interface thread is what made the audio meters stutter. A MEDIA
    // FILE is never taken from the engine's preview feed: the shared LiveMediaSurface draws the file's
    // own frames (straight from the one player) and the slide composes over it here, before and after
    // GO LIVE alike, so the tile keeps up with the file instead of the output's preview feed.
    readonly property bool engineComposed: !root.blacked && LiveOutputService.live && root.hasFrame
                                           && root.inputTaken
    readonly property url inputSource: inputTaken && !engineComposed
        ? "image://videopreview/" + encodeURIComponent(LiveOutputService.inputLabel)
          + "?n=" + LiveOutputService.inputRev : ""

    // ---- Media-on-air STATE (the Media pane's take-to-program) -----------
    // GATED, not merely "is a file playing": a tile whose output has its Media layer off draws no file,
    // shows no name pill and meters nothing — the take's notice is the whole story of that tile.
    readonly property bool mediaOnAir: gate.mediaOnAir

    property int stylePulse: 0
    Connections {
        target: OutputListModel
        function onActiveStyleChanged() { LiveOutputService.invalidateComposed(); root.stylePulse++ }
    }

    function familyLabel(type) {
        if (type === "media") return qsTr("Media")
        if (type === "scripture") return qsTr("Scripture")
        if (type === "table") return qsTr("Table")
        if (type === "shows" || type === "") return qsTr("Shows")
        return qsTr("content")
    }

    readonly property string effectiveFit: root.onAirSlide.mediaFit || "contain"
    readonly property int effectiveFillMode: effectiveFit === "cover" ? Image.PreserveAspectCrop
                                            : effectiveFit === "fill" ? Image.Stretch
                                                                      : Image.PreserveAspectFit

    readonly property bool framePriority: root.hasFrame
                                           && root.onAirSlide.framePriority === true

    // ---- THE OUTPUT'S OWN STYLE BACKGROUND AND THE EMPTY-STATE RULE (see EmptyFrameState) ----
    // The tile and the output window are the same frame at two sizes, so what a cleared frame is, and
    // what a frame that is not clear paints, has ONE home now: this tile and that window each used to
    // carry their own copy, and the copies drifted (the window asked only whether a file was on air in
    // the app, and both asked the engine's buffer whether a frame EXISTED rather than what it held —
    // GO LIVE then turned a cleared frame from checkers into a black rectangle).
    EmptyFrameState {
        id: frameState
        enabled: root.isEnabled
        blacked: root.blacked
        styleId: root.styleId
        slide: root.onAirSlide
        hasSlidePreview: root.hasSlidePreview
        mediaOnAir: root.mediaOnAir
        inputTaken: root.inputTaken
        engineComposed: root.engineComposed
        hasFrame: root.hasFrame
    }
    // The style-background scenario reads these off the TILE (Main.qml's bsReport), so they stay as the
    // shared rule's answers — not a second copy of it.
    readonly property var styleBackground: frameState.styleBackground
    readonly property string styleBackgroundColor: frameState.styleBackgroundColor
    readonly property string styleBackgroundImage: frameState.styleBackgroundImage
    readonly property bool styleBackgroundPaints: frameState.styleBackgroundPaints
    Connections {
        target: StyleListModel
        function onRosterChanged() { LiveOutputService.invalidateComposed(); root.stylePulse++ }   // the slide composition re-reads with it
    }

    // WHAT AN EMPTY TILE PAINTS (see previewPane): switched off, cleared, a transparent style — or
    // nothing composed on a style that paints nothing. The rule itself lives in EmptyFrameState so this
    // tile and the output window cannot answer differently.
    readonly property bool frameClear: frameState.frameClear
    // WHILE LIVE, THE ENGINE'S OWN FRAME IS THE TILE. The engine already composes every output's picture (exactly what
    // NDI and the screen send), and the tile only has to show it: laying the slide out a second time here, per tile and
    // per style, on the interface thread, was the whole of the freezes in a stress run with a camera, a file and a
    // recording on air (with the tiles composing nothing the same run had no freeze at all, worst stall 0.6 s). The tile
    // still COMPOSES — the composition's facts (transparent, priority, colours) decide the empty states — it just does
    // not lay the blocks out while a frame is drawing them. Not for a FILE on air (the shared surface draws it and the
    // slide composes over it here, before and after GO LIVE alike), and not while the frame is clear.
    readonly property bool frameDrawsTile: LiveOutputService.live && root.hasFrame && !root.mediaOnAir
                                           && !root.blacked && !root.drawsReading
                                           // A TRANSPARENT OUTPUT TOO, once something is composed on it: its frame keeps its alpha, so
                                           // the checkerboard shows through. Laying its text out here was the last per-pick layout.
                                           && (!root.frameClear
                                               || (root.onAirSlide.frameTransparent === true && root.hasSlidePreview))

    // Set by a host that gives this tile more height than 16:9 (see MonitorWall's
    // solo page): the picture keeps its 16:9 frame and is LETTERBOXED inside the
    // tile — centred, with the tile's own ground above and below — so a taller
    // page never crops the frame to fill it.
    property bool fillHeight: false

    implicitWidth: 182
    implicitHeight: 2 + previewPane.height

    // ---- The L/R meter strips --------------------------------------------
    // Nearly square: the name plate above is a plain rectangle that meets this frame's top edge,
    // so a round corner here would notch the join.
    radius: 2
    // The frame's edge: a neutral hairline. The SELECTED output is marked on its name plate (the
    // button above), not on the picture.
    border.color: Theme.borderSubtle
    border.width: 1
    color: Theme.rowBg
    // Disabled screens dim everywhere — same model, same state.
    opacity: root.isEnabled ? 1 : 0.45
    Behavior on opacity { NumberAnimation { duration: 120 } }

    Rectangle {
        id: previewPane
        objectName: "selfTestTilePane"
        x: 1
        y: root.fillHeight ? 1 + Math.max(0, (root.height - 2 - height) / 2) : 1
        width: parent.width - 2
        // The frame is always 16:9; a taller tile places it in the middle and the
        // bars above and below are the tile's own background (letterbox, no crop).
        height: (root.width - 2) * 9 / 16
        clip: true
        radius: 1
        // THE TWO EMPTY STATES, drawn as themselves: transparent (checkerboard, see frameClear) or the
        // colour the output actually paints — the composition's when there is a slide, otherwise the
        // style's own background, and black when neither paints a colour (EmptyFrameState.frameColor).
        color: root.frameClear ? "transparent" : frameState.frameColor

        Checkerboard {
            objectName: "selfTestTileCheckers"
            anchors.fill: parent
            visible: root.frameClear
        }

        // The style's background IMAGE. With a slide the composition decides (it steps aside for
        // clearBackgroundOnText); with NO slide there is no composition to ask, so the roster's own
        // background image is the one this output paints — the same picture, not a black tile. A
        // SWITCHED-OFF output is the exception and stays in here: it sends nothing (see frameClear),
        // so its style's picture must not cover the checkerboard that says so.
        Image {
            objectName: "selfTestTileStyleImage"   // the layer the style-bg scenario reads
            anchors.fill: parent
            readonly property bool rosterImage: frameState.rosterStyleImage
            visible: frameState.styleImageVisible
            source: frameState.styleImageSource
            fillMode: Image.PreserveAspectCrop
        }

        DesignPreview {
            allowedVideoBuses: {
                Deps.on(OutputListModel.videoGateRevision)
                return OutputListModel.videoBusesForName(String(root.name))
            }
            objectName: "selfTestTileBackdropPreview"
            anchors.fill: parent
            // A CLEAR FRAME IS NOT "NOTHING TO SHOW" WHEN THERE IS A SLIDE. framePriority only says the
            // engine frame CAN stand in for the design; for a keyed output that frame is a transparent
            // stage (frameClear), so hiding both layers left the tile empty while the pick was on air —
            // the reported "go live clears the lower third". With content composed, the composition draws.
            visible: !root.blacked && root.hasSlidePreview
                     && (!root.framePriority || root.frameClear) && !root.engineComposed
            showCheckerboard: false
            background: "transparent"
            backgroundImage: ""
            blocks: (root.blacked || root.frameDrawsTile) ? [] : root.backdropBlocks
            paintOnly: true
        }

        // A taken camera/screen on the GPU (see LiveInputSurface): the same frames the HDMI window shows.
        LiveInputSurface {
            id: inputSurface
            objectName: "selfTestTileInputSurface"
            anchors.fill: parent
            active: root.inputTaken && !root.engineComposed
        }

        Image {
            id: inputImage
            objectName: "selfTestTileInputFeed"
            anchors.fill: parent
            visible: root.inputTaken && !root.engineComposed && !inputSurface.pathGpu
            source: inputSurface.pathGpu ? "" : root.inputSource
            fillMode: Image.PreserveAspectCrop
            cache: false   // every rev IS a new frame
            // gui-ok: the camera/NDI tap map the provider reads is interface-thread state (only while an input is taken)
            asynchronous: false
        }

        // THE MEDIA ON AIR — the one shared surface the output windows and the stage use too. A video
        // file's decoded frames reach this tile's VideoOutput on the GPU (no per-tile QImage per frame),
        // and a machine with no GPU falls back inside it. Shown before and after GO LIVE: the slide and
        // the overlays compose over it here, whichever path drew the frame.
        LiveMediaSurface {
            objectName: "selfTestTileMediaFrame"
            anchors.fill: parent
            outputName: String(root.name)  // the gate asks THIS output's route before drawing the file
            active: root.mediaOnAir && !LiveOutputService.mediaIsAudio
            fit: root.effectiveFit
        }

        // Warm-up placeholder while an input is taken but no frame has
        // decoded yet (the shared pane's camera ring art, inline).
        Item {
            anchors.centerIn: parent
            visible: root.inputTaken && !LiveOutputService.inputLive
            width: 48; height: 48

            Rectangle {
                anchors.centerIn: parent
                width: 34; height: 34; radius: 17
                color: "transparent"
                border.width: 2.4
                border.color: Theme.accent
            }
            Rectangle {
                anchors.centerIn: parent
                width: 10; height: 10; radius: 5
                color: Theme.accent
            }
        }

        OverlayLayer {
            underSlide: true
            blacked: root.blacked
            // the engine's frame already carries the overlays; the gate decides whether they belong
            visible: !root.engineComposed && root.overlaysOn
        }

        DesignPreview {
            allowedVideoBuses: {
                Deps.on(OutputListModel.videoGateRevision)
                return OutputListModel.videoBusesForName(String(root.name))
            }
            id: contentPreview
            objectName: "selfTestTileDesignPreview"
            anchors.fill: parent
            // (the same rule as the backdrop layer: a clear engine frame must not hide the composition)
            visible: !root.blacked && root.hasSlidePreview && !root.frameDrawsTile
                     && (!root.framePriority || root.frameClear) && !root.engineComposed
            // Only Scroll mode draws the passage flow. In Slide mode the selected
            // page stays intact even if an earlier scroll left flow data on it.
            animateLineSteps: LiveOutputService.scrollMode
            readingStyleId: root.styleId !== undefined && root.styleId !== null
                            ? String(root.styleId) : ""
            showBindPlaceholders: false
            showCheckerboard: false
            // THE SAME COVER AS THE COLOUR, one layer up: a style's background IMAGE painted here lands
            // ON TOP of the file (this layer is above LiveMediaSurface) and a dark one is exactly a black
            // tile that only the engine's frame could fill in — i.e. a picture that appeared on GO LIVE.
            // While the file is the picture the style background is drawn by the backdrop layer UNDER it.
            backgroundImage: (root.mediaOnAir || root.onAirSlide.frameTransparent === true)
                ? "" : (root.onAirSlide.styleImagePainted === true ? root.onAirSlide.styleImage : "")
            // (nothing to lay out while the engine's frame draws the tile: no delegates are made for a hidden preview)
            // A BLACKED TILE DRAWS NO SLIDE, so it lays none out: these layers are invisible then, and were still given the
            // passage, so every pick made under blackout laid it out again in every tile.
            blocks: (root.frameDrawsTile || root.blacked) ? [] : root.markedBlocks
            // MEDIA IS THE PICTURE. The file draws UNDER the slide's text (the backdrop layer above draws
            // the slide's background behind it), so while a file is on air this layer must not paint the
            // slide's own background back over it — an opaque one there is exactly a black tile with the
            // media's name pill and nothing else.
            background: (root.mediaOnAir || root.onAirSlide.frameTransparent === true)
                        ? "transparent" : (root.onAirSlide.background ?? "transparent")
        }

        LiveFrameImage {
            id: frameImage
            objectName: "selfTestTileFrame"
            anchors.fill: parent
            // THE SAME PICTURE BEFORE AND AFTER GO LIVE. The engine's frame may only replace the tile's own
            // composition for a TAKEN INPUT (engineComposed): a media file is drawn by LiveMediaSurface on
            // both sides of GO LIVE, so pressing it cannot swap the renderer under a file that is already
            // playing. The old `mediaOnAir && !live` term did exactly that swap — it let the engine frame
            // take the tile the moment the app went live, which is why GO LIVE changed the picture.
            // AND NEVER OVER A CLEARED FRAME, for the same reason: the engine's preview buffer exists for
            // every output from the moment the session goes live, and for one that composes nothing it is
            // an empty frame whose alpha the image path flattens — so GO LIVE turned this tile from the
            // transparency checkerboard into a black rectangle that said the opposite.
            visible: !root.blacked && root.hasFrame && (!root.frameClear || root.frameDrawsTile)
                     && (root.engineComposed
                         || ((root.framePriority || !root.hasSlidePreview || root.frameDrawsTile)
                             && !root.inputTaken
                             && !root.mediaOnAir))
            source: root.frameSource
            fillMode: Image.Stretch
            // Loaded off the interface thread and double buffered (LiveFrameImage); the provider hands back
            // the frame already scaled to this tile's size, so stretch keeps the mapping 1:1 with the pane.
        }

        OverlayLayer {
            blacked: root.blacked
            visible: !root.engineComposed && root.overlaysOn
        }

        // A touch of glass over the frame: a faint light along the top, a soft shade toward the
        // foot and a hairline edge, so the picture reads as a lit screen set in the card rather
        // than a flat rectangle. No input handling — everything under it stays clickable.
        Rectangle {
            anchors.fill: parent
            radius: previewPane.radius
            z: 40
            gradient: Gradient {
                GradientStop { position: 0.0;  color: "#16ffffff" }
                GradientStop { position: 0.22; color: "#00ffffff" }
                GradientStop { position: 0.72; color: "#00000000" }
                GradientStop { position: 1.0;  color: "#30000000" }
            }
        }
        Rectangle {
            anchors.fill: parent
            radius: previewPane.radius
            z: 41
            color: "transparent"
            border.width: 1
            border.color: "#14ffffff"
        }
        // (The LIVE pill was removed by request — the red border alone marks
        // the active output.)
    }

    // Switched back on: catch up with what is on air now (nothing was composed while it was off).
    onIsEnabledChanged: if (root.isEnabled) root.refreshOnAirSlide()

    // ---- Program-mix meter (FreeShow's own output-preview design) ---------
    component MeterBar: Item {
        id: bar
        required property int channelIndex
        y: previewPane.y + 7
        width: 3
        height: previewPane.height - 14
        visible: root.isEnabled

        // THE LEVEL COMES FROM THE ONE SHARED SOURCE (OutputLevelSource, held by the tile): every tile kind reads the same
        // rule, the strip only animates it.
        readonly property real rawLevel: root.levelSource.levels[bar.channelIndex === 0 ? 0 : 1]

        property real smoothed: 0
        property real peakValue: 0
        property real peakHeldAt: 0
        readonly property bool active: rawLevel > 0.01

        Timer {
            interval: 33
            // ONLY WHILE THERE IS SOMETHING TO ANIMATE: a silent bar at rest ran this 30x a second per tile
            // for nothing. It restarts the moment the level rises, and stops once the decay has settled.
            running: bar.visible && (bar.rawLevel > Db.floorLinear || bar.smoothed > 0 || bar.peakValue > 0)
            repeat: true
            onTriggered: {
                if (bar.rawLevel <= Db.floorLinear) {
                    bar.smoothed = 0
                    bar.peakValue = 0
                    bar.peakHeldAt = Date.now()
                    return
                }
                const target = bar.rawLevel
                bar.smoothed = target > bar.smoothed
                    ? target : bar.smoothed + (target - bar.smoothed) * 0.2

                const now = Date.now()
                if (bar.smoothed >= bar.peakValue) {
                    bar.peakValue = bar.smoothed
                    bar.peakHeldAt = now
                } else if (now - bar.peakHeldAt > 2000) {
                    bar.peakValue = Math.max(bar.smoothed, bar.peakValue - 0.02)
                }
            }
        }

        readonly property Gradient barGradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0.0; color: Theme.meterClip }
            GradientStop { position: 0.16; color: Theme.meterHot }
            GradientStop { position: 0.45; color: Theme.meterLoud }
            GradientStop { position: 1.0; color: Theme.meterQuiet }
        }

        // Ghost — the full range, always faintly visible.
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            opacity: 0.12
            gradient: bar.barGradient
        }

        Item {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: parent.height * Db.dbPct(bar.smoothed)
            clip: true

            Rectangle {
                width: parent.width
                height: bar.height
                anchors.bottom: parent.bottom
                radius: width / 2
                gradient: bar.barGradient
            }
        }

        // Peak-hold tick.
        Rectangle {
            visible: bar.peakValue > 0.01
            anchors.left: parent.left
            anchors.right: parent.right
            height: 2
            y: parent.height * (1 - Db.dbPct(bar.peakValue)) - 1
            color: Theme.controlInk
            opacity: 0.55
        }

        // Signal indicator — a thin on/off tick at the strip's foot, the
        // vertical form AudioMeter.svelte's own signal-dot takes.
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 2
            color: Theme.meterQuiet
            opacity: bar.active ? 1 : 0.15
            Behavior on opacity { NumberAnimation { duration: 100 } }
        }
    }

    MeterBar {
        channelIndex: 0
        anchors.left: previewPane.left
        anchors.leftMargin: 6
    }
    MeterBar {
        channelIndex: 1
        anchors.right: previewPane.right
        anchors.rightMargin: 6
    }

    Rectangle {
        anchors.top: previewPane.top
        anchors.topMargin: 4
        anchors.left: previewPane.left
        anchors.leftMargin: 4
        width: gateRow.width + 12
        height: gateRow.height + 6
        radius: 9
        color: "#b3101219"
        visible: root.onAirSlide.refusedByStyle === true

        Row {
            id: gateRow
            anchors.centerIn: parent
            spacing: 4

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 6; height: 6; radius: 3
                color: Theme.warning
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Style blocks %1").arg(root.familyLabel(root.onAirSlide.contentType))
                color: "#9aa0b5"
                font.family: Theme.fontFamily
                font.pixelSize: 10
            }
        }
    }

    // ---- A TAKE THIS OUTPUT IS NOT CONNECTED TO -------------------------------
    // The camera / screen on air belongs to a bus that is not wired here, so this tile stays empty. It says so, and
    // the button makes the connection (the same wire Settings · Routing draws).
    readonly property bool inputUnwired: root.isEnabled && !root.blacked
                                         && LiveOutputService.inputLabel !== "" && !root.inputAllowed
    function connectInput() {
        const label = LiveOutputService.inputLabel
        // Of the buses holding this source: one that is already in Media's list, then one on the Routing board.
        let busRow = -1
        let best = -1
        for (let b = 0; b < BusListModel.rowCount(); ++b) {
            const bus = BusListModel.getBus(b)
            const holds = (bus.routedVideoSources || []).some(
                (r) => String((VideoSourceListModel.getSource(r) || {}).sublabel || "") === label)
            const rank = (bus.inMedia === true ? 2 : 0) + (bus.onBoard === true ? 1 : 0)
            if (holds && rank > best) {
                best = rank
                busRow = b
            }
        }
        if (busRow < 0)
            return
        for (let o = 0; o < OutputListModel.rowCount(); ++o) {
            if (String(OutputListModel.getOutput(o).name) !== String(root.name))
                continue
            if (RoutingService.assignBus(o, "video", busRow))
                BusListModel.setBusOnBoard(busRow, true)   // the wire must be visible on the board to be undone there
            return
        }
    }

    Rectangle {
        anchors.fill: previewPane
        z: 40
        visible: root.inputUnwired && !root.hasSlidePreview && !root.mediaOnAir
        color: "#b3101219"

        Column {
            anchors.centerIn: parent
            width: parent.width - 16
            spacing: 6
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                text: qsTr("The live video isn't connected to this output")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: 10
            }
            AppButton {
                objectName: "selfTestTileConnect:" + root.name
                anchors.horizontalCenter: parent.horizontalCenter
                implicitHeight: 24
                horizontalPadding: 10
                fontSize: 11
                text: qsTr("Show it here")
                variant: "primary"
                onClicked: root.connectInput()
            }
        }
    }

    readonly property bool feedStalled: {
        Deps.on(LiveOutputService.feedHealthRev)
        return LiveOutputService.live && root.isEnabled
            && LiveOutputService.outputFeedStalled(root.name)
    }

    Rectangle {
        objectName: "selfTestTileStallChip"
        anchors.top: previewPane.top
        anchors.topMargin: 4
        anchors.left: previewPane.left
        anchors.leftMargin: 4
        width: stallRow.width + 12
        height: stallRow.height + 6
        radius: 9
        visible: root.feedStalled
        color: "#cc2b0d0d"

        Row {
            id: stallRow
            anchors.centerIn: parent
            spacing: 5

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 6; height: 6; radius: 3
                color: Theme.dangerLight
                SequentialAnimation on opacity {
                    running: root.feedStalled
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.25; duration: 700 }
                    NumberAnimation { to: 1.0; duration: 700 }
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("No live feed")
                color: Theme.dangerLight
                font.family: Theme.fontFamily
                font.pixelSize: 10
                font.weight: Font.DemiBold
                textFormat: Text.PlainText
            }
        }
    }

    // ---- THIS TILE'S OWN RUNTIME, AS A COLOUR ---------------------------------
    OutputRuntimeDot {
        anchors.fill: previewPane
        id: runtimeIndicator
        objectName: "selfTestTileRuntime"
        outputName: root.name
        outputEnabled: root.isEnabled
        showState: false
        showDot: false
        hoverPadding: 6
    }
    readonly property string runtimeState: runtimeIndicator.state
    readonly property color runtimeDot: runtimeIndicator.dotColor

    Rectangle {
        anchors.top: previewPane.top
        anchors.topMargin: 4
        anchors.right: previewPane.right
        anchors.rightMargin: 4
        width: markerRow.width + 12
        height: markerRow.height + 6
        radius: 9
        visible: root.inputTaken || root.mediaOnAir
        color: "#b3101219"

        Row {
            id: markerRow
            anchors.centerIn: parent
            spacing: 4

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 16; height: 16; radius: 8
                color: Theme.armedReadyBg
                visible: root.mediaOnAir
                IconGlyph {
                    anchors.centerIn: parent
                    name: "play"
                    color: Theme.armedReadyInk
                    fit: true
                    width: 8; height: 8
                }
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 6; height: 6; radius: 3
                color: Theme.accent
                visible: root.inputTaken
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, 110)
                elide: Text.ElideRight
                color: "#9aa0b5"
                font.family: Theme.fontFamily
                font.pixelSize: 10
                text: root.mediaOnAir ? LiveOutputService.mediaName : LiveOutputService.inputLabel
            }
        }
    }
}
