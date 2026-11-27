import QtQuick
import VGRPresenterUI

// THE BULK ACTIONS OF A MULTI-SELECTION: "N selected", the list's own actions (Delete, Move to, Duplicate,
// Enable...) and Clear. Shown only while something is selected; anchored by the list (usually to its
// bottom edge, over the rows). Each list says what it supports in `actions` and does the work itself on
// `triggered(id, button)` — `button` is the action's button, for an action that opens a menu beside it.
Rectangle {
    id: root

    required property SelectionModel selection
    // [{ id, label, danger: bool, enabled: bool }]
    property var actions: []
    signal triggered(string id, Item button)

    visible: root.selection.count > 0
    height: 40
    width: barRow.implicitWidth + 20
    radius: Theme.radiusLg
    color: Theme.surface
    border.width: 1
    border.color: Theme.border
    z: 50

    // a soft shadow, so the bar reads as floating over the rows
    Rectangle { anchors.fill: parent; anchors.topMargin: 3; anchors.bottomMargin: -3; z: -1; radius: parent.radius; color: "#33000000" }

    Row {
        id: barRow
        anchors.centerIn: parent
        spacing: 6

        Text {
            anchors.verticalCenter: parent.verticalCenter
            rightPadding: 6
            text: qsTr("%n selected", "", root.selection.count)
            color: Theme.textPrimary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
            font.weight: Font.DemiBold
        }
        Repeater {
            model: root.actions
            delegate: AppButton {
                id: actionButton
                required property var modelData
                anchors.verticalCenter: parent.verticalCenter
                implicitHeight: 28
                horizontalPadding: 12
                text: String(modelData.label)
                variant: modelData.danger === true ? "danger" : "secondary"
                enabled: modelData.enabled !== false
                onClicked: root.triggered(String(modelData.id), actionButton)
            }
        }
        AppButton {
            anchors.verticalCenter: parent.verticalCenter
            implicitHeight: 28
            horizontalPadding: 12
            text: qsTr("Clear")
            variant: "ghost"
            onClicked: root.selection.clear()
        }
    }
}
