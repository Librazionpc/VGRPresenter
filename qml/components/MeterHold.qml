import QtQuick
import VGRPresenterUI

// THE LIVE SOUND A PAGE LISTENS TO FOR ITS METERS — one rule for every page that draws them (Settings · Routing,
// Settings · Audio & Video). Give it the sources the page shows and whether the page is on screen: it opens a tap
// for each while `active`, and lets go of them when the page is hidden or destroyed.
//
// `active` is watched, not read once: the settings pages are built at startup, hidden, so a page that only looked
// when it was made never opened anything and its meters stayed flat for ever.
Item {
    id: root
    visible: false

    property bool active: false
    property var mics: []       // capture device labels
    property var streams: []    // [{ label, kind }]: media files and NDI feeds, which carry their own sound

    // This page's own holds. The taps are refcounted, so letting go here never silences another page's meter.
    property var heldMics: []
    property var heldStreams: []

    function sync() {
        const can = EngineBridge.platformCapabilities
        const mics = root.active && can.audioInputCapture === true ? root.mics : []
        const held = root.heldMics
        for (const label of held)
            if (mics.indexOf(label) < 0)
                EngineBridge.stopInputMeter(label)
        for (const label of mics)
            if (held.indexOf(label) < 0)
                EngineBridge.startInputMeter(label)
        root.heldMics = mics.slice()

        const streams = root.active && can.audioStreamTaps === true ? root.streams : []
        root.heldStreams = ScreenHelpers.syncVideoMeters(streams, root.heldStreams)
    }
    function release() {
        for (const label of root.heldMics)
            EngineBridge.stopInputMeter(label)
        root.heldMics = []
        root.heldStreams = ScreenHelpers.syncVideoMeters([], root.heldStreams)
    }

    onActiveChanged: root.sync()
    onMicsChanged: root.sync()
    onStreamsChanged: root.sync()
    Component.onCompleted: root.sync()
    Component.onDestruction: root.release()
    Connections {
        target: EngineBridge
        function onDevicesChanged() { root.sync() }
    }
}
