import QtQuick
import VGRPresenterUI

// Functions — the reference tab's shape, in our own skin: a section rail on the left, the section's page on the
// right. VARIABLES is the page built so far: a row per variable with its name, the text it holds and an on/off
// switch, plus New variable. The other sections are listed (so the rail reads like the reference and each can be
// filled in on its own) and say plainly that they are not built yet instead of drawing an empty page.
Item {
    id: root

    readonly property var sections: [
        { key: "actions",      label: qsTr("Actions"),      icon: "flag" },
        { key: "timers",       label: qsTr("Timers"),       icon: "timer" },
        { key: "variables",    label: qsTr("Variables"),    icon: "link" },
        { key: "scenes",       label: qsTr("Scenes"),       icon: "image" },
        { key: "interactions", label: qsTr("Interactions"), icon: "clickAction" }
    ]
    property string section: "variables"

    function sectionLabel(key) {
        for (const s of root.sections)
            if (s.key === key)
                return s.label
        return key
    }

    // The row the page should focus next (a freshly added variable's value), "" when nothing is pending.
    property string focusVariableId: ""
    function addVariable() {
        root.focusVariableId = FunctionsVariables.add("")
    }

    Row {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 12

        // ---- the section rail -------------------------------------------------
        Column {
            width: 250
            spacing: 4

            Repeater {
                model: root.sections

                delegate: Rectangle {
                    id: railRow
                    required property var modelData
                    readonly property bool current: root.section === railRow.modelData.key

                    width: parent.width
                    height: 40
                    radius: Theme.radiusMd
                    color: railRow.current ? Theme.rowBg : (railHover.containsMouse ? Theme.hoverBg : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                    // The current section's mark: a short accent bar at the left edge.
                    Rectangle {
                        visible: railRow.current
                        anchors.left: parent.left
                        anchors.leftMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 2
                        height: parent.height - 18
                        radius: 1
                        color: Theme.accent
                    }

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 18
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10

                        IconGlyph {
                            anchors.verticalCenter: parent.verticalCenter
                            name: railRow.modelData.icon
                            color: railRow.current ? Theme.accent : Theme.textMuted
                            width: 15; height: 15
                            fit: true
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: railRow.modelData.label
                            color: railRow.current ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: 14
                            font.weight: railRow.current ? Font.Medium : Font.Normal
                        }
                    }

                    MouseArea {
                        id: railHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.section = railRow.modelData.key
                    }
                }
            }
        }

        // ---- the section's page -----------------------------------------------
        Item {
            id: page
            width: parent.width - 250 - 12
            height: parent.height

            // A section with no page of its own says so, in place.
            Text {
                visible: root.section !== "variables"
                anchors.centerIn: parent
                width: Math.min(parent.width - 40, 420)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: qsTr("%1 has no page yet — Variables is the one built so far.")
                          .arg(root.sectionLabel(root.section))
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
            }

            // ---- Variables -----------------------------------------------------
            Flickable {
                id: varsFlick
                visible: root.section === "variables"
                anchors.fill: parent
                anchors.bottomMargin: 56          // room for the New variable pill
                clip: true
                contentHeight: varsCol.height
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: varsCol
                    width: varsFlick.width - 12     // the scrollbar's gutter

                    Text {
                        visible: FunctionsVariables.count === 0
                        y: 24
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: qsTr("No variables yet — New variable adds one.")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                    }

                    Repeater {
                        model: FunctionsVariables.items

                        delegate: Item {
                            id: varRow
                            required property var modelData

                            readonly property int gap: 12
                            readonly property real nameW: Math.round(varRow.width * 0.28)
                            readonly property real valueW: Math.max(120, varRow.width - varRow.nameW - 132)

                            width: varsCol.width
                            height: 56

                            HoverHandler { id: varHover }

                            Row {
                                anchors.fill: parent
                                spacing: varRow.gap

                                IconGlyph {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: "link"
                                    color: Theme.accent
                                    width: 16; height: 16
                                    fit: true
                                }

                                // The name is the row's editable title — click it and type, like any other field.
                                TextInput {
                                    id: nameInput
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: varRow.nameW
                                    text: varRow.modelData.name
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 14
                                    font.weight: Font.Medium
                                    selectByMouse: true
                                    clip: true
                                    onEditingFinished: FunctionsVariables.setName(varRow.modelData.id, text)
                                    Keys.onEscapePressed: focus = false
                                }

                                // The value: what the variable holds right now.
                                Rectangle {
                                    id: valueBox
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: varRow.valueW
                                    height: 40
                                    radius: 8
                                    color: Theme.inset
                                    border.width: 1
                                    border.color: valueInput.activeFocus ? Theme.accent : Theme.borderSubtle
                                    Behavior on border.color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                                    Text {
                                        visible: valueInput.text === ""
                                        anchors.left: parent.left
                                        anchors.leftMargin: 12
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: qsTr("Value")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 14
                                    }

                                    TextInput {
                                        id: valueInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        verticalAlignment: TextInput.AlignVCenter
                                        text: varRow.modelData.text
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 14
                                        selectByMouse: true
                                        clip: true
                                        onTextEdited: FunctionsVariables.setText(varRow.modelData.id, text)
                                        Keys.onEscapePressed: focus = false

                                        // A brand-new variable starts ready to type into.
                                        Component.onCompleted: if (root.focusVariableId === varRow.modelData.id)
                                                                   forceActiveFocus()
                                    }
                                }

                                ToggleSwitch {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 44
                                    height: 24
                                    checked: varRow.modelData.enabled
                                    onToggled: FunctionsVariables.setEnabled(varRow.modelData.id, !varRow.modelData.enabled)
                                }

                                // Removing is a hover action — the page itself stays as calm as the reference.
                                Item {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 24; height: 24
                                    opacity: varHover.hovered ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: Theme.hoverFade } }

                                    IconGlyph {
                                        anchors.centerIn: parent
                                        name: "trash"
                                        color: removeHover.containsMouse ? Theme.dangerLight : Theme.textMuted
                                        width: 14; height: 14
                                        fit: true
                                    }
                                    MouseArea {
                                        id: removeHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        enabled: varHover.hovered
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: FunctionsVariables.remove(varRow.modelData.id)
                                    }
                                }
                            }

                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: 1
                                color: Theme.borderSubtle
                            }
                        }
                    }
                }
            }

            AppScrollBar {
                visible: root.section === "variables"
                anchors.right: parent.right
                width: 8
                height: varsFlick.height
                flickable: varsFlick
            }

            // ---- New variable ---------------------------------------------------
            Rectangle {
                id: newBtn
                visible: root.section === "variables"
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 2
                width: newRow.width + 32
                height: 40
                radius: 20
                color: newArea.containsMouse ? Theme.hoverBg : Theme.inset
                border.width: 1
                border.color: newArea.containsMouse ? Theme.accent : Theme.border
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
                Behavior on border.color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                Row {
                    id: newRow
                    anchors.centerIn: parent
                    spacing: 8

                    IconGlyph {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "plus"
                        color: Theme.accent
                        width: 14; height: 14
                        fit: true
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("New variable")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: 14
                    }
                }

                MouseArea {
                    id: newArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.addVariable()
                }
            }
        }
    }
}
