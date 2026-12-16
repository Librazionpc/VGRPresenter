import QtQuick
import VGRPresenterUI

// The status light of a source or a bus. `status` comes from SourceHealth; so do the colour and the tooltip.
Item {
    id: root

    property string status: "none"
    property bool isBus: false
    property bool halo: false
    readonly property color color: SourceHealth.color(root.status)
    readonly property string text: SourceHealth.text(root.status, root.isBus)

    width: 10; height: 10

    Rectangle {
        visible: root.halo
        anchors.centerIn: parent
        width: root.width + 8; height: width; radius: width / 2
        color: "transparent"
        border.width: 2
        border.color: root.color
        opacity: 0.35
    }
    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: root.color
    }
    PositionHoverArea {
        anchors.fill: parent
        anchors.margins: -6
        showCursor: false
        clickEnabled: false
        onEntered: TipService.show(root.text, root)
        onExited: TipService.hide(root)
    }
    Component.onDestruction: TipService.forget(root)
}
