import QtQuick
import VGRPresenterUI

Rectangle {
    id: root

    property string icon: "folder"
    property string label: ""
    // Shown at the right; leave empty to hide.
    property string count: ""
    property bool selected: false
    // A row of a TREE (nested folders): indented by `depth`, with a chevron column that shows an expander when
    // the row has children. Rows that are not part of a tree leave these alone.
    property bool tree: false
    property int depth: 0
    property bool expandable: false
    property bool expanded: false
    readonly property int inset: tree ? 16 + depth * 14 : 0

    // Something is loading for this row: a spinner takes the place of the count.
    property bool busy: false
    // A quiet list: no box behind a row until it is picked or under the mouse.
    property bool flat: false
    // Adds an "x" at the right while hovered; clicking it emits removeRequested().
    property bool removable: false

    signal clicked()
    signal removeRequested()
    signal toggleRequested()
    signal contextMenuRequested(var source, real mx, real my)

    height: 30
    radius: 6
    // Same subtle pill ramp as the shows categories sidebar (the first
    // brighter ramp read too hot against the ground — user call).
    color: selected ? (flat ? Theme.accentSoft : "#1e2130") : (flat ? "transparent" : "#14161e")
    Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

    HoverGlow {
        anchors.fill: parent
        radius: parent.radius
        hovered: rowHover.hovered && !root.selected
        glowColor: Qt.rgba(1, 1, 1, 0.05)
    }

    Rectangle {
        visible: root.selected
        x: 0; anchors.verticalCenter: parent.verticalCenter; width: 3; height: 20
        color: Theme.accent; radius: 1.5
    }
    IconGlyph {
        name: root.icon
        color: root.selected ? Theme.accent : Theme.textSecondary
        x: 12 + root.inset; anchors.verticalCenter: parent.verticalCenter; width: 14; height: 14
        fit: true
    }
    Text {
        x: 34 + root.inset
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - 34 - root.inset - (removeButton.visible ? 30 : ((root.count !== "" || root.busy) ? 44 : 10))
        text: root.label
        color: root.selected ? Theme.textPrimary : Theme.textSecondary
        elide: Text.ElideRight
        font.family: Theme.fontFamily; font.pixelSize: 14
    }
    Text {
        visible: root.count !== "" && !root.busy && !removeButton.visible
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: root.count
        color: Theme.textMuted
        font.family: Theme.fontFamily; font.pixelSize: 13
    }

    BusySpinner {
        visible: root.busy && !removeButton.visible
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: 14; height: 14
        thickness: 2
        color: Theme.textMuted
    }

    // The expander (tree rows that have something inside).
    Item {
        visible: root.tree && root.expandable
        x: 2 + root.depth * 14
        anchors.verticalCenter: parent.verticalCenter
        width: 16; height: 22
        z: 2
        IconGlyph {
            anchors.centerIn: parent
            name: "chevronRight"
            color: Theme.textSecondary
            width: 3; height: 6
            scale: 1.4
            rotation: root.expanded ? 90 : 0
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleRequested()
        }
    }

    // The whole row selects...
    PositionHoverArea {
        id: rowHover
        anchors.fill: parent
        onClicked: root.clicked()
    }

    MouseArea {
        id: contextArea
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        onClicked: (mouse) => root.contextMenuRequested(contextArea, mouse.x, mouse.y)
    }

    Rectangle {
        id: removeButton
        visible: root.removable && rowHover.hovered
        anchors.right: parent.right
        anchors.rightMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: 22; height: 22; radius: 5
        color: removeArea.pressed ? "#2a2d3a" : "transparent"
        IconGlyph {
            anchors.centerIn: parent
            name: "close"
            color: Theme.textSecondary
            width: 10; height: 10
        }
        MouseArea {
            id: removeArea
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.removeRequested()
        }
    }
}