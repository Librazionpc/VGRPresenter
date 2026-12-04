import QtQuick
import VGRPresenterUI

Rectangle {
    id: root

    // ---- Header ----
    property string title: ""
    // Any IconGlyph name; "" draws no icon (a headerless-free but titled card,
    // e.g. the Filters card's own rows).
    property string icon: ""
    property color iconColor: Theme.textMuted
    // FreeShow's "section.alwaysOpen": no title bar, no chevron, cannot collapse.
    property bool alwaysOpen: false

    // ---- Collapse state ----
    // Owned by the consumer when it wants to drive it (or just left alone: the
    // header click writes to it, which is the normal case).
    property bool expanded: true

    property bool hasChanges: false
    property string resetText: qsTr("Reset")

    signal resetRequested()

    // Where content goes: plain children become rows of the body, stacked with
    // `rowSpacing` inside the card's own gutter.
    default property alias content: contentColumn.data

    // FreeShow's `.content section { padding: 10px }`, widened to this app's
    // 14px card gutter so a row's label lines up with a card header's label.
    readonly property int gutter: 14
    readonly property int rowSpacing: 14
    readonly property int headerHeight: 46

    readonly property int bodyContentHeight: contentColumn.implicitHeight + root.gutter * 2
    readonly property bool bodyShown: root.alwaysOpen || root.expanded

    implicitWidth: 260
    implicitHeight: headerArea.height + bodyArea.height

    // The card is the right-click menu's panel: one surface, one hairline, a rounded hover pill on its header.
    radius: 10
    color: Theme.card
    border.width: 1
    border.color: Theme.border
    clip: true

    onHasChangesChanged: {
        if (root.hasChanges && !root.alwaysOpen && !root.expanded)
            root.expanded = true
    }

    // ---- Header ----
    Rectangle {
        id: headerArea
        x: 1
        y: 1
        width: parent.width - 2
        height: root.alwaysOpen ? 0 : root.headerHeight
        visible: !root.alwaysOpen
        color: "transparent"

        Rectangle {
            anchors.fill: parent
            anchors.margins: 4
            radius: 6
            color: headerHit.containsMouse ? Theme.hoverBg : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
        }
        // The menu's divider, only while there is a body under it.
        Rectangle {
            visible: root.bodyShown
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.border
        }

        MouseArea {
            id: headerHit
            anchors.fill: parent
            hoverEnabled: !root.alwaysOpen
            cursorShape: root.alwaysOpen ? Qt.ArrowCursor : Qt.PointingHandCursor
            onClicked: root.expanded = !root.expanded
        }

        Row {
            x: root.gutter
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14

            IconGlyph {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.icon !== ""
                name: root.icon
                color: root.iconColor
                fit: true
                width: 17
                height: 17
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.title
                color: Theme.textPrimary
                font.family: Theme.editFont
                font.pixelSize: 15
                font.weight: Font.Medium
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Rectangle {
                visible: root.hasChanges
                width: resetLabel.implicitWidth + 16
                height: 22
                radius: 6
                anchors.verticalCenter: parent.verticalCenter
                color: resetHit.containsMouse ? Theme.hoverBg : Theme.inset
                border.width: 1
                border.color: Theme.border
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                Text {
                    id: resetLabel
                    anchors.centerIn: parent
                    text: root.resetText
                    color: Theme.textSecondary
                    font.family: Theme.editFont
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: resetHit
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.resetRequested()
                }
            }

            IconGlyph {
                anchors.verticalCenter: parent.verticalCenter
                // One glyph, rotated — the change of direction is visible while
                // it turns (FreeShow swaps between two SVGs instead).
                name: "chevronRight"      // the menu's own chevron: points right when closed, down when open
                color: Theme.textPrimary
                opacity: 0.5
                width: 9
                height: 9
                rotation: root.expanded ? 90 : 0
                Behavior on rotation { NumberAnimation { duration: 130; easing.type: Easing.OutQuad } }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -6
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.expanded = !root.expanded
                }
            }
        }
    }

    // ---- Body ----
    Item {
        id: bodyArea
        anchors.top: headerArea.bottom
        width: parent.width
        height: root.bodyShown ? root.bodyContentHeight : 0
        visible: height > 0
        clip: true

        Column {
            id: contentColumn
            x: root.gutter
            y: root.gutter
            width: parent.width - root.gutter * 2
            spacing: root.rowSpacing
        }
    }
}