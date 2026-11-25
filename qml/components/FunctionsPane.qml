import QtQuick
import VGRPresenterUI

// Functions — the reference tab's shape, in our own skin: the SHARED library sidebar on the left (the very same
// LibrarySidebar + SidebarRow the Shows list draws its categories with — ground colour, divider, row palette,
// accent bar and all), and the section's page beside it.
//
// VARIABLES is the page built so far: a row per variable with its name, the text it holds and an on/off switch,
// plus a floating New variable pill over the list. The other sections are listed (so the rail
// reads like the reference and each can be filled in on its own) and say so instead of drawing an empty page.
Item {
    id: root

    // Dynamic shows: preview one in the centre page / open one on the Edit canvas.
    signal showRequested(string path, string name, string category)
    signal editRequested(string path)

    readonly property var sections: [
        { key: "actions",      label: qsTr("Actions"),      icon: "flag" },
        { key: "timers",       label: qsTr("Timers"),       icon: "timer" },
        { key: "variables",    label: qsTr("Variables"),    icon: "link" },
        { key: "scenes",       label: qsTr("Dynamic shows"), icon: "image" },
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
        spacing: 0

        // ---- the section rail: the shared sidebar, exactly as the Shows categories use it ----
        LibrarySidebar {
            id: rail

            height: parent.height
            defaultWidth: 320

            Column {
                x: 8
                y: 8
                width: rail.width - 16
                spacing: 2

                Repeater {
                    model: root.sections

                    delegate: SidebarRow {
                        required property var modelData

                        width: parent.width
                        height: 38
                        icon: modelData.icon
                        label: modelData.label
                        selected: root.section === modelData.key
                        onClicked: root.section = modelData.key
                    }
                }
            }
        }

        // ---- the section's page -----------------------------------------------
        Item {
            id: page
            width: parent.width - rail.width
            height: parent.height

            // ---- Dynamic shows: the grid of shows drawn on the Edit canvas ----------------
            DynamicShowsPage {
                id: dynamicShows
                visible: root.section === "scenes"
                anchors.fill: parent
                onShowRequested: (path, name, category) => root.showRequested(path, name, category)
                onEditRequested: (path) => root.editRequested(path)
            }

            // A section with no page of its own says so, in place.
            Text {
                visible: root.section !== "variables" && root.section !== "scenes"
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
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                anchors.topMargin: 16
                bottomMargin: 70       // keep the last row clear of the floating button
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
                anchors.rightMargin: 4
                anchors.top: varsFlick.top
                width: 8
                height: varsFlick.height
                flickable: varsFlick
            }
        }
    }

    // Floating add action, like New show and New overlay. The list scrolls underneath it.
    Rectangle {
        id: newBtn
        // ONE floating add button for the sections that add things: New variable, New dynamic show.
        visible: root.section === "variables" || root.section === "scenes"
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 22
        anchors.bottomMargin: 16
        height: 36
        width: newRow.width + 32
        radius: 18
        color: newArea.containsMouse ? Qt.lighter(Theme.accent, 1.08) : Theme.accent
        Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

        Rectangle { anchors.centerIn: parent; anchors.verticalCenterOffset: 3; width: parent.width + 6; height: parent.height + 4; radius: 20; color: "#26000000" }
        Rectangle { anchors.centerIn: parent; anchors.verticalCenterOffset: 2; width: parent.width + 2; height: parent.height + 2; radius: 19; color: "#33000000" }

        Row {
            id: newRow
            anchors.centerIn: parent
            spacing: 8

            PlusGlyph {
                anchors.verticalCenter: parent.verticalCenter
                size: 14
                color: Theme.controlInk
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.section === "scenes" ? qsTr("New dynamic show") : qsTr("New variable")
                color: Theme.controlInk
                font.family: Theme.fontFamily
                font.pixelSize: 14
                font.weight: Font.Bold
            }
        }

        MouseArea {
            id: newArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.section === "scenes" ? dynamicShows.createShow() : root.addVariable()
        }
    }
}
