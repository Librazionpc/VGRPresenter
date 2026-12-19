import QtQuick
import QtQuick.Shapes
import QtMultimedia
import VGRPresenterUI
import "."

Column {
    id: root

    // ---- A MEDIA source's own preview: the file really plays here, at the source's volume --------
    // "" = no file; otherwise a local path. The pane plays while `active` (the dialog is open), at
    // `mediaVolume` (0..100, the same LINEAR fader the dialog edits) and silent when `muted`; the
    // play/pause button (or a click on the picture) pauses BOTH the picture and the sound.
    property string mediaSource: ""
    property real mediaVolume: 100
    property bool active: true
    readonly property bool mediaPlayable: kind === "media" && mediaSource !== "" && active
    readonly property bool mediaPlaying: mediaPlayer.playbackState === MediaPlayer.PlayingState
    property bool userPaused: false
    function toggleMediaPlayback() {
        if (!mediaPlayable)
            return
        if (mediaPlaying) {
            userPaused = true
            mediaPlayer.pause()
        } else {
            userPaused = false
            mediaPlayer.play()
        }
    }
    onMediaPlayableChanged: userPaused = false
    MediaPlayer {
        id: mediaPlayer
        source: !root.mediaPlayable ? ""
              : EngineBridge.isLink(root.mediaSource) ? root.mediaSource
              : "file:///" + root.mediaSource.replace(/\\/g, "/")
        loops: MediaPlayer.Infinite
        audioOutput: AudioOutput {
            volume: Math.max(0, Math.min(1, root.mediaVolume / 100))
            muted: root.muted
        }
        videoOutput: mediaVideoOut
        onSourceChanged: if (source.toString() !== "" && !root.userPaused) play()
        onMediaStatusChanged: {
            if ((mediaStatus === MediaPlayer.LoadedMedia || mediaStatus === MediaPlayer.BufferedMedia)
                    && !root.userPaused && playbackState !== MediaPlayer.PlayingState)
                play()
        }
    }
    // Leaving the dialog stops the sound at once (a hidden preview must never keep playing).
    onActiveChanged: if (!active) mediaPlayer.stop()
    Component.onDestruction: {
        mediaPlayer.stop()
        // Torn down with a camera / screen / NDI tap still held (the page was swapped, the app is closing):
        // let the device go.
        if (activeTapLabel === "")
            return
        if (activeTapKind === "screen")
            EngineBridge.stopScreenPreview(activeTapLabel, "dialog")
        else if (activeTapKind === "ndi")
            EngineBridge.stopNdiPreview(activeTapLabel, "dialog")
        else
            EngineBridge.stopVideoPreview(activeTapLabel, "dialog")
        activeTapLabel = ""
        activeTapKind = ""
    }

    // "camera" | "screen" | "media" | "ndi" — selects the glyph and the
    // pill/hint wording.
    property string kind: "camera"
    property string previewLabel: ""
    property bool muted: false
    // Current capture-mode pick ("" = unset — the pill shows its fallback).
    property string mode: ""
    // Offered capture modes + the device's own fps ceiling (0 = no gate —
    // NDI/network feeds have no local capability list).
    property var modes: []
    property real maxFps: 0
    // AN NDI SOURCE decides its own size and rate; the frames say what they are (EngineBridge.previewFormats).
    // Its list is built from that — its own format and smaller ones — never a fixed list it may not send.
    readonly property var ndiFormat: kind === "ndi" && previewLabel !== ""
        ? EngineBridge.previewFormats[previewLabel] : undefined
    readonly property var shownModes: kind === "ndi" ? (ndiFormat ? ndiFormat.modes : []) : modes
    readonly property string pillText: {
        if (kind !== "ndi")
            return mode !== "" ? mode : qsTr("1080p · 60fps")
        if (!ndiFormat)
            return qsTr("Waiting for the source…")
        // A saved pick the source cannot give (it changed, or an old fixed-list value) shows as the source's own.
        return mode !== "" && ndiFormat.modes.indexOf(mode) >= 0
            ? mode : qsTr("%1 · as sent").arg(ndiFormat.format)
    }
    // The Edit dialog shows the kind-specific hint under the pane; the Add
    // dialog's column is tighter and passes false.
    property bool showHint: true
    // objectName for the pane rectangle (self-test grab handle; "" = none).
    property string paneObjectName: ""

    signal mutedToggled()
    signal modePicked(string mode)

    // ---- Live preview plumbing ------------------------------------------
    property int previewNonce: 0
    readonly property bool hardwarePreviewSupported: kind === "camera"
        ? EngineBridge.platformCapabilities.videoCapture === true
        : kind === "screen"
            ? EngineBridge.platformCapabilities.screenCapture === true
            : true
    readonly property bool live: (kind === "camera" || kind === "screen" || kind === "ndi")
                                 && previewLabel !== ""
                                 && (kind === "ndi" || hardwarePreviewSupported)
    property string activeTapLabel: ""
    property string activeTapKind: ""
    function syncTap() {
        const want = effectiveLive ? previewLabel : ""
        if (want === activeTapLabel)
            return
        const old = activeTapLabel
        const oldKind = activeTapKind
        activeTapLabel = want
        activeTapKind = want !== "" ? kind : ""
        if (old !== "") {
            if (oldKind === "screen")
                EngineBridge.stopScreenPreview(old, "dialog")
            else if (oldKind === "ndi")
                EngineBridge.stopNdiPreview(old, "dialog")
            else
                EngineBridge.stopVideoPreview(old, "dialog")
        }
        if (want !== "") {
            if (kind === "screen")
                EngineBridge.startScreenPreview(want, "dialog")
            else if (kind === "ndi") {
                EngineBridge.setNdiMode(want, mode)
                EngineBridge.startNdiPreview(want, "dialog")
            }
            else
                EngineBridge.startVideoPreview(want, mode, "dialog")
            previewNonce++
            previewTimer.restart()
        }
    }
    // A pane holds its camera / screen / NDI tap only while its dialog is OPEN (`active`). A ModalCard is only
    // hidden when it closes, never destroyed, so a pane that ignored this kept the camera running (the PC's
    // camera light stayed on) after the dialog was closed or Settings was left.
    readonly property bool effectiveLive: live && active && (kind === "ndi" || !muted)
    readonly property int previewIntervalMs: {
        if (kind !== "camera")
            return 66
        const match = /p([0-9]+(?:\.[0-9]+)?)/i.exec(mode)
        const fps = match ? Number(match[1]) : 0
        return fps > 0 ? Math.max(16, Math.ceil(1000 / Math.min(fps, 30))) : 66
    }
    onEffectiveLiveChanged: syncTap()
    onPreviewLabelChanged: syncTap()
    Component.onCompleted: syncTap()
    onModeChanged: {
        if (effectiveLive && activeTapLabel === previewLabel && kind === "camera") {
            EngineBridge.startVideoPreview(previewLabel, mode, "dialog")
            previewNonce++
        }
    }
    Timer {
        id: previewTimer
        interval: root.previewIntervalMs
        repeat: true
        running: root.effectiveLive
        onTriggered: root.previewNonce++
    }
    readonly property url frameSource: effectiveLive
        ? "image://videopreview/" + encodeURIComponent(previewLabel) + "?n=" + previewNonce : ""
    readonly property bool frameReady: effectiveLive && frameImage.status === Image.Ready
                                       && frameImage.sourceSize.width > 1

    readonly property bool kindHasAudio: kind === "media" || kind === "ndi"

    spacing: Theme.space2

    Text {
        text: qsTr("Preview")
        color: Theme.textSecondary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.textXs
    }

    Rectangle {
        // Self-test grab handle — set per usage (the Edit dialog's pane must
        // NOT share it: findItem would hit whichever instantiates first).
        objectName: paneObjectName
        width: parent.width
        height: width * 9 / 16
        radius: Theme.radiusMd
        color: Theme.windowBg
        border.width: 1
        border.color: Theme.border
        clip: true

        Image {
            id: frameImage
            // Self-test witness: the sweep logs status/size at grab time —
            // the decisive evidence for "frames SERVED but pane dark".
            objectName: root.paneObjectName !== "" ? root.paneObjectName + "Image" : ""
            anchors.fill: parent
            anchors.margins: 1
            source: root.frameSource
            visible: root.frameReady
            fillMode: root.kind === "screen" ? Image.PreserveAspectFit : Image.PreserveAspectFit
            cache: false   // every nonce IS a new frame — never cache stale ones
        }

        Text {
            anchors.centerIn: parent
            width: parent.width - 32
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            visible: (root.kind === "camera" || root.kind === "screen")
                     && !root.hardwarePreviewSupported
            text: root.kind === "camera"
                  ? qsTr("Camera preview is not available on this platform yet")
                  : qsTr("Screen capture is not available on this platform yet")
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
        }

        Item {
            anchors.centerIn: parent
            visible: root.kind === "camera" && !root.frameReady
            width: 64; height: 64

            Rectangle {
                anchors.centerIn: parent
                width: 44; height: 44; radius: 22
                color: "transparent"
                border.width: 3
                border.color: Theme.textMuted
            }
            Rectangle {
                anchors.centerIn: parent
                width: 14; height: 14; radius: 7
                color: Theme.textMuted
            }
        }

        Item {
            anchors.centerIn: parent
            visible: root.kind === "ndi" && !root.frameReady
            width: 56; height: 56

            Rectangle {
                anchors.centerIn: parent
                width: 10; height: 10; radius: 5
                color: Theme.textMuted
            }
            Rectangle {
                anchors.centerIn: parent
                width: 30; height: 30; radius: 15
                color: "transparent"
                border.width: 2.4
                border.color: Theme.textMuted
            }
            Rectangle {
                anchors.centerIn: parent
                width: 52; height: 52; radius: 26
                color: "transparent"
                border.width: 2
                border.color: Theme.textMuted
            }
        }

        Item {
            anchors.centerIn: parent
            visible: root.kind === "screen" && !root.frameReady
            width: 80; height: 60

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                width: 64; height: 42; radius: 3
                color: "transparent"
                border.width: 2.4
                border.color: Theme.textMuted
            }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                width: 24; height: 3; radius: 1.5
                color: Theme.textMuted
            }
        }

        // The playing picture (media kind).
        VideoOutput {
            id: mediaVideoOut
            anchors.fill: parent
            anchors.margins: 1
            visible: root.mediaPlayable
            fillMode: VideoOutput.PreserveAspectFit
        }

        // Click the picture to play/pause it (picture and sound together).
        MouseArea {
            anchors.fill: parent
            enabled: root.mediaPlayable
            cursorShape: root.mediaPlayable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.toggleMediaPlayback()
        }

        // The decorative triangle — only when there is no file to play.
        Shape {
            anchors.centerIn: parent
            visible: root.kind === "media" && !root.mediaPlayable
            width: 40; height: 46
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: Theme.textMuted
                strokeColor: "transparent"
                startX: 0; startY: 0
                PathLine { x: 0; y: 46 }
                PathLine { x: 40; y: 23 }
                PathLine { x: 0; y: 0 }
            }
        }

        // The play/pause button — the triangle while paused, two bars while playing.
        Rectangle {
            id: transportButton
            objectName: "selfTestPreviewPlayPause"
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: 10
            anchors.bottomMargin: 10
            width: 34; height: 34; radius: 17
            visible: root.mediaPlayable
            color: Qt.alpha(Theme.windowBg, 0.78)
            border.width: 1
            border.color: Theme.border

            // Whole-pixel placement inside the 34 px disc. A triangle's weight sits toward its base, so one
            // centred on its bounding box reads as too far left: it is nudged 2 px right (a third of its width).
            Shape {
                x: Math.round((parent.width - width) / 2) + 2
                y: Math.round((parent.height - height) / 2)
                visible: !root.mediaPlaying
                width: 12; height: 14
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: Theme.textPrimary
                    strokeColor: "transparent"
                    startX: 0; startY: 0
                    PathLine { x: 0; y: 14 }
                    PathLine { x: 12; y: 7 }
                    PathLine { x: 0; y: 0 }
                }
            }
            Row {
                // 4 + 4 + 4 = 12 px wide (it was 11, which put the bars on half a pixel and blurred them).
                x: Math.round((parent.width - width) / 2)
                y: Math.round((parent.height - height) / 2)
                visible: root.mediaPlaying
                spacing: 4
                Rectangle { width: 4; height: 14; radius: 1; color: Theme.textPrimary }
                Rectangle { width: 4; height: 14; radius: 1; color: Theme.textPrimary }
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleMediaPlayback()
            }
        }

        // Where the playback is (a thin line along the bottom edge).
        Rectangle {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            height: 3
            visible: root.mediaPlayable && mediaPlayer.duration > 0
            width: parent.width * (mediaPlayer.duration > 0 ? mediaPlayer.position / mediaPlayer.duration : 0)
            color: Theme.accent
        }

        // The pill IS the toggle — same convention as every card on
        // the board, so there's no separate toggle row below.
        MutePill {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.leftMargin: 10
            muted: root.muted
            offLabel: root.kindHasAudio ? qsTr("MUTE") : qsTr("PAUSED")
            accent: Theme.info
            accentLight: Theme.infoLight
            onToggleRequested: root.mutedToggled()
        }

        ModePillButton {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: 10
            anchors.bottomMargin: 10
            visible: root.kind !== "media"
            text: root.pillText
            modes: root.shownModes
            maxFps: root.kind === "ndi" ? 0 : root.maxFps
            onModePicked: (m) => {
                // An NDI pick shows straight away (the receiver's frames are scaled / slowed from the next one).
                if (root.kind === "ndi" && root.previewLabel !== "")
                    EngineBridge.setNdiMode(root.previewLabel, m)
                root.modePicked(m)
            }
        }
    }

    // Kind-specific hint: media/NDI mute their embedded audio,
    // camera/screen pause the feed itself.
    Text {
        width: parent.width
        visible: root.showHint
        text: root.kind === "media"
              ? qsTr("Muting silences this media's audio track.")
              : root.kind === "ndi"
                ? qsTr("NDI carries audio with its video — Volume sets this source's embedded-audio level; muting silences it.")
                : qsTr("Pausing blacks this feed out at the bus it feeds — cameras and screens carry no audio track.")
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.textXs
        wrapMode: Text.WordWrap
    }
}
