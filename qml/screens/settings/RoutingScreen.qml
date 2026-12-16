import QtQuick
import QtQuick.Shapes
import VGRPresenterUI
import "../../components"

Item {
    id: root

    signal sectionRequested(string key)
    // A style card was double-clicked (or "Edit" chosen): the host opens the Styles page with THIS style's editor.
    signal styleEditRequested(string styleId)

    // An output another page asked us to configure (a monitor tile's "Output settings"): its dialog opens as this page
    // appears (or at once when the page is already up), then the host is told it was taken.
    property int openOutputRow: -1
    signal openOutputHandled()
    function openRequestedOutput() {
        if (root.openOutputRow < 0)
            return
        root.openEditOutput(root.openOutputRow)
        root.openOutputHandled()
    }
    onOpenOutputRowChanged: Qt.callLater(root.openRequestedOutput)

    // ---- Rosters, with the revision bridge every settings screen uses: the
    // models' Q_INVOKABLE reads are not tracked by QML's binding system, so this
    // counter is the honest dependency, bumped by the models' own signals.
    property int modelsRev: 0
    ModelWatch { model: BusListModel; onTouched: root.rostersChanged() }
    ModelWatch { model: OutputListModel; onTouched: root.rostersChanged() }
    ModelWatch { model: StyleListModel; onTouched: root.rostersChanged() }
    // The recording / streaming presets (Settings · Recording): a card's subtitle
    // and the picker's list both read them.
    ModelWatch { model: PresetListModel; onTouched: root.rostersChanged() }
    // (the two rosters' own "whole roster changed" signals, beside their rows)
    Connections {
        target: OutputListModel
        function onOutputRosterChanged() { root.rostersChanged() }
    }
    Connections {
        target: StyleListModel
        function onRosterChanged() { root.rostersChanged() }
    }
    Connections {
        target: RoutingService
        function onRoutingChanged() { root.modelsRev++ }
        function onRowsChanged() { root.modelsRev++ }
        function onRefused(reason) { EventBus.notify(String(reason)) }
    }

    // ---- THE BOARD IS A PATCH BAY, NOT A ROSTER DUMP -------------------------
    readonly property var busRoster: {
        root.modelsRev
        const out = []
        const n = BusListModel.rowCount()
        for (let i = 0; i < n; ++i) out.push(BusListModel.getBus(i))
        return out
    }
    readonly property var busRows: {
        root.modelsRev
        const out = []
        for (let i = 0; i < root.busRoster.length; ++i) {
            const bus = root.busRoster[i]
            if (bus.onBoard !== true)
                continue
            const entry = Object.assign({}, bus)
            entry.row = i
            out.push(entry)
        }
        return out
    }
    // The buses the operator has NOT put on the board yet — what the Buses "+"
    // offers to add, so the rule never hides something that cannot be reached.
    readonly property var unboardedBuses: {
        root.modelsRev
        const out = []
        for (let i = 0; i < root.busRoster.length; ++i)
            if (root.busRoster[i].onBoard !== true) out.push(i)
        return out
    }
    readonly property bool screensShown: false
    readonly property var outputRows: {
        Deps.on(root.modelsRev)   // (a bare read is dropped when this compiles — Deps.qml)
        return RoutingService.rows
    }
    readonly property var screenRows: {
        root.modelsRev
        const out = []
        const rows = root.outputRows
        for (let i = 0; i < rows.length; ++i)
            if (rows[i].screen && root.screensShown) out.push(rows[i])
        return out
    }
    readonly property var sinkRows: {
        root.modelsRev
        const out = []
        const rows = root.outputRows
        for (let i = 0; i < rows.length; ++i)
            if (!rows[i].screen || !root.screensShown) out.push(rows[i])
        return out
    }
    // Styles, split the same way (see busRoster/busRows): the roster is every
    // style; the board is the ones the operator put there.
    readonly property var styleRoster: {
        root.modelsRev
        const out = []
        const n = StyleListModel.rowCount()
        for (let i = 0; i < n; ++i) out.push(StyleListModel.getStyle(i))
        return out
    }
    readonly property var styleRows: {
        root.modelsRev
        const out = []
        for (let i = 0; i < root.styleRoster.length; ++i) {
            const style = root.styleRoster[i]
            if (style.onBoard !== true)
                continue
            const entry = Object.assign({}, style)
            entry.row = i
            out.push(entry)
        }
        return out
    }

    // ---- The Outputs column is SEGMENTED -------------------------------------
    function sinkGroupOf(o) {
        if (o.system) return "audio"
        const kind = String(o.kind || "").toUpperCase()
        if (kind === "SPEAKER") return "audio"
        if (kind === "NDI") return "network"
        if (kind === "SDI" || kind === "HDMI") return "physical"
        if (kind === "REC") return "recording"
        if (kind === "STREAM") return "streaming"
        return "other"
    }
    readonly property var sinkGroups: {
        root.modelsRev
        const keys = ["audio", "network", "physical", "recording", "streaming", "other"]
        const labels = {
            audio: qsTr("Audio"), network: qsTr("Network"), physical: qsTr("Physical"),
            recording: qsTr("Recording"), streaming: qsTr("Streaming"), other: qsTr("Other")
        }
        const buckets = {}
        for (let k = 0; k < keys.length; ++k) buckets[keys[k]] = []
        const rows = root.sinkRows
        // The Speakers card leads its group; the speaker outputs added after it follow in the order made.
        for (let i = 0; i < rows.length; ++i) {
            if (rows[i].system) buckets[root.sinkGroupOf(rows[i])].unshift(rows[i])
            else buckets[root.sinkGroupOf(rows[i])].push(rows[i])
        }
        const out = []
        for (let k = 0; k < keys.length; ++k)
            if (buckets[keys[k]].length > 0)
                out.push({ key: keys[k], label: labels[keys[k]], rows: buckets[keys[k]] })
        return out
    }
    // The same rows, flattened in the order the column draws them — what the
    // card Repeater iterates and what `rowOf` counts through.
    readonly property var sinkFlat: {
        root.modelsRev
        const out = []
        const groups = root.sinkGroups
        for (let g = 0; g < groups.length; ++g) {
            const rows = groups[g].rows
            for (let i = 0; i < rows.length; ++i) out.push(rows[i])
        }
        return out
    }

    // ---- The Buses column is SEGMENTED BY KIND -------------------------------
    function busGroupOf(bus) {
        const t = String(bus && bus.type !== undefined ? bus.type : "audio")
        if (t === "video" || t === "both" || t === "template") return t
        return "audio"
    }
    readonly property var busGroups: {
        root.modelsRev
        const keys = ["video", "both", "audio", "template"]
        // The names the card's own badge uses (V, A+V, A, TPL), so a marker and
        // the run beneath it read as one thing.
        const labels = { video: qsTr("Video"), both: qsTr("A+V"),
                         audio: qsTr("Audio"), template: qsTr("Template") }
        const buckets = {}
        for (let k = 0; k < keys.length; ++k) buckets[keys[k]] = []
        const rows = root.busRows
        for (let i = 0; i < rows.length; ++i)
            buckets[root.busGroupOf(rows[i])].push(i)
        const out = []
        for (let k = 0; k < keys.length; ++k)
            if (buckets[keys[k]].length > 0)
                out.push({ key: keys[k], label: labels[keys[k]], rows: buckets[keys[k]] })
        return out
    }
    readonly property var busOrder: {
        root.modelsRev
        const out = []
        for (let i = 0; i < root.busRows.length; ++i) out.push(Number(root.busRows[i].row))
        return out
    }
    function busSlotOfRow(row) { return root.busOrder.indexOf(row) }
    // The style half of the same bridge (see busOrder).
    readonly property var styleOrder: {
        root.modelsRev
        const out = []
        for (let i = 0; i < root.styleRows.length; ++i) out.push(Number(root.styleRows[i].row))
        return out
    }
    function styleSlotOfRow(row) { return root.styleOrder.indexOf(row) }
    function styleRowOf(key) { return Number(key.substring(6)) }
    // The ROSTER row a key names — what data reads and every model call take
    // (rowOf answers the SLOT, which is geometry).
    function busRowOf(key) { return Number(key.substring(4)) }
    function busGroupTop(g) {
        let y = root.colHeaderH
        const groups = root.busGroups
        for (let i = 0; i < g && i < groups.length; ++i)
            y += root.groupLabelH + groups[i].rows.length * (root.cardH + root.rowGap)
        return y
    }
    function busSlotTop(i) {
        let y = root.colHeaderH
        let at = 0
        const groups = root.busGroups
        for (let g = 0; g < groups.length; ++g) {
            const n = groups[g].rows.length
            y += root.groupLabelH
            if (i < at + n) return y + (i - at) * (root.cardH + root.rowGap)
            y += n * (root.cardH + root.rowGap)
            at += n
        }
        return y
    }
    // The card's y from its ROSTER row (the number everything else uses).
    function busTopOfRow(row) {
        const slot = root.busSlotOfRow(row)
        return slot < 0 ? -1 : root.busSlotTop(slot)
    }
    readonly property int busColumnH: root.colHeaderH
        + root.busGroups.length * root.groupLabelH
        + root.busRows.length * (root.cardH + root.rowGap)
        + root.rowGap

    // ---- Canvas geometry. ONE set of formulas for both the cards and the port
    readonly property int colHeaderH: 52
    readonly property int cardH: 56
    readonly property int rowGap: 10
    readonly property int gutter: 44
    readonly property int columnCount: root.screensShown ? 4 : 3
    readonly property real minBoardW: root.columnCount * 130 + (root.columnCount - 1) * root.gutter

    readonly property real boardW: Math.max(flick.width, root.minBoardW)
    readonly property real boardPad: 24
    readonly property real colMaxW: 240
    readonly property real colW: Math.min(root.colMaxW,
        (root.boardW - root.gutter * (root.columnCount - 1) - root.boardPad * 2) / root.columnCount)
    readonly property real groupLeft: Math.max(root.boardPad,
        (root.boardW - (root.columnCount * root.colW + root.gutter * (root.columnCount - 1))) / 2)
    readonly property int addBtnSize: 22
    function columnHeight(rows) {
        return root.colHeaderH + rows * (root.cardH + root.rowGap) + root.rowGap
    }
    // The segment labels are one short line each.
    readonly property int groupLabelH: 18
    readonly property int sinkColumnH: root.colHeaderH
        + root.sinkGroups.length * root.groupLabelH
        + root.sinkRows.length * (root.cardH + root.rowGap)
        + root.rowGap
    readonly property real boardH: Math.max(
        Math.max(root.busColumnH, root.columnHeight(root.screenRows.length)),
        Math.max(root.stylesColumnH, root.sinkColumnH)) + 10

    // Outputs is column 3 in the layer order. With Screens off it sits in slot 2, the
    // slot Screens would have taken.
    function columnX(column) {
        const slot = !root.screensShown && column > 2 ? column - 1 : column
        return root.groupLeft + slot * (root.colW + root.gutter)
    }
    function rowTop(row) { return root.colHeaderH + row * (root.cardH + root.rowGap) }
    function gateTop(i) {
        return root.colHeaderH + root.groupLabelH + i * (root.cardH + root.rowGap)
    }
    function styleTop(row) {
        return root.colHeaderH + root.groupLabelH
             + root.gateCards.length * (root.cardH + root.rowGap)
             + root.groupLabelH + row * (root.cardH + root.rowGap)
    }
    readonly property int stylesColumnH: root.colHeaderH + 2 * root.groupLabelH
        + (root.gateCards.length + root.styleRows.length) * (root.cardH + root.rowGap)
        + root.rowGap
    // The y of the segment label above group `g`.
    function sinkGroupTop(g) {
        let y = root.colHeaderH
        const groups = root.sinkGroups
        for (let i = 0; i < g && i < groups.length; ++i)
            y += root.groupLabelH + groups[i].rows.length * (root.cardH + root.rowGap)
        return y
    }
    // The y of the card at FLAT sink index `i` — and, for i == the row count,
    // the y the "add output" tile takes (just under the last card).
    function sinkSlotTop(i) {
        let y = root.colHeaderH
        let at = 0
        const groups = root.sinkGroups
        for (let g = 0; g < groups.length; ++g) {
            const n = groups[g].rows.length
            y += root.groupLabelH
            if (i < at + n) return y + (i - at) * (root.cardH + root.rowGap)
            y += n * (root.cardH + root.rowGap)
            at += n
        }
        return y
    }
    function cardTopOf(key) {
        const c = root.columnOf(key)
        const r = root.rowOf(key)
        if (c < 0 || r < 0) return -1
        // The gate cards are NOT style rows: they sit in the column's first
        // segment, above the STYLE TEMPLATES marker.
        if (key.indexOf("gate:") === 0)
            return root.gateTop(r)
        // `r` is a SLOT (see rowOf), so the board's own slot geometry answers.
        return c === 0 ? root.busSlotTop(r)
             : c === 3 ? root.sinkSlotTop(r)
             : c === 1 ? root.styleTop(r) : root.rowTop(r)
    }

    // ---- Creating a layer from the canvas ------------------------------------
    property string addMenu: ""
    property Item addAnchor: null
    // Which panel a column's "+" owns: the two roster LISTS (buses, styles) and
    // the Outputs transport picker. Screens has no "+" yet.
    function addMenuFor(column) {
        return column === 0 ? "bus"
             : column === 1 ? "style"
             : column === 3 ? "output" : ""
    }
    onAddMenuChanged: {
        if (root.addMenu === "bus" && root.addAnchor)
            busAddMenu.openAt(root.addAnchor, 0, root.addAnchor.height + 4, root)
        else if (busAddMenu.visible)
            busAddMenu.visible = false
    }
    function beginAdd(column, anchorItem) {
        const menu = root.addMenuFor(column)
        if (menu.length === 0)
            return
        if (menu === "output") {
            root.toggleAddMenu("output")
            return
        }
        if (menu === "style") {
            root.addMenu = ""
            root.openStylePicker()
            return
        }
        if (!anchorItem)
            return
        root.addAnchor = anchorItem
        // The same "+" closes the list it opened.
        root.addMenu = root.addMenu === menu ? "" : menu
    }
    // What the Buses "+" offers: every bus not on the board yet, then New bus. (The Styles "+" opens Select style.)
    readonly property var addBusMenuItems: {
        root.modelsRev
        const out = []
        for (let i = 0; i < root.unboardedBuses.length; ++i) {
            const row = root.unboardedBuses[i]
            const bus = root.busRoster[row]
            out.push({ id: row, label: String(bus.name || ""),
                       trailing: root.typeLabel(bus.type) })
        }
        if (out.length > 0)
            out.push({ divider: true })
        out.push({ id: -1, label: qsTr("New bus…") })
        return out
    }
    function pickAddBus(item) {
        root.addMenu = ""
        const id = (item && item.id !== undefined && item.id !== null) ? Number(item.id) : -1
        if (id < 0)
            busPicker.open = true
        else
            BusListModel.setBusOnBoard(id, true)
    }

    // ---- Styles: picked from the roster, never drawn onto the canvas -------
    function openStylePicker() { stylePicker.open = true }
    function addNewStyle() {
        StyleListModel.addStyle()
        StyleListModel.setOnBoard(StyleListModel.rowCount() - 1, true)
    }
    function markStyle(styleId) {
        const at = root.styleById(String(styleId || ""))
        if (at < 0) return
        root.hoveredNode = root.keyForStyle(at)
    }

    // ---- Configure an output: the OLD Outputs dialog, per transport ---------
    property int editOutputRow: -1
    property bool outputDialogShown: false
    property string outName: ""
    property string outKind: "HDMI"
    property string outRes: "1920 × 1080"
    property string outRefresh: "60 Hz"
    property string outPattern: "smpte"
    property string outDisplay: ""
    property bool outLocked: false
    property bool outStayOnTop: false
    property string outAudioDevice: ""
    // A Recording / Streaming output has no display, mode or test pattern: it is its
    // name and the PRESET it records / streams with. `outPresetId` is that pick.
    property string outPresetId: ""
    readonly property bool outIsPreset:
        root.outKind.toUpperCase() === "REC" || root.outKind.toUpperCase() === "STREAM"
    readonly property bool outIsHdmi: root.outKind.toUpperCase() === "HDMI"
    readonly property bool outHasDisplay:
        root.outKind.toUpperCase() === "HDMI" || root.outKind.toUpperCase() === "SDI"

    function openAddOutput(kind) {
        root.addMenu = ""
        root.editOutputRow = -1
        root.outName = ""
        root.outKind = String(kind || "HDMI").toUpperCase()
        root.outRes = "1920 × 1080"
        root.outRefresh = "60 Hz"
        root.outPattern = "smpte"
        root.outDisplay = ""
        root.outLocked = false
        root.outStayOnTop = false
        root.outAudioDevice = ""
        // A Recording / Streaming popup opens ready to add: the first free preset picked, the output named after it.
        const presets = root.presetsFor(root.outKind).filter((p) => root.presetHolder(p.presetId, -1) === "")
        root.outPresetId = presets.length > 0 ? presets[0].presetId : ""
        if (presets.length > 0)
            root.outName = presets[0].name
        root.outputDialogShown = true
    }
    function openEditOutput(row) {
        if (row < 0 || row >= OutputListModel.rowCount())
            return
        const o = OutputListModel.getOutput(row)
        // A speaker output has no screen form: it is a device, a volume and effects — the speakers' own dialog.
        if (String(o.kind || "").toUpperCase() === "SPEAKER") {
            speakersDialog.openSettings(row)
            return
        }
        root.editOutputRow = row
        root.outName = String(o.name || "")
        root.outKind = String(o.kind || "HDMI").toUpperCase()
        root.outRes = String(o.res || "") !== "" ? String(o.res) : "1920 × 1080"
        root.outRefresh = String(o.refresh || "") !== "" ? String(o.refresh) : "60 Hz"
        root.outPattern = String(o.testPattern || "") !== "none" ? String(o.testPattern) : "smpte"
        root.outDisplay = String(o.screenName || "")
        root.outLocked = o.boundsLocked === true
        root.outStayOnTop = o.stayOnTop === true
        root.outAudioDevice = o.audioDevice !== undefined && o.audioDevice !== null
            ? String(o.audioDevice) : ""
        root.outPresetId = String(o.presetId || "")
        root.outputDialogShown = true
    }
    // CAN THIS COMPUTER CARRY IT? Asked while an output is being added or changed: it is counted together
    // with every output that is switched on, from what the hardware view measured. It warns, and asks for a
    // deliberate "Add anyway" — it never switches anything off.
    readonly property var outCapacity: {
        Deps.on(root.modelsRev)
        Deps.on(CapacityService.revision)
        if (!root.outputDialogShown)
            return { level: "fine", message: "" }
        return CapacityService.assess(root.outKind, root.outRes, root.outRefresh, root.outPresetId,
                                      root.editOutputRow)
    }
    function submitOutput() {
        // MORE THAN THIS COMPUTER CAN CARRY: it is saved as a draft, switched off, so it takes nothing from the
        // machine. An existing output is switched off BEFORE the new settings reach it.
        const draft = root.outCapacity.level === "over"
        if (draft && root.editOutputRow >= 0) {
            const row = root.editOutputRow
            const wasOn = OutputListModel.getOutput(row).isEnabled === true
            const node = "out:" + String(OutputListModel.getOutput(row).id)
            if (!OutputListModel.saveAsDraft(row)) {
                EventBus.notify(qsTr("This is the only output that is on, so it cannot be saved as a draft. Pick lower settings."),
                                "warning", qsTr("Outputs"), "outputs.capacity")
                return
            }
            if (wasOn && root.takeNode === node)
                RecordingService.stopRecording()
        }
        if (draft)
            EventBus.notify(qsTr("Saved as a draft: it is switched off, so it takes nothing from this computer. Switch it on in Routing when there is room."),
                            "warning", qsTr("Outputs"), "outputs.capacity")
        // A Recording / Streaming output is only a name and its preset.
        if (root.outIsPreset && root.editOutputRow >= 0) {
            if (root.outName !== "")
                OutputListModel.renameOutput(root.editOutputRow, root.outName)
            OutputListModel.setPresetId(root.editOutputRow, root.outPresetId)
            root.outputDialogShown = false
            root.editOutputRow = -1
            RoutingService.refresh()
            return
        }
        if (root.outIsPreset) {
            const added = OutputListModel.rowCount()
            OutputListModel.addScreen(root.outName !== "" ? root.outName : PresetListModel.nameOf(root.outPresetId),
                                      root.outKind, "", "", "none", draft)
            OutputListModel.setPresetId(added, root.outPresetId)
            root.outputDialogShown = false
            RoutingService.refresh()
            return
        }
        const row = root.editOutputRow >= 0 ? root.editOutputRow
                                            : OutputListModel.rowCount()
        if (root.editOutputRow < 0)
            OutputListModel.addScreen(root.outName, root.outKind, root.outRes,
                                      root.outRefresh, root.outPattern, draft)
        else if (root.outName !== "")
            OutputListModel.renameOutput(row, root.outName)
        // The rest are setters on a row that now exists, in the same order
        // Settings · Outputs applies them.
        OutputListModel.setResolution(row, root.outRes)
        OutputListModel.setRefresh(row, root.outRefresh)
        OutputListModel.setTestPattern(row, root.outPattern)
        // Before the display rules, because setAudioDevice re-asks the routing
        // pass and that pass rewrites the row's plays-locally flag from it.
        OutputListModel.setAudioDevice(row, root.outAudioDevice)
        if (root.outHasDisplay) {
            OutputListModel.setScreenName(row, root.outDisplay)
            OutputListModel.setBoundsLocked(row, root.outLocked)
        }
        if (root.outIsHdmi)
            OutputListModel.setStayOnTop(row, root.outStayOnTop)
        root.outputDialogShown = false
        root.editOutputRow = -1
        RoutingService.refresh()
    }
    readonly property var outputKinds: {
        Deps.on(root.modelsRev)
        Deps.on(root.addMenu)   // which presets are free is read afresh each time the picker opens
        // `group` says which block of the picker an entry sits in; `icon` is its glyph.
        const out = [
            { group: "video", icon: "presentation", kind: "HDMI", label: qsTr("HDMI"),
              note: qsTr("A monitor or projector — pick its display next") },
            { group: "video", icon: "layers", kind: "SDI", label: qsTr("SDI"),
              note: qsTr("A capture card's output") },
            { group: "video", icon: "link", kind: "NDI", label: qsTr("NDI"),
              note: qsTr("Video and sound over the network") },
            { group: "sound", icon: "volume2", kind: "SPEAKER", label: qsTr("Speaker"),
              note: qsTr("Sound on any device you choose — add as many as you like") }
        ]
        // One row each, however many presets there are: the preset is picked in the popup the row opens.
        const captures = [
            { kind: "REC", icon: "fileText", label: qsTr("Recording"),
              note: qsTr("Save the show to a file — video or sound") },
            { kind: "STREAM", icon: "activity", label: qsTr("Streaming"),
              note: qsTr("Send the show to a live streaming service") }
        ]
        for (let c = 0; c < captures.length; ++c) {
            const entry = captures[c]
            // No preset to pick: the row says why and leads to where one is made.
            const all = root.presetsFor(entry.kind)
            const free = all.filter((p) => root.presetHolder(p.presetId, -1) === "")
            out.push({ group: "capture", icon: entry.icon, kind: free.length === 0 ? "PRESETS" : entry.kind,
                       label: entry.label,
                       note: all.length === 0 ? qsTr("No presets yet — make one in Settings · Recording")
                             : free.length === 0 ? qsTr("Every preset is in use — make another one")
                                                 : entry.note })
        }
        return out
    }
    // The presets an output of this kind can use. A Recording output takes a recording preset or an audio one.
    function presetsFor(kind) {
        const k = String(kind || "").toUpperCase()
        if (k === "STREAM")
            return PresetListModel.presetsOfKind("streaming")
        if (k === "REC")
            return PresetListModel.presetsOfKind("recording").concat(PresetListModel.presetsOfKind("audio"))
        return []
    }
    // ONE OUTPUT PER PRESET: two streaming to one channel, or two writing one preset's files, only get in each
    // other's way. The name of the output (other than `exceptRow`) that has this preset, "" while it is free.
    function presetHolder(presetId, exceptRow) {
        for (let r = 0; r < OutputListModel.rowCount(); ++r) {
            if (r === exceptRow)
                continue
            const o = OutputListModel.getOutput(r)
            if (String(o.presetId || "") === presetId)
                return String(o.name || "")
        }
        return ""
    }
    // The same entries in the picker's three blocks, in order, empty blocks left out.
    readonly property var outputSections: {
        const titles = { video: qsTr("Screens and video"), sound: qsTr("Sound"),
                         capture: qsTr("Record and stream") }
        const order = ["video", "sound", "capture"]
        const entries = root.outputKinds
        const out = []
        for (let g = 0; g < order.length; ++g) {
            const items = entries.filter((e) => e.group === order[g])
            if (items.length > 0)
                out.push({ title: titles[order[g]], items: items })
        }
        return out
    }
    function toggleAddMenu(which) {
        root.addMenu = root.addMenu === which ? "" : which
    }
    // `entry` is one of outputKinds' rows.
    function addOutput(entry) {
        const k = String(entry.kind || "").toUpperCase()
        if (k.length === 0) return
        // No preset of that kind exists: the picker's own entry says so, and the
        // place that makes one is Settings · Recording.
        if (k === "PRESETS") {
            root.addMenu = ""
            root.sectionRequested("recording")
            return
        }
        // A speaker output is made at once and its own dialog opens on it: pick the device, set the volume.
        if (k === "SPEAKER") {
            root.addMenu = ""
            const row = OutputListModel.rowCount()
            OutputListModel.addScreen(qsTr("Speaker"), "SPEAKER", "", "", "none", false)
            RoutingService.refresh()
            speakersDialog.openSettings(row)
            return
        }
        root.openAddOutput(k)
    }

    // ---- Card right-click ----------------------------------------------------
    property string menuKey: ""
    property int deleteOutputRow: -1
    // The output waiting for "switch it on anyway?", and why it is asked (see toggleOutputEnabled).
    property int switchOnRow: -1
    property string switchOnMessage: ""

    function menuFor(key) {
        const layer = root.columnOf(key)
        if (layer === 0) {
            return [
                { id: "edit", label: qsTr("Edit on Audio & Video") },
                { id: "duplicate", label: qsTr("Duplicate bus") },
                { divider: true },
                // Off the board, on it — the card goes, the bus does not.
                { id: "unboard", label: qsTr("Remove from routing") },
                { id: "delete", label: qsTr("Delete bus"), danger: true }
            ]
        }
        if (layer === 1) {
            return [
                { id: "edit", label: qsTr("Edit style") },
                { id: "duplicate", label: qsTr("Duplicate style") },
                { divider: true },
                // Off the board, on it — the card goes, the style does not.
                { id: "unboard", label: qsTr("Remove from routing") },
                { id: "delete", label: qsTr("Delete style"), danger: true }
            ]
        }
        const row = Number(key.substring(4))
        const o = root.outputByRow(row)
        // The speakers are the app's own: they are set up and switched, never deleted.
        if (o && o.system)
            return [
                { id: "edit", label: qsTr("Edit speakers") },
                { id: "toggleSpeakers", label: o.enabled === false
                    ? qsTr("Turn speakers on") : qsTr("Turn speakers off") }
            ]
        // An extra speaker output: sound on a device of its own. No picture, so no overlay / media gates and no wire
        // to the Speakers card.
        if (o && String(o.kind || "").toUpperCase() === "SPEAKER") {
            const items = [{ id: "edit", label: qsTr("Edit speaker") }]
            if (Number(o.audioBus) >= 0)
                items.push({ id: "unwireAudio", label: qsTr("Unwire audio") })
            items.push({ divider: true })
            items.push({ id: "delete", label: qsTr("Delete speaker"), danger: true })
            return items
        }
        const gateItems = []
        if (o) {
            gateItems.push({ id: "toggleOverlay", label: o.showOverlay === false
                ? qsTr("Show overlays on this output")
                : qsTr("Hide overlays on this output") })
            gateItems.push({ id: "toggleMedia", label: o.showMedia === false
                ? qsTr("Show media on this output")
                : qsTr("Hide media on this output") })
            gateItems.push({ id: "toggleDynamic", label: o.showDynamic === false
                ? qsTr("Show dynamic shows on this output")
                : qsTr("Hide dynamic shows on this output") })
        }
        if (layer === 2) {
            const items = [{ id: "edit", label: qsTr("Configure output") }]
            if (gateItems.length > 0) {
                items.push({ divider: true })
                for (let i = 0; i < gateItems.length; ++i) items.push(gateItems[i])
            }
            if (o && Number(o.videoBus) >= 0) {
                items.push({ divider: true })
                items.push({ id: "unwireVideo", label: qsTr("Unwire video") })
            }
            if (o && String(o.styleId || "").length > 0)
                items.push({ id: "unwireStyle", label: qsTr("Take the style off") })
            // No Delete here: a screen is deleted on Settings · Screens, where
            // its display binding and its window are in view.
            return items
        }
        const kind = String(o ? o.kind : "").toUpperCase()
        const items = [{ id: "edit", label: qsTr("Configure output") }]
        // The preset it wears is edited on Settings · Recording.
        if (kind === "REC" || kind === "STREAM")
            items.push({ id: "editRecording", label: qsTr("Edit presets") })
        if (o && Number(o.videoBus) >= 0)
            items.push({ id: "unwireVideo", label: qsTr("Unwire video") })
        if (o && Number(o.audioBus) >= 0)
            items.push({ id: "unwireAudio", label: qsTr("Unwire audio") })
        // The wire to the Speakers card, as a menu item for anyone who would rather not drag.
        if (o)
            items.push({ id: "toggleOutputSpeakers", label: o.onSpeakers === true
                ? qsTr("Stop hearing this output on the speakers")
                : qsTr("Hear this output on the speakers") })
        if (gateItems.length > 0) {
            items.push({ divider: true })
            for (let i = 0; i < gateItems.length; ++i) items.push(gateItems[i])
        }
        if (items.length > 0)
            items.push({ divider: true })
        items.push({ id: "delete", label: qsTr("Delete output"), danger: true })
        return items
    }

    function nodeName(key) {
        const layer = root.columnOf(key)
        const row = root.rowOf(key)
        if (layer === 0)
            return String((root.busRoster[root.busRowOf(key)] || {}).name || "")
        if (layer === 1)
            return String((root.styleRoster[root.styleRowOf(key)] || {}).name || "")
        const o = root.outputByRow(Number(key.substring(4)))
        return o ? String(o.name || "") : ""
    }
    function nodeSummary(key) {
        const layer = root.columnOf(key)
        const row = root.rowOf(key)
        if (layer === 0) {
            const bus = root.busRoster[root.busRowOf(key)]
            return qsTr("Bus · %1").arg(bus ? root.typeLabel(bus.type) : "")
        }
        if (layer === 1) {
            const style = root.styleRoster[root.styleRowOf(key)]
            return qsTr("Style · %1").arg(style ? root.styleSubtitle(style) : "")
        }
        const o = root.outputByRow(Number(key.substring(4)))
        if (!o)
            return ""
        if (layer === 2)
            return qsTr("Screen · %1").arg(String(o.kind || "") + (o.res ? " · " + o.res : ""))
        return qsTr("Output · %1").arg(root.sinkSubtitle(o))
    }

    function openCardMenu(key, card, x, y) {
        const layer = root.columnOf(key)
        if (layer < 0 || !card)
            return
        // A gate card has no menu: its whole surface is the dot its wire leaves
        // from, and the wire is the setting. Nothing to edit, rename or delete.
        if (key.indexOf("gate:") === 0)
            return
        root.menuKey = key
        cardMenu.headerTitle = root.nodeName(key)
        cardMenu.headerSubtitle = root.nodeSummary(key)
        cardMenu.model = root.menuFor(key)
        cardMenu.openAt(card, x, y)
    }

    function editNode(key) {
        // A gate card has no editor page to hop to (its setting is a wire).
        if (key.indexOf("gate:") === 0)
            return
        const layer = root.columnOf(key)
        if (layer === 0)
            root.sectionRequested("av")
        else if (layer === 1) {
            // THE STYLE ITSELF: its Edit Style window opens on the Styles page, not just the page.
            const styleId = String(StyleListModel.getStyle(root.styleRowOf(key)).id ?? "")
            if (styleId !== "")
                root.styleEditRequested(styleId)
            else
                root.sectionRequested("styles")
        } else if (layer === 2 || layer === 3) {
            const o = root.outputByRow(Number(key.substring(4)))
            if (o && o.system)
                speakersDialog.openSettings()
            else
                root.openEditOutput(Number(key.substring(4)))
        }
    }

    function actOnCard(id) {
        const key = root.menuKey
        root.menuKey = ""
        if (!key || !id)
            return
        const layer = root.columnOf(key)
        // ROSTER rows: these are model calls, not geometry.
        if (layer === 0) {
            const row = root.busRowOf(key)
            if (id === "edit") root.editNode(key)
            else if (id === "duplicate") BusListModel.duplicateBus(row)
            else if (id === "delete") BusListModel.deleteBus(row)   // undoable: the toast carries Undo
            else if (id === "unboard") BusListModel.setBusOnBoard(row, false)
            return
        }
        if (layer === 1) {
            const styleRow = root.styleRowOf(key)
            if (id === "edit") root.editNode(key)
            else if (id === "duplicate") StyleListModel.duplicateStyle(styleRow)
            else if (id === "delete") StyleListModel.removeStyle(styleRow)
            else if (id === "unboard") StyleListModel.setOnBoard(styleRow, false)
            return
        }
        const rosterRow = Number(key.substring(4))
        if (layer === 2) {
            if (id === "edit") root.editNode(key)
            else if (id === "unwireVideo") RoutingService.assignBus(rosterRow, "video", -1)
            else if (id === "unwireStyle") OutputListModel.setStyle(rosterRow, "")
            return
        }
        if (id === "edit") root.editNode(key)
        else if (id === "toggleSpeakers") root.toggleOutputEnabled(rosterRow)
        else if (id === "editRecording") root.sectionRequested("recording")
        else if (id === "unwireVideo") RoutingService.assignBus(rosterRow, "video", -1)
        else if (id === "unwireAudio") RoutingService.assignBus(rosterRow, "audio", -1)
        else if (id === "toggleOutputSpeakers") {
            const o = root.outputByRow(rosterRow)
            RoutingService.setOutputOnSpeakers(rosterRow, !(o && o.onSpeakers === true))
        }
        else if (id === "toggleOverlay") {
            const o = root.outputByRow(rosterRow)
            OutputListModel.setShowOverlay(rosterRow, !(o && o.showOverlay !== false))
        }
        else if (id === "toggleMedia") {
            const o = root.outputByRow(rosterRow)
            OutputListModel.setShowMedia(rosterRow, !(o && o.showMedia !== false))
        }
        else if (id === "toggleDynamic") {
            const o = root.outputByRow(rosterRow)
            OutputListModel.setShowDynamic(rosterRow, !(o && o.showDynamic !== false))
        }
        else if (id === "delete") root.deleteOutputRow = rosterRow
    }

    readonly property string mediaGateKey: "gate:media"
    function portOffset(key, kind) {
        // The Media card stacks its permission dot over its sound dot (its sound wires sit with the audio ones).
        if (key === root.mediaGateKey) return kind === "audio" ? 11 : -11
        if (!root.cardHasTwoDots(key)) return 0
        if (kind === "video") return -11
        if (kind === "audio") return 11
        return 0
    }
    function cardHasTwoDots(key) {
        const c = root.columnOf(key)
        // A BUS stacks two dots only when it carries both signals; an audio-only
        // or video-only bus has one, so it sits on the centreline.
        if (c === 0) {
            const row = Number(key.substring(4))
            return root.busHasVideo(row) && root.busHasAudio(row)
        }
        if (c !== 3) return false
        const o = root.outputByRow(Number(key.substring(4)))
        if (o === null) return false
        // ...and so does an output that accepts ONE signal (a video-only display,
        // the speaker endpoint), for the same reason: the stack is for the pair.
        return !!(o.acceptsVideo && o.acceptsAudio)
    }

    // ---- Node keys -----------------------------------------------------------
    function outputByRow(row) {
        const rows = root.outputRows
        for (let i = 0; i < rows.length; ++i)
            if (Number(rows[i].row) === row) return rows[i]
        return null
    }
    function toggleOutputEnabled(row) {
        const output = root.outputByRow(Number(row))
        if (!output) return
        if (output.system)
            RoutingService.setSpeakersEnabled(output.enabled !== true)
        else {
            // Switching on more than this computer is likely to manage (a draft, as a rule) is asked first.
            if (output.enabled !== true) {
                const o = OutputListModel.getOutput(Number(output.row))
                const verdict = CapacityService.assess(String(o.kind || ""), String(o.res || ""),
                                                       String(o.refresh || ""), String(o.presetId || ""),
                                                       Number(output.row))
                if (verdict.level === "over") {
                    root.switchOnMessage = String(verdict.message)
                    root.switchOnRow = Number(output.row)
                    return
                }
            }
            if (!OutputListModel.setEnabled(Number(output.row), output.enabled !== true)) {
                EventBus.notify(qsTr("At least one output card must remain enabled."),
                                "warning", qsTr("Outputs"), "outputs.lastEnabled")
                return
            }
            if (output.enabled === true && root.takeNode === root.sinkNodeId(output))
                RecordingService.stopRecording()
        }
    }
    function styleById(id) {
        if (!id) return -1
        for (let i = 0; i < root.styleRoster.length; ++i)
            if (String(root.styleRoster[i].id) === String(id)) return i
        return -1
    }

    function columnOf(key) {
        if (key.indexOf("bus:") === 0) return 0
        if (key.indexOf("style:") === 0 || key.indexOf("gate:") === 0) return 1
        if (key.indexOf("out:") === 0) {
            const o = root.outputByRow(Number(key.substring(4)))
            return o === null ? -1 : (o.screen && root.screensShown ? 2 : 3)
        }
        return -1
    }
    // The row this key occupies WITHIN ITS COLUMN — the filtered index, which is
    // what the geometry formulas want.
    function rowOf(key) {
        // SLOTS, not roster rows: everything below measures the DRAWN column, and
        // the board shows only the items the operator added (see busRows).
        if (key.indexOf("bus:") === 0) return root.busSlotOfRow(Number(key.substring(4)))
        if (key.indexOf("style:") === 0) return root.styleSlotOfRow(Number(key.substring(6)))
        if (key.indexOf("gate:") === 0) {
            const id = key.substring(5)
            for (let i = 0; i < root.gateCards.length; ++i)
                if (root.gateCards[i].key === id) return i
            return -1
        }
        if (key.indexOf("out:") === 0) {
            const row = Number(key.substring(4))
            const list = root.columnOf(key) === 2 ? root.screenRows : root.sinkFlat
            for (let i = 0; i < list.length; ++i)
                if (Number(list[i].row) === row) return i
            return -1
        }
        return -1
    }
    function keyForOutput(row) { return "out:" + String(row) }
    function keyForGate(index) {
        const card = root.gateCards[index]
        return card ? "gate:" + card.key : ""
    }
    function keyForStyle(index) { return "style:" + String(index) }
    function keyForBus(index) { return "bus:" + String(index) }

    function isSystem(key) {
        if (key.indexOf("out:") !== 0) return false
        const o = root.outputByRow(Number(key.substring(4)))
        return o !== null && o.system
    }

    // The canvas point a signal's dot occupies on `key`'s incoming or outgoing
    // edge — the ONE place a wire's endpoint comes from.
    function portPoint(key, kind, side) {
        const c = root.columnOf(key)
        const top = root.cardTopOf(key)
        if (c < 0 || top < 0) return null
        return {
            // The speaker dots sit on the RIGHT edge of both cards (the wire loops outside the column).
            x: (side === "out" || kind === "speaker") ? root.columnX(c) + root.colW : root.columnX(c),
            y: top + root.cardH / 2 + root.portOffset(key, kind)
        }
    }

    // ---- Signals -------------------------------------------------------------
    function busType(index) {
        const bus = root.busRoster[index]
        return bus ? String(bus.type || "audio") : "audio"
    }
    function busHasVideo(index) {
        const bus = root.busRoster[index]
        return !bus || bus.type !== "audio"
    }
    function busHasAudio(index) { void index; return true }
    function busSourceCount(index) {
        const bus = root.busRoster[index]
        if (!bus) return 0
        return bus.routedAudioInputs.length + bus.routedVideoSources.length
    }
    function busOutputCount(index) {
        let n = 0
        const rows = root.outputRows
        for (let i = 0; i < rows.length; ++i) {
            if (root.videoBusesOf(rows[i]).indexOf(index) >= 0
                    || root.audioBusesOf(rows[i]).indexOf(index) >= 0) n++
        }
        return n
    }
    function outputAccepts(row, kind) {
        const o = root.outputByRow(row)
        if (o === null) return false
        return kind === "audio" ? o.acceptsAudio === true : o.acceptsVideo === true
    }
    function audioBusesOf(o) {
        if (!o) return []
        if (o.audioBuses !== undefined && o.audioBuses !== null) {
            const list = []
            for (let i = 0; i < o.audioBuses.length; ++i)
                list.push(Number(o.audioBuses[i]))
            return list
        }
        return Number(o.audioBus) >= 0 ? [Number(o.audioBus)] : []
    }
    function visibleAudioBusesOf(o) {
        return root.audioBusesOf(o).filter(row => root.busRoster[row] && root.busRoster[row].onBoard === true)
    }
    function videoBusesOf(o) {
        if (!o) return []
        if (o.videoBuses !== undefined && o.videoBuses !== null) {
            const list = []
            for (let i = 0; i < o.videoBuses.length; ++i)
                list.push(Number(o.videoBuses[i]))
            return list
        }
        return Number(o.videoBus) >= 0 ? [Number(o.videoBus)] : []
    }
    function screenFeedsOf(o) {
        if (!root.screensShown || !o || o.screenFeeds === undefined || o.screenFeeds === null) return []
        const list = []
        for (let i = 0; i < o.screenFeeds.length; ++i)
            list.push(Number(o.screenFeeds[i]))
        return list
    }
    function styleNameFor(id) {
        const at = root.styleById(id)
        return at >= 0 ? String(root.styleRoster[at].name) : ""
    }
    function styleScreenCount(index) {
        const id = root.styleRoster[index] ? String(root.styleRoster[index].id) : ""
        if (id.length === 0) return 0
        let n = 0
        const rows = root.outputRows
        for (let i = 0; i < rows.length; ++i)
            if (!rows[i].system && String(rows[i].styleId) === id) n++
        return n
    }

    function wireColor(kind) {
        if (kind === "audio" || kind === "speaker") return Theme.wireAudio
        // A gate wire is a LOOK decision (may this output paint the overlay /
        // media layer), so it wears the style colour rather than a signal's.
        if (kind === "style" || kind === "gate") return Theme.wireStyle
        return Theme.wireVideo
    }

    // ---- IS DATA REALLY MOVING THROUGH THIS CARD? ---------------------------------------
    function cardLiveState(key) {
        void root.modelsRev
        void LiveOutputService.inputRev
        void LiveOutputService.feedHealthRev
        const k = String(key || "")
        if (k.indexOf("bus:") === 0) {
            const row = root.busRowOf(k)
            if (root.busSourceCount(row) === 0 && root.busOutputCount(row) === 0)
                return -1   // an empty bus has nothing to be idle about
            const mix = root.busChannelMix(row)
            const sound = Math.max(mix[0], mix[1]) > 0.01
            const picture = root.busHasVideo(row) && root.busVideoValue(row) > 0
            return (sound || picture) ? 1 : 0
        }
        if (k === "gate:overlay")
            return (LiveOutputService.activeOverlays || []).length > 0 ? 1 : 0
        if (k === "gate:media")
            return LiveOutputService.mediaOnAir === true ? 1 : 0
        if (k === "gate:dynamic")
            return String((LiveOutputService.onAirSlide || {}).showCategory || "") === "Dynamic shows" ? 1 : 0
        if (k.indexOf("style:") === 0) {
            const index = root.styleRowOf(k)
            if (!root.textOnProgram || root.styleScreenCount(index) === 0)
                return 0
            // The text reaches an output when that output WEARS this style and is switched on. It is
            // NOT a feed-health question: feed health only samples rows with their own frame buffer, so
            // it read "not receiving" for the very outputs that were plainly showing the text (it is a
            // stall signal, not the delivery test).
            const id = String(root.styleRoster[index] ? root.styleRoster[index].id : "")
            const rows = root.outputRows
            for (let i = 0; i < rows.length; ++i)
                if (!rows[i].system && String(rows[i].styleId) === id && rows[i].enabled !== false)
                    return 1
            return 0
        }
        if (k.indexOf("out:") === 0) {
            const o = root.outputByRow(Number(k.substring(4)))
            if (!o)
                return -1
            if (o.system) {
                const buses = root.audioBusesOf(o)
                if (buses.length === 0)
                    return 0
                for (let i = 0; i < buses.length; ++i) {
                    const mix = root.busChannelMix(buses[i])
                    if (Math.max(mix[0], mix[1]) > 0.01)
                        return 1
                }
                return 0
            }
            return o.feedLive === true ? 1 : 0
        }
        return -1
    }

    // ---- IS THE PROGRAM CARRYING TEXT? ----------------------------------------------
    // ONE answer, asked by the style cards AND their wires (each used to keep its own copy of this).
    // It reads the PROGRAM's composition — staged or live — and asks whether it has CONTENT, instead
    // of asking one output's view of it:
    //   * `onAirSlide` is composed against a SINGLE output's style with that output's gates applied,
    //     and it stays empty until GO LIVE has run (`LiveOutputService::refreshOnAirSlide` needs a
    //     live session), so a routed style's dashed wire sat still with text plainly on the program —
    //     exactly the state the board exists to show;
    //   * `stagedSlide` is that same composition for the program BEFORE it goes live, which is what
    //     the operator is looking at while setting the board up.
    // Either of those can be empty for a TEMPLATE style (its blocks come from the style, not from the
    // slide), so the RAW composition — no style, no gates — is the fallback: the slide's own blocks.
    readonly property bool textOnProgram: {
        void root.modelsRev
        if (LiveOutputService.blackedOut === true)
            return false
        const live = LiveOutputService.live === true
        const candidates = live
            ? [LiveOutputService.onAirSlide, LiveOutputService.onAirSlideRaw]
            : [LiveOutputService.stagedSlide, LiveOutputService.stagedSlideRaw]
        for (const composed of candidates) {
            const blocks = (composed && composed.blocks) ? composed.blocks : []
            if (blocks.length > 0)
                return true
        }
        return false
    }

    // ---- IS MEDIA DATA MOVING? ----------------------------------------------------
    // A file on air is only PUSHING data while it plays: a paused video holds its last frame and a
    // still is one frame, so nothing travels and the flow overlay below stays off (the plain on-air
    // dash stays). mediaRev bumps per decoded frame, so this reads the player itself.
    readonly property bool mediaPushing: {
        Deps.on(LiveOutputService.mediaRev)
        return LiveOutputService.mediaOnAir === true
               && LiveOutputService.mediaIsVideo === true
               && LiveOutputService.mediaState === "playing"
    }

    // ---- How fast a wire's data moves ---------------------------------------------
    readonly property real kUncompressedKbps: 1536   // 48 kHz x 2 channels x 16 bit
    function outputFps(row) {
        if (row < 0 || row >= OutputListModel.rowCount()) return 60
        const o = OutputListModel.getOutput(row)
        const kind = String(o.kind || "").toUpperCase()
        if ((kind === "REC" || kind === "STREAM") && String(o.presetId || "") !== "") {
            const preset = PresetListModel.getPreset(PresetListModel.rowOfId(String(o.presetId)))
            const rate = parseInt(String((preset.config || {}).frameRate || ""))
            if (rate > 0) return rate
        }
        const hz = parseInt(String(o.refresh || ""))
        return hz > 0 ? hz : 60
    }
    function outputAudioKbps(row) {
        if (row < 0 || row >= OutputListModel.rowCount()) return root.kUncompressedKbps
        const o = OutputListModel.getOutput(row)
        if (String(o.presetId || "") !== "") {
            const preset = PresetListModel.getPreset(PresetListModel.rowOfId(String(o.presetId)))
            const cfg = preset.config || {}
            if (preset.kind === "audio" && cfg.format === "WAV") return root.kUncompressedKbps
            const kbps = parseInt(String(cfg.audioBitrate || ""))
            if (kbps > 0) return kbps
        }
        return root.kUncompressedKbps   // a screen or sender gets the mix as it is
    }
    function wireCycleMs(kind, toKey) {
        const key = String(toKey || "")
        const row = key.indexOf("out:") === 0 ? Number(key.substring(4)) : -1
        if (kind === "audio") {
            const kbps = root.outputAudioKbps(row)
            const factor = Math.log(kbps / 32 + 1) / Math.log(192 / 32 + 1)
            return Math.round(Math.max(300, Math.min(1800, 900 / Math.max(0.3, factor))))
        }
        const fps = root.outputFps(row)
        return Math.round(Math.max(250, Math.min(2800, 700 * 60 / Math.max(1, fps))))
    }

    // ---- Wires, derived from the engine's assignments ------------------------
    readonly property var wires: {
        root.modelsRev
        const out = []
        const rows = root.outputRows

        for (let i = 0; i < rows.length; ++i) {
            const o = rows[i]
            const to = root.keyForOutput(Number(o.row))
            const videos = root.videoBusesOf(o)
            const shown = Number(o.videoBus)
            for (let k = 0; k < videos.length; ++k) {
                const a = root.portPoint(root.keyForBus(videos[k]), "video", "out")
                const b = root.portPoint(to, "video", "in")
                if (a !== null && b !== null)
                    out.push({ from: root.keyForBus(videos[k]), to: to, kind: "video",
                               onAir: videos[k] === shown,
                               x1: a.x, y1: a.y, x2: b.x, y2: b.y })
            }
            const feeds = root.screenFeedsOf(o)
            for (let k = 0; k < feeds.length; ++k) {
                const a = root.portPoint(root.keyForOutput(feeds[k]), "video", "out")
                const b = root.portPoint(to, "video", "in")
                if (a !== null && b !== null)
                    out.push({ from: root.keyForOutput(feeds[k]), to: to, kind: "video",
                               x1: a.x, y1: a.y, x2: b.x, y2: b.y })
            }
            const audioBuses = root.audioBusesOf(o)
            for (let k = 0; k < audioBuses.length; ++k) {
                const a = root.portPoint(root.keyForBus(audioBuses[k]), "audio", "out")
                const b = root.portPoint(to, "audio", "in")
                if (a !== null && b !== null)
                    out.push({ from: root.keyForBus(audioBuses[k]), to: to, kind: "audio",
                               x1: a.x, y1: a.y, x2: b.x, y2: b.y })
            }
        }

        // style → screen, from the screen's own style id. Drawn left to right
        // like every other wire: styles are the column just LEFT of the screens.
        for (let i = 0; i < rows.length; ++i) {
            const o = rows[i]
            if (o.system || !o.styleId) continue
            const at = root.styleById(o.styleId)
            if (at < 0) continue
            const from = root.keyForStyle(at)
            const to = root.keyForOutput(Number(o.row))
            const a = root.portPoint(from, "style", "out")
            const b = root.portPoint(to, "style", "in")
            if (a === null || b === null) continue
            out.push({ from: from, to: to, kind: "style",
                       x1: a.x, y1: a.y, x2: b.x, y2: b.y })
        }

        for (let i = 0; i < rows.length; ++i) {
            const o = rows[i]
            if (o.system) continue
            const to = root.keyForOutput(Number(o.row))
            for (let g = 0; g < root.gateCards.length; ++g) {
                const gate = root.gateCards[g].key
                if (!root.gateOpen(o, gate)) continue
                const from = root.keyForGate(g)
                const a = root.portPoint(from, "gate", "out")
                const b = root.portPoint(to, "style", "in")
                if (a === null || b === null) continue
                out.push({ from: from, to: to, kind: "gate",
                           x1: a.x, y1: a.y, x2: b.x,
                           y2: b.y + (gate === "overlay" ? -6 : gate === "media" ? 6 : 12) })
            }
        }

        // Media card → output / Speakers: where a played file is HEARD (RoutingService "mediaSound"), drawn as an
        // audio wire into the destination's audio dot — the same wire a bus's sound makes.
        for (let i = 0; i < rows.length; ++i) {
            const o = rows[i]
            if (o.mediaSound !== true) continue
            const to = root.keyForOutput(Number(o.row))
            const a = root.portPoint(root.mediaGateKey, "audio", "out")
            const b = root.portPoint(to, "audio", "in")
            if (a === null || b === null) continue
            out.push({ from: root.mediaGateKey, to: to, kind: "audio",
                       x1: a.x, y1: a.y, x2: b.x, y2: b.y })
        }

        // output → Speakers: the sound that output carries is heard on the speakers. Both ends are on
        // the Outputs column's right edge, so the wire loops out and back (see wireControls).
        const speakers = root.speakersKey
        const speakerEnd = speakers.length > 0 ? root.portPoint(speakers, "speaker", "in") : null
        if (speakerEnd !== null) {
            for (let i = 0; i < rows.length; ++i) {
                const o = rows[i]
                if (o.system || o.onSpeakers !== true) continue
                const from = root.keyForOutput(Number(o.row))
                const a = root.portPoint(from, "speaker", "out")
                if (a === null) continue
                out.push({ from: from, to: speakers, kind: "speaker",
                           onAir: o.enabled !== false,
                           x1: a.x, y1: a.y, x2: speakerEnd.x, y2: speakerEnd.y })
            }
        }
        return out
    }

    // The Speakers card's key ("" while the roster has no speaker row yet).
    readonly property string speakersKey: {
        root.modelsRev
        const rows = root.outputRows
        for (let i = 0; i < rows.length; ++i)
            if (rows[i].system) return root.keyForOutput(Number(rows[i].row))
        return ""
    }
    // How far a speaker wire bows out to the right of the column it joins.
    readonly property real speakerLoop: 26
    // A wire's cubic as {x1,y1,c1x,c1y,c2x,c2y,x2,y2}: left to right like every other wire, except the
    // speaker wire, whose two ends share an x and so bows out to the right.
    function wireControls(w) {
        if (w.kind === "speaker")
            return { x1: w.x1, y1: w.y1, c1x: w.x1 + root.speakerLoop, c1y: w.y1,
                     c2x: w.x2 + root.speakerLoop, c2y: w.y2, x2: w.x2, y2: w.y2 }
        const reversed = w.x2 < w.x1
        const x1 = reversed ? w.x2 : w.x1
        const x2 = reversed ? w.x1 : w.x2
        const y1 = reversed ? w.y2 : w.y1
        const y2 = reversed ? w.y1 : w.y2
        const dx = Math.max(24, Math.abs(x2 - x1) * 0.5)
        return { x1: x1, y1: y1, c1x: x1 + dx, c1y: y1, c2x: x2 - dx, c2y: y2, x2: x2, y2: y2 }
    }

    // The speaker wires are the Speakers card's own business: a card's audio / video dots read only the
    // signal wires (no kind asked), the speaker dots ask for "speaker" by name.
    function wiresFrom(key, kind) {
        const out = []
        for (let i = 0; i < root.wires.length; ++i) {
            const w = root.wires[i]
            if (w.from === key && (kind === undefined ? w.kind !== "speaker" : w.kind === kind)) out.push(w)
        }
        return out
    }
    function wiresInto(key, kind) {
        const out = []
        for (let i = 0; i < root.wires.length; ++i) {
            const w = root.wires[i]
            if (w.to === key && (kind === undefined ? w.kind !== "speaker" : w.kind === kind)) out.push(w)
        }
        return out
    }
    function portConnected(key, side) {
        return side === "out" ? root.wiresFrom(key).length > 0
                              : root.wiresInto(key).length > 0
    }

    // ---- The two GATES: Overlays and Media ------------------------------------
    readonly property var gateCards: [
        { key: "overlay", title: qsTr("Overlays"), layer: qsTr("Overlay layer") },
        { key: "media", title: qsTr("Media"), layer: qsTr("Media layer") },
        { key: "dynamic", title: qsTr("Dynamic shows"), layer: qsTr("Drawn as designed") }
    ]
    function gateOpen(o, gate) {
        return gate === "overlay" ? o.showOverlay === true
             : gate === "media" ? o.showMedia === true
                                : o.showDynamic === true
    }
    function setGate(row, gate, on) {
        if (gate === "overlay")
            OutputListModel.setShowOverlay(row, on)
        else if (gate === "media")
            OutputListModel.setShowMedia(row, on)
        else
            OutputListModel.setShowDynamic(row, on)
    }
    // The output rows a gate wire reaches — read from the rows, because the flag on
    // the row IS the wire (see OutputListModel's OutputItem::showOverlay).
    function gateAllowedRows(gate) {
        const out = []
        const rows = root.outputRows
        for (let i = 0; i < rows.length; ++i) {
            const o = rows[i]
            if (o.system || String(o.kind || "").toUpperCase() === "SPEAKER")
                continue
            if (root.gateOpen(o, gate))
                out.push(Number(o.row))
        }
        return out
    }
    // The card's own summary: how many outputs are allowed, never a verdict about
    // which style is on air (the gates are per OUTPUT now, see above).
    function gateCount(gate) { return root.gateAllowedRows(gate).length }
    function gateSummary(gate) {
        const n = root.gateCount(gate)
        return n === 0 ? qsTr("off")
             : n === 1 ? qsTr("1 output")
             : qsTr("%1 outputs").arg(n)
    }

    // ---- THE OVERLAYS / MEDIA GATES ARE PER OUTPUT ---------------------------

    // ---- Ports: ONE list, so a card can never be missing a dot it should have
    // or show one for a signal it cannot carry. The bus/port rule lives here,
    // beside the cards it describes.
    readonly property var ports: {
        root.modelsRev
        const list = []
        const add = function (key, kind, side) {
            const p = root.portPoint(key, kind, side)
            if (p === null) return
            list.push({
                key: key,
                kind: kind,
                side: side,
                x: p.x,
                y: p.y,
                color: root.wireColor(kind),
                // A dot lights once its own half is wired — which is what makes
                // "the video arrives but the audio does not" visible at a glance.
                connected: kind === "speaker"
                           ? (side === "out" ? root.wiresFrom(key, "speaker").length > 0
                                             : root.wiresInto(key, "speaker").length > 0)
                           // A gate card's two dots (the Media card's permission and its sound) each light
                           // for their own wires only.
                           : key.indexOf("gate:") === 0 ? root.wiresFrom(key, kind).length > 0
                           : root.portConnected(key, side)
            })
        }

        for (let i = 0; i < root.busRoster.length; ++i) {
            const key = root.keyForBus(i)
            if (root.busHasVideo(i)) add(key, "video", "out")
            if (root.busHasAudio(i)) add(key, "audio", "out")
        }
        for (let i = 0; i < root.screenRows.length; ++i) {
            const key = root.keyForOutput(Number(root.screenRows[i].row))
            add(key, "video", "in")
            add(key, "style", "in")
            add(key, "video", "out")
        }
        for (let i = 0; i < root.sinkRows.length; ++i) {
            const o = root.sinkRows[i]
            const key = root.keyForOutput(Number(o.row))
            if (o.acceptsVideo) add(key, "video", "in")
            if (o.acceptsAudio) add(key, "audio", "in")
            // The speaker dot, on the right edge: an output's sound can be wired to the Speakers card,
            // whose own dot is the other end.
            // (an extra speaker output is itself a speaker: it has no wire to the Speakers card)
            if (String(o.kind || "").toUpperCase() !== "SPEAKER")
                add(key, "speaker", o.system ? "in" : "out")
        }
        // A style SENDS its look out of its right edge, into the screen beside it.
        for (let i = 0; i < root.styleRoster.length; ++i)
            add(root.keyForStyle(i), "style", "out")
        // ...and so does each GATE card (Overlays, Media): one dot, on the
        // centreline, because a permission is one thing — not a pair.
        for (let i = 0; i < root.gateCards.length; ++i)
            add(root.keyForGate(i), "gate", "out")
        // ...and the Media card SENDS ITS SOUND too, from an audio dot of its own (green, like a bus's): where it
        // is wired — the Speakers, an output's recording / stream / NDI feed — a played file is heard.
        add(root.mediaGateKey, "audio", "out")
        return list
    }

    // ---- Hover / drag state --------------------------------------------------
    property int hoveredWire: -1
    property string hoveredNode: ""
    property bool dragging: false
    property string dragFrom: ""
    // The signal the live drag started on. A drag is typed from its first pixel:
    // the dot it left decides what it may land on.
    property string dragKind: ""
    property string dropKind: ""
    property real dragStartX: 0
    property real dragStartY: 0
    property real dragX: 0
    property real dragY: 0
    property string dropKey: ""
    readonly property bool dropOk: root.dragging && root.dropKey.length > 0
        && root.dropKind.length > 0
    readonly property string activeHoverKey: root.dragging ? root.dragFrom : root.hoveredNode

    function setHoveredNode(key, hovered) {
        if (hovered) root.hoveredNode = key
        else if (root.hoveredNode === key) root.hoveredNode = ""
    }

    function rostersChanged() {
        root.modelsRev++
    }

    // ---- Live metering: what the AUDIO halves read --------------------------
    readonly property var meterTargets: {
        root.modelsRev
        const out = []
        const add = (label) => {
            const l = label === undefined || label === null ? "" : String(label).trim()
            if (l === "" || out.indexOf(l) >= 0)
                return
            out.push(l)
        }
        for (let b = 0; b < root.busRoster.length; ++b) {
            if (!root.busHasAudio(b) || !root.busHalfWired(b, "audio"))
                continue
            const routed = root.busRoster[b].routedAudioInputs || []
            for (let i = 0; i < routed.length; ++i) {
                const data = AudioInputListModel.getInput(routed[i])
                if (data && data.sublabel !== undefined)
                    add(String(data.sublabel))
            }
        }
        return out
    }
    // ---- The OTHER carrier: a video row's own audio --------------------------
    readonly property var streamMeterTargets: {
        root.modelsRev
        const out = []
        const add = (label, kind) => {
            const l = label === undefined || label === null ? "" : String(label).trim()
            if (l === "" || (kind !== "media" && kind !== "ndi"))
                return
            for (let i = 0; i < out.length; ++i)
                if (out[i].label === l)
                    return
            out.push({ label: l, kind: kind })
        }
        for (let b = 0; b < root.busRoster.length; ++b) {
            if (!root.busHasAudio(b) || !root.busHalfWired(b, "audio"))
                continue
            const routed = root.busRoster[b].routedVideoSources || []
            for (let i = 0; i < routed.length; ++i) {
                const data = VideoSourceListModel.getSource(routed[i])
                if (data)
                    add(data.sublabel, data.kind)
            }
        }
        return out
    }
    property var heldMeters: []
    property var heldStreamMeters: []
    function syncMeters() {
        if (!root)
            return
        // A page that is not on screen holds NO device taps. These meters are the only reason a bus's
        // routed inputs are opened, and every settings page is built at startup — without this the
        // laptop's microphone was pulled the moment the app launched, with nobody having clicked one.
        const wanted = root.visible
                     && EngineBridge.platformCapabilities.audioInputCapture === true
                     ? root.meterTargets : []
        const held = root.heldMeters
        for (const label of held)
            if (wanted.indexOf(label) < 0)
                EngineBridge.stopInputMeter(label)
        for (const label of wanted)
            if (held.indexOf(label) < 0)
                EngineBridge.startInputMeter(label)
        root.heldMeters = wanted

        const wantStreams = root.visible
                          && EngineBridge.platformCapabilities.audioStreamTaps === true
                          ? root.streamMeterTargets : []
        const heldStreams = root.heldStreamMeters
        const has = (list, t) => list.some(x => x.label === t.label && x.kind === t.kind)
        for (const t of heldStreams)
            if (!has(wantStreams, t))
                EngineBridge.stopStreamMeter(t.label)
        for (const t of wantStreams)
            if (!has(heldStreams, t))
                EngineBridge.startStreamMeter(t.label, t.kind, t.label)
        root.heldStreamMeters = wantStreams
    }
    onMeterTargetsChanged: root.syncMeters()
    onStreamMeterTargetsChanged: root.syncMeters()
    Connections {
        target: EngineBridge
        function onDevicesChanged() { root.syncMeters() }
    }

    Component.onCompleted: {
        RoutingService.refresh()
        root.syncMeters()
        Qt.callLater(root.openRequestedOutput)
    }
    // Only this page's own holds are released — a trip through Routing must not
    // silence a meter the Media pane or Audio & Video is still showing.
    Component.onDestruction: {
        // The add list lives in the window overlay: close it with the page.
        if (busAddMenu)
            busAddMenu.visible = false
        for (const label of root.heldMeters)
            EngineBridge.stopInputMeter(label)
        root.heldMeters = []
        for (const t of root.heldStreamMeters)
            EngineBridge.stopStreamMeter(t.label)
        root.heldStreamMeters = []
    }

    function pairOk(aKey, aKind, bKey) {
        const ca = root.columnOf(aKey)
        const cb = root.columnOf(bKey)
        // An output's sound to the Speakers card (either end may be where the drag began): both are in
        // the Outputs column, so this is the one wire that joins a column to itself.
        if (aKind === "speaker") {
            if (ca < 0 || cb < 0 || aKey === bKey) return false
            if (aKey.indexOf("out:") !== 0 || bKey.indexOf("out:") !== 0) return false
            return root.isSystem(aKey) !== root.isSystem(bKey)
        }
        if (ca < 0 || cb < 0 || ca === cb) return false
        const fromCol = Math.min(ca, cb)
        const toCol = Math.max(ca, cb)
        const fromKey = ca < cb ? aKey : bKey
        const toKey = ca < cb ? bKey : aKey

        if (aKind === "style")
            return fromCol === 1 && toCol >= 2 && !root.isSystem(toKey)

        if (fromCol === 2 && toCol === 3) {
            if (aKind !== "video") return false
            const sink = Number(toKey.substring(4))
            return sink !== Number(fromKey.substring(4)) && root.outputAccepts(sink, "video")
        }

        // The Media card's SOUND: into any output that takes sound — the Speakers card included.
        if (fromKey === root.mediaGateKey && aKind === "audio") {
            if (toCol !== 3 || toKey.indexOf("out:") !== 0) return false
            const o = root.outputByRow(Number(toKey.substring(4)))
            return o !== null && o.acceptsAudio === true
                   && String(o.kind || "").toUpperCase() !== "SPEAKER" || (o !== null && o.system === true)
        }
        // (a gate card never carries a picture wire: resolveKind must not turn a refused sound drop into one)
        if (fromKey.indexOf("gate:") === 0 && (aKind === "video" || aKind === "audio")) return false
        if (aKind === "gate" || fromKey.indexOf("gate:") === 0) {
            if (fromCol !== 1 || toCol < 2) return false
            if (toKey.indexOf("out:") !== 0) return false
            return !root.isSystem(toKey)
        }

        // A signal wire is always a bus into a screen or an output, one type at
        // a time — the bus must carry it and the destination must take it.
        if (fromCol !== 0) return false
        if (toCol !== 2 && toCol !== 3) return false
        const bus = root.rowOf(fromKey)
        const row = Number(toKey.substring(4))
        if (aKind === "video") return root.busHasVideo(bus) && root.outputAccepts(row, "video")
        if (aKind === "audio") return root.busHasAudio(bus) && root.outputAccepts(row, "audio")
        return false
    }

    // ---- Connect gestures ----------------------------------------------------
    function resolveKind(fromKey, kind, toKey) {
        if (kind === "" || toKey === "") return ""
        if (root.pairOk(fromKey, kind, toKey)) return kind
        const other = kind === "audio" ? "video" : kind === "video" ? "audio" : ""
        if (other !== "" && root.pairOk(fromKey, other, toKey)) return other
        return ""
    }
    function canvasPoint(sceneX, sceneY) {
        const p = board.mapFromItem(null, sceneX, sceneY)
        return { x: p.x, y: p.y }
    }

    function beginDrag(key, kind, sceneX, sceneY) {
        const p = root.canvasPoint(sceneX, sceneY)
        root.dragging = true
        root.dragFrom = key
        root.dragKind = kind
        root.dragStartX = p.x
        root.dragStartY = p.y
        root.dragX = p.x
        root.dragY = p.y
        root.dropKey = ""
        root.dropKind = ""
        root.hoveredWire = -1
    }

    function moveDrag(key, kind, sceneX, sceneY) {
        if (!root.dragging || key !== root.dragFrom || kind !== root.dragKind) return
        const p = root.canvasPoint(sceneX, sceneY)
        root.dragX = p.x
        root.dragY = p.y
        const over = root.nodeAt(p.x, p.y)
        root.dropKey = over === root.dragFrom ? "" : over
        root.dropKind = root.dropKey.length > 0
                        ? root.resolveKind(root.dragFrom, root.dragKind, root.dropKey) : ""
    }

    function endDrag(key, kind, sceneX, sceneY) {
        if (!root.dragging || key !== root.dragFrom || kind !== root.dragKind) return
        const p = root.canvasPoint(sceneX, sceneY)
        const over = root.nodeAt(p.x, p.y)
        // Read the half BEFORE the state is cleared: it is what the drop writes.
        const wireKind = (over.length > 0 && over !== key)
                         ? root.resolveKind(key, kind, over) : ""
        root.dragging = false
        root.dragFrom = ""
        root.dragKind = ""
        root.dropKey = ""
        root.dropKind = ""
        // ONE LINE PER DROP, so a wire that "will not connect" says where it stopped:
        // nothing under the pointer, a pair the canvas refuses, or a write that failed.
        if (typeof EngineBridge !== "undefined")
            EngineBridge.log("info", "RoutingWire",
                             "drop from=" + key + " dot=" + kind + " over='" + over
                             + "' resolved='" + wireKind + "'"
                             + (wireKind.length > 0 ? "" : " (refused: no card under the pointer, or it cannot take this signal)"))
        if (wireKind.length > 0)
            root.toggleWire(key, over, wireKind)
    }

    function nodeAt(x, y) {
        for (let g = 0; g < root.gateCards.length; ++g) {
            const left = root.columnX(1)
            const top = root.gateTop(g)
            if (x >= left - 13 && x <= left + root.colW + 13 &&
                y >= top - 8 && y <= top + root.cardH + 8)
                return root.keyForGate(g)
        }
        for (let c = 0; c < 4; ++c) {
            const list = c === 0 ? root.busRows
                       : c === 1 ? root.styleRows
                       : c === 2 ? root.screenRows : root.sinkFlat
            for (let r = 0; r < list.length; ++r) {
                const left = root.columnX(c)
                const top = c === 0 ? root.busSlotTop(r)
                          : c === 3 ? root.sinkSlotTop(r)
                          : c === 1 ? root.styleTop(r)
                                    : root.rowTop(r)
                if (x >= left - 13 && x <= left + root.colW + 13 &&
                    y >= top - 8 && y <= top + root.cardH + 8)
                    return c === 0 ? root.keyForBus(Number(list[r].row))
                         : c === 1 ? root.keyForStyle(Number(list[r].row))
                         : root.keyForOutput(Number(list[r].row))
            }
        }
        return ""
    }

    function toggleWire(a, b, kind) {
        if (kind === "speaker") {
            // Whichever end is not the Speakers card is the output whose sound is being wired.
            const outKey = root.isSystem(a) ? b : a
            const row = Number(outKey.substring(4))
            const o = root.outputByRow(row)
            if (o === null) return false
            RoutingService.setOutputOnSpeakers(row, o.onSpeakers !== true)
            return true
        }
        const ca = root.columnOf(a)
        const cb = root.columnOf(b)
        const fromKey = ca < cb ? a : b
        const toKey = ca < cb ? b : a

        // The Media card's sound wire (RoutingService.setMediaSoundTo; the Speakers card is row -1).
        if (fromKey === root.mediaGateKey && kind === "audio") {
            const o = root.outputByRow(Number(toKey.substring(4)))
            if (o === null) return false
            return RoutingService.setMediaSoundTo(o.system === true ? -1 : Number(o.row), o.mediaSound !== true)
        }
        if (kind === "gate" || fromKey.indexOf("gate:") === 0) {
            const gate = fromKey.substring(5)
            const row = Number(toKey.substring(4))
            const o = root.outputByRow(row)
            if (o === null) return false
            root.setGate(row, gate, !root.gateOpen(o, gate))
            return true
        }

        if (kind === "style") {
            const outKey = root.columnOf(a) === 1 ? b : a
            const styleKey = outKey === a ? b : a
            const row = Number(outKey.substring(4))
            const style = root.styleRoster[root.styleRowOf(styleKey)]
            const o = root.outputByRow(row)
            if (!style || o === null) return false
            OutputListModel.setStyle(row, String(o.styleId) === String(style.id) ? "" : String(style.id))
            return true
        }

        const bus = root.busRowOf(fromKey)
        const row = Number(toKey.substring(4))
        const o = root.outputByRow(row)
        if (o === null) return false
        if (root.columnOf(fromKey) === 2) {
            // The ROSTER row, not the column index — rowOf() answers the position
            // within the Screens column, and a sink's feed is a row id.
            const screenRow = Number(fromKey.substring(4))
            const feeds = root.screenFeedsOf(o)
            RoutingService.linkScreen(screenRow, Number(toKey.substring(4)),
                                      feeds.indexOf(screenRow) < 0)
            return true
        }

        const wired = kind === "audio" ? root.audioBusesOf(o).indexOf(bus) >= 0
                                       : root.videoBusesOf(o).indexOf(bus) >= 0
        if (wired) RoutingService.unwireBus(row, kind, bus)
        else RoutingService.assignBus(row, kind, bus)
        return true
    }

    // ---- Wire hit-testing: one layer for every wire, never a handler on a wire
    // delegate (the Audio & Video board's header records the crash that pattern
    // caused when a roster change destroyed the delegate under the cursor).
    function cubicAt(a, b, c, d, t) {
        const u = 1 - t
        return u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d
    }
    function wireAt(x, y) {
        const list = root.wires
        for (let i = 0; i < list.length; ++i) {
            const c = root.wireControls(list[i])
            for (let s = 0; s <= 24; ++s) {
                const t = s / 24
                const px = root.cubicAt(c.x1, c.c1x, c.c2x, c.x2, t)
                const py = root.cubicAt(c.y1, c.c1y, c.c2y, c.y2, t)
                if (Math.abs(px - x) <= 7 && Math.abs(py - y) <= 7) return i
            }
        }
        return -1
    }
    function showWireAt(x, y) {
        const at = root.wireAt(x, y)
        if (at < 0) return
        const w = root.wires[at]
        if (!w || w.kind !== "video" || root.columnOf(w.from) !== 0) return
        if (w.onAir === true) return          // already the picture going out
        RoutingService.showBusOn(Number(w.to.substring(4)), root.busRowOf(w.from))
    }
    function removeWireAt(x, y) {
        const at = root.wireAt(x, y)
        if (at < 0) return
        const w = root.wires[at]
        // One wire = one side of one assignment. The other half of a both-bus
        // pair stays exactly as it was.
        if (w.kind === "speaker") {
            // Cutting it silences that output on the speakers; its other wires are untouched.
            RoutingService.setOutputOnSpeakers(Number(w.from.substring(4)), false)
        } else if (w.kind === "gate") {
            // Cutting a gate wire takes the permission away for that output alone.
            const gate = w.from.substring(5)
            const row = Number(w.to.substring(4))
            root.setGate(row, gate, false)
        } else if (w.kind === "style") {
            // A style wire's FROM end is the style; the screen is where it lands.
            OutputListModel.setStyle(Number(w.to.substring(4)), "")
        } else if (root.columnOf(w.from) === 2) {
            // Screen → sink: the two ends are roster rows, and the edge is the wire.
            RoutingService.linkScreen(Number(w.from.substring(4)),
                                      Number(w.to.substring(4)), false)
        } else {
            // The wire names its bus at the FROM end — required on the speaker
            // endpoint, harmless on a roster row (one bus per side there).
            RoutingService.unwireBus(Number(w.to.substring(4)), w.kind, root.busRowOf(w.from))
        }
        root.hoveredWire = -1
    }

    // ---- Labels --------------------------------------------------------------
    function typeLabel(kind) {
        if (kind === "audio") return qsTr("Audio")
        if (kind === "video") return qsTr("Video")
        // A bus made from a template: its windows are filled by the video
        // sources routed into it, and it takes one sound.
        if (kind === "template") return qsTr("Template")
        return qsTr("Audio + Video")
    }
    function typeBadge(kind) {
        if (kind === "audio") return "A"
        if (kind === "video") return "V"
        if (kind === "template") return "TPL"
        return "A+V"
    }
    function acceptsLabel(o) {
        if (o.system) return qsTr("Audio")
        if (o.acceptsAudio && o.acceptsVideo) return qsTr("Audio + Video")
        return o.acceptsAudio ? qsTr("Audio") : qsTr("Video")
    }
    // A sink's second line names its TRANSPORT and what that transport carries —
    // the two facts that decide what can be wired to it.
    // The name of an audio output device from its id ("" = none chosen); an id that is not on the list is shown as is.
    function speakerDeviceName(id) {
        if (id.length === 0) return ""
        const list = EngineBridge.audioDevices
        for (let i = 0; i < list.length; ++i)
            if (String(list[i].id) === id) return String(list[i].label)
        return qsTr("%1 (not connected)").arg(id)
    }
    function sinkSubtitle(o) {
        if (o.system) return qsTr("System audio")
        const kind = String(o.kind || "")
        // An extra speaker output says where it plays.
        if (kind.toUpperCase() === "SPEAKER") {
            void root.modelsRev
            const device = root.speakerDeviceName(String(o.audioDevice || ""))
            return device.length > 0 ? device : qsTr("Choose a device — double-click")
        }
        // A recording or a stream is its PRESET: the card says which settings it will
        // use, or that it has none yet — never a bare transport name.
        if (kind.toUpperCase() === "REC" || kind.toUpperCase() === "STREAM") {
            void root.modelsRev
            const summary = PresetListModel.summaryOf(String(o.presetId || ""))
            return summary.length > 0 ? summary : qsTr("No preset — pick one in Configure output")
        }
        const accepts = root.acceptsLabel(o)
        return kind.length > 0 ? kind + " · " + accepts : accepts
    }
    // The glyph each transport gets: a sink that reads "link" for NDI, SDI,
    // recording AND streaming looks like four of the same thing.
    function sinkIcon(o) {
        if (o.system) return "volume2"
        const kind = String(o.kind || "").toUpperCase()
        if (kind === "SPEAKER") return "volume2"
        if (kind === "NDI") return "link"
        if (kind === "SDI") return "layers-intersect"
        if (kind === "HDMI") return "presentation"
        if (kind === "REC") return PresetListModel.kindOf(String(o.presetId || "")) === "audio" ? "volume2" : "fileText"
        if (kind === "STREAM") return "activity"
        return "link"
    }

    // ---- A sink's own transport ---------------------------------------------
    function sinkNodeId(o) {
        if (!o || o.system) return ""
        return o.id ? "out:" + String(o.id) : ""
    }
    // The node the LIVE take belongs to — "" while idle.
    readonly property string takeNode: RecordingService.recording
                                       && RecordingService.recordingNode.length > 0
                                       ? RecordingService.recordingNode : ""
    function sinkActionLabel(o) {
        if (!o || o.system) return ""
        const kind = String(o.kind || "").toUpperCase()
        if (kind !== "REC") return ""
        const node = root.sinkNodeId(o)
        if (node.length === 0) return ""
        if (root.takeNode === node) return qsTr("Stop")
        return qsTr("Record")
    }
    function transportSink(o) {
        const node = root.sinkNodeId(o)
        if (node.length === 0) return
        if (root.takeNode === node) {
            RecordingService.stopRecording()
            return
        }
        const presetId = String(o.presetId || "")
        const presetKind = PresetListModel.kindOf(presetId)
        if (presetKind !== "recording" && presetKind !== "audio") {
            EventBus.notify(qsTr("“%1” has no recording preset yet — pick one in Configure output (right-click the card).").arg(String(o.name || "")),
                            "warning", qsTr("Routing"), "routing.transport.nopreset")
            return
        }
        if (RecordingService.recording) {
            // ONE engine session at a time: say so rather than letting a second
            // Start replace the profile under the take that is already running.
            EventBus.notify(qsTr("A recording is already running on another output — stop that one first."),
                            "warning", qsTr("Routing"), "routing.transport.busy")
            return
        }
        RecordingService.startRecordingOn(node, PresetListModel.configOf(presetId))
    }

    // ---- What each WIRED HALF is doing --------------------------------------
    readonly property int stripW: 30
    readonly property int stripH: 4
    readonly property int pillSize: 16
    // Wide enough for the 9 px dot to sit between the two pills with a hair of
    // clearance on each side, so the dot stays visible and grabbable.
    readonly property int pillGap: 12
    readonly property int pillPairHeight: root.pillSize * 2 + root.pillGap

    readonly property var inputMeters: EngineBridge.inputLevels
    function meterSnapshotFor(label) {
        const want = String(label === undefined || label === null ? "" : label).trim()
        if (want === "")
            return null
        const list = root.inputMeters
        for (let i = 0; i < list.length; ++i)
            if (String(list[i].label || "").trim() === want)
                return list[i]
        return null
    }
    function busChannelMix(busRow) {
        const bus = root.busRoster[busRow]
        if (!bus)
            return [0, 0]
        if (bus.muted === true)
            return [0, 0]
        const mix = [0, 0]
        const routed = bus.routedAudioInputs || []
        for (let r = 0; r < routed.length; ++r) {
            const data = AudioInputListModel.getInput(routed[r])
            if (!data || data.muted)
                continue
            const snap = root.meterSnapshotFor(data.sublabel)
            if (!snap || !snap.peaks || snap.peaks.length === 0)
                continue
            const fader = Db.faderGain(data.level)
            for (let c = 0; c < 2; ++c) {
                // A MONO tap has one peak for both sides, exactly as the pane
                // reads it — not "left only".
                const channel = snap.peaks.length === 1 ? 0 : c
                if (channel >= snap.peaks.length)
                    continue
                const gain = AudioInputListModel.channelGain(routed[r], channel)
                const level = Math.max(0, Math.min(1, Number(snap.peaks[channel]) || 0)) * gain * fader
                if (level > mix[c])
                    mix[c] = level
            }
        }
        const routedVideo = bus.routedVideoSources || []
        for (let r = 0; r < routedVideo.length; ++r) {
            const data = VideoSourceListModel.getSource(routedVideo[r])
            if (!data || data.muted)
                continue
            const kind = String(data.kind || "")
            if (kind !== "media" && kind !== "ndi")
                continue
            const snap = root.meterSnapshotFor(data.sublabel)
            if (!snap || !snap.peaks || snap.peaks.length === 0)
                continue
            const fader = kind === "media" ? Math.max(0, Math.min(1, Number(data.level || 0) / 100))
                                           : Db.faderGain(data.level)
            for (let c = 0; c < 2; ++c) {
                const channel = snap.peaks.length === 1 ? 0 : c
                if (channel >= snap.peaks.length)
                    continue
                const gain = VideoSourceListModel.channelGain(routedVideo[r], channel)
                const level = Math.max(0, Math.min(1, Number(snap.peaks[channel]) || 0)) * gain * fader
                if (level > mix[c])
                    mix[c] = level
            }
        }
        const busLevel = Db.faderGain(bus.level)
        return [mix[0] * busLevel * BusListModel.channelGain(busRow, 0),
                mix[1] * busLevel * BusListModel.channelGain(busRow, 1)]
    }
    function busVideoValue(busRow) {
        void LiveOutputService.inputRev
        const bus = root.busRoster[busRow]
        if (!bus)
            return 0
        const routed = bus.routedVideoSources || []
        if (routed.length === 0)
            return 0
        // The FIRST routed source is the one a bus thumbnail shows, and the same
        // choice here keeps the strip and the picture talking about one feed.
        const data = VideoSourceListModel.getSource(routed[0])
        if (!data || data.sublabel === undefined)
            return 0
        const label = String(data.sublabel).trim()
        if (label === "")
            return 0
        // "ok" is inputDelivery's word for frames arriving (it never says "connected": that is SourceHealth's).
        return LiveOutputService.inputDelivery(label, String(data.kind || "")) === "ok" ? 100 : 0
    }
    function sinkVideoValue(rosterRow) {
        void LiveOutputService.feedHealthRev
        const o = root.outputByRow(rosterRow)
        if (!o || o.system)
            return 0
        const name = String(o.name || "")
        if (name === "")
            return 0
        if (LiveOutputService.outputFeedStalled(name))
            return 0
        const runtime = LiveOutputService.outputRuntime[name]
        return (runtime && runtime.presented === true) ? 100 : 0
    }
    function stripValue(strip) {
        if (!strip)
            return 0
        return strip.target === "bus" ? root.busVideoValue(strip.row)
                                      : root.sinkVideoValue(strip.row)
    }
    // Is this half of a bus carrying anything onward? A bus half nobody wired
    // onward gets no strip: there is nothing to watch.
    function busHalfWired(busRow, kind) {
        const rows = root.outputRows
        for (let i = 0; i < rows.length; ++i) {
            const o = rows[i]
            // The speaker endpoint counts: a bus wired only to the speakers is
            // carrying something onward, and its pair has to show it.
            if (kind === "audio" ? root.audioBusesOf(o).indexOf(busRow) >= 0
                                 : root.videoBusesOf(o).indexOf(busRow) >= 0)
                return true
        }
        return false
    }

    readonly property var signalStrips: {
        root.modelsRev
        const out = []

        // No video level strips: no card draws one under its video dot any more.
        return out
    }

    readonly property var audioPills: {
        root.modelsRev
        const out = []
        const gap = 8

        // BOARD order: a pill sits beside the card that is drawn, and the card's
        // y is its SLOT's (see busSlotTop) while its DATA is its roster row.
        for (let i = 0; i < root.busRows.length; ++i) {
            const row = Number(root.busRows[i].row)
            if (!root.busHasAudio(row) || !root.busHalfWired(row, "audio"))
                continue
            const key = root.keyForBus(row)
            const dotY = root.busSlotTop(i) + root.cardH / 2 + root.portOffset(key, "audio")
            out.push({ target: "bus", bus: row,
                       x: root.columnX(0) + root.colW + gap,
                       y: dotY - root.pillPairHeight / 2 })
        }

        for (let c = 2; c < 4; ++c) {
            const list = c === 2 ? root.screenRows : root.sinkFlat
            for (let i = 0; i < list.length; ++i) {
                const o = list[i]
                if (!o.acceptsAudio)
                    continue
                const buses = root.visibleAudioBusesOf(o)
                if (buses.length === 0)
                    continue
                const top = c === 3 ? root.sinkSlotTop(i) : root.rowTop(i)
                const key = root.keyForOutput(Number(o.row))
                const dotY = top + root.cardH / 2 + root.portOffset(key, "audio")
                out.push({ target: "sink", bus: buses[0], buses: buses,
                           x: root.columnX(c) - gap - root.pillSize,
                           y: dotY - root.pillPairHeight / 2 })
            }
        }
        return out
    }
    function pillBuses(pair) {
        if (!pair) return []
        return pair.buses !== undefined && pair.buses !== null ? pair.buses : [Number(pair.bus)]
    }
    // A side is OPEN when it is open somewhere: closing the left of the speakers
    // must not read as closed while a bus feeding it still passes its left.
    function pillGain(pair, channel) {
        const buses = root.pillBuses(pair)
        let gain = 0
        for (let i = 0; i < buses.length; ++i)
            gain = Math.max(gain, BusListModel.channelGain(buses[i], channel))
        return gain
    }
    function pillLevel(pair, channel) {
        const buses = root.pillBuses(pair)
        let mix = 0
        for (let i = 0; i < buses.length; ++i) {
            const levels = root.busChannelMix(buses[i])
            mix = Math.max(mix, Number(levels[channel]) || 0)
        }
        // Shaped the way every live meter in the app shapes it (sqrt of the raw
        // mix): a near-silent source still reads as a glow instead of vanishing.
        return Math.sqrt(Math.max(0, Math.min(1, mix)))
    }
    function togglePill(pair, channel) {
        const buses = root.pillBuses(pair)
        const open = root.pillGain(pair, channel) > 0
        for (let i = 0; i < buses.length; ++i) {
            const gain = BusListModel.channelGain(buses[i], channel)
            if (open ? gain > 0 : gain <= 0)
                BusListModel.toggleChannelGain(buses[i], channel)
        }
    }
    function receivesLabel(o) {
        // A screen feeding this sink is video arriving, exactly like a video bus.
        const videoBuses = root.videoBusesOf(o)
        const video = videoBuses.length > 0 || root.screenFeedsOf(o).length > 0
        const buses = root.visibleAudioBusesOf(o)
        const audio = buses.length > 0
        if (o.acceptsVideo && !o.acceptsAudio) return video ? qsTr("video in") : qsTr("silent")
        // An audio-only sink can carry SEVERAL buses (the speaker endpoint sums
        // them), so it says how many instead of pretending to hold one.
        if (o.acceptsAudio && !o.acceptsVideo)
            return audio ? (buses.length > 1 ? qsTr("%1 buses in").arg(buses.length)
                                             : qsTr("audio in"))
                         : qsTr("silent")
        if (video && audio) return qsTr("both in")
        if (video) return qsTr("video only")
        if (audio) return qsTr("audio only")
        return qsTr("silent")
    }
    function layoutClassOf(key) { return ScreenHelpers.layoutClassOf(key) }
    function styleSubtitle(style) {
        const keys = [TemplateLibraryService.usable(style.familyTemplateShows ?? "", "shows"),
                      TemplateLibraryService.usable(style.familyTemplateMedia ?? "", "media"),
                      TemplateLibraryService.usable(style.familyTemplateScripture ?? "", "scripture"),
                      TemplateLibraryService.usable(style.familyTemplateTable ?? "", "table")]
                     .filter(k => k !== "")
        if (keys.length === 0)
            keys.push(String(style.templateKey || ""))
        const kinds = new Set(keys.map(root.layoutClassOf).filter(c => c !== ""))
        if (kinds.size > 1)
            return qsTr("Mixed")
        if (kinds.size === 1)
            return kinds.has("lower") ? qsTr("Lower Third") : qsTr("Full Screen")
        const kind = String(style.contentType || "")
        return kind.length > 0 ? kind : qsTr("Style")
    }
    function styleSwatch(style) {
        const colour = String(style.backgroundColor || "")
        return colour.length > 0 ? colour : "transparent"
    }
    function screenStatus(o) {
        if (!o.wired) return qsTr("No signal")
        if (o.feedLive !== true) return qsTr("no frames")
        const style = root.styleNameFor(o.styleId)
        return style.length > 0 ? style : qsTr("live")
    }
    function screenStatusColor(o) {
        if (!o.wired) return Theme.warningLight
        return o.feedLive === true ? Theme.textSecondary : Theme.warningLight
    }
    function toggleCardGate(key, gate) {
        const row = Number(key.substring(key.indexOf(":") + 1))
        const o = root.outputByRow(row)
        if (!o)
            return
        root.setGate(row, gate, !root.gateOpen(o, gate))
    }
    // A sink's status colour, same rule: delivered frames are ordinary, a wired
    // sink with none is the warning.
    // AN HDMI OUTPUT WITH NO SCREEN PRESENTS NOTHING (Settings · Outputs says so on the row too). The
    // board used to read it as "silent", the same as any idle sink, which hid the one output that can
    // never show a picture until a display is picked for it.
    function sinkNeedsScreen(o) {
        if (!o || o.system) return false
        if (String(o.kind || "").toUpperCase() !== "HDMI") return false
        if (o.enabled === false) return false
        const row = Number(o.row)
        if (!(row >= 0)) return false
        Deps.on(root.modelsRev)   // the display is chosen in the output's own editor: follow it
        Deps.on(OutputListModel.screensRevision)
        // No display picked, or the one picked is not connected now.
        return OutputListModel.displayFor(row).width === undefined
    }

    function sinkStatusColor(o) {
        const wired = o.wired || root.videoBusesOf(o).length > 0
                      || root.audioBusesOf(o).length > 0
                      || root.screenFeedsOf(o).length > 0
        if (!wired) return Theme.textMuted
        if (o.system || String(o.kind || "").toUpperCase() === "SPEAKER")
            return Theme.textSecondary      // no frame of its own to wait on
        return o.feedLive === true ? Theme.textSecondary : Theme.warningLight
    }

    // =====================================================================
    // Header
    // =====================================================================
    Item {
        id: pageHeader
        x: Theme.space6
        y: Theme.space6
        width: parent.width - Theme.space6 * 2
        height: headerColumn.implicitHeight

        Column {
            id: headerColumn
            width: parent.width
            spacing: 3

            Item {
                width: parent.width
                height: Math.max(titleText.implicitHeight, refreshButton.height)

                Text {
                    id: titleText
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Routing")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textXl
                    font.weight: Font.DemiBold
                }

                AppButton {
                    id: refreshButton
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Refresh")
                    variant: "ghost"
                    onClicked: RoutingService.refresh()
                }

                Row {
                    id: legend
                    anchors.right: refreshButton.left
                    anchors.rightMargin: Theme.space5
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.space4

                    Repeater {
                        model: [
                            { label: qsTr("Audio"), color: Theme.wireAudio, dashed: false },
                            { label: qsTr("Video"), color: Theme.wireVideo, dashed: false },
                            { label: qsTr("Style"), color: Theme.wireStyle, dashed: true }
                        ]
                        delegate: Row {
                            required property var modelData
                            spacing: 6

                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 3
                                Rectangle {
                                    width: 5
                                    height: 3
                                    radius: 1.5
                                    color: modelData.color
                                    visible: modelData.dashed
                                }
                                Rectangle {
                                    width: modelData.dashed ? 5 : 16
                                    height: 3
                                    radius: 1.5
                                    color: modelData.color
                                }
                                Rectangle {
                                    width: 5
                                    height: 3
                                    radius: 1.5
                                    color: modelData.color
                                    visible: modelData.dashed
                                }
                            }

                            Text {
                                text: modelData.label
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textSub
                            }
                        }
                    }
                }
            }
        }
    }

    // =====================================================================
    // Canvas
    // =====================================================================
    Rectangle {
        id: canvas
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: pageHeader.bottom
        anchors.topMargin: Theme.space3
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.space6
        anchors.leftMargin: Theme.space6
        anchors.rightMargin: Theme.space6 + Theme.space2
        radius: Theme.radiusLg
        color: Theme.windowBg
        border.color: Theme.border
        border.width: 1
        clip: true

        Checkerboard {
            anchors.fill: parent
            tileSize: 13
        }

        Flickable {
            id: flick
            objectName: "routingFlick"
            anchors.fill: parent
            anchors.margins: 1
            anchors.topMargin: Theme.space4
            contentWidth: board.width
            contentHeight: board.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            interactive: !root.dragging

            Item {
                id: board
                width: root.boardW
                height: Math.max(root.boardH,
                                 addPicker.showing ? addPicker.y + addPicker.height + Theme.space3
                                                   : 0)

                // ---- Column headers ----
                Repeater {
                    model: [
                        { title: qsTr("BUSES"), column: 0 },
                        { title: qsTr("STYLES"), column: 1 },
                        // Shown only while screensShown is on.
                        { title: qsTr("SCREENS"), column: 2, shown: root.screensShown },
                        { title: qsTr("OUTPUTS"), column: 3 }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        visible: modelData.shown !== false
                        x: root.columnX(modelData.column)
                        y: 0
                        width: root.colW
                        height: 40
                        radius: Theme.radiusMd
                        color: Theme.inset
                        border.width: 1
                        border.color: Theme.border

                        Text {
                            anchors.centerIn: parent
                            text: modelData.title
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.textXs
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.8
                        }

                        Item {
                            id: headerAdd
                            visible: modelData.column !== 2
                            anchors.right: parent.right
                            anchors.rightMargin: 5
                            anchors.verticalCenter: parent.verticalCenter
                            width: root.addBtnSize
                            height: root.addBtnSize

                            readonly property bool active: addArea.containsMouse
                                || (root.addMenuFor(modelData.column).length > 0
                                    && root.addMenu === root.addMenuFor(modelData.column))

                            Rectangle {
                                anchors.fill: parent
                                radius: Theme.radiusSm
                                color: headerAdd.active ? Theme.surface : "transparent"
                                border.width: headerAdd.active ? 1 : 0
                                border.color: Theme.border
                                Behavior on color {
                                    ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing }
                                }
                            }

                            PlusGlyph {
                                anchors.centerIn: parent
                                size: 10
                                thickness: 1.6
                                color: headerAdd.active ? Theme.accent : Theme.textSecondary
                            }

                            MouseArea {
                                id: addArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.beginAdd(modelData.column, headerAdd.parent)
                            }
                        }
                    }
                }

                // ---- Wires ----
                Repeater {
                    model: root.wires
                    delegate: Shape {
                        id: wireShape
                        required property var modelData
                        required property int index
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer

                        readonly property bool highlighted: root.hoveredWire === index
                            || (root.activeHoverKey.length > 0
                                && (modelData.from === root.activeHoverKey || modelData.to === root.activeHoverKey))
                        readonly property bool dimmed: (root.hoveredWire >= 0 || root.activeHoverKey.length > 0) && !highlighted
                        readonly property bool reversed: modelData.x2 < modelData.x1
                        readonly property real fromX: reversed ? modelData.x2 : modelData.x1
                        readonly property real fromY: reversed ? modelData.y2 : modelData.y1
                        readonly property real toX: reversed ? modelData.x1 : modelData.x2
                        readonly property real toY: reversed ? modelData.y1 : modelData.y2
                        // A speaker wire joins two cards of one column: it bows out to the right and back.
                        readonly property bool loop: modelData.kind === "speaker"
                        readonly property real bend: loop ? root.speakerLoop
                                                          : Math.max(24, Math.abs(toX - fromX) * 0.5)
                        readonly property real endBend: loop ? bend : -bend
                        readonly property bool offAir: modelData.onAir === false
                        // THE OUTPUT THIS WIRE ENDS AT, and whether it is really receiving: a disabled
                        // output passes nothing on, and a video (or style) wire is only "streaming" when
                        // that output is delivering frames at all. An audio wire reaches an enabled output
                        // by being wired into it, so its own bus level is the measurement there.
                        readonly property var sink: root.outputByRow(Number(String(modelData.to).substring(4)))
                        // A DIRECT SINK TAKES THE COMPOSED PROGRAM ITSELF — a REC / STREAM row, a screen
                        // mirror. Nothing is published as a feed for one, so "frames arrived" can never be
                        // its delivery test; being switched on is, and that is the same rule its media and
                        // overlay gates already use.
                        readonly property bool sinkDirect: !!sink
                            && (sink.screen === true
                                || String(sink.kind || "").toUpperCase() === "REC"
                                || String(sink.kind || "").toUpperCase() === "STREAM")
                        readonly property bool sinkLive: {
                                if (!sink)
                                    return false
                                if (sink.system !== true && sink.enabled === false)
                                    return false
                                if (sinkDirect)
                                    return true
                                // ONLY A MONITOR'S VIDEO WIRE is answered by frames: a physical sink
                                // publishes no feed sample either, so requiring one silenced the audio,
                                // style and gate wires that reach it while their own source was plainly
                                // carrying data.
                                return modelData.kind !== "video" || sink.feedLive === true
                            }
                        // A STYLE WIRE CARRIES TEXT, and text is on its way the moment it is on air and
                        // the output at the far end wears the style and is switched on. (The wire only
                        // exists because that output has a style, so the style side needs no lookup —
                        // and feed health, which samples only rows with their own buffer, is not the
                        // test: it reported a physical sink as receiving nothing while it showed text.)
                        // Text is travelling once the PROGRAM carries it AND this wire's output is
                        // switched on — the one rule the style card's own state reads too (see
                        // root.textOnProgram): GO LIVE decides whether outputs are enabled, not whether
                        // the wire is carrying anything.
                        readonly property bool textPushed: root.textOnProgram
                                                           && !!sink && sink.enabled !== false
        // ms for the pattern to travel once: the output's frame rate (video, style) or audio bitrate.
        readonly property int cycleMs: { root.modelsRev; return root.wireCycleMs(modelData.kind, modelData.to) }

                        opacity: dimmed ? 0.16 : (offAir ? 0.5 : 1)

                        Behavior on opacity { NumberAnimation { duration: 120 } }

                        ShapePath {
                            strokeColor: root.wireColor(modelData.kind)
                            strokeWidth: highlighted ? 3.4 : 2.2
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            strokeStyle: modelData.kind === "style"
                                         || modelData.kind === "gate"
                                         || wireShape.offAir
                                         ? ShapePath.DashLine : ShapePath.SolidLine
                            dashPattern: [4, 4]
                            dashOffset: 0
                            NumberAnimation on dashOffset {
                                from: 8
                                to: 0
                                duration: wireShape.cycleMs
                                loops: Animation.Infinite
                                // A travelling dash IS a picture of data moving, so it runs only while
                                // this wire's source is really reaching this output — the same test the
                                // flow overlay below uses (see sinkLive).
                                running: (wireShape.modelData.kind === "style"
                                          && wireShape.textPushed)
                                         || (wireShape.modelData.kind === "gate"
                                             && root.cardLiveState(wireShape.modelData.from) === 1)
                            }
                            startX: wireShape.fromX
                            startY: wireShape.fromY
                            PathCubic {
                                x: wireShape.toX
                                y: wireShape.toY
                                control1X: wireShape.fromX + wireShape.bend
                                control1Y: wireShape.fromY
                                control2X: wireShape.toX + wireShape.endBend
                                control2Y: wireShape.toY
                            }
                        }

                        ShapePath {
                            id: dataFlow
                            readonly property bool isAudio: wireShape.modelData.kind === "audio"
                            // A GATE wire carries data only for the MEDIA layer (the overlay gate is a
                            // look decision, so it never flows). It moves while a file is really being
                            // pushed — media on air AND playing (see mediaPushing).
                            readonly property bool isMediaGate: wireShape.modelData.kind === "gate"
                                                                && String(wireShape.modelData.from) === "gate:media"
                            // IS THE SOURCE CARRYING THIS KIND OF DATA? Kind-aware on purpose: one card
                            // state used to answer for both, so a VIDEO bus's picture set its AUDIO wire
                            // moving too. And a bus whose channels are closed pushes nothing.
                            readonly property bool sourceLive: {
                                void root.modelsRev
                                void LiveOutputService.inputRev
                                const from = String(wireShape.modelData.from)
                                const kind = String(wireShape.modelData.kind)
                                if (from.indexOf("bus:") === 0) {
                                    const busRow = root.busRowOf(from)
                                    if (kind === "audio") {
                                        const mix = root.busChannelMix(busRow)
                                        return Math.max(mix[0], mix[1]) > 0.01
                                    }
                                    if (kind === "video")
                                        return root.busHasVideo(busRow) && root.busVideoValue(busRow) > 0
                                }
                                return root.cardLiveState(from) === 1
                            }
                            // The OVERLAY gate: a look decision for the output, which travels while the
                            // show layer actually has overlays (see cardLiveState's gate:overlay).
                            readonly property bool isOverlayGate: wireShape.modelData.kind === "gate"
                                                                  && (String(wireShape.modelData.from) === "gate:overlay"
                                                                      || String(wireShape.modelData.from) === "gate:dynamic")
                            // Moves only while the source it leaves is really carrying that data AND it
                            // reaches THIS output. Measured, not assumed — and NOT gated on GO LIVE: a
                            // bus that is on air is pushing frames/sound whether or not the show has
                            // been taken live, and the wire is supposed to show exactly that. The media
                            // gate moves only while the file is PLAYING (a paused one pushes nothing).
                            // Boolean() IS NOT DECORATION: any term that is momentarily undefined makes the
                            // whole `&&` chain undefined, and a bool property cannot take that ("Unable to
                            // assign [undefined] to bool"). Coercing here keeps one unread card state from
                            // throwing on every wire, and reads as "not moving" until it is known.
                            readonly property bool flows: Boolean((isMediaGate
                                                                   ? root.mediaPushing === true
                                                                   : (isAudio || wireShape.modelData.kind === "video"
                                                                      || wireShape.isOverlayGate === true))
                                                                  && wireShape.offAir !== true
                                                                  && wireShape.sinkLive === true
                                                                  && wireShape.sourceLive === true)
                            // Stroke widths per pattern: dash + gap (video) or bead + gap (audio).
                            readonly property real period: isAudio ? 3.6 : 10
                            strokeColor: flows
                                         ? Qt.lighter(root.wireColor(wireShape.modelData.kind), 1.55) : "transparent"
                            strokeWidth: highlighted ? 3.4 : (isAudio ? 3 : 2.2)
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            strokeStyle: ShapePath.DashLine
                            dashPattern: isAudio ? [0.05, 3.55] : [6, 4]
                            dashOffset: 0
                            NumberAnimation on dashOffset {
                                from: dataFlow.period
                                to: 0
                                duration: wireShape.cycleMs
                                loops: Animation.Infinite
                                running: dataFlow.flows
                            }
                            startX: wireShape.fromX
                            startY: wireShape.fromY
                            PathCubic {
                                x: wireShape.toX
                                y: wireShape.toY
                                control1X: wireShape.fromX + wireShape.bend
                                control1Y: wireShape.fromY
                                control2X: wireShape.toX + wireShape.endBend
                                control2Y: wireShape.toY
                            }
                        }
                    }
                }

                // ---- Wire hover + remove. One layer for every wire, above the
                // lines and below the cards, so the wire under the pointer is the
                // one the pointer answers for.
                MouseArea {
                    id: wireLayer
                    anchors.fill: parent
                    acceptedButtons: Qt.RightButton
                    hoverEnabled: true
                    enabled: !root.dragging
                    cursorShape: root.hoveredWire >= 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onPositionChanged: (mouse) => { root.hoveredWire = root.wireAt(mouse.x, mouse.y) }
                    onExited: root.hoveredWire = -1
                    // Right = cut this one wire, leaving the row's other buses.
                    onClicked: (mouse) => root.removeWireAt(mouse.x, mouse.y)
                }

                // (A left click on a wire — showWireAt — comes from the box selection's blankClicked below: a
                // TapHandler here claimed every press on the board, and box-drag selection never started.)

                DropdownPanel {
                    id: busAddMenu
                    visible: false
                    matchAnchorWidth: true
                    rowHeight: 32
                    model: root.addBusMenuItems
                    onItemActivated: (label, item) => root.pickAddBus(item)
                }
                MenuCatcher { menu: busAddMenu }

                Connections {
                    target: busAddMenu
                    function onVisibleChanged() {
                        if (!busAddMenu.visible && root.addMenu === "bus")
                            root.addMenu = ""
                    }
                }

                // ---- Buses, in labelled segments --------------------------
                Repeater {
                    model: root.busGroups
                    delegate: Text {
                        required property var modelData
                        required property int index
                        x: root.columnX(0)
                        y: root.busGroupTop(index) + 2
                        width: root.colW
                        text: modelData.label.toUpperCase()
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textXs
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.8
                    }
                }

                Repeater {
                    model: root.busRows
                    delegate: RoutingNodeCard {
                        selection: routePicks
                        selectionOrder: () => root.routeKeys()
                        required property var modelData
                        required property int index
                        // `index` is the SLOT on the board; modelData.row is the
                        // ROSTER row every read and action speaks in.
                        readonly property string key: root.keyForBus(modelData.row)
                        readonly property int sources: root.busSourceCount(modelData.row)
                        readonly property int outs: root.busOutputCount(modelData.row)

                        x: root.columnX(0)
                        y: root.busSlotTop(index)
                        width: root.colW
                        height: root.cardH

                        nodeKey: key
                        title: modelData.name
                        subtitle: root.typeLabel(modelData.type)
                                  + (sources > 0 ? qsTr(" · %1 in").arg(sources) : "")
                                  + (outs > 0 ? qsTr(" · %1 out").arg(outs) : "")
                        iconName: "layers"
                        accent: modelData.type === "audio" ? Theme.wireAudio
                              : modelData.type === "video" ? Theme.wireVideo : Theme.accent
                        badge: root.typeBadge(modelData.type)
                        status: sources > 0 ? "" : qsTr("unrouted")
                        statusColor: Theme.textMuted
                        dropValid: root.dragging && root.dragFrom !== key
                                   && root.pairOk(root.dragFrom, root.dragKind, key)
                        dropInvalid: root.dragging && root.dragFrom !== key
                                     && !root.pairOk(root.dragFrom, root.dragKind, key)
                        onHoverChanged: (hoverKey, isHovered) => root.setHoveredNode(hoverKey, isHovered)
                        onContextRequested: (hoverKey, card, x, y) => root.openCardMenu(hoverKey, card, x, y)
                        // Double-click = open this node's editor (see editNode).
                        onActivated: (hoverKey) => root.editNode(hoverKey)
                    }
                }

                // ---- Screens: empty while screensShown is off ----
                Repeater {
                    model: root.screenRows
                    delegate: RoutingNodeCard {
                        selection: routePicks
                        selectionOrder: () => root.routeKeys()
                        required property var modelData
                        required property int index
                        readonly property string key: root.keyForOutput(Number(modelData.row))

                        x: root.columnX(2)
                        y: root.rowTop(index)
                        width: root.colW
                        height: root.cardH

                        nodeKey: key
                        title: modelData.name
                        subtitle: (modelData.kind ? modelData.kind : "")
                                  + (modelData.res ? " · " + modelData.res : "")
                        iconName: "presentation"
                        accent: Theme.wireVideo
                        enableToggle: true
                        outputEnabled: modelData.enabled !== false
                        onOutputEnabledToggled: (hoverKey) => root.toggleOutputEnabled(Number(hoverKey.substring(4)))
                        gateChips: true
                        overlayOn: modelData.showOverlay !== false
                        mediaOn: modelData.showMedia !== false
                        dynamicOn: modelData.showDynamic !== false
                        onGateToggled: (hoverKey, gate) => root.toggleCardGate(hoverKey, gate)
                        // The design's own empty state: a screen with nothing
                        // mapped to it says so instead of showing a dead picture.
                        // A draft says so here: this word is never cut, the line beside it is.
                        status: modelData.draft === true ? qsTr("Draft") : root.screenStatus(modelData)
                        statusColor: modelData.draft === true ? Theme.warning : root.screenStatusColor(modelData)
                        dropValid: root.dragging && root.dragFrom !== key
                                   && root.pairOk(root.dragFrom, root.dragKind, key)
                        dropInvalid: root.dragging && root.dragFrom !== key
                                     && !root.pairOk(root.dragFrom, root.dragKind, key)
                        onHoverChanged: (hoverKey, isHovered) => root.setHoveredNode(hoverKey, isHovered)
                        onContextRequested: (hoverKey, card, x, y) => root.openCardMenu(hoverKey, card, x, y)
                        // Double-click = open this node's editor (see editNode).
                        onActivated: (hoverKey) => root.editNode(hoverKey)
                    }
                }

                // ---- Styles, in labelled segments ------------------------
                Text {
                    visible: root.gateCards.length > 0
                    x: root.columnX(1)
                    y: root.colHeaderH + 2
                    width: root.colW
                    text: qsTr("LAYERS")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textXs
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.8
                }

                Repeater {
                    model: root.gateCards
                    delegate: RoutingNodeCard {
                        selection: routePicks
                        selectionOrder: () => root.routeKeys()
                        required property var modelData
                        required property int index
                        readonly property string key: root.keyForGate(index)

                        x: root.columnX(1)
                        y: root.gateTop(index)
                        width: root.colW
                        height: root.cardH

                        nodeKey: key
                        title: modelData.title
                        subtitle: modelData.layer
                        iconName: modelData.key === "overlay" ? "overlays"
                                : modelData.key === "media" ? "media" : "image"
                        accent: root.gateCount(modelData.key) > 0 ? Theme.accent
                                                                  : Theme.textMuted
                        status: root.gateSummary(modelData.key)
                        statusColor: root.gateCount(modelData.key) > 0 ? Theme.accentLight
                                                                       : Theme.textMuted
                        dropValid: root.dragging && root.dragFrom !== key
                                   && root.pairOk(root.dragFrom, root.dragKind, key)
                        dropInvalid: root.dragging && root.dragFrom !== key
                                     && !root.pairOk(root.dragFrom, root.dragKind, key)
                        onHoverChanged: (hoverKey, isHovered) => root.setHoveredNode(hoverKey, isHovered)
                    }
                }

                Text {
                    visible: root.gateCards.length > 0
                    x: root.columnX(1)
                    y: root.colHeaderH + root.groupLabelH
                       + root.gateCards.length * (root.cardH + root.rowGap) + 2
                    width: root.colW
                    text: qsTr("STYLE TEMPLATES")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textXs
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.8
                }

                Repeater {
                    model: root.styleRows
                    delegate: RoutingNodeCard {
                        selection: routePicks
                        selectionOrder: () => root.routeKeys()
                        required property var modelData
                        required property int index
                        // Slot for geometry, roster row for data (see the bus delegate).
                        readonly property string key: root.keyForStyle(modelData.row)
                        readonly property int attached: root.styleScreenCount(modelData.row)

                        x: root.columnX(1)
                        y: root.styleTop(index)
                        width: root.colW
                        height: root.cardH

                        nodeKey: key
                        title: modelData.name
                        subtitle: root.styleSubtitle(modelData)
                        // The style's own look, as its chip: the colour the output
                        // paints behind the text.
                        swatch: root.styleSwatch(modelData)
                        accent: Theme.wireStyle
                        status: attached === 0 ? qsTr("unused")
                              : attached === 1 ? qsTr("1 output")
                              : qsTr("%1 outputs").arg(attached)
                        statusColor: attached > 0 ? Theme.textSecondary : Theme.textMuted
                        dropValid: root.dragging && root.dragFrom !== key
                                   && root.pairOk(root.dragFrom, root.dragKind, key)
                        dropInvalid: root.dragging && root.dragFrom !== key
                                     && !root.pairOk(root.dragFrom, root.dragKind, key)
                        onHoverChanged: (hoverKey, isHovered) => root.setHoveredNode(hoverKey, isHovered)
                        onContextRequested: (hoverKey, card, x, y) => root.openCardMenu(hoverKey, card, x, y)
                        // Double-click = open this node's editor (see editNode).
                        onActivated: (hoverKey) => root.editNode(hoverKey)
                    }
                }

                // (No add buttons down here: each column's "+" lives in its own
                // header — see the column-headers Repeater above.)

                // ---- Outputs (sinks), in labelled segments ------------------
                Repeater {
                    model: root.sinkGroups
                    delegate: Text {
                        required property var modelData
                        required property int index
                        x: root.columnX(3)
                        y: root.sinkGroupTop(index) + 2
                        width: root.colW
                        text: modelData.label.toUpperCase()
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textXs
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.8
                    }
                }

                Repeater {
                    model: root.sinkFlat
                    delegate: RoutingNodeCard {
                        selection: routePicks
                        selectionOrder: () => root.routeKeys()
                        required property var modelData
                        required property int index
                        readonly property string key: root.keyForOutput(Number(modelData.row))

                        x: root.columnX(3)
                        y: root.sinkSlotTop(index)
                        width: root.colW
                        height: root.cardH

                        nodeKey: key
                        objectName: modelData.system === true ? "routingSpeakersCard" : ""
                        title: modelData.name
                        subtitle: root.sinkSubtitle(modelData)
                        iconName: root.sinkIcon(modelData)
                        accent: (modelData.acceptsAudio && modelData.acceptsVideo) ? Theme.accent
                              : modelData.acceptsAudio ? Theme.wireAudio : Theme.wireVideo
                        enableToggle: true
                        outputEnabled: modelData.enabled !== false
                        onOutputEnabledToggled: (hoverKey) => root.toggleOutputEnabled(Number(hoverKey.substring(4)))
                        status: modelData.draft === true ? qsTr("Draft")
                              : root.sinkNeedsScreen(modelData) ? qsTr("no display")
                                                                : root.receivesLabel(modelData)
                        gateChips: !modelData.system && String(modelData.kind || "").toUpperCase() !== "SPEAKER"
                        overlayOn: modelData.showOverlay !== false
                        mediaOn: modelData.showMedia !== false
                        dynamicOn: modelData.showDynamic !== false
                        onGateToggled: (hoverKey, gate) => root.toggleCardGate(hoverKey, gate)
                        // Outputs say WHAT is arriving as a compact badge, so the
                        // transport line beside the name is never cut for it.
                        statusBadge: true
                        statusColor: modelData.draft === true || root.sinkNeedsScreen(modelData) ? Theme.warning
                                                                    : root.sinkStatusColor(modelData)
                        dropValid: root.dragging && root.dragFrom !== key
                                   && root.pairOk(root.dragFrom, root.dragKind, key)
                        dropInvalid: root.dragging && root.dragFrom !== key
                                     && !root.pairOk(root.dragFrom, root.dragKind, key)
                        actionLabel: root.sinkActionLabel(modelData)
                        actionActive: root.takeNode.length > 0
                                      && root.sinkNodeId(modelData) === root.takeNode
                        onActionTriggered: root.transportSink(modelData)
                        onHoverChanged: (hoverKey, isHovered) => root.setHoveredNode(hoverKey, isHovered)
                        onContextRequested: (hoverKey, card, x, y) => root.openCardMenu(hoverKey, card, x, y)
                        // Double-click = open this node's editor (see editNode).
                        onActivated: (hoverKey) => root.editNode(hoverKey)
                    }
                }

                // ---- The "+" pickers ---------------------------------------
                // THE ADD-OUTPUT PICKER: a titled card, the kinds in three labelled groups (screens, sound, record and
                // stream), each a row with its own glyph. It lifts off the board with a soft shadow ring.
                Item {
                    id: addPicker
                    objectName: "routingAddPicker"
                    readonly property bool showing: root.addMenu === "output"
                    readonly property var sections: root.outputSections

                    visible: showing
                    z: 25
                    width: 336
                    height: card.height
                    x: root.columnX(3) - width - 10
                    y: root.colHeaderH + root.rowGap

                    // The shadow: two faint rings, so the card reads as raised without a graphics effect.
                    Rectangle {
                        anchors.fill: card
                        anchors.margins: -3
                        radius: card.radius + 3
                        color: "transparent"
                        border.width: 3
                        border.color: Qt.rgba(0, 0, 0, Theme.dark ? 0.22 : 0.07)
                    }
                    Rectangle {
                        anchors.fill: card
                        anchors.margins: -1
                        radius: card.radius + 1
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.rgba(0, 0, 0, Theme.dark ? 0.35 : 0.10)
                    }

                    Rectangle {
                        id: card
                        width: parent.width
                        height: pickerScroll.y + pickerScroll.height + Theme.space3
                        radius: Theme.radiusXl
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.borderSubtle
                        clip: true

                        // ---- Heading ----
                        Column {
                            id: pickerHead
                            x: Theme.space4
                            y: Theme.space4
                            width: parent.width - Theme.space4 * 2
                            height: implicitHeight + Theme.space3
                            spacing: 2

                            Text {
                                text: qsTr("Add an output")
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textMd
                                font.weight: Font.DemiBold
                            }
                            Text {
                                width: parent.width
                                text: qsTr("Choose where the show should go.")
                                elide: Text.ElideRight
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                            }
                        }

                        // ---- The kinds, grouped ----
                        Flickable {
                            id: pickerScroll
                            x: Theme.space2
                            y: pickerHead.y + pickerHead.height
                            width: parent.width - Theme.space2 * 2
                            height: Math.min(sectionsCol.height, 500)
                            contentWidth: width
                            contentHeight: sectionsCol.height
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            Column {
                                id: sectionsCol
                                width: pickerScroll.width
                                spacing: Theme.space2

                                Repeater {
                                    model: addPicker.sections
                                    delegate: Column {
                                        id: sectionBlock
                                        required property var modelData
                                        required property int index
                                        width: sectionsCol.width
                                        spacing: 2

                                        // A hairline above every group but the first.
                                        Rectangle {
                                            width: parent.width - Theme.space2 * 2
                                            x: Theme.space2
                                            height: 1
                                            visible: sectionBlock.index > 0
                                            color: Theme.border
                                            opacity: 0.7
                                        }
                                        Text {
                                            x: Theme.space2
                                            topPadding: sectionBlock.index > 0 ? Theme.space1 : 0
                                            text: sectionBlock.modelData.title.toUpperCase()
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.textXs
                                            font.weight: Font.DemiBold
                                            font.letterSpacing: 0.9
                                        }

                                        Repeater {
                                            model: sectionBlock.modelData.items
                                            delegate: Rectangle {
                                                id: entryRow
                                                required property var modelData
                                                width: sectionBlock.width
                                                height: 52
                                                radius: Theme.radiusLg
                                                color: "transparent"

                                                HoverGlow {
                                                    anchors.fill: parent
                                                    radius: parent.radius
                                                    hovered: entryArea.hovered
                                                }

                                                // The glyph sits in its own soft tile.
                                                Rectangle {
                                                    id: glyphTile
                                                    x: Theme.space2
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 34
                                                    height: 34
                                                    radius: Theme.radiusLg
                                                    color: entryArea.hovered ? Theme.accent : Theme.accentSoft
                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    IconGlyph {
                                                        anchors.centerIn: parent
                                                        width: 14
                                                        height: 14
                                                        name: entryRow.modelData.icon
                                                        color: entryArea.hovered ? Theme.controlInk : Theme.accentLight
                                                    }
                                                }

                                                Column {
                                                    anchors.left: glyphTile.right
                                                    anchors.leftMargin: Theme.space3
                                                    anchors.right: addMark.left
                                                    anchors.rightMargin: Theme.space2
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    spacing: 1

                                                    Text {
                                                        width: parent.width
                                                        text: entryRow.modelData.label
                                                        elide: Text.ElideRight
                                                        color: Theme.textPrimary
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: Theme.textSm
                                                        font.weight: Font.Medium
                                                    }
                                                    Text {
                                                        width: parent.width
                                                        text: entryRow.modelData.note
                                                        elide: Text.ElideRight
                                                        color: Theme.textMuted
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: Theme.textXs
                                                    }
                                                }

                                                // "+" appears on the row under the pointer.
                                                IconGlyph {
                                                    id: addMark
                                                    anchors.right: parent.right
                                                    anchors.rightMargin: Theme.space3
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 10
                                                    height: 10
                                                    name: "plus"
                                                    color: Theme.textSecondary
                                                    opacity: entryArea.hovered ? 1 : 0
                                                    Behavior on opacity { NumberAnimation { duration: 120 } }
                                                }

                                                PositionHoverArea {
                                                    id: entryArea
                                                    anchors.fill: parent
                                                    onClicked: root.addOutput(entryRow.modelData)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    z: 20
                    visible: root.addMenu.length > 0
                    enabled: visible
                    onClicked: root.addMenu = ""
                }

                // ---- VIDEO level strips ---------------------------------------
                Repeater {
                    model: root.signalStrips
                    delegate: LevelTrack {
                        required property var modelData
                        x: modelData.x
                        y: modelData.y
                        width: root.stripW
                        height: root.stripH
                        value: root.stripValue(modelData)
                        showDot: false
                        fixedColor: true
                        fillColor: modelData.color
                    }
                }

                // ---- AUDIO level: the app's L/R pair --------------------------
                Repeater {
                    model: root.audioPills
                    delegate: Column {
                        id: pillPair
                        required property var modelData
                        x: modelData.x
                        y: modelData.y
                        spacing: root.pillGap

                        Repeater {
                            model: 2
                            delegate: ChannelPill {
                                required property int modelData
                                channelIndex: modelData
                                compact: true
                                diameter: root.pillSize
                                gain: {
                                    void root.modelsRev
                                    return root.pillGain(pillPair.modelData, modelData)
                                }
                                level: root.pillLevel(pillPair.modelData, modelData)
                                onToggled: Qt.callLater(() =>
                                    root.togglePill(pillPair.modelData, modelData))
                            }
                        }
                    }
                }

                // ---- Ports: one list, one delegate. A card's dots are drawn at
                Repeater {
                    model: root.ports
                    delegate: RoutingPort {
                        required property var modelData
                        nodeKey: modelData.key
                        kind: modelData.kind
                        x: modelData.x - width / 2
                        y: modelData.y - height / 2
                        portColor: modelData.color
                        connected: modelData.connected
                        dragOrigin: root.dragging && root.dragFrom === modelData.key
                        dragTarget: root.dragging && root.dropKey === modelData.key
                                    && root.dropKind.length > 0
                        onDragStarted: (key, kind, sx, sy) => root.beginDrag(key, kind, sx, sy)
                        onDragMoved: (key, kind, sx, sy) => root.moveDrag(key, kind, sx, sy)
                        onDragEnded: (key, kind, sx, sy) => root.endDrag(key, kind, sx, sy)
                    }
                }

                // ---- The wire being dragged ----
                Shape {
                    id: draggedWire
                    anchors.fill: parent
                    visible: root.dragging
                    z: 2
                    preferredRendererType: Shape.CurveRenderer
                    // Dimmed while the pointer is over nothing it can land on:
                    // the ghost follows the cursor, the promise does not.
                    opacity: root.dropOk ? 1 : 0.55

                    readonly property bool reversed: root.dragX < root.dragStartX
                    readonly property real fromX: reversed ? root.dragX : root.dragStartX
                    readonly property real fromY: reversed ? root.dragY : root.dragStartY
                    readonly property real toX: reversed ? root.dragStartX : root.dragX
                    readonly property real toY: reversed ? root.dragStartY : root.dragY
                    readonly property real bend: Math.max(24, Math.abs(toX - fromX) * 0.5)

                    ShapePath {
                        strokeColor: root.dragging
                                     ? root.wireColor(root.dropKind.length > 0
                                                      ? root.dropKind : root.dragKind)
                                     : Theme.textMuted
                        strokeWidth: 2.6
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        strokeStyle: ShapePath.DashLine
                        dashPattern: [6, 5]
                        startX: draggedWire.fromX
                        startY: draggedWire.fromY
                        PathCubic {
                            x: draggedWire.toX
                            y: draggedWire.toY
                            control1X: draggedWire.fromX + draggedWire.bend
                            control1Y: draggedWire.fromY
                            control2X: draggedWire.toX - draggedWire.bend
                            control2Y: draggedWire.toY
                        }
                    }
                }
            }
            MarqueeSelect {
                flickable: flick
                selection: routePicks
                container: board
                enabled: !root.dragging   // a wire being drawn owns the pointer
                // A plain click on the canvas: the wire under it shows what it connects (the board sits at
                // the content's origin, so these are board coordinates too).
                onBlankClicked: (x, y) => root.showWireAt(x, y)
            }
        }

        AppScrollBar {
            x: parent.width - (Theme.space2 + width) / 2
            y: Theme.space2
            height: parent.height - Theme.space4
            flickable: flick
        }
    }

    // ---- Card context menu -------------------------------------------------
    MenuCatcher {
        menu: cardMenu
    }

    DropdownPanel {
        id: cardMenu
        z: 90
        visible: false
        // A context menu hugs its verbs, the way a native one does, instead of
        // opening as a 480 px panel around six short lines.
        fitContentWidth: true
        model: []
        onItemActivated: (label, item) => {
            cardMenu.visible = false
            root.actOnCard(item && item.id ? String(item.id) : "")
        }
    }

    // ---- MULTI-SELECTION on the canvas (box drag on blank board, Ctrl+click, Shift+click) ----------------
    // Keys are the cards' own node keys ("bus:3", "style:1", "out:0"...), so one box can take cards from
    // every column; each action does what that column's own card menu does. Rows are acted on bottom
    // first, so removing one never renumbers one still to go.
    SelectionModel { id: routePicks; name: qsTr("Selected routing cards") }
    readonly property int pickedCount: routePicks.count   // (read by the VGR_ROUTEMARQUEE_TEST self-test)
    function routeKeys() {
        const out = []
        for (const b of root.busRows) out.push(root.keyForBus(b.row))
        for (let i = 0; i < root.gateCards.length; ++i) out.push(root.keyForGate(i))
        for (const s of root.styleRows) out.push(root.keyForStyle(s.row))
        for (const o of root.screenRows) out.push(root.keyForOutput(Number(o.row)))
        for (const o of root.sinkRows) out.push(root.keyForOutput(Number(o.row)))
        return out
    }
    function routePicked(column) {
        return routePicks.keys.filter((k) => root.columnOf(k) === column && k.indexOf("gate:") !== 0)
    }
    readonly property var routePickedBuses: { Deps.on(routePicks.map); return root.routePicked(0).map((k) => root.busRowOf(k)).sort((a, b) => b - a) }
    readonly property var routePickedStyles: { Deps.on(routePicks.map); return root.routePicked(1).map((k) => root.styleRowOf(k)).sort((a, b) => b - a) }
    readonly property var routePickedOutputs: {
        void routePicks.map
        return routePicks.keys.filter((k) => k.indexOf("out:") === 0 && !root.isSystem(k))
            .map((k) => Number(k.substring(4))).sort((a, b) => b - a)
    }
    // A roster that gained or lost a row renumbers it: the selection starts again.
    ModelWatch { model: BusListModel; onRowsMoved: routePicks.clear() }
    ModelWatch { model: StyleListModel; onRowsMoved: routePicks.clear() }
    ModelWatch { model: OutputListModel; onRowsMoved: routePicks.clear() }
    SelectionBar {
        selection: routePicks
        anchors.horizontalCenter: canvas.horizontalCenter
        anchors.bottom: canvas.bottom
        anchors.bottomMargin: 16
        actions: [
            { id: "duplicate", label: qsTr("Duplicate"),
              enabled: root.routePickedBuses.length + root.routePickedStyles.length > 0 },
            { id: "unboard", label: qsTr("Take off board"),
              enabled: root.routePickedBuses.length + root.routePickedStyles.length > 0 },
            { id: "delete", label: qsTr("Delete"), danger: true,
              enabled: root.routePickedBuses.length + root.routePickedStyles.length + root.routePickedOutputs.length > 0 }
        ]
        onTriggered: (id) => {
            const buses = root.routePickedBuses.slice(), styles = root.routePickedStyles.slice()
            if (id === "duplicate") {
                for (const r of buses) BusListModel.duplicateBus(r)
                for (const r of styles) StyleListModel.duplicateStyle(r)
                routePicks.clear()
            } else if (id === "unboard") {
                for (const r of buses) BusListModel.setBusOnBoard(r, false)
                for (const r of styles) StyleListModel.setOnBoard(r, false)
                routePicks.clear()
            } else if (id === "delete") {
                routeDeleteConfirm.buses = buses
                routeDeleteConfirm.styles = styles
                routeDeleteConfirm.outputs = root.routePickedOutputs.slice()
                routeDeleteConfirm.open()
            }
        }
    }
    ConfirmDialog {
        id: routeDeleteConfirm
        property var buses: []
        property var styles: []
        property var outputs: []
        title: qsTr("Delete %n card(s)?", "", routeDeleteConfirm.buses.length + routeDeleteConfirm.styles.length + routeDeleteConfirm.outputs.length)
        message: qsTr("Deleted buses stop carrying what is routed into them, outputs using a deleted style are set to None, and deleted outputs release their buses.")
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            for (const r of routeDeleteConfirm.outputs) OutputListModel.removeOutput(r)
            for (const r of routeDeleteConfirm.styles) StyleListModel.removeStyle(r)
            for (const r of routeDeleteConfirm.buses) BusListModel.deleteBus(r)   // each offers its own Undo
            routePicks.clear()
            routeDeleteConfirm.close()
        }
        onDismissed: routeDeleteConfirm.close()
    }

    ConfirmDialog {
        id: deleteOutputDialog
        shown: root.deleteOutputRow >= 0
        title: qsTr("Delete output?")
        message: {
            if (root.deleteOutputRow < 0)
                return ""
            const o = root.outputByRow(root.deleteOutputRow)
            const name = o ? String(o.name) : ""
            return "\u201C" + name + "\u201D "
                 + qsTr("will be removed, and the buses wired to it are released.")
        }
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            OutputListModel.removeOutput(root.deleteOutputRow)
            root.deleteOutputRow = -1
        }
        onDismissed: root.deleteOutputRow = -1
    }

    ConfirmDialog {
        id: switchOnDialog
        objectName: "selfTestRoutingSwitchOnDialog"
        shown: root.switchOnRow >= 0
        title: qsTr("Switch this output on anyway?")
        message: root.switchOnMessage
        confirmLabel: qsTr("Switch on")
        confirmVariant: "primary"
        onConfirmed: {
            OutputListModel.setEnabled(root.switchOnRow, true)
            root.switchOnRow = -1
        }
        onDismissed: root.switchOnRow = -1
    }

    // ---- Styles: "Select style", what the Styles column's + opens -----------
    // It picks from the same roster the Styles page edits.
    StylePickerModal {
        id: stylePicker
        onNewRequested: {
            stylePicker.open = false
            root.addNewStyle()
        }
        onEditRequested: (styleId) => {
            stylePicker.open = false
            root.styleEditRequested(styleId)   // the Styles page, with that style's Edit window open
        }
        onApplied: (styleId) => {
            stylePicker.open = false
            // Picking a style here is ADDING it to the board (see beginAdd): a
            // style exists on the Styles page whether or not it is drawn here.
            StyleListModel.setOnBoard(StyleListModel.rowForId(String(styleId)), true)
            root.markStyle(styleId)
        }
        onCancelled: stylePicker.open = false
    }

    // ---- Add bus: the app's bus picker, in its create mode ------------------
    BusSourceModal {
        id: busPicker
        objectName: "routingBusPicker"
        mode: "newBus"
        onCancelled: busPicker.open = false
        onCreated: (busRow) => {
            busPicker.open = false
            // A bus made from THIS board's "+" is one the operator asked to see:
            // put it on the board (Audio & Video's own Add Bus does not).
            BusListModel.setBusOnBoard(Number(busRow), true)
            RoutingService.refresh()
        }
    }

    SpeakerSettingsDialog { id: speakersDialog }

    // ---- Configure an output: the Outputs page's own form, on the canvas ----
    ModalCard {
        id: outputDialog
        objectName: "selfTestRoutingOutputDialog"
        shown: root.outputDialogShown
        title: root.editOutputRow < 0 ? qsTr("Add output") : qsTr("Configure output")
        subtitle: root.outKind === "REC" ? qsTr("Recording")
                  : root.outKind === "STREAM" ? qsTr("Streaming") : root.outKind
        // A name and a preset need far less room than a screen's form.
        cardWidth: root.outIsPreset ? 480 : 780
        saveText: root.outCapacity.level === "over"
                  ? qsTr("Save as draft")
                  : (root.editOutputRow < 0 ? qsTr("Add output") : qsTr("Save"))
        onCancelled: {
            root.outputDialogShown = false
            root.editOutputRow = -1
        }
        onAccepted: root.submitOutput()

        Text {
            objectName: "selfTestOutputCapacity"
            width: parent.width
            visible: String(root.outCapacity.message || "") !== ""
            text: String(root.outCapacity.message || "")
                  + (root.outCapacity.level === "over"
                     ? " " + qsTr("Saving keeps it as a draft: switched off until you switch it on.") : "")
            wrapMode: Text.WordWrap
            color: root.outCapacity.level === "over" ? Theme.dangerLight : Theme.warning
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
        }

        FormSection {
            width: parent.width
            visible: root.outIsPreset
            title: qsTr("Output")

            SettingsField {
                width: parent.width
                label: qsTr("Name")
                text: root.outName
                onTextEdited: (t) => root.outName = t
            }
            SelectField {
                id: outPresetField
                objectName: "selfTestOutputPreset"
                width: parent.width
                label: root.outKind.toUpperCase() === "STREAM" ? qsTr("Streaming preset") : qsTr("Recording preset")
                labelSize: Theme.textSub
                placeholder: qsTr("Pick a preset")
                readonly property var presets: {
                    Deps.on(root.modelsRev)
                    return root.presetsFor(root.outKind)
                }
                // The box shows the preset's NAME; the value that is kept is its id.
                value: PresetListModel.nameOf(root.outPresetId)
                options: {
                    Deps.on(root.outputDialogShown)
                    return outPresetField.presets.map((p) => {
                        const holder = root.presetHolder(p.presetId, root.editOutputRow)
                        return { label: holder === "" ? p.name : qsTr("%1 — used by “%2”").arg(p.name).arg(holder),
                                 value: p.presetId, disabled: holder !== "" && p.presetId !== root.outPresetId }
                    })
                }
                onValuePicked: (v) => {
                    // The panel reports the picked label; map it back to the id.
                    for (let i = 0; i < outPresetField.presets.length; ++i) {
                        const preset = outPresetField.presets[i]
                        if (preset.name !== v && preset.presetId !== v)
                            continue
                        // A new output's name follows the preset until the operator types one of their own.
                        if (root.editOutputRow < 0
                                && (root.outName === "" || root.outName === PresetListModel.nameOf(root.outPresetId)))
                            root.outName = preset.name
                        root.outPresetId = preset.presetId
                    }
                }
            }
            FieldNote {
                width: parent.width
                text: outPresetField.presets.length === 0
                      ? qsTr("There are no presets of this type yet. Make one in Settings · Recording, then pick it here.")
                      : qsTr("This output uses that preset's settings; edit them in Settings · Recording.")
            }
        }

        ScreenForm {
            width: parent.width
            visible: !root.outIsPreset
            name: root.outName
            type: root.outKind
            showType: false
            res: root.outRes
            refresh: root.outRefresh
            pattern: root.outPattern
            placement: root.outDisplay
            locked: root.outLocked
            audioDevice: root.outAudioDevice
            outputRow: root.editOutputRow
            onAudioDevicePicked: (id) => root.outAudioDevice = id
            onNameEdited: (t) => root.outName = t
            onResPicked: (v) => root.outRes = v
            onRefreshPicked: (v) => root.outRefresh = v
            onPlacementPicked: (screenName, res, refresh) => {
                root.outDisplay = screenName
                if (res !== "") {
                    root.outRes = res
                    root.outRefresh = refresh
                }
            }
            onLockToggled: (l) => root.outLocked = l
            onPatternPicked: (k) => root.outPattern = k
        }

        Text {
            width: parent.width
            visible: root.outKind.toUpperCase() === "NDI"
            text: qsTr("Other machines see this name on the network, and the picture is sent at the resolution and frame rate above.")
            wrapMode: Text.WordWrap
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textXs
        }

        FormSection {
            width: parent.width
            visible: root.outIsHdmi
            title: qsTr("Window")

            Item {
                width: parent.width
                height: 28

                FieldCaption {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Stay on top")
                }

                ToggleSwitch {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    checked: root.outStayOnTop
                    onToggled: root.outStayOnTop = !root.outStayOnTop
                }
            }
        }
    }
}
