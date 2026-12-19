import QtQuick
import VGRPresenterUI

Item {
    id: root

    // Roster-change revision: rowCount() isn't notifyable from QML.
    property int _wallRev: 0
    // (a reset too: the roster reloading used to leave the wall on the old outputs)
    ModelWatch { model: OutputListModel; onTouched: root._wallRev++ }

    readonly property int frameRev: LiveOutputService.frameRev
    readonly property bool live: LiveOutputService.live
    readonly property bool inputTaken: LiveOutputService.inputLabel !== ""
    // Cheap on purpose: reading `stagedSlide` here converts the whole staged slide into JS
    // on every staged change, on the interface thread, just to look at one flag.
    readonly property bool staged: LiveOutputService.stagedValid
    readonly property bool hasRealOnAirContent: !!(LiveOutputService.onAirSlide.blocks
        && LiveOutputService.onAirSlide.blocks.length > 0)
    readonly property bool anythingOnAir: root.live || root.inputTaken || root.staged
        || LiveOutputService.mediaOnAir || LiveOutputService.activeOverlays.length > 0
        || LiveOutputService.canRestoreCleared

    readonly property real toolIconSize: 14
    // ...and one stroke weight, or a shipped 2-unit stroke reads heavier at
    // one size than the other even with equal boxes.
    readonly property real toolIconStroke: 1.6
    // Keep the wall's icon actions compact and consistent with its text rows.
    readonly property int actionButtonHeight: 26

    // External contract: hosts position content under the wall and drive
    // the page dots from these.
    readonly property alias pageCount: wall.pageCount
    readonly property alias currentPage: wall.currentPage
    property bool showClearControls: true
    readonly property bool scrollMode: LiveOutputService.scrollMode
    // Per-tab Scroll/Slide: each reading tab (scripture/table/shows) remembers its own choice in the DB
    // ("<tab>.scrollWalk" = "scroll"/"slide"). The wall adopts the choice for the tab the operator is looking
    // at (activePane); a non-reading pane keeps the last reading tab's choice; with no reading tab visited yet
    // it falls back to The Table. The global LiveOutputService.scrollMode is the single value the rest of the
    // app reads, so adoption is the bridge between per-tab storage and that global.
    property string activePane: ""
    property string keyTab: ""
    readonly property var readingPanes: ["scripture", "table", "shows"]
    // BACK ON A READING TAB, ITS OWN CHOICE AGAIN. Leaving The Table for a page that is not a reading tab (Functions,
    // say, to take a dynamic show) kept The Table as the last reading tab, so its key never changed — but the show's
    // slide had switched the wall to Slide (shows are Slide-only), and coming back found nothing to re-adopt: the
    // next pick went out in Slide although The Table was left in Scroll. Every return to a reading tab adopts.
    onActivePaneChanged: {
        if (root.readingPanes.indexOf(root.activePane) >= 0) {
            root.keyTab = root.activePane
            Qt.callLater(root.adoptMode)   // (after modeKey has followed)
        }
    }
    readonly property string modeTab: {
        if (root.readingPanes.indexOf(root.activePane) >= 0) return root.activePane
        if (root.keyTab !== "") return root.keyTab
        return "table"
    }
    readonly property string modeKey: root.modeTab + ".scrollWalk"
    // THE OPERATOR'S OWN CHOICE BEATS THE STORED ONE. The toggle below writes the live choice to the tab's key,
    // so a re-adoption of the SAME tab can only ever answer what the operator just picked — and it did not:
    // switching to Slide and then picking a verse (or pressing ‹ ›) flipped the app back to Scroll, because the
    // wall re-adopted a stored value for the tab it thought it was on. When the key is the one the operator's
    // choice was written to, the live mode is already that answer; adopting is skipped (and logged, so a real
    // tab change and a stray one are told apart in engine.log).
    property string modeChosenKey: ""
    // SHOWS ARE SLIDE-ONLY. A song's slides are its stanzas, laid out as written — they are never read as a
    // scrolling passage. On the Shows tab the wall is always in Slide mode and its Scroll button is off.
    readonly property bool scrollAllowed: root.modeTab !== "shows"
    function adoptMode() {
        if (!root.scrollAllowed) {
            if (LiveOutputService.scrollMode)
                LiveOutputService.scrollMode = false
            return
        }
        // A SHOW IS ON THE TILE: opening another tab changes nothing about it. The tab's own mode is put back by
        // its next pick (ReferencePane.adoptOwnScrollMode), which is when it takes over.
        if (LiveOutputService.showOnTile()) {
            root.modeChosenKey = ""
            return
        }
        const stored = String(SettingsService.values[root.modeKey] ?? "")
        const live = LiveOutputService.scrollMode ? "scroll" : "slide"
        // (kept only while the live mode IS that choice: a show's Slide-only take may have changed it since)
        if (root.modeChosenKey === root.modeKey && live === stored) {
            EngineBridge.log("info", "ReadScrollMode",
                             "adopt kept tab=" + root.modeTab + " stored=" + stored + " live=" + live)
            return
        }
        EngineBridge.log("info", "ReadScrollMode",
                         "adopt tab=" + root.modeTab + " key=" + root.modeKey
                         + " stored=" + stored + " live=" + live + " pane=" + root.activePane)
        // (the choice belonged to the tab it was made in: this tab has no choice of its own until it is adopted)
        root.modeChosenKey = ""
        if (stored === "scroll" || stored === "slide") {
            LiveOutputService.scrollMode = stored === "scroll"
        } else {
            // Never inherit another tab's mode: a tab with no saved choice defaults to Slide (off) and saves it.
            LiveOutputService.scrollMode = false
            SettingsService.setValue(root.modeKey, "slide")
        }
    }
    onModeKeyChanged: root.adoptMode()
    Component.onCompleted: root.adoptMode()
    // ONLY THE OPERATOR'S OWN PRESS IS SAVED as the tab's choice. The mode also changes for other reasons — a tab
    // adopting its stored choice, a show slide taken while another tab had Scroll on (shows are Slide-only) —
    // and saving those wrote them over the tab's own choice (a show slide switched The Table to Slide for good).
    property bool operatorToggling: false
    Connections {
        target: LiveOutputService
        function onScrollModeChanged() {
            if (!root.operatorToggling)
                return
            // (this key is the tab the choice was made in: a later adoption of the same tab answers it back)
            root.modeChosenKey = root.modeKey
            SettingsService.setValue(root.modeKey, LiveOutputService.scrollMode ? "scroll" : "slide")
        }
    }
    function goTo(page) {
        wall.goTo(page)
    }

    // NORMAL / ADVANCED. Normal shows one screen at a time, picked from a list under it: what a volunteer needs.
    // Advanced is every output's tile at once. Offered where the host asks (the main screen), and remembered.
    property bool modeSwitch: false
    property bool modeInSelfTest: false   // (self-tests photograph the grid: they get Advanced unless they ask)
    readonly property bool normalMode: root.modeSwitch
        && (typeof SelfTest === "undefined" || root.modeInSelfTest)
        && String(SettingsService.values["session.monitorMode"] ?? "normal") !== "advanced"
    readonly property int pickerHeight: 30

    function openScreenMenu(source) {
        screenMenu.model = wall.enabledRows.map(row => {
            const o = OutputListModel.getOutput(row)
            return { label: String(o.name), payload: row, accent: row === wall.shownRow,
                     trailing: o.isEnabled === true ? String(o.kind).toUpperCase() : qsTr("PAUSED") }
        })
        screenMenu.openAt(source, 0, source.height + 4, root.Window.contentItem)
    }
    function showScreen(row) {
        const o = OutputListModel.getOutput(row)
        SettingsService.setValue("session.monitorOutput", String(o.id))
        OutputListModel.setActive(row)   // (selected for the monitor controls, as clicking its tile does)
    }
    DropdownPanel {
        id: screenMenu
        objectName: "selfTestWallScreenMenu"
        visible: false
        matchAnchorWidth: true
        onItemPicked: (index, row) => { screenMenu.visible = false; root.showScreen(row) }
    }
    MenuCatcher {
        menu: screenMenu
        closesOnWheel: false
    }
    // PAUSE / PLAY: the output stops (or starts sending again) and its tile STAYS on the wall — greyed while paused.
    // Turning an output OFF, which takes its tile off the wall, is Settings · Routing's switch.
    function setOutputPaused(index, pause) {
        if (OutputListModel.setPaused(index, pause))
            return true
        EventBus.notify(qsTr("At least one output has to keep running."),
                        "warning", qsTr("Outputs"), "outputs.lastEnabled")
        return false
    }

    // ---- A TILE'S RIGHT-CLICK MENU ------------------------------------------
    // The quick actions for one output, from its picture or its name plate: pause / play, what its transport can do
    // (restart an NDI sender, drive a recording), its style, and the way into its settings.
    property int menuRow: -1

    function openTileMenu(source, x, y, row) {
        const o = OutputListModel.getOutput(row)
        if (!o || o.id === undefined)
            return
        root.menuRow = row
        tileMenu.model = root.tileMenuModel(o)
        tileMenu.openAt(source, x, y)
    }
    function tileMenuModel(o) {
        const kind = String(o.kind || "").toUpperCase()
        const paused = o.isEnabled !== true
        const items = [{ id: "pause", label: paused ? qsTr("Play output") : qsTr("Pause output"),
                         icon: paused ? "play" : "pause" }]
        // NORMAL / ADVANCED lives here: right-click any screen.
        if (root.modeSwitch)
            items.push({ id: "monitorMode", icon: "eye",
                         label: root.normalMode ? qsTr("Show all screens") : qsTr("Show only this screen") })
        if (kind === "NDI") {
            items.push({ id: "restartNdi", label: qsTr("Restart NDI"), icon: "cloudSync", disabled: paused })
        } else if (kind === "REC") {
            items.push({ divider: true })
            const node = "out:" + String(o.id)
            if (RecordingService.recording && RecordingService.recordingNode === node) {
                items.push(RecordingService.paused
                           ? { id: "recResume", label: qsTr("Resume recording"), icon: "play" }
                           : { id: "recPause", label: qsTr("Pause recording"), icon: "pause" })
                items.push({ id: "recStop", label: qsTr("Stop recording"), icon: "stop", color: Theme.dangerLight })
            } else if (RecordingService.recording) {
                // one recording at a time
                items.push({ id: "none", label: qsTr("Recording elsewhere"), icon: "playCircle", disabled: true })
            } else if (root.recordingPresetOf(o) === "") {
                items.push({ id: "outputSettings", label: qsTr("Pick a preset…"), icon: "playCircle" })
            } else {
                items.push({ id: "recStart", label: qsTr("Start recording"), icon: "playCircle", color: Theme.dangerLight })
            }
            items.push({ id: "recFolder", label: qsTr("Open folder"), icon: "folder" })
        } else if (kind === "STREAM") {
            items.push({ divider: true })
            const stream = StreamingService.streams["out:" + String(o.id)]
            if (stream !== undefined && stream.state !== "failed") {
                items.push({ id: "streamStop", label: qsTr("Stop streaming"), icon: "stop", color: Theme.dangerLight })
            } else if (root.streamPresetOf(o) === "") {
                items.push({ id: "outputSettings", label: qsTr("Pick a preset…"), icon: "activity" })
            } else {
                items.push({ id: "streamStart",
                             label: stream !== undefined ? qsTr("Try streaming again") : qsTr("Start streaming"),
                             icon: "activity", color: Theme.dangerLight })
                if (stream !== undefined)
                    items.push({ id: "streamStop", label: qsTr("Clear the failure"), icon: "stop" })
            }
        }
        items.push({ divider: true })
        const styleId = String(o.styleId || "")
        const styles = []
        for (let i = 0; i < StyleListModel.rowCount(); ++i) {
            const s = StyleListModel.getStyle(i)
            styles.push({ id: "style", arg: String(s.id), label: String(s.name), checked: String(s.id) === styleId })
        }
        items.push({ id: "editStyle", label: qsTr("Edit style"), icon: "edit",
                     disabled: StyleListModel.rowForId(styleId) < 0 })
        items.push({ id: "pickStyle", label: qsTr("Change style"), icon: "layers", children: styles })
        items.push({ divider: true })
        items.push({ id: "outputSettings", label: qsTr("Output settings"), icon: "settings" })
        items.push({ id: "routing", label: qsTr("Open routing"), icon: "link" })
        return items
    }
    // The preset a recording output records with ("" when it has none that can record).
    function recordingPresetOf(o) {
        const id = String(o.presetId || "")
        const kind = PresetListModel.kindOf(id)
        return kind === "recording" || kind === "audio" ? id : ""
    }
    // The preset a stream output streams with ("" when it has no streaming preset).
    function streamPresetOf(o) {
        const id = String(o.presetId || "")
        return PresetListModel.kindOf(id) === "streaming" ? id : ""
    }
    function openRecordingFolder(o) {
        const preset = root.recordingPresetOf(o)
        let folder = preset === "" ? "" : String(PresetListModel.configOf(preset).outputFolder || "").trim()
        if (folder === "")
            folder = PresetListModel.kindOf(preset) === "audio" ? RecordingService.defaultAudioFolder
                                                                : RecordingService.defaultFolder
        if (folder === "" || !Qt.openUrlExternally("file:///" + folder.replace(/\\/g, "/")))
            EventBus.notify(qsTr("That folder is not there yet — it is made when the first recording starts."),
                            "info", qsTr("Recording"), "recording.folder")
    }
    function tileAction(id, arg) {
        const row = root.menuRow
        const o = row < 0 ? null : OutputListModel.getOutput(row)
        if (!o || o.id === undefined)
            return
        if (id === "monitorMode") {
            const toAll = root.normalMode
            if (!toAll)
                root.showScreen(row)   // (the one that was right-clicked)
            SettingsService.setValue("session.monitorMode", toAll ? "advanced" : "normal")
        } else if (id === "pause") {
            root.setOutputPaused(row, o.isEnabled === true)
        } else if (id === "restartNdi") {
            LiveOutputService.restartNdiSender(String(o.name))
            EventBus.notify(qsTr("NDI restarted for “%1”.").arg(String(o.name)), "info", qsTr("Monitor"), "ui.monitor.ndi")
        } else if (id === "recStart") {
            RecordingService.startRecordingOn("out:" + String(o.id), PresetListModel.configOf(root.recordingPresetOf(o)))
        } else if (id === "recPause") {
            RecordingService.pauseRecording()
        } else if (id === "recResume") {
            RecordingService.resumeRecording()
        } else if (id === "recStop") {
            RecordingService.stopRecording()
        } else if (id === "recFolder") {
            root.openRecordingFolder(o)
        } else if (id === "streamStart") {
            StreamingService.start("out:" + String(o.id))
        } else if (id === "streamStop") {
            StreamingService.stop("out:" + String(o.id))
        } else if (id === "editStyle") {
            EventBus.publish("ui.navigate", { section: "styles", styleId: String(o.styleId) })
        } else if (id === "style") {
            OutputListModel.setStyle(row, String(arg))
        } else if (id === "outputSettings") {
            EventBus.publish("ui.navigate", { section: "routing", outputRow: row })
        } else if (id === "routing") {
            EventBus.publish("ui.navigate", { section: "routing" })
        }
    }

    SlideContextMenu {
        id: tileMenu
        objectName: "selfTestTileMenu"
        menuWidth: 280
        onChosen: (id, arg) => root.tileAction(id, arg)
    }

    // The wall's total height: the paged tiles, then (when shown) the transport toolbar. One expression, used by the declarative height AND the re-assertion at the
    // bottom of this file, so the two can never disagree.
    readonly property real belowWallY: wall.height + (wall.pageCount > 1 ? 22 : 8)
    readonly property real wallHeight: {
        if (!toolbar.visible)
            return wall.height + (wall.pageCount > 1 ? 12 : 0)
        return root.belowWallY + toolbar.height
    }
    height: root.wallHeight

    // ---- Paged tile wall -----------------------------------------------------
    Flickable {
        id: wall

        anchors.horizontalCenter: parent.horizontalCenter
        y: 0

        // ONLY THE OUTPUTS THAT ARE ON HAVE A TILE. An output switched OFF in Settings · Routing leaves the wall and
        // the rest close up; switched on, it comes back in its roster place. One PAUSED from its name plate (⏸ / ▶)
        // is not off: it stops sending but its tile stays, greyed on its last picture.
        readonly property var enabledRows: {
            Deps.on(root._wallRev)   // (a bare read is dropped when this compiles — Deps.qml)
            const rows = []
            const n = OutputListModel.rowCount()
            for (let i = 0; i < n; ++i) {
                const output = OutputListModel.getOutput(i)
                // A speaker output is sound on a device: it has no picture, so no tile.
                if (output && String(output.kind).toUpperCase() !== "SPEAKER"
                        && (output.isEnabled === true || output.isPaused === true))
                    rows.push(i)
            }
            return rows
        }
        // The one Normal mode shows: the operator's pick, else the selected output, else the first.
        readonly property int shownRow: {
            Deps.on(root._wallRev)
            if (!root.normalMode || enabledRows.length === 0)
                return -1
            const want = String(SettingsService.values["session.monitorOutput"] ?? "")
            let selected = -1
            for (const row of enabledRows) {
                const o = OutputListModel.getOutput(row)
                if (String(o.id) === want)
                    return row
                if (o.active === true)
                    selected = row
            }
            return selected >= 0 ? selected : enabledRows[0]
        }
        readonly property var shownRows: root.normalMode ? (shownRow >= 0 ? [shownRow] : []) : enabledRows
        readonly property int count: shownRows.length
        // Keep the same tile grid on every paged view; a sparse last page should
        // not enlarge its tiles or shorten the wall. An odd count therefore leaves
        // its last slot EMPTY — every tile keeps the width of its column.
        readonly property int perPage: count === 1 ? 1 : 4
        readonly property int pageCount: Math.max(1, Math.ceil(count / perPage))
        readonly property real pageW: root.width
        readonly property real columnGap: 0
        // A single-output wall uses one full-width preview. Multi-output walls
        // retain two columns, including on a sparse final page.
        function itemsOnPage(page) {
            return Math.max(0, Math.min(perPage, count - page * perPage))
        }
        // A tile's place on the wall: its position among the outputs that are on; -1 for one that is off.
        function enabledIndex(row) {
            return wall.shownRows.indexOf(row)
        }
        // A page that carries ONE output gives it the whole page: full width, and the
        // height of a four-tile page, so paging to a fifth output fills the wall
        // instead of leaving one small tile in the corner. Every other page is the
        // usual two-by-two grid.
        function isSoloPage(page) {
            return pageCount > 1 && itemsOnPage(page) === 1
        }
        function columnsForPage(page) {
            return (count === 1 || isSoloPage(page)) ? 1 : 2
        }
        function slotWidthForPage(page) {
            const columns = columnsForPage(page)
            return (pageW - (columns - 1) * columnGap) / columns
        }
        function slotXForPage(page, slot) {
            const tileWidth = slotWidthForPage(page)
            // A row's first tile always sits in the LEFT column — an odd tile out
            // starts the row rather than being centred between the two columns,
            // so every row reads down the same grid.
            const column = (slot % columnsForPage(page)) * (tileWidth + columnGap)
            return page * pageW + column
        }
        function rowsForPage(page) {
            // The grid is FIXED once the wall pages: two rows on every page, so a
            // sparse page neither shortens the wall nor moves its tiles — except a
            // solo page, whose one tile IS the whole page.
            if (pageCount > 1) return isSoloPage(page) ? 1 : 2
            return Math.max(1, Math.ceil(itemsOnPage(page) / columnsForPage(page)))
        }
        function slotYForPage(page, slot) {
            // Row/column from the slot number alone. An empty slot is simply left
            // empty: no tile is centred across the gap or grown to fill a row.
            return Math.floor(slot / columnsForPage(page)) * slotHeightForPage(page)
        }
        // Every tile wears a NAME CARD above its picture.
        // (in Normal mode the card is the screen picker, under the picture)
        readonly property int headerH: root.normalMode ? root.pickerHeight + 4 : 20
        // ONE ROW OF THE FOUR-TILE GRID, measured at half width. Every paged page is
        // two of these tall, so a solo page matches a full page's height exactly and
        // the wall does not change size as it pages.
        readonly property real gridRowH: headerH + 2 + ((pageW - columnGap) / 2 - 2) * 9 / 16
        function pageHeightForPage(page) {
            if (itemsOnPage(page) === 0) return 0
            // A wall with a single output is one full-width preview, whatever the
            // formula below would say about a half-width row.
            if (count === 1) return headerH + 2 + (pageW - 2) * 9 / 16
            return (pageCount > 1 ? 2 : Math.max(1, Math.ceil(count / 2))) * gridRowH
        }
        function slotHeightForPage(page) {
            // Rows split the page evenly, so a solo page's single row takes all of it.
            return pageHeightForPage(page) / rowsForPage(page)
        }
        width: root.width
        height: {
            let tallestPage = 0
            for (let page = 0; page < pageCount; ++page)
                tallestPage = Math.max(tallestPage, pageHeightForPage(page))
            return tallestPage
        }
        contentWidth: pageCount * pageW
        contentHeight: height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickDeceleration: 2000
        interactive: pageCount > 1

        // The page the wall has SETTLED on (what hosts read) ...
        property int currentPage: 0
        // ... and the page it is nearest to RIGHT NOW, which is what the dots show, so they follow a
        // drag and the snap animation instead of waiting for it to finish.
        readonly property int shownPage: Math.max(0, Math.min(pageCount - 1, Math.round(contentX / pageW)))
        function snapToPage() {
            const delta = contentX - currentPage * pageW
            let target = currentPage
            if (Math.abs(delta) > pageW * 0.16)
                target = currentPage + (delta > 0 ? 1 : -1)
            root.goTo(target)
        }
        onDragEnded: snapToPage()
        onFlickEnded: snapToPage()

        // The mouse wheel turns the page too (one page per notch, with a short cool-down so a fast
        // wheel does not skip several).
        WheelHandler {
            enabled: wall.pageCount > 1
            onWheel: (ev) => {
                if (wheelCool.running)
                    return
                const d = ev.angleDelta.y !== 0 ? ev.angleDelta.y : ev.angleDelta.x
                if (d === 0)
                    return
                root.goTo(wall.currentPage + (d < 0 ? 1 : -1))
                wheelCool.restart()
            }
        }
        Timer { id: wheelCool; interval: 280 }

        NumberAnimation {
            id: snapAnim
            target: wall
            property: "contentX"
            duration: 180
            easing.type: Easing.OutCubic
        }

        function goTo(page) {
            currentPage = Math.max(0, Math.min(pageCount - 1, page))
            snapAnim.to = currentPage * pageW
            snapAnim.restart()
        }
        // Keep the selected page aligned if its viewport changes size.
        onPageWChanged: {
            snapAnim.stop()
            contentX = currentPage * pageW
        }
        onPageCountChanged: root.goTo(Math.min(currentPage, pageCount - 1))

        Repeater {
            id: tileRepeater
            model: OutputListModel

            delegate: OutputMonitorTile {
                id: tileItem
                required property int index
                objectName: "selfTestMonitorTile" + index
                readonly property int displayIndex: wall.enabledIndex(index)
                visible: displayIndex >= 0
                readonly property int page: wall.count === 1 || displayIndex < 0 ? 0 : Math.floor(displayIndex / wall.perPage)
                readonly property int slot: wall.count === 1 || displayIndex < 0 ? 0 : displayIndex % wall.perPage
                readonly property real tileWidth: wall.slotWidthForPage(page)

                x: wall.slotXForPage(page, slot)
                y: wall.slotYForPage(page, slot) + (root.normalMode ? 0 : wall.headerH)
                width: tileWidth
                // A solo page's tile fills the page under its name strip; on the grid
                // this is exactly the tile's own 16:9 height.
                readonly property bool solo: wall.isSoloPage(page)
                height: wall.slotHeightForPage(page) - wall.headerH
                fillHeight: solo

                MouseArea {   // right-click anywhere on the picture (left clicks pass through)
                    anchors.fill: parent
                    z: 1000
                    acceptedButtons: Qt.RightButton
                    onClicked: (mouse) => root.openTileMenu(this, mouse.x, mouse.y, tileItem.index)
                }
            }
        }

        // ---- NAME STRIPS ---------------------------------------------------------
        // One slim label above each enabled tile. Click it or the picture to select the output;
        // the small switch at the right stops or starts that output.
        Repeater {
            model: OutputListModel

            delegate: Item {
                id: nameCard
                required property int index
                required property string name
                required property string kind
                required property bool active
                required property bool isEnabled
                required property bool isPaused
                required property var outputId
                readonly property int displayIndex: wall.enabledIndex(index)
                visible: displayIndex >= 0

                // THE LIGHT ON A RECORDING OR STREAMING TILE MEANS "IT IS GOING SOMEWHERE": steady while the output is
                // merely on, blinking red only while its take runs (a stream: only while data is really leaving),
                // amber while the take is paused or the stream is not getting through.
                readonly property bool takeTile: ["REC", "STREAM"].indexOf(kind.toUpperCase()) >= 0
                // This output's stream (undefined = not streaming): { state, sending, … } from StreamingService.
                readonly property var stream: StreamingService.streams["out:" + String(outputId)]
                readonly property bool taking: stream !== undefined
                                               || (RecordingService.recording
                                                   && RecordingService.recordingNode === "out:" + String(outputId))
                readonly property bool takeRunning: stream !== undefined ? stream.sending === true
                                                    : taking && !RecordingService.paused
                // This output's screen is not showing the picture ({} = nothing wrong): see OutputWindow.
                readonly property var screenProblem: OutputListModel.screenProblems[String(outputId)] || ({})
                readonly property bool screenRestorable:
                    ["closed", "minimised", "covered"].indexOf(String(screenProblem.code || "")) >= 0
                readonly property string screenWord: {
                    switch (String(screenProblem.code || "")) {
                    case "unset": return qsTr("NO SCREEN")
                    case "gone": return qsTr("NOT CONNECTED")
                    case "shared": return qsTr("SAME SCREEN")
                    case "closed": return qsTr("CLOSED")
                    case "minimised": return qsTr("MINIMISED")
                    case "covered": return qsTr("COVERED")
                    case "frozen": return qsTr("STUCK")
                    }
                    return ""
                }
                // What a stream that is not getting through says where the tile names its transport.
                readonly property string streamWord: {
                    const state = stream === undefined ? "" : String(stream.state)
                    return state === "connecting" ? qsTr("CONNECTING")
                         : state === "stalled" ? qsTr("STALLED")
                         : state === "reconnecting" ? qsTr("DROPPED")
                         : state === "failed" ? qsTr("FAILED") : ""
                }

                readonly property int page: wall.count === 1 || displayIndex < 0 ? 0 : Math.floor(displayIndex / wall.perPage)
                readonly property int slot: wall.count === 1 || displayIndex < 0 ? 0 : displayIndex % wall.perPage
                readonly property real tileWidth: wall.slotWidthForPage(page)

                x: wall.slotXForPage(page, slot)
                y: root.normalMode ? wall.slotHeightForPage(page) - root.pickerHeight : wall.slotYForPage(page, slot)
                width: tileWidth
                height: root.normalMode ? root.pickerHeight : wall.headerH

                // The app's own hover detector (what every other button binds to), over the whole plate.
                // A plain Qt HoverHandler here was blocked by the hover areas of the name and the eye
                // inside the plate, so the plate itself almost never read as hovered.
                PositionHoverArea {
                    id: stripHover
                    anchors.fill: parent
                    z: 100
                    showCursor: false
                    clickEnabled: false
                }

                // The name plate: a plain rectangular button that sits flush on its frame.
                Rectangle {
                    id: stripGround
                    anchors.fill: parent
                    // A plain rectangle, one pixel taller than the strip so its bottom border lands
                    // exactly on the frame's top border below: the name plate and the picture read
                    // as one card (each output its own) instead of a pill sitting over a box.
                    anchors.bottomMargin: root.normalMode ? 0 : -1
                    radius: root.normalMode ? Theme.radiusMd : 0
                    // A PLAIN BUTTON, like every other: flat ground, hairline border, the shared
                    // HoverGlow below for hover. No accent tint — the selected output is told by its
                    // brighter, heavier name, not by colouring the button.
                    color: root.normalMode ? Theme.inset : Theme.windowBg
                    border.width: 1
                    border.color: !root.normalMode ? Theme.borderSubtle
                                  : screenMenu.visible ? Theme.accent : Theme.border
                }
                // THE APP'S ONE HOVER: the shared HoverGlow (grey wash from Theme.hoverBg, timed by
                // Theme.hoverFade / hoverEasing) — the very layer AppButton and the other buttons
                // use, so the plate cannot drift from them. No accent tint on hover.
                HoverGlow {
                    anchors.fill: stripGround
                    radius: stripGround.radius
                    hovered: stripHover.hovered
                    glowColor: Theme.hoverBg
                }

                // Select (strip). In Normal mode the card is the picker: it opens the list of screens.
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.normalMode)
                            root.openScreenMenu(nameCard)
                        else
                            OutputListModel.setActive(nameCard.index)
                    }
                }
                // Right-click anywhere on the plate: the output's menu.
                MouseArea {
                    anchors.fill: parent
                    z: 101
                    acceptedButtons: Qt.RightButton
                    onClicked: (mouse) => root.openTileMenu(this, mouse.x, mouse.y, nameCard.index)
                }

                // The state dot, with a soft halo of its own colour while the output is live.
                Rectangle {
                    anchors.centerIn: stateDot
                    width: 14; height: 14; radius: 7
                    color: nameCard.taking ? stateDot.color : Theme.success
                    opacity: nameCard.taking ? 0.35 * stateDot.opacity
                             : (nameCard.isEnabled && root.live) ? 0.16 : 0
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                }
                Rectangle {
                    id: stateDot
                    objectName: "selfTestTileLight" + nameCard.index
                    x: 9
                    anchors.verticalCenter: parent.verticalCenter
                    width: 6; height: 6; radius: 3
                    color: nameCard.taking ? (nameCard.takeRunning ? Theme.dangerLight : Theme.warning)
                         : nameCard.screenWord !== "" ? Theme.warning
                         : !nameCard.isEnabled ? Theme.border
                         : root.live ? Theme.success : Theme.textMuted
                    Behavior on color { ColorAnimation { duration: Theme.hoverFade } }
                    // A screen or NDI output breathes while it is live.
                    SequentialAnimation {
                        running: nameCard.isEnabled && root.live && !nameCard.takeTile
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) stateDot.opacity = 1
                        NumberAnimation { target: stateDot; property: "opacity"; to: 0.35; duration: 800 }
                        NumberAnimation { target: stateDot; property: "opacity"; to: 1.0; duration: 800 }
                    }
                    // A running take blinks hard, on and off, so it reads from across the room.
                    SequentialAnimation {
                        running: nameCard.takeRunning
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) stateDot.opacity = 1
                        PropertyAction { target: stateDot; property: "opacity"; value: 1.0 }
                        PauseAnimation { duration: 550 }
                        PropertyAction { target: stateDot; property: "opacity"; value: 0.1 }
                        PauseAnimation { duration: 450 }
                    }
                }

                HoverDetail {
                    anchors.left: stateDot.right
                    anchors.leftMargin: 8
                    anchors.right: kindChip.left
                    anchors.rightMargin: 4
                    anchors.verticalCenter: parent.verticalCenter
                    height: parent.height
                    title: nameCard.name
                    detail: nameCard.screenWord !== "" ? String(nameCard.screenProblem.text)
                            : root.normalMode ? qsTr("Click to pick which screen to show here.")
                            : nameCard.active
                            ? qsTr("Selected output. Click another output to switch the monitor.")
                            : qsTr("Click to select this output for the monitor controls.")
                    IconGlyph {
                        visible: root.normalMode
                        x: Math.min(nameText.implicitWidth + 6, parent.width - width)
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: 2
                        name: screenMenu.visible ? "chevronUp" : "chevronDown"
                        color: Theme.textSecondary
                        width: 12; height: 12
                    }
                    Text {
                        id: nameText
                        anchors.fill: parent
                        anchors.rightMargin: root.normalMode ? 18 : 0
                        text: nameCard.name
                        elide: Text.ElideRight
                        verticalAlignment: Text.AlignVCenter
                        color: nameCard.isEnabled ? (nameCard.active ? Theme.textPrimary : Theme.textSecondary)
                                                  : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                        font.weight: nameCard.active ? Font.DemiBold : Font.Medium
                    }
                }

                // The whole right-hand cluster — the transport tag and the ⏸ / ▶ — is ONE button (pauseZone below):
                // this is its hover plate, so it reads as clickable anywhere on it.
                Rectangle {
                    id: pauseHighlight
                    anchors.left: kindChip.visible ? kindChip.left : powerBtn.left
                    anchors.leftMargin: -5
                    anchors.right: parent.right
                    anchors.rightMargin: 1
                    anchors.verticalCenter: parent.verticalCenter
                    height: 20
                    radius: 5
                    color: pauseArea.containsMouse ? Theme.hoverBg : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.hoverFade } }
                }

                // The transport this output goes out on (HDMI / NDI / REC …), as a quiet tag.
                Rectangle {
                    id: kindChip
                    anchors.right: powerBtn.left
                    anchors.rightMargin: 2
                    anchors.verticalCenter: parent.verticalCenter
                    visible: nameCard.kind.length > 0
                    height: 13
                    width: kindLabel.implicitWidth + 10
                    radius: 3.5
                    readonly property bool warns: nameCard.isPaused || nameCard.streamWord !== "" || nameCard.screenWord !== ""
                    color: warns ? Qt.alpha(Theme.warning, 0.22) : Qt.alpha(Theme.chip, 0.75)
                    Text {
                        id: kindLabel
                        objectName: "selfTestTileKind" + nameCard.index
                        anchors.centerIn: parent
                        // A paused output, or a stream that is not getting through, says so where its transport
                        // (HDMI / NDI …) is named.
                        text: nameCard.streamWord !== "" ? nameCard.streamWord
                              : nameCard.screenWord !== "" ? nameCard.screenWord
                              : nameCard.isPaused ? qsTr("PAUSED") : nameCard.kind.toUpperCase()
                        color: kindChip.warns ? Theme.warning : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: 8
                        font.weight: Font.Bold
                        font.letterSpacing: 0.6
                    }
                    // A closed, minimised or covered output window comes back with a click, still live.
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        enabled: nameCard.screenRestorable
                        cursorShape: Qt.PointingHandCursor
                        onClicked: OutputListModel.restoreScreen(String(nameCard.outputId))
                    }
                }

                // PAUSE / PLAY this output: it stops sending, and its tile stays here greyed on its last picture.
                // (Turning it off — and taking the tile off the wall — is Settings · Routing's switch.)
                Item {
                    id: powerBtn
                    anchors.right: parent.right
                    anchors.rightMargin: 4
                    anchors.verticalCenter: parent.verticalCenter
                    width: 18; height: 18
                    opacity: (stripHover.hovered || !nameCard.isEnabled) ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 120 } }

                    IconGlyph {
                        anchors.centerIn: parent
                        name: nameCard.isEnabled ? "pause" : "play"
                        color: pauseArea.containsMouse ? Theme.textPrimary
                             : nameCard.isEnabled ? Theme.textSecondary : Theme.warning
                        width: 12; height: 12; fit: true
                        strokeWidth: root.toolIconStroke
                    }
                }

                // THE CLICK TARGET: from the left edge of the transport tag to the plate's right edge, full height of the plate.
                Item {
                    id: pauseZone
                    // (While the tag is a warning that a click puts right, only the button itself pauses.)
                    anchors.left: nameCard.screenRestorable ? powerBtn.left : pauseHighlight.left
                    anchors.right: pauseHighlight.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    MouseArea {
                        id: pauseArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.setOutputPaused(nameCard.index, nameCard.isEnabled)
                    }
                    HoverDetail {
                        anchors.fill: parent
                        title: nameCard.isEnabled ? qsTr("Pause this output") : qsTr("Play this output")
                        detail: nameCard.isEnabled
                                ? qsTr("Stop sending to this output. Its tile stays here, greyed, on the last picture.")
                                : qsTr("Send to this output again.")
                    }
                }
            }
        }
    }

    // Page dots — one per page, current page lit; click to swipe. Drawn
    // BELOW wall.height (outside bounds; root doesn't clip).
    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        y: wall.y + wall.height + 6
        visible: wall.pageCount > 1
        spacing: 6

        Repeater {
            model: wall.pageCount

            delegate: Rectangle {
                required property int index
                readonly property bool here: index === wall.shownPage

                width: here ? 18 : 6; height: 6; radius: 3
                color: here ? Theme.accent : Theme.border
                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -6
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.goTo(parent.index)
                }
            }
        }
    }

    // ---- Preview chrome (the show actions and clear buttons) ----
    Rectangle {
        id: toolbar
        visible: root.anythingOnAir
        anchors.horizontalCenter: parent.horizontalCenter
        y: wall.y + root.belowWallY
        width: root.width
        height: transportRow.height + 10
        radius: 8
        color: Theme.panelBg
        border.color: Theme.border
        border.width: 1

        readonly property bool atStart: LiveOutputService.onAirIndex <= 0
        readonly property bool atEnd: LiveOutputService.onAirTotal > 0 && LiveOutputService.onAirIndex >= LiveOutputService.onAirTotal - 1
        readonly property bool onAir: LiveOutputService.onAirTotal > 0
        readonly property bool multiSlide: LiveOutputService.onAirTotal > 1
        readonly property bool canStep: toolbar.multiSlide || LiveOutputService.wallSteppable
        // The ‹ › never move The Table's or Scripture's list on air, in Slide or in Scroll: a pick in the list (or the
        // arrow keys) does that. They step shows and other slide sets.
        readonly property bool readingOnTile: LiveOutputService.wallStepperId === "table" || LiveOutputService.wallStepperId === "scripture"
        readonly property bool canArrow: toolbar.canStep && !toolbar.readingOnTile

        // The Scroll / Slide switch, one action for both places it is drawn.
        readonly property string scrollTitle: root.scrollMode ? qsTr("Scroll mode") : qsTr("Slide mode")
        readonly property string scrollDetail: !root.scrollAllowed
            ? qsTr("Shows always play as slides — Scroll is for Scripture and The Table.")
            : root.scrollMode ? qsTr("The arrow keys scroll the passage. Click to switch to slides.")
                              : qsTr("The arrow keys change slides. Click to switch to scrolling.")
        function toggleScroll() {
            if (!root.scrollAllowed)
                return
            const enabled = !root.scrollMode
            root.operatorToggling = true
            LiveOutputService.scrollMode = enabled
            root.operatorToggling = false
            EventBus.notify(enabled
                ? qsTr("Scroll mode on — the arrows move through the reading text.")
                : qsTr("Slide mode on — the arrows change slides."),
                "info", qsTr("Monitor"), "ui.monitor.mode")
        }

        component ToolButton: Item {
            id: toolBtn
            property string icon: ""
            property string tipTitle: ""
            property string tipDetail: ""
            property bool enabled2: true
            property bool danger: false
            property bool lit: false
            property bool active: enabled2
            property color plainColor: Theme.textPrimary   // the glyph while it can be pressed and is not lit
            signal picked()
            width: 36; height: root.actionButtonHeight
            Rectangle {
                anchors.fill: parent; radius: 8
                color: {
                    if (!toolBtn.enabled2) return Theme.inset
                    if (toolBtn.danger)
                        return toolBtn.active
                            ? (toolArea.hovered ? Qt.alpha(Theme.danger, 0.20) : Qt.alpha(Theme.danger, 0.15))
                            : (toolArea.hovered ? Theme.chip : Theme.inset)
                    if (toolBtn.lit)
                        return toolArea.hovered ? Qt.alpha(Theme.accent, 0.22) : Qt.alpha(Theme.accent, 0.15)
                    return toolArea.hovered ? Theme.chip : Theme.inset
                }
                border.color: {
                    if (!toolBtn.enabled2) return Theme.chip
                    if (toolBtn.danger)
                        return toolBtn.active
                            ? (toolArea.hovered ? Qt.alpha(Theme.danger, 0.40) : Qt.alpha(Theme.danger, 0.20))
                            : (toolArea.hovered ? Qt.alpha(Theme.danger, 0.22) : Qt.alpha(Theme.danger, 0.14))
                    if (toolBtn.lit)
                        return toolArea.hovered ? Qt.alpha(Theme.accent, 0.42) : Qt.alpha(Theme.accent, 0.28)
                    return toolArea.hovered ? Theme.borderSubtle : Theme.chip
                }
                border.width: 1
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
            }
            IconGlyph {
                x: Math.round(toolBtn.x + (toolBtn.width - width) / 2) - toolBtn.x
                y: Math.round((toolBtn.height - height) / 2)
                name: toolBtn.icon
                color: !toolBtn.enabled2 ? Theme.textMuted
                     : (toolBtn.danger ? (toolBtn.active ? Theme.dangerLight : Theme.textMuted)
                                       : (toolBtn.lit ? Theme.accent : toolBtn.plainColor))
                width: root.toolIconSize; height: root.toolIconSize; fit: true
                strokeWidth: root.toolIconStroke
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
            }
            HoverHandler { id: toolArea; cursorShape: toolBtn.enabled2 ? Qt.PointingHandCursor : Qt.ArrowCursor }
            TapHandler { onTapped: if (toolBtn.enabled2) toolBtn.picked() }
            HoverDetail {
                anchors.fill: parent
                title: toolBtn.tipTitle
                detail: toolBtn.tipDetail
            }
        }

        component RowButton: Item {
            id: rowBtn
            property string icon: ""
            property string caption: ""
            property string tipTitle: ""
            property string tipDetail: ""
            property color tint: Theme.dangerLight
            property bool enabled2: true
            property bool lit: false      // (a switch that is on)
            signal picked()
            height: root.actionButtonHeight
            Rectangle {
                anchors.fill: parent; radius: 8
                color: !rowBtn.enabled2 ? Theme.inset : Qt.alpha(Theme.accent, rowBtn.lit ? 0.24 : 0.11)
                border.color: !rowBtn.enabled2 ? Theme.chip : Qt.alpha(Theme.accent, rowBtn.lit ? 0.55 : 0.20)
                border.width: 1

                // The pointer's light is the app's shared hover layer (the
                // disabled state above stays the button's own).
                HoverGlow {
                    anchors.fill: parent
                    radius: parent.radius
                    hovered: rowArea.hovered && rowBtn.enabled2
                    glowColor: Qt.alpha(Theme.accent, 0.07)
                    edge: true
                    edgeColor: Qt.alpha(Theme.accent, 0.20)
                }
            }
            Row {
                anchors.centerIn: parent
                spacing: 4
                IconGlyph {
                    name: rowBtn.icon
                    color: rowBtn.enabled2 ? rowBtn.tint : Theme.textMuted
                    width: root.toolIconSize; height: root.toolIconSize; fit: true
                    strokeWidth: root.toolIconStroke
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    text: rowBtn.caption
                    color: rowBtn.enabled2 ? rowBtn.tint : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
            HoverHandler { id: rowArea; cursorShape: rowBtn.enabled2 ? Qt.PointingHandCursor : Qt.ArrowCursor }
            TapHandler { onTapped: if (rowBtn.enabled2) rowBtn.picked() }
            HoverDetail {
                anchors.fill: parent
                title: rowBtn.tipTitle !== "" ? rowBtn.tipTitle : rowBtn.caption
                detail: rowBtn.tipDetail
            }
        }

        Column {
            id: transportRow
            x: 8; y: 6
            width: parent.width - 16
            spacing: 4

            // The full transport: only where there are no clear controls (the Edit screen). In a service the
            // volunteers used none of it but Scroll, which now sits beside Clear all.
            Row {
                width: parent.width; height: visible ? root.actionButtonHeight : 0
                visible: !root.showClearControls
                spacing: 4
                readonly property real btnW: (width - spacing * 4) / 5

                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "previous"
                    enabled2: toolbar.canArrow && (root.scrollMode || !(toolbar.multiSlide && toolbar.atStart))
                    onPicked: {
                        if (root.scrollMode) {
                            LiveOutputService.lineStep(-1)
                            return
                        }
                        LiveOutputService.stepPassage(-1)
                    }
                    objectName: "selfTestWallPrev"
                    tipTitle: qsTr("Previous")
                    tipDetail: toolbar.readingOnTile
                               ? qsTr("Not used for The Table or Scripture: pick in the list, or use the arrow keys")
                               : root.scrollMode
                               ? qsTr("Scroll back one line")
                               : qsTr("Step back to the previous slide")
                }
                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "next"
                    enabled2: toolbar.canArrow && (root.scrollMode || !(toolbar.multiSlide && toolbar.atEnd))
                    onPicked: {
                        if (root.scrollMode) {
                            LiveOutputService.lineStep(1)
                            return
                        }
                        LiveOutputService.stepPassage(1)
                    }
                    objectName: "selfTestWallNext"
                    tipTitle: qsTr("Next")
                    tipDetail: toolbar.readingOnTile
                               ? qsTr("Not used for The Table or Scripture: pick in the list, or use the arrow keys")
                               : root.scrollMode
                               ? qsTr("Scroll forward one line")
                               : qsTr("Step forward to the next slide")
                }
                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "play"
                    enabled2: true
                    onPicked: {
                        if (!LiveOutputService.live) {
                            const staged = LiveOutputService.stagedSlideRaw
                            if (staged && Number(staged.nextTimer || 0) > 0) {
                                if (!LiveOutputService.autoAdvancing)
                                    LiveOutputService.toggleAutoAdvance()
                                return
                            }
                            LiveOutputService.goLive()
                            return
                        }
                        // A picked timed slide is already the playback head. Keep Play there and
                        // start its timer; jumpTo(0) would discard the operator's selection.
                        if (Number(LiveOutputService.timerDurationSeconds || 0) > 0) {
                            if (!LiveOutputService.autoAdvancing)
                                LiveOutputService.toggleAutoAdvance()
                            return
                        }
                        LiveOutputService.jumpTo(0)
                    }
                    tipTitle: qsTr("Play")
                    tipDetail: {
                        if (Number(LiveOutputService.timerDurationSeconds || 0) > 0)
                            return qsTr("Play from the selected slide using its NEXT TIMER")
                        if (LiveOutputService.live)
                            return qsTr("Restart the on-air set from its first slide")
                        return Number(LiveOutputService.stagedSlideRaw.nextTimer || 0) > 0
                            ? qsTr("Play the staged show from this slide in preview")
                            : qsTr("Go live with whatever is staged")
                    }
                }
                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "unlocked"
                    enabled2: false
                    tipTitle: qsTr("Lock output")
                    tipDetail: qsTr("Not available yet")
                }
                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "scrollText"
                    enabled2: toolbar.canStep && root.scrollAllowed
                    lit: root.scrollMode
                    objectName: root.showClearControls ? "" : "selfTestWallScrollMode"
                    onPicked: toolbar.toggleScroll()
                    tipTitle: toolbar.scrollTitle
                    tipDetail: toolbar.scrollDetail
                }
            }

            Row {
                width: parent.width; height: visible ? root.actionButtonHeight : 0
                visible: root.showClearControls
                spacing: 4

                RowButton {
                    width: (parent.width - parent.spacing) / 2
                    icon: "clearIcon"
                    caption: qsTr("Clear all")
                    onPicked: LiveOutputService.clearAll()
                    tipDetail: qsTr("Clear everything on air — slide, media, overlays and audio")
                }
                RowButton {
                    width: (parent.width - parent.spacing) / 2
                    icon: "scrollText"
                    caption: toolbar.scrollTitle
                    enabled2: toolbar.canStep && root.scrollAllowed
                    lit: root.scrollMode && enabled2
                    tint: Theme.textPrimary
                    objectName: root.showClearControls ? "selfTestWallScrollMode" : ""
                    onPicked: toolbar.toggleScroll()
                    tipDetail: toolbar.scrollDetail
                }
            }

            RowButton {
                width: parent.width
                height: visible ? root.actionButtonHeight : 0
                visible: root.showClearControls
                icon: "ban"
                caption: LiveOutputService.blackedOut ? qsTr("End blackout")
                                                      : qsTr("Blackout")
                tint: LiveOutputService.blackedOut ? Theme.textPrimary : Theme.dangerLight
                enabled2: root.live
                objectName: "selfTestWallBlackout"
                onPicked: {
                    if (LiveOutputService.blackedOut) LiveOutputService.endBlackout()
                    else LiveOutputService.blackout()
                }
                tipDetail: LiveOutputService.blackedOut
                           ? qsTr("Bring the picture back — the show keeps running")
                           : qsTr("Hide the picture without stopping the show")
            }

            Row {
                width: parent.width; height: visible ? root.actionButtonHeight : 0
                visible: root.showClearControls
                spacing: 4
                readonly property real btnW: (width - spacing * 4) / 5

                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "image"
                    danger: true
                    enabled2: (LiveOutputService.mediaOnAir && !LiveOutputService.mediaIsAudio) || root.inputTaken
                    onPicked: {
                        if (LiveOutputService.mediaOnAir && !LiveOutputService.mediaIsAudio) LiveOutputService.clearMedia()
                        if (root.inputTaken) LiveOutputService.clearInput()
                    }
                    tipTitle: qsTr("Clear background")
                    tipDetail: qsTr("Clear the on-air media, or a taken camera/screen input")
                }
                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "scripture"
                    danger: true
                    enabled2: root.hasRealOnAirContent || root.staged
                    onPicked: {
                        if (root.staged) LiveOutputService.clearStaged()
                        if (root.hasRealOnAirContent) LiveOutputService.clearOnAirSlide()
                    }
                    tipTitle: qsTr("Clear slide")
                    tipDetail: qsTr("Clear the on-air text, scripture or song content")
                }
                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "overlays"
                    danger: true
                    enabled2: LiveOutputService.activeOverlays.length > 0
                    onPicked: LiveOutputService.clearAllOverlays()
                    tipTitle: qsTr("Clear overlays")
                    tipDetail: qsTr("Take every active overlay off air")
                }
                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "audio"
                    danger: true
                    enabled2: (LiveOutputService.mediaOnAir && LiveOutputService.mediaIsAudio)
                              || root.inputTaken
                    onPicked: {
                        if (LiveOutputService.mediaOnAir) LiveOutputService.clearMedia()
                    }
                    tipTitle: qsTr("Clear audio")
                    tipDetail: qsTr("Clear the on-air audio file or a taken input")
                }
                // AUTO-ADVANCE: the set slides by itself — the same step the toolbar's Next takes.
                ToolButton {
                    width: parent.btnW; height: root.actionButtonHeight
                    icon: "timerFill"
                    plainColor: Theme.textMuted   // grey like its neighbours until there is a timer (then lit)
                    // Lit for a show that CARRIES a timer, live or not — the centre page reports its own
                    // total, so the button answers the show on screen before GO LIVE as well.
                    lit: LiveOutputService.autoAdvancing || LiveOutputService.showTimerTotalSeconds > 0
                    enabled2: root.live || Object.keys(LiveOutputService.stagedSlideRaw).length > 0
                    objectName: "selfTestWallAutoAdvance"
                    onPicked: LiveOutputService.toggleAutoAdvance()
                    tipTitle: qsTr("Auto-advance this show")
                    tipDetail: LiveOutputService.autoAdvancing
                                  ? qsTr("This show advances by itself on each slide's NEXT TIMER — press to stop")
                                  : qsTr("Play this show from the selected slide, using each slide's NEXT TIMER")
                }
            }

            // ---- the sliding timer bar: the on-air slide's own next timer, filling as its time runs out ----
            Item {
                id: wallTimerBar
                objectName: "selfTestWallTimerBar"
                width: parent.width
                height: visible ? 16 : 0
                // A show that carries a timer shows the bar on screen OR on air; no timer, no bar.
                visible: LiveOutputService.showTimerTotalSeconds > 0 || LiveOutputService.timerDurationSeconds > 0

                Rectangle {
                    id: wallTimerTrack
                    anchors.left: parent.left; anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    height: 6; radius: 3
                    color: Theme.inset; border.color: Theme.chip; border.width: 1
                }
                Rectangle {
                    anchors.left: wallTimerTrack.left
                    anchors.verticalCenter: wallTimerTrack.verticalCenter
                    height: wallTimerTrack.height - 2; radius: 2
                    color: LiveOutputService.autoAdvancing ? Theme.accent : Theme.navLabelMuted
                    width: Math.max(0, Math.round((wallTimerTrack.width - 2) * LiveOutputService.timerProgress))
                    Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.Linear } }
                }
            }

            // ---- Media transport: the one timeline for whatever file plays on air, sound or video --------
            Item {
                id: audioBar
                objectName: "selfTestWallAudioBar"
                width: parent.width
                height: visible ? root.actionButtonHeight : 0
                visible: root.showClearControls && LiveOutputService.mediaOnAir
                         && (LiveOutputService.mediaIsAudio || LiveOutputService.mediaIsVideo)

                readonly property bool playing: LiveOutputService.mediaState === "playing"
                readonly property real progress: LiveOutputService.mediaDuration > 0
                    ? Math.max(0, Math.min(1, LiveOutputService.mediaPosition / LiveOutputService.mediaDuration))
                    : 0

                Rectangle {
                    anchors.fill: parent
                    radius: 8
                    color: Theme.inset
                    border.color: Theme.chip
                    border.width: 1
                }

                Item {
                    id: audioToggle
                    x: 8; y: 0
                    width: 22; height: parent.height
                    IconGlyph {
                        anchors.centerIn: parent
                        name: "pause"
                        color: Theme.dangerLight
                        width: root.toolIconSize; height: root.toolIconSize; fit: true
                        strokeWidth: root.toolIconStroke
                        opacity: audioBar.playing ? 1 : 0
                        scale: audioBar.playing ? 1 : 0.6
                        Behavior on opacity { NumberAnimation { duration: 140 } }
                        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    }
                    IconGlyph {
                        anchors.centerIn: parent
                        name: "play"
                        color: Theme.dangerLight
                        width: root.toolIconSize; height: root.toolIconSize; fit: true
                        strokeWidth: root.toolIconStroke
                        opacity: audioBar.playing ? 0 : 1
                        scale: audioBar.playing ? 0.6 : 1
                        Behavior on opacity { NumberAnimation { duration: 140 } }
                        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: LiveOutputService.mediaTogglePlay() }
                }

                Text {
                    id: audioElapsed
                    anchors.left: audioToggle.right
                    anchors.leftMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    text: LiveOutputService.formatMediaTime(LiveOutputService.mediaPosition)
                    color: Theme.dangerLight
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                Text {
                    id: audioTotal
                    anchors.right: audioMute.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: LiveOutputService.formatMediaTime(LiveOutputService.mediaDuration)
                    color: Theme.dangerLight
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                Item {
                    id: seekTrack
                    anchors.left: audioElapsed.right
                    anchors.right: audioTotal.left
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    height: 16

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 4; radius: 2
                        color: Theme.chip
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width * audioBar.progress
                        height: 4; radius: 2
                        color: Theme.danger
                    }
                    Rectangle {
                        x: Math.max(0, Math.min(parent.width - width, parent.width * audioBar.progress - width / 2))
                        anchors.verticalCenter: parent.verticalCenter
                        width: 9; height: 9; radius: 4.5
                        color: Theme.dangerLight
                    }

                    function seekTo(x) {
                        if (seekTrack.width <= 0) return
                        LiveOutputService.mediaSeek(Math.max(0, Math.min(1, x / seekTrack.width)))
                    }
                    TapHandler {
                        onTapped: function (point) { seekTrack.seekTo(point.position.x) }
                    }
                    DragHandler {
                        onCentroidChanged: if (active) seekTrack.seekTo(centroid.position.x)
                    }
                }

                // Mute — dimmed glyph means muted, the same read the Media
                // pane's speaker uses.
                Item {
                    id: audioMute
                    anchors.right: parent.right
                    anchors.rightMargin: 6
                    width: 22; height: parent.height
                    IconGlyph {
                        anchors.centerIn: parent
                        name: "volume2"
                        color: LiveOutputService.mediaMuted ? Theme.textMuted : Theme.dangerLight
                        width: root.toolIconSize; height: root.toolIconSize; fit: true
                        strokeWidth: root.toolIconStroke
                    }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: LiveOutputService.mediaToggleMuted() }
                }
            }
        }
    }

    onVisibleChanged: if (visible)
        root.height = Qt.binding(() => root.wallHeight)
}
