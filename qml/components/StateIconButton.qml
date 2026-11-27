import QtQuick
import VGRPresenterUI

// Reusable icon toggle with a clear disabled-state slash.
Item {
    id: root

    property string iconName: ""
    property color iconColor: Theme.accent
    property bool checked: true
    property string enabledTitle: qsTr("Disable output")
    property string disabledTitle: qsTr("Enable output")
    property string enabledDetail: qsTr("Click to stop this output")
    property string disabledDetail: qsTr("Click to resume this output")
    property real radius: Theme.radiusSm   // the glow follows the host's corner (a Routing card's chip)
    signal clicked()

    // IT LOOKS CLICKABLE: the app's hover glow (a tint of the icon's colour and an accent edge) under the
    // icon while the pointer is on it — the same cue every other button gives.
    HoverHandler {
        id: hover
        cursorShape: Qt.PointingHandCursor
    }
    HoverGlow {
        anchors.fill: parent
        radius: root.radius
        hovered: hover.hovered
        glowColor: Qt.alpha(root.checked ? root.iconColor : Theme.textMuted, 0.22)
        edge: true
    }

    IconGlyph {
        anchors.centerIn: parent
        width: Math.min(parent.width, parent.height) * 0.55
        height: width
        fit: true
        name: root.iconName
        color: root.checked ? root.iconColor : Theme.textMuted
    }

    Rectangle {
        visible: !root.checked
        anchors.centerIn: parent
        width: Math.min(parent.width, parent.height) * 0.82
        height: 2
        radius: 1
        rotation: -45
        color: Theme.dangerLight
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }

    HoverDetail {
        anchors.fill: parent
        title: root.checked ? root.enabledTitle : root.disabledTitle
        detail: root.checked ? root.enabledDetail : root.disabledDetail
    }
}
