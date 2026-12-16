import QtQuick
import VGRPresenterUI

// THE ONE ANSWER TO "HOW LOUD IS THIS OUTPUT?" — for every monitor tile, whatever its kind (HDMI, NDI, recording,
// stream), exactly as OutputGateState holds the one answer to "can the picture reach it?". The strip on each tile
// used to carry this rule itself, inside the tile; a tile kind the rule did not anticipate (a recording with the sound
// wired and the Media layer off) then read flat while the others danced. Now a tile only HOLDS a source and reads
// `levels` — the arithmetic per source stays in SoundLevels (the engine's own mix, shared with the bus cards).
//
// What an output carries, loudest-first-wins per side, exactly as before:
//   1. a FILE on air, playing — when it can reach this output: its picture's gate (the Media layer, M) OR the Media
//      card's sound wire to this output (the row's `mediaSound`). A paused file has no level.
//   2. a taken NDI INPUT, through its source's own volume / mute / channel switches.
//   3. the audio buses WIRED to this output (an audio / both bus by its sound wire, a video bus by its picture wire),
//      each by SoundLevels.busLevels. This holds with the Media layer off and with nothing live: a recording of the mix
//      is not a picture.
// An output nothing reaches (no gate, no sound wire, no bus) has no strip at all.
QtObject {
    id: root

    // ---- the facts the tile knows about itself ------------------------------------------------
    property string outputName: ""
    property bool outputEnabled: true
    property bool mediaGateOpen: false      // OutputGateState.mediaOpen
    property bool inputTaken: false

    // ---- what the board says about this output ------------------------------------------------
    readonly property var row: {
        const rows = RoutingService.rows
        for (let i = 0; i < rows.length; ++i)
            if (rows[i] && String(rows[i].name) === String(root.outputName))
                return rows[i]
        return null
    }
    readonly property bool mediaSoundHere: root.outputEnabled && root.row !== null && root.row.mediaSound === true
    readonly property var audioBuses: {
        const rows = RoutingService.rows
        void RoutingService.revision
        const r = root.row
        if (!r)
            return []
        // A bus plays where it is routed BY ITS KIND (the engine's SoundTargetsOf).
        const out = (r.audioBuses || []).slice()
        for (const v of (r.videoBuses || [])) {
            const b = BusListModel.getBus(Number(v))
            if (b && b.type === "video" && out.indexOf(v) < 0)
                out.push(v)
        }
        return out
    }

    // ---- the answer: [left, right], 0..1 ------------------------------------------------------
    readonly property var levels: {
        if (!root.outputEnabled)
            return [0, 0]
        const reachesByPicture = root.mediaGateOpen
        if (!reachesByPicture && !root.mediaSoundHere && root.audioBuses.length === 0)
            return [0, 0]
        const list = EngineBridge.inputLevels   // re-read on every meter tick (bus settings included)
        const out = [0, 0]
        for (let ch = 0; ch < 2; ++ch) {
            const media = root.mediaLevel(list, ch)
            if (media > 0) { out[ch] = media; continue }
            const input = root.inputLevel(list, ch)
            if (input > 0) { out[ch] = input; continue }
            out[ch] = root.busLevel(list, ch)
        }
        return out
    }
    readonly property real left: root.levels[0]
    readonly property real right: root.levels[1]

    function mediaLevel(list, channelIndex) {
        // A FILE THAT CANNOT REACH THIS OUTPUT HAS NO LEVEL ON ITS METER: neither its picture's gate nor its sound wire.
        if (!LiveOutputService.mediaOnAir || !(root.mediaGateOpen || root.mediaSoundHere))
            return 0
        // A PAUSED FILE HAS NO LEVEL: its meter tap is a decoder of its own and keeps running while the player is
        // paused, so the strip would go on dancing to a sound nobody can hear.
        if (LiveOutputService.mediaState !== "playing")
            return 0
        const label = LiveOutputService.mediaMeterLabel
        for (let i = 0; i < list.length; ++i) {
            const snap = list[i]
            if (!snap || String(snap.label || "") !== label)
                continue
            if (!snap.peaks || snap.peaks.length < 1)
                continue
            const channels = Math.min(Number(snap.channelCount) || snap.peaks.length, snap.peaks.length)
            const ch = channels <= 1 ? 0 : Math.min(channelIndex, channels - 1)
            return Math.max(0, Math.min(1, Number(snap.peaks[ch]) || 0))
        }
        return 0
    }

    // AN NDI INPUT THIS TILE SHOWS carries its own sound (the NDI sound receiver feeds its stream meter, held by
    // Main.qml while it is taken): the strip follows it at the source's own volume, mute and channel switches.
    function inputLevel(list, channelIndex) {
        if (!root.inputTaken || !root.mediaGateOpen || LiveOutputService.inputKind !== "ndi")
            return 0
        const label = String(LiveOutputService.inputLabel).trim()
        for (let row = 0; row < VideoSourceListModel.rowCount(); ++row) {
            const v = VideoSourceListModel.getSource(row)
            if (v && v.kind === "ndi" && String(v.sublabel || "").trim() === label)
                return SoundLevels.videoSourceLevels(list, row)[channelIndex === 0 ? 0 : 1]
        }
        return 0
    }

    // THE OUTPUT'S OWN SOUND: the audio buses wired to it, each by the one bus rule (SoundLevels.busLevels — every
    // routed microphone, media file and NDI feed through its knobs, matrix and fader, then the bus's).
    function busLevel(list, channelIndex) {
        let loudest = 0
        for (const b of root.audioBuses) {
            const lr = SoundLevels.busLevels(list, Number(b))
            const v = lr[channelIndex === 0 ? 0 : 1]
            if (v > loudest) loudest = v
        }
        return loudest
    }
}
