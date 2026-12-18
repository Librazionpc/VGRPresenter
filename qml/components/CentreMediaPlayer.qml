import QtQuick
import QtQuick.Shapes
import QtMultimedia
import VGRPresenterUI

// THE CENTRE PREVIEW OF ANYTHING THAT IS NOT A SLIDE: a picture, video or sound file from the Media
// tab or a project, and a bus (its file, camera, screen or NDI feed, or its sound). It is the media
// and nothing else: it covers the centre column edge to edge. It is drawn on the page every tab's big
// frame uses (CenterPreviewPage: black, any app scale), and shows its one large button the way that
// page shows its Close: only under the pointer. The button plays (takes it on air) or, while a video
// plays, pauses. Seeking, mute and Clear belong to the monitor wall's transport and buttons.
//
// Media is shown whole, wide or upright (a portrait picture stands in the middle of the page with the
// page's colour at its sides, never cropped to fill it). A fit the operator chose for the file wins, and
// the outputs keep their own fit. On air it shows the program's own
// picture through the shared live surfaces, so nothing is decoded twice.
Item {
    id: root
    objectName: "selfTestCentrePlayer"

    // { type: "video"|"audio"|"media"|"image"|"camera"|"screen"|"ndi"|"bus", ref, name,
    //   level?, muted?  (a bus's file source plays at its own level),
    //   mode?           (a live source's capture mode),
    //   audio?          ("bus": the labels of its routed audio inputs) }
    property var item: null

    signal closeRequested()

    readonly property string type: item ? String(item.type ?? "") : ""
    readonly property string path: item ? String(item.ref ?? "") : ""
    readonly property string title: item ? String(item.name ?? "") : ""
    readonly property bool isFeed: type === "camera" || type === "screen" || type === "ndi"
    readonly property bool isBus: type === "bus"      // a bus with no picture: nothing to take from here
    readonly property bool isFile: !isFeed && !isBus
    readonly property string extension: isFile ? path.substring(path.lastIndexOf(".") + 1).toLowerCase() : ""
    readonly property bool isAudio: isFile
        && ["mp3", "wav", "m4a", "aac", "flac", "ogg", "opus", "wma", "aif", "aiff"].indexOf(extension) >= 0
    readonly property bool isVideo: isFile
        && ["mp4", "mov", "mkv", "avi", "webm", "m4v", "wmv", "mpg", "mpeg", "ts"].indexOf(extension) >= 0
    readonly property bool isPicture: isFile && !isAudio && !isVideo
    readonly property bool plays: isAudio || isVideo

    readonly property bool onAir: path !== "" && !isBus && (isFeed
        ? LiveOutputService.inputLabel === path
        : LiveOutputService.mediaOnAir && LiveOutputService.mediaPath === path)
    readonly property bool playing: onAir && LiveOutputService.mediaState === "playing"
    readonly property bool paused: onAir && plays && !playing
    readonly property string localPath: path.replace(/^file:\/\/(\/(?=[A-Za-z]:))?/, "")
    readonly property string fileUrl: {
        const forward = localPath.replace(/\\/g, "/")
        return (forward.startsWith("/") ? "file://" : "file:///")
               + encodeURI(forward).replace(/#/g, "%23").replace(/\?/g, "%3F")
    }
    // A file that has been moved or deleted since it was listed (a bus can keep one for months).
    readonly property bool missing: isFile && path !== "" && !onAir && !SettingsService.fileExists(localPath)
    // A feed the bus card has open (not on air): its preview is shown here too.
    readonly property bool feedPreviewing: {
        Deps.on(LiveOutputService.inputRev)
        return isFeed && !onAir && LiveOutputService.cardPreviews.indexOf(path) >= 0
               && LiveOutputService.inputProducing(path)
    }

    readonly property var audioLabels: isBus && item && item.audio ? item.audio : []
    readonly property string feedWord: type === "camera" ? qsTr("Camera")
        : type === "screen" ? qsTr("Screen") : qsTr("NDI source")
    readonly property string kindLine: missing ? qsTr("File not found. It may have been moved or deleted.")
        : isBus ? (audioLabels.length > 0 ? qsTr("Audio bus") + " · " + audioLabels.join(", ")
                                          : qsTr("Bus with nothing routed to it yet"))
        : isFeed ? (path !== title ? feedWord + " · " + path : feedWord)
        :(isAudio ? qsTr("Audio file") : isVideo ? qsTr("Video file") : qsTr("Picture"))
          + (extension !== "" ? " · " + extension.toUpperCase() : "")

    function take() {
        if (root.path === "" || root.isBus || root.missing)
            return
        if (root.isFeed)
            LiveOutputService.takeInput(root.path, root.type, String(root.item.mode ?? ""))
        else if (root.item.level !== undefined)
            LiveOutputService.takeMediaAtLevel(root.path, root.title, root.item.level, root.item.muted === true)
        else
            LiveOutputService.takeMedia(root.path, root.title)
    }
    // The big button: takes what is off air; pauses or resumes what is playing.
    function press() {
        if (root.onAir)
            LiveOutputService.mediaTogglePlay()
        else
            root.take()
    }

    // How the picture lies on this page: whole, unless the operator chose a fit for this file.
    property int fitPulse: 0
    Connections {
        target: MediaLibraryService
        function onFoldersChanged() { root.fitPulse++ }
    }
    readonly property string storedFit: {
        Deps.on(root.fitPulse)
        return !root.isFile || root.path === "" ? "" : MediaLibraryService.itemFit(root.path)
    }
    readonly property string pageFit: root.storedFit !== "" ? root.storedFit : "contain"

    // A sound's level, 0-100: the playing file's own, or the bus's by the one rule its card and Routing use.
    function soundPeak(channel) {
        const list = EngineBridge.inputLevels
        if (root.isBus) {
            for (let b = 0; b < BusListModel.rowCount(); ++b)
                if ("bus:" + BusListModel.getBus(b).id === String(root.item.ref || ""))
                    return SoundLevels.busLevels(list, b)[channel === 0 ? 0 : 1] * 100
            return 0
        }
        if (!(root.onAir && root.isAudio && root.playing))   // a paused file has no level
            return 0
        const labels = [LiveOutputService.mediaMeterLabel]
        let best = 0
        for (let i = 0; i < list.length; ++i) {
            const snap = list[i]
            if (!snap || !snap.peaks || snap.peaks.length < 1 || labels.indexOf(String(snap.label || "")) < 0)
                continue
            const count = Math.min(Number(snap.channelCount) || snap.peaks.length, snap.peaks.length)
            best = Math.max(best, Number(snap.peaks[Math.min(channel, count - 1)]) || 0)
        }
        return Math.max(0, Math.min(1, best)) * 100
    }

    // ---- the page and its picture -------------------------------------------
    // (a plain black frame: nothing is composed here, the surfaces below are the picture)
    // A sound, a bus, a file that is gone, a feed that is not previewing: nothing to letterbox, so the page
    // wears the app's own pane colour; a picture or a video keeps its black.
    readonly property bool plainPage: isBus || isAudio || missing || (isFeed && !onAir && !feedPreviewing)
    // (the centre's own colour: the one the home page behind it wears — see VGRPresenterMainScreen)
    readonly property color pageColor: plainPage ? Theme.windowBg : "#000000"
    readonly property var stageFrame: ({ blocks: [], background: String(pageColor), empty: false })

    CenterPreviewPage {
        id: page
        anchors.fill: parent
        frame: root.stageFrame
        pageColor: root.pageColor
        edgeToEdge: true
        previewName: "selfTestCentreMediaPreview"
        onCloseRequested: root.closeRequested()

        Item {
            id: stage
            objectName: "selfTestCentreStage"
            anchors.fill: parent

            Image {
                objectName: "selfTestCentrePoster"
                anchors.fill: parent
                visible: !root.onAir && !root.missing && (root.isVideo || root.isPicture)
                // A video shows its poster still; a picture is the file itself, so it stays sharp at this size.
                source: !visible || root.path === "" ? ""
                        : root.isPicture ? root.fileUrl
                        : "image://mediathumb/900/-1/" + encodeURIComponent(root.path)
                sourceSize: root.isPicture ? Qt.size(1920, 1920) : Qt.size(0, 0)
                fillMode: root.pageFit === "contain" ? Image.PreserveAspectFit
                          : root.pageFit === "fill" ? Image.Stretch : Image.PreserveAspectCrop
                cache: false
                asynchronous: true
            }

            // A double-click on a picture takes it, as it does in the media library.
            TapHandler {
                enabled: root.isPicture && !root.onAir && !root.missing
                acceptedButtons: Qt.LeftButton
                onDoubleTapped: root.take()
            }

            LiveMediaSurface {
                anchors.fill: parent
                active: root.onAir && !root.isFeed && !root.isAudio
                fit: root.pageFit
            }

            LiveInputSurface {
                id: inputSurface
                anchors.fill: parent
                active: root.onAir && root.isFeed
                fillMode: VideoOutput.PreserveAspectFit   // a feed is wide: shown whole
            }
            // The feed's frames as images: a bus's open preview, and a take on a scene without a GPU.
            LiveFrameImage {
                objectName: "selfTestCentreFeed"
                anchors.fill: parent
                visible: root.feedPreviewing || (root.onAir && root.isFeed && !inputSurface.pathGpu)
                source: visible ? "image://videopreview/" + encodeURIComponent(root.path)
                                  + "?n=" + LiveOutputService.inputRev : ""
                fillMode: Image.PreserveAspectFit
            }

            // ---- sound, or a feed with no picture yet: what it is ----
            Column {
                visible: root.isAudio || root.isBus || root.missing
                         || (root.isFeed && !root.onAir && !root.feedPreviewing)
                anchors.centerIn: parent
                width: Math.min(parent.width - 48, 420)
                spacing: Math.max(6, Math.min(14, stage.height / 24))

                Rectangle {
                    id: art
                    visible: !root.missing
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.max(44, Math.min(92, stage.height * 0.3)); height: width; radius: width / 2
                    // No circle around it: the glyph is the button.
                    color: "transparent"
                    // What can be played from here: anything off air, and a sound file on air (pause).
                    readonly property bool pressable: !root.isBus && (!root.onAir || root.isAudio)
                    IconGlyph {
                        anchors.centerIn: parent
                        name: root.isBus ? "volume2"
                              : art.pressable && page.pageHovered ? (root.playing ? "pause" : "play")
                              : root.isFeed ? "camera" : "music"
                        color: Theme.textPrimary
                        opacity: art.pressable && !artPress.hovered ? 0.8 : 1
                        fit: true
                        width: art.width * 0.55; height: width
                    }
                    PositionHoverArea {
                        id: artPress
                        anchors.fill: parent
                        enabled: art.pressable
                        onClicked: root.press()
                    }
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: root.title
                    color: Theme.textPrimary
                    elide: Text.ElideMiddle
                    font.family: Theme.fontFamily; font.pixelSize: 18; font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: root.kindLine
                    color: root.missing ? Theme.warning : Theme.textMuted
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontFamily; font.pixelSize: Theme.textSm
                }
                // A bus's sound (it has no file of its own playing here): its inputs' level.
                Column {
                    visible: root.isBus && root.audioLabels.length > 0 && stage.height > 200
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(parent.width, 280)
                    spacing: 5
                    LevelTrack { width: parent.width; height: 5; value: root.soundPeak(0) }
                    LevelTrack { width: parent.width; height: 5; value: root.soundPeak(1) }
                }
            }

            // ---- A SOUND FILE'S WAVE: the spectrum of what the player is playing right now, one bar per pitch
            // band, magenta (low) to blue (high), along the whole bottom edge of the page. It is as tall as a
            // quarter of the page, so it grows with the app's scale like the page does, and it falls to the
            // floor when the file is paused. ----
            Item {
                id: wave
                objectName: "selfTestCentreWave"
                visible: root.isAudio && !root.missing
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.max(40, stage.height * 0.26)
                readonly property int bands: 48
                readonly property real gap: Math.max(2, width / 480)
                readonly property real barW: (width - (bands - 1) * gap) / bands
                property var levels: []
                Timer {
                    interval: 33
                    repeat: true
                    running: wave.visible && root.onAir
                    onTriggered: {
                        const raw = root.playing ? LiveOutputService.mediaSpectrum() : []
                        const old = wave.levels
                        const next = []
                        for (let i = 0; i < wave.bands; ++i) {
                            const v = i < raw.length ? Number(raw[i]) : 0
                            const fall = (old[i] || 0) * 0.84 - 0.004
                            next.push(Math.max(v, fall, 0))
                        }
                        wave.levels = next
                    }
                }
                Repeater {
                    model: wave.bands
                    Rectangle {
                        required property int index
                        readonly property real t: index / (wave.bands - 1)
                        x: index * (wave.barW + wave.gap)
                        width: wave.barW
                        height: Math.max(2, (wave.levels[index] || 0) * wave.height)
                        y: wave.height - height
                        radius: 1
                        color: Qt.rgba(0.92 - 0.78 * t, 0.0, 0.58 + 0.2 * t, 1)
                    }
                }
            }

            // ---- the one big button, only under the pointer: play over a picture, a video or a feed's
            // preview; pause over a video that is playing ----
            Item {
                id: bigPlay
                objectName: "selfTestCentrePlayButton"
                readonly property bool offered: !root.missing
                    && ((!root.onAir && (root.isVideo || root.isPicture || root.feedPreviewing))
                        || (root.onAir && root.isVideo))
                anchors.centerIn: parent
                height: Math.max(44, Math.min(116, stage.height * 0.2))
                width: height * 0.8
                opacity: bigPlay.offered && page.pageHovered ? (playPress.hovered ? 1 : 0.82) : 0
                visible: opacity > 0
                scale: playPress.hovered ? 1.08 : 1
                Behavior on opacity { NumberAnimation { duration: 120 } }
                Behavior on scale { NumberAnimation { duration: 120 } }

                // pause: two bars
                Row {
                    visible: root.playing
                    anchors.centerIn: parent
                    spacing: bigPlay.width * 0.26
                    Repeater {
                        model: 2
                        Rectangle {
                            width: bigPlay.width * 0.3; height: bigPlay.height; radius: 3
                            color: "#ffffff"
                            border.width: 1.5; border.color: "#66000000"
                        }
                    }
                }
                // play: the triangle
                Shape {
                    visible: !root.playing
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        // (a dark edge: the white triangle stays readable over a white picture)
                        strokeColor: "#66000000"
                        strokeWidth: 3
                        fillColor: "#ffffff"
                        joinStyle: ShapePath.RoundJoin
                        startX: 0; startY: 0
                        PathLine { x: bigPlay.width; y: bigPlay.height / 2 }
                        PathLine { x: 0; y: bigPlay.height }
                        PathLine { x: 0; y: 0 }
                    }
                }
                HoverDetail {
                    anchors.fill: parent
                    title: root.playing ? qsTr("Pause") : root.paused ? qsTr("Resume") : qsTr("Play")
                    detail: root.title
                }
                PositionHoverArea {
                    id: playPress
                    anchors.fill: parent
                    onClicked: root.press()
                }
            }
        }
    }
}
