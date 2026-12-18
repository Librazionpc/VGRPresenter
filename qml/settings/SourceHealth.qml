pragma Singleton
import QtQuick
import VGRPresenterUI

// THE ONE RULE FOR A STATUS LIGHT. Every dot that says how a source or a bus is doing — the Media > Buses cards,
// the New bus dialog, Audio & Video, the Edit canvas — asks here, so the same source cannot be green on one screen
// and amber on the next. Draw it with StatusDot.
//
//   "connected"  the device / window / file is there (and, if the app is pulling from it, frames arrive)   green
//   "starved"    it is there, the app is pulling from it, and nothing is arriving                          amber
//   "offline"    it is not there: unplugged, window closed, NDI sender off, file moved                     amber
//   "none"       no source to speak of: a bus with nothing routed to it                                    red
//
// A binding that calls source() / bus() also reads `Deps.on(SourceHealth.rev)`, which is what re-asks it.
QtObject {
    id: root

    property int rev: 0
    function bump() { root.rev++ }

    property ModelWatch busWatch: ModelWatch { model: BusListModel; onTouched: root.bump() }
    property ModelWatch videoWatch: ModelWatch { model: VideoSourceListModel; onTouched: root.bump() }
    property ModelWatch audioWatch: ModelWatch { model: AudioInputListModel; onTouched: root.bump() }
    property Connections deviceConn: Connections {
        target: EngineBridge
        function onDevicesChanged() { root.bump() }
    }
    property Connections inputConn: Connections {
        target: LiveOutputService
        function onInputChanged() { if (!root.inputBeat.running) root.inputBeat.start() }
    }
    // A running capture moves the input with every frame; the lights need a few answers a second at most.
    property Timer inputBeat: Timer {
        interval: 300
        onTriggered: root.bump()
    }
    // "Nothing is arriving" and "it came back" are facts about time: no signal announces them.
    property Timer clock: Timer {
        interval: 2000
        repeat: true
        running: true
        onTriggered: root.bump()
    }

    function source(label, kind) {
        const name = String(label === undefined || label === null ? "" : label).trim()
        if (name === "")
            return "none"
        if (!LiveOutputService.inputAvailable(name, kind))
            return "offline"
        return LiveOutputService.inputDelivery(name, kind) === "starved" ? "starved" : "connected"
    }

    // The light of a source row: kind is "audio" for AudioInputListModel, anything else is VideoSourceListModel.
    function sourceRow(kind, row) {
        if (row < 0)
            return "none"
        if (kind === "audio") {
            const a = AudioInputListModel.getInput(row)
            return a ? root.source(a.sublabel, "audio") : "none"
        }
        const v = VideoSourceListModel.getSource(row)
        return v ? root.source(v.sublabel, String(v.kind || "")) : "none"
    }

    // A bus is as good as its best source: one working source is a working bus.
    function bus(data) {
        if (!data)
            return "none"
        const type = String(data.type || "audio").toLowerCase()
        const video = type !== "audio" ? (data.routedVideoSources || []) : []
        const audio = type !== "video" ? (data.routedAudioInputs || []) : []
        if (video.length === 0 && audio.length === 0)
            return "none"
        let starved = false
        for (const r of video) {
            const s = root.sourceRow("video", r)
            if (s === "connected")
                return s
            if (s === "starved")
                starved = true
        }
        for (const r of audio) {
            const s = root.sourceRow("audio", r)
            if (s === "connected")
                return s
            if (s === "starved")
                starved = true
        }
        return starved ? "starved" : "offline"
    }

    // WHICH OF A BUS'S VIDEO SOURCES IS ITS PICTURE: a row of VideoSourceListModel, or -1. The card, the centre
    // preview, the click that opens a preview and the take all ask here, so they cannot show different sources.
    // In order: the one on air, the one already previewing, the first one that is there, the first one.
    function videoRow(data) {
        if (!data || String(data.type || "audio").toLowerCase() === "audio")
            return -1
        let best = -1
        let bestRank = 99
        for (const r of (data.routedVideoSources || [])) {
            const v = VideoSourceListModel.getSource(r)
            const label = v && v.sublabel !== undefined ? String(v.sublabel).trim() : ""
            const kind = v && v.kind !== undefined ? String(v.kind) : ""
            if (label === "" || ["camera", "screen", "ndi", "media"].indexOf(kind) < 0)
                continue
            let rank = 3
            if (kind === "media" ? (LiveOutputService.mediaOnAir && LiveOutputService.mediaPath === label)
                                 : LiveOutputService.inputLabel === label)
                rank = 0
            else if (kind !== "media" && LiveOutputService.cardPreviews.indexOf(label) >= 0)
                rank = 1
            else if (LiveOutputService.inputHealthy(label, kind))
                rank = 2
            if (rank < bestRank) {
                best = r
                bestRank = rank
            }
        }
        return best
    }

    function color(status) {
        return status === "connected" ? Theme.success
             : status === "offline" || status === "starved" ? Theme.warning
             : Theme.dangerLight
    }

    function text(status, isBus) {
        if (isBus)
            return status === "connected" ? qsTr("Bus connected")
                 : status === "offline" ? qsTr("Bus connected · source not available")
                 : status === "starved" ? qsTr("Bus connected · source is not delivering")
                 : qsTr("Bus not connected")
        return status === "connected" ? qsTr("Source ready")
             : status === "offline" ? qsTr("Source not available")
             : status === "starved" ? qsTr("Source is not delivering")
             : qsTr("No source")
    }
}
