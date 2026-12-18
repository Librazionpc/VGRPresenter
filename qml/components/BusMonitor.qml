import QtQuick
import VGRPresenterUI

QtObject {
    id: root

    // Row in BusListModel. -1 = no bus (an unassigned canvas item, a stale id).
    property int busRow: -1

    // ---- SOURCE MODE ------------------------------------------------------
    property string sourceKind: ""
    property int sourceRow: -1
    readonly property bool sourceMode: root.sourceKind !== "" && root.sourceRow >= 0
    // Bumped by the models below; every computed value reads it so a rename, a
    // re-route or a roster change re-answers on its own.
    property int rev: 0

    property int tick: 0

    property ModelWatch busWatch: ModelWatch { model: BusListModel; onTouched: root.bump() }
    property ModelWatch videoWatch: ModelWatch { model: VideoSourceListModel; onTouched: root.bump() }
    property ModelWatch audioWatch: ModelWatch { model: AudioInputListModel; onTouched: root.bump() }
    property Connections deviceConn: Connections {
        target: EngineBridge
        function onDevicesChanged() { root.bump() }
    }
    property Timer windowWatch: Timer {
        interval: 2000
        repeat: true
        running: root.videoKind === "screen" && root.videoLabel !== "" && root.status === "offline"
        onTriggered: EngineBridge.refreshWindow(root.videoLabel)
    }

    function bump() { if (root) root.rev++ }

    readonly property var bus: {
        Deps.on(root.rev)
        return root.busRow >= 0 ? BusListModel.getBus(root.busRow) : ({})
    }
    readonly property string busName: root.bus.name !== undefined ? String(root.bus.name) : ""
    // The row being read, bus or source — the one object both modes describe.
    readonly property var sourceRowData: {
        Deps.on(root.rev)
        if (!root.sourceMode)
            return ({})
        return root.sourceKind === "audio"
            ? AudioInputListModel.getInput(root.sourceRow)
            : VideoSourceListModel.getSource(root.sourceRow)
    }
    // The name to put under the window: the source's in source mode, the bus's
    // otherwise (so a tile never has to know which mode it is drawing).
    readonly property string title: root.sourceMode
        ? (root.sourceRowData.name !== undefined && String(root.sourceRowData.name) !== ""
           ? String(root.sourceRowData.name) : root.sourceKind)
        : root.busName
    readonly property string busType: root.bus.type !== undefined ? String(root.bus.type) : ""
    readonly property real busLevel: root.bus.level !== undefined ? root.bus.level : 0
    readonly property int busId: root.bus.id !== undefined ? root.bus.id : 0

    readonly property int videoSourceIndex: {
        Deps.on(root.rev)
        if (root.sourceMode)
            return root.sourceKind === "video" ? root.sourceRow : -1
        if (root.busRow < 0)
            return -1
        Deps.on(SourceHealth.rev)
        return SourceHealth.videoRow(root.bus)
    }
    readonly property var videoSource: root.videoSourceIndex >= 0
        ? VideoSourceListModel.getSource(root.videoSourceIndex) : ({})
    readonly property string videoLabel: root.videoSource.sublabel !== undefined
        ? String(root.videoSource.sublabel).trim() : ""
    readonly property string videoKind: root.videoSource.kind !== undefined
        ? String(root.videoSource.kind) : ""

    readonly property bool previewing: {
        Deps.on(root.rev)
        Deps.on(LiveOutputService.inputRev)
        return root.videoLabel !== "" && (LiveOutputService.inputLabel === root.videoLabel
            || LiveOutputService.cardPreviews.indexOf(root.videoLabel) >= 0)
    }

    readonly property bool producing: {
        Deps.on(root.rev)
        Deps.on(LiveOutputService.inputRev)
        return root.videoLabel !== "" && LiveOutputService.inputProducing(root.videoLabel)
    }
    readonly property bool showingFeed: root.sourceMode ? root.producing : root.previewing

    readonly property string previewSource: root.showingFeed
        ? "image://videopreview/" + encodeURIComponent(root.videoLabel) + "?n=" + LiveOutputService.inputRev
        : ""

    // ---- the light: SourceHealth decides, this only says what it is about ----
    readonly property string status: {
        Deps.on(root.rev)
        Deps.on(root.tick)
        Deps.on(SourceHealth.rev)
        if (root.sourceMode)
            return SourceHealth.sourceRow(root.sourceKind, root.sourceRow)
        return root.busRow < 0 ? "none" : SourceHealth.bus(root.bus)
    }
    readonly property color statusColor: SourceHealth.color(root.status)
    readonly property string statusText: SourceHealth.text(root.status, !root.sourceMode)

    // The row a STABLE bus id names, or -1 — what a canvas item carries in its
    // meta (ids survive renames and row moves; rows do not).
    function rowForBusId(id) {
        Deps.on(root.rev)
        const n = BusListModel.rowCount()
        for (let i = 0; i < n; ++i) {
            const b = BusListModel.getBus(i)
            if (b.id !== undefined && Number(b.id) === Number(id))
                return i
        }
        return -1
    }
}