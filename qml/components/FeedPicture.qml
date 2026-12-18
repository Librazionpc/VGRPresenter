import QtQuick
import VGRPresenterUI

// THE LIVE PICTURE OF A CAMERA / SCREEN / NDI SOURCE, for every card that shows one (Media · Buses, Add bus).
// It starts nothing. It draws the source whenever the source is running, whoever started it: a card's preview or
// the take on air. Until the first frame arrives it shows the purple loading ring.
Item {
    id: root

    property string label: ""
    property string kind: ""

    readonly property bool isFeed: root.label !== "" && ["camera", "screen", "ndi"].indexOf(root.kind) >= 0
    readonly property bool onAir: {
        Deps.on(LiveOutputService.inputRev)
        return root.isFeed && LiveOutputService.inputLabel === root.label
    }
    readonly property bool running: {
        Deps.on(LiveOutputService.inputRev)
        return root.isFeed && (root.onAir || LiveOutputService.cardPreviews.indexOf(root.label) >= 0)
    }
    readonly property string failure: {
        Deps.on(LiveOutputService.inputRev)
        return root.running ? String(LiveOutputService.inputFailure(root.label, root.kind)) : ""
    }
    readonly property bool loading: {
        Deps.on(LiveOutputService.inputRev)
        return root.running && root.failure === "" && !LiveOutputService.inputProducing(root.label)
    }
    readonly property alias image: picture

    Image {
        id: picture
        anchors.fill: parent
        visible: root.running
        // (The provider paints nothing until the first frame; the ring says that is what is happening.)
        source: visible ? "image://videopreview/" + encodeURIComponent(root.label)
                          + "?n=" + LiveOutputService.inputRev : ""
        fillMode: Image.PreserveAspectCrop
        cache: false
        // gui-ok: the camera/NDI tap map the provider reads is interface-thread state (only while the source runs)
        asynchronous: false
    }

    Item {
        objectName: "feedLoadingRing"
        anchors.centerIn: parent
        visible: root.loading
        width: 34; height: 34
        SequentialAnimation on scale {
            running: root.loading
            loops: Animation.Infinite
            NumberAnimation { from: 0.85; to: 1.1; duration: 700 }
            NumberAnimation { from: 1.1; to: 0.85; duration: 700 }
        }
        Rectangle {
            anchors.centerIn: parent
            width: 26; height: 26; radius: 13
            color: "transparent"
            border.width: 2.2
            border.color: Theme.accent
        }
    }
}
